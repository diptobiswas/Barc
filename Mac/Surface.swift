import AppKit
import SwiftUI

struct PageSurface: NSViewRepresentable {
  let page: Page
  func makeNSView(context: Context) -> Surface { Surface(page) }
  func updateNSView(_ view: Surface, context: Context) { view.bind(page) }
  static func dismantleNSView(_ view: Surface, coordinator: ()) { view.detach() }
}
final class Surface: NSView {
  let composing=Composition()
  weak var page: Page?
  private var downPage: Page?
  private var downKeys = 0
  var tracking: NSTrackingArea?
  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  init(_ p: Page) {
    super.init(frame: .zero)
    wantsLayer = true
    clipsToBounds = true
    layer?.contentsGravity = .resize
    if wantsUpdateLayer {layerContentsRedrawPolicy = .onSetNeedsDisplay}
    setAccessibilityRole(.group)
    setAccessibilityLabel("Web page")
    bind(p)
  }
  required init?(coder: NSCoder) { nil }
  func bind(_ p: Page) {
    if page === p { return }
    detach()
    page = p
    p.hosts.add(self)
    if let image = p.lastFrame { show(image) } else { needsDisplay = true }
    resize()
  }
  func detach() {
    cancelComposition()
    downPage = nil
    page?.hosts.remove(self)
    page?.media.detach(self)
    page = nil
  }
  override var wantsUpdateLayer:Bool {
    #if BARC_PAINT_TEST
    if fixture && CommandLine.arguments.contains("--draw-surfaces") {return false}
    #endif
    return true
  }
  override func updateLayer() {
    #if BARC_PAINT_TEST
    PaintClock.tick("layer")
    #endif
    layer?.contents=page?.lastFrame
  }
  func show(_ image: CGImage) {
    if wantsUpdateLayer,let current=layer?.contents,(current as AnyObject)===image {return}
    needsDisplay = true
  }
  override func draw(_ dirtyRect: NSRect) {
    guard let image = page?.lastFrame, let cg = NSGraphicsContext.current?.cgContext else { return }
    #if BARC_PAINT_TEST
    PaintClock.tick("draw")
    defer {PaintClock.tick("drawn")}
    #endif
    cg.saveGState()
    cg.translateBy(x: 0, y: bounds.height)
    cg.scaleBy(x: 1, y: -1)
    if image.width<Int(bounds.width) || image.height<Int(bounds.height) { cg.interpolationQuality = .low }
    cg.draw(image, in: bounds)
    cg.restoreGState()
  }
  override func layout() {
    super.layout()
    resize()
  }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    resize()
    if page?.articleOnly==true {
      DispatchQueue.main.async { [weak self] in
        guard let self,let page=self.page,let owner=(self.window as? BarcWindow)?.store,
              owner.reading?.document===page,owner.pane == .none || owner.pane == .peek else {return}
        self.window?.makeFirstResponder(self)
      }
    }
  }
  func resize() {
    if let window {
      if let page,let owner=page.liveIn,owner.elsewhere.contains(page.tabID)==false,
         let w=owner.window,w !== window,owner.state.shown.contains(page.tabID) {return}
      page?.hosts.add(self)
      page?.resize(bounds.size, window.backingScaleFactor)
      page?.media.layout()
    }
  }
  override func updateTrackingAreas() {
    if let tracking { removeTrackingArea(tracking) }
    tracking = NSTrackingArea(
      rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited], owner: self,
      userInfo: nil)
    addTrackingArea(tracking!)
    super.updateTrackingAreas()
  }
  private func mods(_ e:NSEvent) -> Int { e.modifierFlags.cdp }
  private func coords(_ e: NSEvent) -> (Int, Int) {
    let p = convert(e.locationInWindow, from: nil)
    let scale = 1 / (page?.factor ?? 1)
    return (Int(p.x * scale), Int(p.y * scale))
  }
  func pointer(_ e: NSEvent, _ type: String, _ button: String = "none") {
    let (x, y) = coords(e)
    let wheel = type == "mouseWheel"
    let factor = wheel && e.hasPreciseScrollingDeltas ? 1.0 : 28.0
    page?.command(
      "mouse",
      [
        "text": type, "arg": button, "x": x, "y": y, "mods": mods(e),
        "count": wheel || type == "mouseMoved" ? 0 : max(1, e.clickCount),
        "dx": wheel ? Int(-e.scrollingDeltaX * factor) : 0,
        "dy": wheel ? Int(-e.scrollingDeltaY * factor) : 0,
      ])
  }
  override func mouseMoved(with e: NSEvent) {
    if let picker=page?.picker,picker.session != nil {
      let (x,y)=coords(e)
      picker.hit(x,y,click:false)
      return
    }
    if let page,page.inspector.picking {
      let (x,y)=coords(e)
      page.inspector.movePointer(x,y)
      return
    }
    pointer(e,"mouseMoved")
    if let page {
      let (x,y) = coords(e)
      page.hover.pointer(page,x:x,y:y,keys:mods(e))
    }
  }
  override func mouseExited(with e:NSEvent) { page?.hover.leave() }
  override func mouseDown(with e: NSEvent) {
    cancelComposition()
    window?.makeFirstResponder(self)
    page?.onFocus?()
    if let picker=page?.picker,picker.session != nil {
      let (x,y)=coords(e)
      picker.hit(x,y,click:true)
      downPage=nil
      return
    }
    if let page,page.inspector.picking {
      let (x,y)=coords(e)
      page.inspector.pick(x,y)
      downPage=nil
      return
    }
    let (x,y)=coords(e)
    page?.media.activate(at:CGPoint(x:x,y:y))
    page?.hover.reset()
    downPage = page
    downKeys = mods(e)
    pointer(e, "mousePressed", "left")
  }
  func link(_ e:NSEvent, _ kind:String) {
    let (x,y) = coords(e)
    page?.eval(HoverAddress.lookup(x,y)) { [weak self,weak page] answer in
      guard let self, let page, page === self.page, let u = HoverAddress.link(answer) else { return }
      if kind == "copyURL" { SharedLink.write(SharedLink.clean(u),to:.general) }
      else { page.onLink?(kind,u) }
    }
  }
  override func mouseDragged(with e:NSEvent) { if page?.picker.session==nil {pointer(e,"mouseMoved","left")} }
  override func mouseUp(with e: NSEvent) {
    guard let page, page === downPage else { return }
    downPage = nil
    let keys = downKeys
    pointer(e,"mouseReleased","left")
    refreshCaret()
    // Reparenting a split can replace this NSView before the click reply.
    // Bind the result to its document and originating window, not the view.
    guard let store = (window as? BarcWindow)?.store else { return }
    let context = page.media.context
    page.eval("window.__barcReadClick?.()") { [weak store, weak page] answer in
      guard let m = store, let page, page.media.context == context,
            m.peek === page || m.reading?.document===page || (m.pages[page.tabID] === page && m.state.shown.contains(page.tabID)),
            let data = answer as? [Any], data.count == 6 else { return }
      if data[0] as? String=="easel",let link=data[1] as? String,m.frontPage===page,BoardShare.recognizes(link) {
        MainActor.assumeIsolated {m.receiveBoard(link)}
        return
      }
      if data[0] as? String=="boost",let link=data[1] as? String,m.frontPage===page {
        m.offerBoost(link,source:Boost.site(page.url) ?? "this page")
        return
      }
      guard let url=HoverAddress.link(data[1]) else {return}
      let intent = m.intent(keys,page:page)
      let values = data.suffix(4).compactMap { $0 as? Double }
      if values.count==4, values.allSatisfy({$0.isFinite && abs($0)<100000}), let view=page.surface {
        let scale=page.factor
        let point=view.convert(NSPoint(x:values[0]*scale,y:values[1]*scale),to:nil)
        let top=(m.window?.contentView?.bounds.height ?? 0)-point.y
        m.clickOrigin=CGRect(x:point.x,y:top,width:values[2]*scale,height:values[3]*scale)
      }
      defer {m.clickOrigin=nil}
      page.onLink?(intent == .inline ? (data[0] as? String == "newTarget" ? "newTarget":"normal") : intent.command,url)
    }
  }
  override func otherMouseDown(with e:NSEvent) {
    switch e.buttonNumber {
    case 2: link(e,"background")
    case 3: page?.history(-1)
    case 4: page?.history(1)
    default: super.otherMouseDown(with:e)
    }
  }
  override func scrollWheel(with e:NSEvent) {
    page?.hover.leave()
    pointer(e,"mouseWheel")
  }
  override func swipe(with e: NSEvent) { if e.deltaX != 0 { page?.history(e.deltaX > 0 ? -1 : 1) } }
  override func rightMouseDown(with e: NSEvent) {
    let menu = NSMenu()
    for (n, title) in [
      "Back", "Forward", "Reload", "Open Link in New Tab", "Open Link in Split View", "Peek",
      "Copy", "Select All", "Save Page as PDF…", "View Source", "Copy Link Address", "Open Link in New Window", "Open Link in Little Barc",
    ].enumerated() {
      let item = menu.addItem(withTitle: title, action: #selector(context(_:)), keyEquivalent: "")
      item.target = self
      item.tag = n
      item.representedObject = e
    }
    if let m=(window as? BarcWindow)?.store,m.state.flag("askOnPage"),m.allowsQuestion,m.frontPage===page {
      let item=menu.addItem(withTitle:"Ask on Page…",action:#selector(context(_:)),keyEquivalent:"")
      item.target=self
      item.tag=13
      item.representedObject=e
    }
    menu.addItem(.separator())
    let shot=menu.addItem(withTitle:"Capture Image…",action:#selector(context(_:)),keyEquivalent:"")
    shot.target=self
    shot.tag=15
    shot.representedObject=e
    let inspect=menu.addItem(withTitle:"Inspect Element",action:#selector(context(_:)),keyEquivalent:"")
    inspect.tag=14
    inspect.target=self
    inspect.representedObject=e
    NSMenu.popUpContextMenu(menu, with: e, for: self)
  }
  @objc func context(_ sender: NSMenuItem) {
    guard let e = sender.representedObject as? NSEvent else { return }
    switch sender.tag {
    case 0: page?.history(-1)
    case 1: page?.history(1)
    case 2: page?.command("reload")
    case 3: link(e, "open")
    case 4: link(e, "split")
    case 5: link(e, "peek")
    case 6: copy(nil)
    case 7: selectAll(nil)
    case 8: page?.onLink?("pdf", "")
    case 10: link(e,"copyURL")
    case 11: link(e,"window")
    case 12: link(e,"little")
    case 15:
      guard let m=(window as? BarcWindow)?.store,m.capturePage===page else {return}
      m.startCapture(at:convert(e.locationInWindow,from:nil))
    case 14:
      let (x,y)=coords(e)
      page?.inspector.show(.elements)
      page?.inspector.pick(x,y)
    case 13:
      if let m=(window as? BarcWindow)?.store,m.frontPage===page {Desktop.shared.review(m,onPage:true)}
    default: page?.onLink?("source", "")
    }
  }
  @objc func copy(_ sender:Any?) {transfer(to:.general)}
  @objc func paste(_ sender:Any?) {
    if let text=NSPasteboard.general.string(forType:.string) {
      insertText(text,replacementRange:NSRange(location:NSNotFound,length:0))
    }
  }
  override func selectAll(_ sender:Any?) {page?.editing.perform("select")}
  func shortcut(_ event:NSEvent,done:@escaping Callback) {
    page?.media.activate()
    key(event,false,done:done)
  }
  override func insertText(_ text:Any) {insertText(text,replacementRange:NSRange(location:NSNotFound,length:0))}
  override func doCommand(by selector:Selector) {
    if let event=composing.event {
      composing.interpreted=true
      composing.suppressed.remove(event.keyCode)
      key(event,false)
    } else {super.doCommand(by:selector)}
  }
  override func resignFirstResponder()->Bool {
    let accepted=super.resignFirstResponder()
    if accepted {unmarkText()}
    return accepted
  }
  func key(_ e: NSEvent, _ up: Bool,done:Callback?=nil) {
    let map: [UInt16: (String, Int)] = [
      36: ("Enter", 13), 48: ("Tab", 9), 51: ("Backspace", 8), 53: ("Escape", 27),
      117: ("Delete", 46), 123: ("ArrowLeft", 37), 124: ("ArrowRight", 39), 125: ("ArrowDown", 40),
      126: ("ArrowUp", 38), 115: ("Home", 36), 119: ("End", 35), 116: ("PageUp", 33),
      121: ("PageDown", 34),
    ]
    let raw = e.characters ?? ""
    let code = map[e.keyCode]
    let shortcut = done != nil || !e.modifierFlags.isDisjoint(with:[.control,.command])
    let text = up || code != nil || shortcut ? "" : raw
    let label = shortcut ? (e.charactersIgnoringModifiers ?? raw):raw
    let vk = code?.1 ?? Int(label.uppercased().utf8.first ?? 0)
    page?.command(
      "key", ["text": code?.0 ?? label, "arg": text, "x": vk, "y": up ? 1 : 0, "mods": mods(e)],done:done)
  }
  override func keyDown(with e: NSEvent) {
    page?.media.activate()
    if e.keyCode==53,mods(e)==0,let page {
      if hasMarkedText() {cancelComposition();return}
      if page.picker.session != nil {page.picker.escape();return}
      if page.inspector.picking {page.inspector.stopPicker();return}
      if page.findState.open {page.closeFind();return}
      if let store=(window as? BarcWindow)?.store,store.reading?.document===page {
        if !e.isARepeat {store.toggleReader()}
        return
      }
      if let store=(window as? BarcWindow)?.store,store.peek===page,store.pane == .peek {
        if !e.isARepeat {store.escape(page)}
        return
      }
    }
    if !input(e) {key(e,false)}
  }
  override func keyUp(with e: NSEvent) {
    if composing.suppressed.remove(e.keyCode)==nil {key(e,true)}
  }
}
