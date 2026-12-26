import AppKit

// SwiftUI can turn a Command-click into the start of a drag or invoke the
// button after the modifier has been released. Reserve that gesture for
// separation, with a hit test against the actual laid-out tile in this window.
// Plain clicks, context menus, assistive actions and drags stay with SwiftUI.
final class TileRelease {
  private var pressed:(id:Int,point:CGPoint,keys:NSEvent.ModifierFlags,count:Int,middle:Bool)?
  private var cancelled=false
  var bounds=[Int:CGRect]()

  private func tile(_ point:CGPoint,in m:Store) -> Int? {
    guard !m.little,!m.state.welcome,m.switcher.isEmpty,
          m.pane == .none || m.pane == .peek,
          m.state.sidebar || m.edges.sidebar else {return nil}
    for (id,rect) in bounds where rect.contains(point) {
      guard let t=m.state.tab(id),t.rank==2,m.state.profile(t)==m.state.space.profile else {continue}
      if (t.muted || m.pages[id]?.isPlaying==true) && point.x<rect.minX+24 && point.y>rect.maxY-24 {
        return nil
      }
      return id
    }
    return nil
  }

  func route(_ event:NSEvent,in window:BarcWindow,model m:Store) -> Bool {
    let type=event.type
    guard type == .leftMouseDown || type == .otherMouseDown ||
          (pressed != nil && (type == .leftMouseUp || type == .otherMouseUp ||
                              type == .leftMouseDragged || type == .otherMouseDragged)) else {return false}
    guard event.window===window,window.attachedSheet==nil,let root=window.contentView else {return false}
    let p=root.convert(event.locationInWindow,from:nil)
    let location=CGPoint(x:p.x,y:root.isFlipped ? p.y:root.bounds.height-p.y)
    if type == .leftMouseDown || type == .otherMouseDown {
      pressed=nil
      cancelled=false
      let middle=type == .otherMouseDown && event.buttonNumber==2
      let keys=event.modifierFlags.intersection([.command,.control,.option,.shift])
      guard middle || (type == .leftMouseDown && (keys == .command || event.clickCount==2)),
            let id=tile(location,in:m) else {return false}
      pressed=(id,location,keys,event.clickCount,middle)
      return true
    }
    guard let start=pressed else {return false}
    if hypot(location.x-start.point.x,location.y-start.point.y)>5 {cancelled=true}
    if type == .leftMouseDragged || type == .otherMouseDragged {return true}
    pressed=nil
    guard !cancelled,start.middle==(type == .otherMouseUp),tile(location,in:m)==start.id,
          let t=m.state.tab(start.id) else {return true}
    m.endFavoriteCard()
    if start.middle {
      if m.pages[t.id] != nil {m.closeTab(t,fromMenu:true)}
    } else {
      m.favoritePress(start.id,clicks:start.count,modifiers:start.keys)
    }
    return true
  }
}
