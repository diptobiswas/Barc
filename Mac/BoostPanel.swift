import SwiftUI
import AppKit

struct SiteBoosts:View {
  @ObservedObject var m:Store
  var body:some View {
    Button("New Boost…") {m.newBoost()}.disabled(Boost.site(m.frontPage?.url ?? "")==nil)
    if !m.siteBoosts.isEmpty {
      Section("Boosts") {
        ForEach(m.siteBoosts) { b in
          Toggle(b.name,isOn:Binding(get:{b.enabled},set:{_ in m.toggleBoost(b)}))
            .accessibilityLabel(b.name+(b.enabled ? ", Enabled":", Disabled"))
        }
        Menu("Edit Boost") {
          ForEach(m.siteBoosts) { b in
            Button(b.name) {if let p=m.frontPage {m.editBoost(b,on:p)}}
          }
        }
      }
    }
  }
}

struct BoostRow:View {
  @ObservedObject var m:Store
  let b:Boost
  var body:some View {
    HStack(spacing:12) {
      Button {m.openFromLibrary(b)} label:{
        HStack {
          Image(systemName:"bolt.fill").frame(width:34,height:34)
            .background(Color(hue:b.hue,saturation:0.2+b.strength*0.4,brightness:0.96),in:RoundedRectangle(cornerRadius:9))
            .foregroundStyle(.black.opacity(0.7))
          VStack(alignment:.leading) {
            Text(b.name).font(.headline).lineLimit(1)
            Text(b.host).foregroundStyle(.secondary).lineLimit(1)
          }
          Spacer()
        }.contentShape(Rectangle())
      }.buttonStyle(.plain)
      Toggle("Enabled",isOn:Binding(get:{b.enabled},set:{_ in m.toggleBoost(b)})).toggleStyle(.switch).labelsHidden()
      Menu {
        Button("Edit Boost…") {m.openFromLibrary(b)}
        Button("Share Boost…") {m.shareBoost(b)}
        Button("Delete Boost",role:.destructive) {m.deleteBoost(b)}
      } label:{Image(systemName:"ellipsis.circle")}.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }.padding(.vertical,4)
  }
}

private final class BoostRoot:NSHostingView<BoostEditor> {
  override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
}

@MainActor final class BoostPanel:NSPanel {
  weak var editor:BoostSession?
  private var origin:CGPoint?
  override var canBecomeKey:Bool {true}
  override var canBecomeMain:Bool {false}

  init(_ item:BoostSession,anchor:NSWindow,peek:Bool) {
    editor=item
    let frame=anchor.frame
    var x=frame.maxX-193
    let screen=(anchor.screen ?? NSScreen.main)?.visibleFrame
    if peek,let screen {
      x=min(screen.maxX-183,max(frame.midX,frame.maxX-80)+37)
    }
    var y=frame.maxY-215-588
    if !fixture,let screen {y=max(y,screen.minY+4)}
    super.init(contentRect:NSRect(x:x,y:y,width:183,height:588),styleMask:[.borderless,.nonactivatingPanel],
               backing:.buffered,defer:false)
    isReleasedWhenClosed=false
    isFloatingPanel=true
    becomesKeyOnlyIfNeeded=true
    hasShadow=true
    backgroundColor = .clear
    appearance=NSAppearance(named:.aqua)
    isOpaque=false
    title="Boost"
    let host=BoostRoot(rootView:BoostEditor(s:item))
    host.sizingOptions=[]
    contentView=host
  }
  func present(over owner:NSWindow) {
    guard let contentView else {return}
    contentView.layoutSubtreeIfNeeded()
    if fixture {return}
    owner.addChildWindow(self,ordered:.above)
    orderFront(nil)
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {return}
    contentView.wantsLayer=true
    let scale=CABasicAnimation(keyPath:"transform.scale")
    scale.fromValue=0.85;scale.toValue=1;scale.duration=0.28
    scale.timingFunction=CAMediaTimingFunction(controlPoints:0.25,0.46,0.45,0.94)
    let shift=CABasicAnimation(keyPath:"transform.translation.x")
    shift.fromValue=frame.width*0.075;shift.toValue=0;shift.duration=scale.duration
    shift.timingFunction=scale.timingFunction
    contentView.layer?.add(scale,forKey:"grow")
    contentView.layer?.add(shift,forKey:"right")
  }
  func width(_ w:CGFloat) {
    var rect=frame
    rect.origin.x=rect.maxX-w
    rect.size.width=w
    if fixture || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      setFrame(rect,display:true)
    } else {
      NSAnimationContext.runAnimationGroup { context in
        context.duration=w>frame.width ? 0.35:0.13
        context.timingFunction=CAMediaTimingFunction(controlPoints:0.25,0.46,0.45,0.94)
        animator().setFrame(rect,display:true)
      }
    }
  }
  private var anchor:CGPoint?
  // Hit-test before SwiftUI's menu and focus recognizers take the drag.
  // Controls publish their real bounds, including changing title widths.
  override func sendEvent(_ event:NSEvent) {
    if event.type == .leftMouseDown,let editor,!editor.code {
      let point=event.locationInWindow
      let local=CGPoint(x:point.x,y:frame.height-point.y)
      let headerButton=local.y<=40 && (local.x<40 || local.x>=frame.width-40)
      if !headerButton && !editor.controls.isEmpty && !editor.controls.values.contains(where:{$0.contains(local)}) {
        anchor=point
        return
      }
    }
    if let anchor {
      if event.type == .leftMouseDragged {
        let point=convertPoint(toScreen:event.locationInWindow)
        setFrameOrigin(CGPoint(x:point.x-anchor.x,y:point.y-anchor.y))
        return
      }
      if event.type == .leftMouseUp {self.anchor=nil;return}
    }
    super.sendEvent(event)
  }
  func drag(_ step:DragGesture.Value?) {
    guard let step else {origin=nil;return}
    let now=CGPoint(x:frame.minX+step.location.x,y:frame.maxY-step.location.y)
    if origin==nil {origin=CGPoint(x:step.startLocation.x,y:frame.height-step.startLocation.y)}
    guard let origin else {return}
    setFrameOrigin(CGPoint(x:now.x-origin.x,y:now.y-origin.y))
  }
  func detach() {
    parent?.removeChildWindow(self)
    contentView=nil
    orderOut(nil)
    editor=nil
    super.close()
  }
  override func cancelOperation(_ sender:Any?) {
    if editor?.code==true {editor?.setCode(false)}
    else if editor?.zapping==true || editor?.picking==true {editor?.endTools()}
    else {editor?.store?.finishBoost()}
  }
  override func performClose(_ sender:Any?) {editor?.store?.finishBoost()}
  override func performKeyEquivalent(with event:NSEvent)->Bool {
    let flags=event.modifierFlags.intersection([.shift,.command,.option,.control])
    if event.keyCode==53 && flags.isEmpty {cancelOperation(nil);return true}
    if flags == .command && event.keyCode==13 {performClose(nil);return true}
    if event.keyCode==6 && (flags == .command || flags == [.shift,.command]) && editor?.code != true {
      editor?.undo(flags.contains(.shift))
      return true
    }
    return super.performKeyEquivalent(with:event)
  }
}
