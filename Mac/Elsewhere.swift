import SwiftUI
import AppKit

// Blood keeps a single renderer for a shared tab. Only the window that
// owns it may resize its viewport or send input to the live document.
extension BrowserFamily {
  func distribute(to focus:Store?=nil) {
    let windows=regular.filter{!$0.stopped}.sorted{$0.born<$1.born}
    guard windows.count>1 else {
      if let only=windows.first,!only.elsewhere.isEmpty {only.elsewhere=[]}
      for id in windows.first?.state.shown ?? [] {pages[id]?.liveIn=windows.first}
      return
    }
    var visible=[Int:[Store]]()
    for w in windows {
      for id in w.state.shown where pages[id] != nil {visible[id,default:[]].append(w)}
    }
    let active=focus ?? windows.first{$0.window?.isKeyWindow==true}
    var waiting=[ObjectIdentifier:Set<Int>]()
    for (tab,showing) in visible {
      guard let page=pages[tab],let initial=showing.first else {continue}
      let selected=showing.first{$0 === active} ?? showing.first{$0 === page.liveIn} ?? initial
      page.liveIn=selected
      for window in showing where window !== selected {
        waiting[ObjectIdentifier(window),default:[]].insert(tab)
      }
    }
    for w in windows {
      let ids=waiting[ObjectIdentifier(w)] ?? []
      if w.elsewhere != ids {w.elsewhere=ids}
    }
  }
}

extension Store {
  func takePage(_ page:Page) {
    guard !isolatedList,!stopped,pages[page.tabID]===page,state.shown.contains(page.tabID) else {return}
    family.writer=self
    family.distribute(to:self)
    if state.space.active != page.tabID {send("choose",page.tabID)}
    DispatchQueue.main.async { [weak self,weak page] in
      guard let self,let page,self.page===page,let w=self.window,
            w.isKeyWindow || fixture,let view=page.surface,view.window===w else {return}
      w.makeFirstResponder(view)
    }
  }
  func pageBarOpacity(_ id:Int)->Double {elsewhere.contains(id) ? 0.60:1.0}
}

struct Elsewhere: NSViewRepresentable {
  let page:Page
  let store:Store
  func makeNSView(context:Context)->ElsewhereView {ElsewhereView(page,store)}
  func updateNSView(_ view:ElsewhereView,context:Context) {view.bind(page,store)}
  static func dismantleNSView(_ view:ElsewhereView,coordinator:()) {view.detach()}
}

final class ElsewhereView:NSView {
  weak var owner:Store?
  weak var page:Page?
  private(set) var frozen:CGImage?
  override var mouseDownCanMoveWindow:Bool {false}
  override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
  init(_ page:Page,_ store:Store) {
    super.init(frame:.zero)
    wantsLayer=true
    layerContentsRedrawPolicy = .never
    layer?.contentsGravity = .resize
    layer?.backgroundColor=NSColor.clear.cgColor
    alphaValue=0.60
    setAccessibilityRole(.button)
    setAccessibilityLabel("Use this tab in this window")
    bind(page,store)
  }
  required init?(coder:NSCoder) {nil}
  func bind(_ p:Page,_ store:Store) {
    if p===page && owner===store {return}
    detach()
    owner=store
    page=p
    if p.stills==nil {p.stills=NSHashTable<ElsewhereView>.weakObjects()}
    p.stills?.add(self)
    if let current=p.lastFrame {show(current)}
  }
  func detach() {
    page?.stills?.remove(self)
    page=nil
    frozen=nil
    layer?.contents=nil
  }
  func show(_ frame:CGImage) {
    // A still does not subscribe to painting or drive new frame requests.
    if frozen != nil {return}
    frozen=frame
    layer?.contents=frame
  }
  override func mouseDown(with event:NSEvent) {_=accessibilityPerformPress()}
  override func accessibilityPerformPress()->Bool {
    guard let owner,let page,owner.elsewhere.contains(page.tabID) else {return false}
    owner.takePage(page)
    return true
  }
}
