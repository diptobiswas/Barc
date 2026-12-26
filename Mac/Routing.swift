import AppKit

// Deferred replies are tied to the exact window, page, binding and URL.
// A JavaScript handler cannot trigger an action in an unrelated new tab.
@MainActor final class ShortcutDispatch {
  private var ticket=0
  private weak var offeredPage:Page?
  private var offered:String?
  private var message=""
  private weak var owner:Store?
  func cancel() {
    ticket+=1
    if !message.isEmpty && owner?.notice==message {owner?.notice=""}
    message=""
    owner=nil
    offered=nil
    offeredPage=nil
  }
  func run(_ event:NSEvent,in window:BarcWindow,desktop:Desktop)->Bool {
    guard event.type == .keyDown,let model=window.store,window.attachedSheet==nil,
      let command=desktop.keys.match(event,in:model) else {return false}
    let id=command.id
    let surface=window.firstResponder as? Surface
    let content=surface?.page
    let web=content != nil && model.frontPage===content && (model.pane == .none || model.pane == .peek)
    if id.hasPrefix("focusPane") && model.state.activeGroup==nil {
      if web {surface?.shortcut(event,done:{ _ in });return true}
      return false
    }
    let preference=command.priority(model)
    let route=barc_key_route(preference.tag,web,true,offered==id && offeredPage===content,event.isARepeat)
    guard route != 0 else {return false}
    if event.isARepeat && web && preference == .both {
      surface?.shortcut(event,done:{ _ in })
      return true
    }
    cancel()
    if route==1 {
      desktop.keys.perform(command,in:model)
      return true
    }
    guard let surface,let page=content else {return false}
    let url=page.url, token=ticket, press=Chord(event:event)
    let stillCurrent={ [weak self,weak window,weak page,weak model] in
      guard let self,self.ticket==token,let window,let model,let page,window.store===model,
            model.frontPage===page,!page.hasClosed,page.url==url,
            model.pane == .none || model.pane == .peek,fixture || window.isKeyWindow,
            command.priority(model)==preference,command.chords(model).contains(press) ||
            desktop.keys.match(event,in:model)?.id==id else { return false }
      return true
    }
    surface.shortcut(event) { [weak self,weak model] response in
      guard let self,let model,stillCurrent(),response["handled"] as? Bool==false else {return}
      self.cancel()
      desktop.keys.perform(command,in:model)
    }
    if route==3 {
      DispatchQueue.main.asyncAfter(deadline:.now()+0.2) { [weak self,weak model,weak page] in
        guard let self,let model,let page,stillCurrent() else {return}
        self.owner=model
        self.offered=id
        self.offeredPage=page
        let title=id=="toggleSidebar" ? (model.state.sidebar ? "Hide Sidebar":"Show Sidebar"):command.title
        self.message=press.label+" again to "+title.trimmingCharacters(in:CharacterSet(charactersIn:"…"))
        model.notice=self.message
        DispatchQueue.main.asyncAfter(deadline:.now()+2) { [weak self] in
          if self?.ticket==token {self?.cancel()}
        }
      }
    }
    return true
  }
}

extension KeyBook {
  func match(_ event:NSEvent,in model:Store)->KeyItem? {
    let chord=Chord(event:event)
    guard !chord.key.isEmpty else {return nil}
    if chord.flags.isEmpty && !chord.key.unicodeScalars.contains(where:{ (0xf704...0xf71f).contains($0.value) }) &&
      chord.key != "\t" && !(0xf700...0xf703).contains(chord.key.unicodeScalars.first!.value) {return nil}
    let position=Chord.ansi[event.keyCode].map {Chord($0,chord.flags)}
    var backup:KeyItem?
    var direct:KeyItem?
    var indirect:KeyItem?
    for action in items+activePins(model) {
      let keys=action.chords(model)
      if keys.contains(chord) {
        if action.custom(model) != nil {return action}
        if direct==nil {direct=action}
      }
      if let position,position != chord, keys.contains(position) {
        if action.custom(model) != nil && indirect==nil {indirect=action}
        if backup==nil {backup=action}
      }
    }
    if let direct {return direct}
    guard let position,let item=indirect ?? backup,!layout.has(position.key) else {return nil}
    return item
  }
}

extension Store {
  @discardableResult func shiftFocus(_ name:String)->Bool {
    guard let group=state.activeGroup else {return false}
    let size=window?.contentView?.bounds.size ?? CGSize(width:1100,height:800)
    let plan=SplitPlan(group,grid:state.splitGrid==true,size)
    guard let here=plan.panes.first(where:{$0.id==group.focus})?.frame else {return false}
    let vertical=name.hasSuffix("Up") || name.hasSuffix("Down")
    let direction:CGFloat=name.hasSuffix("Left") || name.hasSuffix("Up") ? -1:1
    func distances(_ rect:CGRect)->(CGFloat,CGFloat)? {
      let main=vertical ? rect.midY-here.midY:rect.midX-here.midX
      guard direction*main>0 else {return nil}
      let cross=vertical ? abs(here.midX-rect.midX):abs(here.midY-rect.midY)
      let amount=vertical ? min(here.maxX,rect.maxX)-max(here.minX,rect.minX):
        min(here.maxY,rect.maxY)-max(here.minY,rect.minY)
      guard amount>0 else {return nil}
      return (abs(main),cross)
    }
    let rows=plan.panes.compactMap { slot->(Int,CGFloat,CGFloat)? in
      guard let d=distances(slot.frame) else {return nil}
      return (slot.id,d.0,d.1)
    }
    guard let found=rows.min(by:{ ($0.1,$0.2) < ($1.1,$1.2) }) else {return false}
    send("choose",found.0)
    if let surface=pages[found.0]?.hosts.allObjects.first(where:{$0.window===window}) { window?.makeFirstResponder(surface) }
    return true
  }
}
