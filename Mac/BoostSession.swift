import SwiftUI

// The editor keeps its owning site and profile through navigation. "Back"
// in the page restores the preview. A Peek closes its own editor.
final class BoostSession:ObservableObject,Identifiable {
  weak var store:Store?
  weak var page:Page?
  let id:String
  let fresh:Bool
  let displaced:String
  @Published private(set) var item:Boost
  @Published var code=false
  @Published var js=false
  @Published var advanced=false
  @Published var picking=false
  @Published var zapping=false
  @Published var problem=""
  var panel:BoostPanel?
  var controls=[String:CGRect]()
  weak var codeView:NSTextView?
  private(set) var previewsOff=false
  private(set) var past=[Boost]()
  private(set) var future=[Boost]()
  private var continuous=false
  private var nextChange=true
  private var lastTyping=Date.distantPast
  private var lastField=""
  init(_ b:Boost,for m:Store,page:Page,fresh:Bool,displaced:String) {
    store=m
    self.page=page
    item=b
    id=b.id
    self.fresh=fresh
    previewsOff = !b.enabled
    self.displaced=displaced
  }
  var canEditName:Bool {!fresh || !item.untouched}
  var originalColors:Bool {
    !item.invert && item.strength==0 && item.darkHue==0.125 &&
    item.contrast==50 && item.brightness==50 && item.saturation==50
  }
  var canUndo:Bool {!past.isEmpty}
  func sync(_ update:Boost) {
    if item.enabled && !update.enabled {previewsOff=false}
    if item != update {item=update}
  }
  private func replace(_ update:Boost)->Bool {
    if !update.enabled && !item.enabled {previewsOff=true}
    guard let store,store.state.space.profile==item.profile,
          store.send("saveBoost",0,update.raw),let saved=store.state.boosts.first(where:{$0.id==id}),
          saved==update else {
      problem="This edit couldn’t be saved."
      return false
    }
    sync(saved)
    if !problem.isEmpty {problem=""}
    return true
  }
  func grouping(_ active:Bool) {continuous=active;nextChange=true;lastField=""}
  func change(field:String="",_ edit:(inout Boost)->Void) {
    let old=item
    var draft=old
    edit(&draft)
    if draft.js != old.js {draft.authorized=false}
    guard draft != old else {return}
    let now=Date()
    let typing = !field.isEmpty && field==lastField && now.timeIntervalSince(lastTyping)<0.8
    if (!continuous || nextChange) && !typing {
      past.append(old)
      if past.count>100 {past.removeFirst()}
    }
    nextChange=false
    lastField=field
    lastTyping=now
    future.removeAll()
    if !replace(draft),past.last==old {past.removeLast()}
  }
  func undo(_ redo:Bool=false) {
    grouping(false)
    let old=item
    guard var previous=redo ? future.popLast():past.popLast() else {return}
    previous.enabled=old.enabled
    if previous.js != old.js {previous.authorized=false}
    if redo {past.append(old)} else {future.append(old)}
    _=replace(previous)
  }
  func shuffle() {
    change { b in
      b.hue=Double.random(in:0...1)
      b.darkHue=Double.random(in:0.05...0.38)
      b.strength=Double.random(in:0.24...0.95)
      b.invert=Bool.random()
      b.brightness=Double.random(in:32...68)
      b.saturation=Double.random(in:14...72)
      b.contrast=Double.random(in:32...80)
      b.font=Boost.faces.filter{$0 != 32}.randomElement() ?? 255
      b.textCase=["none","none","lower","capitalize"].randomElement() ?? "none"
      b.textScale=[0.9,1,1.1,1.25].randomElement() ?? 1
    }
  }
  func resetColor() {
    change { b in
      b.hue=0;b.strength=0;b.darkHue=0.125;b.invert=false
      b.saturation=50;b.brightness=50;b.contrast=50
    }
  }
  func setCode(_ show:Bool) {
    advanced=false
    if show {endTools()}
    code=show
    MainActor.assumeIsolated {panel?.width(show ? 480:183)}
  }
  func setScale(_ factor:Double?=nil) {
    let scale=factor ?? Double(barc_boost_zoom(UInt32((item.textScale*100).rounded())))/100
    change {$0.textScale=scale}
  }
  func rename(_ title:String) {
    let name=String(title.prefix(120)).trimmingCharacters(in:.whitespacesAndNewlines)
    guard !name.isEmpty else {return}
    change {$0.name=name}
  }
  func toggleZap() {
    let activate = !zapping
    endTools()
    guard activate,let page,item.matches(page.url) else {return}
    zapping=true
    page.picker.begin(self)
  }
  func togglePicker() {
    let activate = !picking
    endTools()
    guard activate,let page,item.matches(page.url) else {return}
    picking=true
    page.picker.begin(self)
  }
  func endTools() {
    if page?.picker.session===self {page?.picker.end()}
    picking=false
    zapping=false
  }
}

extension Store {
  func newBoost() {
    guard let page=frontPage,let host=Boost.site(page.url) else {
      notice="Open a website to make a Boost."
      return
    }
    finishBoost()
    let profile=state.space.profile
    let old=state.boosts.first { $0.profile==profile && $0.host==host && $0.enabled }
    let draft=Boost(host:host,profile:profile)
    guard send("newBoost",0,draft.raw),let created=state.boosts.first(where:{$0.id==draft.id}) else {
      notice="Barc couldn’t make a Boost for this site."
      return
    }
    editBoost(created,on:page,fresh:true,displaced:old?.id ?? "")
  }
  func editBoost(_ b:Boost,on p:Page,fresh:Bool=false,displaced:String="") {
    guard b.profile==state.space.profile, family.engines[b.profile]===p.engine else {return}
    for member in family.members.allObjects where member !== self {member.finishBoost()}
    let last=boostEditor
    finishBoost(keeping:last?.id==b.id)
    guard let saved=state.boosts.first(where:{$0.id==b.id}) else {return}
    let same=last?.id==b.id
    let editor=BoostSession(saved,for:self,page:p,fresh:same ? last!.fresh:fresh,
                            displaced:same ? last!.displaced:displaced)
    boostEditor=editor
    if editor.previewsOff {refreshBoosts()} else {applyBoost(p)}
    MainActor.assumeIsolated {
      if let window {
        let panel=BoostPanel(editor,anchor:window,peek:p===peek)
        editor.panel=panel
        panel.present(over:window)
      }
    }
  }
  func toggleBoost(_ b:Boost) {
    guard var current=state.boosts.first(where:{$0.id==b.id && $0.profile==state.space.profile}) else {return}
    current.enabled.toggle()
    send("saveBoost",0,current.raw)
  }
  func finishBoost(keeping:Bool=false) {
    guard let editor=boostEditor else {return}
    boostEditor=nil
    editor.endTools()
    MainActor.assumeIsolated {
      editor.panel?.detach()
      editor.panel=nil
    }
    if !keeping && editor.fresh,let current=state.boosts.first(where:{$0.id==editor.id}), current.untouched {
      send("deleteBoost",0,editor.id,editor.displaced)
    } else if editor.previewsOff {refreshBoosts()}
  }
  func openFromLibrary(_ b:Boost) {
    dismiss()
    let address="https://"+b.host+"/"
    if active != nil {showPeek(address)}
    else {send("open",0,address)}
    if let p=frontPage {editBoost(b,on:p)}
  }
  func deleteBoost(_ b:Boost) {
    guard state.space.profile==b.profile else {return}
    if boostEditor?.id==b.id {finishBoost(keeping:true)}
    send("deleteBoost",0,b.id)
  }
}
