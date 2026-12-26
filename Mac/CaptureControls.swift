import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension Store {
  var capturePage:Page? {reading?.document ?? frontPage}
  var imageBoard:NSPasteboard? {fixture ? fixtureClipboard:.general}
  func startCapture(at point:CGPoint?=nil,whole:Bool=false) {
    portrait?.close()
    if let capture {
      capture.stop()
      if !whole && point==nil {return}
    }
    guard let p=capturePage else {return}
    if folderSearch != nil {endFolderSearch()}
    if favoriteDetail != nil {endFavoriteCard()}
    if let editor=p.picker.session {editor.endTools()}
    p.inspector.stopPicker()
    p.closeFind()
    p.hover.reset()
    guard let c=Capture(self,page:p) else {notice="Wait for the first page image.";return}
    window?.makeFirstResponder(nil)
    hideEdges()
    capture=c
    if whole {
      c.picking=true
      p.command("whole") { [weak c,weak p] result in
        guard let c,c.current else {return}
        guard p?.documentRevision==c.revision,let raw=result["data"] as? String,
              let d=Data(base64Encoded:raw),let shot=NSBitmapImageRep(data:d)?.cgImage else {
          c.owner?.notice="Couldn’t capture this page."
          c.stop()
          return
        }
        let size=CGSize(width:c.viewport.width,height:c.viewport.width*CGFloat(shot.height)/CGFloat(shot.width))
        c.lastHit=nil
        c.present(shot,box:CGRect(origin:.zero,size:size),lift:true)
      }
    } else if let point {
      c.inspect(point,commit:true,asImage:true)
    }
  }
}

struct CaptureAction:Identifiable {
  var id:String
  var title:String
  var icon:String
  init(_ key:String,_ label:String,_ symbol:String) {id=key;title=label;icon=symbol}
}

extension Capture {
  var destinations:[Tab] {
    guard let m=owner else {return []}
    return m.state.tabs.filter {
      $0.kind=="easel" && $0.archived==0 && m.state.profile($0)==profile
    }.sorted {$0.touched==$1.touched ? $0.id>$1.id : $0.touched>$1.touched}
  }
  func sections(in maxHeight:CGFloat)->[[CaptureAction]] {
    let needle=filter.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
    func matches(_ action:CaptureAction)->Bool {
      needle.isEmpty || action.title.lowercased().contains(needle)
    }
    let library=saved==nil
      ? CaptureAction("library","Save to Library","circle")
      : CaptureAction("library","Saved to Library","checkmark.circle.fill")
    var actions=[library,CaptureAction("copy","Copy","doc.on.doc.fill"),
                 CaptureAction("save","Save...","square.and.arrow.down.fill"),
                 CaptureAction("message","Send via iMessage...","message.fill")].filter(matches)
    if needle.count>=2,"share...".hasPrefix(needle) {actions.append(CaptureAction("share","Share...","square.and.arrow.up"))}
    let tools=[CaptureAction("edit","Edit","pencil.tip.crop.circle"),
               CaptureAction("retake","Retake","arrow.counterclockwise")].filter(matches)
    let add=[CaptureAction("new","New Easel","plus")].filter(matches)
    let boards=destinations.map {CaptureAction(String($0.id),$0.name.isEmpty ? "Untitled Easel":$0.name,"scribble")}
    var targets=Array(boards.filter(matches).prefix(8))
    func groups()->[[CaptureAction]] {[actions,tools,add+targets].filter{!$0.isEmpty}}
    while !targets.isEmpty && Self.menuHeight(groups())>maxHeight {targets.removeLast()}
    return groups()
  }
  static func menuHeight(_ groups:[[CaptureAction]])->CGFloat {
    55+CGFloat(groups.reduce(0){$0+$1.count})*40+CGFloat(max(0,groups.count-1))*9
  }
  var groups:[[CaptureAction]] {sections(in:max(0,viewport.height-16))}
  var choices:[CaptureAction] {groups.flatMap{$0}}
  var selected:String? {
    let rows=choices
    if let highlight,rows.contains(where:{$0.id==highlight}) {return highlight}
    return filter.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? nil:rows.first?.id
  }
  func move(_ step:Int) {
    let rows=choices
    guard !rows.isEmpty else {return}
    let n=rows.firstIndex(where:{$0.id==selected}) ?? (step>0 ? -1:0)
    highlight=rows[(n+step+rows.count)%rows.count].id
  }
  func showToast(_ text:String) {
    toastTask?.cancel()
    toast=text
    let task=DispatchWorkItem { [weak self] in self?.toast="" }
    toastTask=task
    DispatchQueue.main.asyncAfter(deadline:.now()+1.45,execute:task)
  }
  func wheel(_ point:CGPoint,dx:Int,dy:Int) {
    guard current,!dragging,image==nil,!picking,page?.documentRevision==revision else {return}
    scrollDeadline=Date().addingTimeInterval(0.55)
    scrollAt=point
    page?.command("mouse",["text":"mouseWheel","x":Int(point.x/zoom),"y":Int(point.y/zoom),"dx":dx,"dy":dy])
  }
  func frame(_ image:CGImage,from view:Surface) {
    guard view===surface,let scrollAt,Date()<=scrollDeadline,self.image==nil,
      !dragging,current,page?.documentRevision==revision else {return}
    shade=Self.grey(image)
    background=image
    inspect(scrollAt)
  }
  func restart() {
    serial &+= 1
    next=nil
    picking=false
    querying=false
    lifted=false
    lens=nil
    image=nil
    stack=CaptureStack()
    lastHit=nil
    saved=nil
    toast=""
    highlight=nil
    filter=""
    owner?.window?.makeFirstResponder(pad)
  }
  func choose(_ id:String) {
    guard let shot=image,let m=owner,current,editing==nil,!away,!sending else {return}
    let size=NSSize(width:shot.width,height:shot.height)
    switch id {
    case "library":toggleLibrary(shot)
    case "copy":
      guard let board=m.imageBoard,Self.copy(shot,to:board) else {showToast("Couldn’t copy the image.");return}
      showToast("Screenshot Copied to Clipboard")
    case "save":
      guard let window=m.window,window.attachedSheet==nil else {return}
      away=true
      let deliver:(URL?)->Void={ [weak self] url in
        self?.away=false
        self?.fixtureSave=nil
        self?.focusDestination()
        guard let url else {return}
        CaptureFile.write(shot,to:url,replace:true) { ok in
          if self?.image===shot {self?.showToast(ok ? "Screenshot Saved":"Couldn’t save the image.")}
        }
      }
      if fixture {fixtureSave=deliver;return}
      let panel=NSSavePanel()
      panel.nameFieldStringValue=CaptureFile.name()
      panel.allowedContentTypes=[.png]
      panel.beginSheetModal(for:window) {response in deliver(response == .OK ? panel.url:nil)}
    case "share","message":
      guard !fixture,let anchor=field ?? pad as NSView? else {return}
      let ns=NSImage(cgImage:shot,size:size)
      if id=="message",let service=NSSharingService(named:.composeMessage),service.canPerform(withItems:[ns]) {
        service.perform(withItems:[ns])
      } else {
        let picker=NSSharingServicePicker(items:[ns])
        share=picker
        picker.show(relativeTo:anchor.bounds,of:anchor,preferredEdge:.maxX)
      }
    case "retake":retake()
    case "edit":edit(shot)
    case "new":toEasel(nil)
    default:if let n=Int(id),destinations.contains(where:{$0.id==n}) {toEasel(n)}
    }
  }
  static func copy(_ img:CGImage,to board:NSPasteboard)->Bool {
    guard let png=NSBitmapImageRep(cgImage:img).representation(using:.png,properties:[:]) else {return false}
    board.clearContents()
    return board.setData(png,forType:.png)
  }
  @MainActor func route(_ event:NSEvent)->Bool {
    guard let m=owner,current else {stop();return false}
    if event.type == .flagsChanged {
      modifiers(event.modifierFlags.contains(.option))
      return false
    }
    guard event.type == .keyDown else {return false}
    if let editing {return editing.key(event)}
    let mods=event.modifierFlags.intersection([.control,.shift,.option,.command])
    let letter=event.charactersIgnoringModifiers?.lowercased() ?? ""
    if event.keyCode==53 {stop();return true}
    if Desktop.shared.keys.match(event,in:m)?.id=="capturePage" {stop();return true}
    if image != nil {
      if mods == .command && (letter=="c" || letter=="s") {choose(letter=="c" ? "copy":"save");return true}
      if !mods.contains(.command) && !mods.contains(.control) {
        switch event.keyCode {
        case 126:move(-1);return true
        case 125:move(1);return true
        case 36,76:
          if let id=selected {choose(id)}
          return true
        default:break
        }
      }
      if mods.subtracting(.shift) == .command && ["a","v","x","z"].contains(letter),
         field?.currentEditor() != nil {return false}
    }
    if mods.contains(.command) {stop()}
    return false
  }
}
