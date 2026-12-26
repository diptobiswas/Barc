import AppKit
import SwiftUI

@MainActor final class Desktop: NSObject, NSApplicationDelegate, NSWindowDelegate {
  static let shared = Desktop()
  var models = [ObjectIdentifier: Store]()
  private var acceptingLinks=false
  private var launchURLs=[URL]()
  let restMonitor = RestMonitor()
  let keys=KeyBook()
  let handoff=WebHandoff()
  let littleShortcut=LittleShortcut()
  var chooser:WindowOptions?
  var preferences:PreferencesWindow?
  var tips:EssentialPanel?
  var questionWindow:QuestionWindow?
  var current: Store? {
    if let question=NSApp.keyWindow as? QuestionWindow {return question.review.owner}
    if let prefs=NSApp.keyWindow as? PreferencesWindow {return prefs.nav.model}
    if let w = NSApp.keyWindow, let m = models[ObjectIdentifier(w)] { return m }
    return models.values.first
  }
  private var starting:Store?
  private var stagedURL:URL?
  private var regularSize:NSSize {fixture ? NSSize(width:1319,height:834):NSSize(width:1280,height:800)}
  private func openFirst(_ u:URL,in m:Store)->Bool {
    let route=m.state.external(u)
    if route.little {return false}
    m.send("start")
    if route.space != m.state.current {m.send("stageSpace",route.space)}
    LaunchClock.tick("open")
    m.send("open",0,u.absoluteString)
    LaunchClock.tick("delivered")
    return true
  }
  // Restore profiles in their usual order and request only the real page.
  // The renderer can be starting while AppKit finishes launching. Hold all
  // automatic event delivery until the first window is under construction.
  private func prepareViewport() {
    guard let m=starting else {return}
    if stagedURL==nil,let u=launchURLs.first,
       ["https","http"].contains(u.scheme),!BoardShare.recognizes(u.absoluteString),
       !BoostLook.looksLikeLink(u.absoluteString),openFirst(u,in:m) {
      stagedURL=u
    }
    if m.state.activeGroup==nil,let page=m.page {
      page.resize(PageLayout(m).viewport(in:regularSize),NSScreen.main?.backingScaleFactor ?? 1)
    }
    for engine in m.family.engines.values {engine.staging=true}
  }
  func prepareLaunch() {
    if fixture {
      guard NSHomeDirectory().range(of:#"^/(private/)?tmp/barc-check-[a-zA-Z0-9_-]+$"#,options:.regularExpression) != nil,
            CommandLine.arguments.count>=3,
            let u=URL(string:CommandLine.arguments[2]),u.host=="127.0.0.1",u.scheme=="http" else {exit(3)}
      if !CommandLine.arguments.contains("--resume-session") {launchURLs=[u]}
    } else if CommandLine.arguments.count==3 && CommandLine.arguments[1]=="--url",
              let u=URL(string:CommandLine.arguments[2]),(HoverAddress.link(u.absoluteString) != nil || BoardShare.recognizes(u.absoluteString)) {
      launchURLs.append(u)
    }
    LaunchClock.tick("restore")
    let path=fixture ? URL(fileURLWithPath:NSHomeDirectory()).appendingPathComponent("workspace.json"):nil
    let model=Store(fixturePath:path)
    starting=model
    if fixture {model.send("start")}
    prepareViewport()
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    for engine in starting?.family.engines.values ?? [:].values {engine.deliver()}
    LaunchClock.tick("launched")
    setupMenu()
    LaunchClock.tick("menu")
    if !fixture { restMonitor.start(self) }
    NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
      guard let self else {return event}
      if let prefs=(event.window ?? NSApp.keyWindow) as? PreferencesWindow {
        return prefs.nav.handle(event) ? nil:event
      }
      if event.type == .keyDown,let window=(event.window ?? NSApp.keyWindow) as? BarcWindow,
         let portrait=window.store?.portrait,window.attachedSheet==nil {
        if event.keyCode==53 {portrait.close();return nil}
        if [36,76].contains(event.keyCode) {portrait.copy();return nil}
        if event.modifierFlags.contains(.command) {portrait.close()}
      }
      if let window=(event.window ?? NSApp.keyWindow) as? BarcWindow,let capture=window.store?.capture,
         window.attachedSheet==nil {
        return capture.route(event) ? nil:event
      }
      if event.type == .keyDown,let window=(event.window ?? NSApp.keyWindow) as? BarcWindow,
         window.attachedSheet==nil,let view=window.firstResponder as? BoardCanvas,
         window.store?.switcher.isEmpty==true,(window.store?.pane == Pane.none || (view.peek && window.store?.pane == .peek)),view.key(event) {return nil}
      if let window=(event.window ?? NSApp.keyWindow) as? BarcWindow,
         window.store?.switcher.isEmpty==true, window.store?.folderSearch==nil,
         window.shortcuts.run(event,in:window,desktop:self) { return nil }
      guard let m = self.current, !m.switcher.isEmpty else { return event }
      if event.type == .flagsChanged {
        if !event.modifierFlags.contains(.control) { m.finishCycle() }
        return event
      }
      switch event.keyCode {
      case 53: m.dismiss()
      case 36: m.finishCycle()
      case 123, 126: m.cycle(-1)
      case 124, 125: m.cycle(1)
      default: return event
      }
      return nil
    }
    let first=launchURLs.isEmpty ? nil:launchURLs.removeFirst()
    let restored=starting
    starting=nil
    let m=newWindow(incoming:stagedURL==nil ? first:nil,opening:restored)
    stagedURL=nil
    acceptingLinks=true
    if first==nil && !m.state.welcome {restoreWindows(m)}
    for url in launchURLs {routeExternal(url)}
    launchURLs.removeAll()
    LaunchClock.tick("windowReady")
    if fixture {
      try? Data("reads commands".utf8).write(
        to: URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("ready"))
      if CommandLine.arguments.contains("--exercise") {exercise(m)}
    }
  }
  @discardableResult func newWindow(
    little: Bool = false, privateMode: Bool = false, url: String = "", localFiles: Bool = false,
    from opener: Store? = nil, blank: Bool = false, targetSpace: Int = 0, adopting:Page?=nil, incoming:URL?=nil, selection:Int?=nil,opening:Store?=nil
  ) -> Store {
    let previous = opener ?? current
    let share = previous.flatMap { $0.isPrivate == privateMode && $0.localFiles == localFiles ? $0 : nil }
      ?? (privateMode || localFiles ? nil : models.values.first { !$0.isPrivate && !$0.localFiles })
    let card = little && url.isEmpty && adopting==nil
    let persistent = !models.values.contains { $0.file != nil }
    let tempPath =
      fixture
      ? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("workspace.json") : nil
    LaunchClock.tick("store")
    let m = opening ?? Store(
      privateMode: privateMode, little: little, persist: persistent, localFiles: localFiles,
      fixturePath: tempPath, from: share, blank: blank, targetSpace: targetSpace, selection:selection)
    if !fixture && m.file != nil {DockArt.apply(m.state.prefs.dockIcon)}
    if share == nil, previous?.state.sidebar == false && m.state.sidebar { m.send("sidebar") }
    m.card = card
    if fixture && opening==nil { m.send("start") }
    // Choose the actual document before building the host view. Both the
    // opening URL and restored windows can start a renderer during layout.
    var deferred:URL?
    LaunchClock.tick("content")
    if let incoming,PickedDocument.accepts(incoming) {
      _=m.showFile(incoming)
    } else if let incoming,BoardShare.recognizes(incoming.absoluteString) {
      m.receiveBoard(incoming.absoluteString)
    } else if let incoming,BoostLook.looksLikeLink(incoming.absoluteString) {
      m.offerBoost(incoming.absoluteString,source:"another app")
    } else if let incoming {
      if !openFirst(incoming,in:m) {deferred=incoming}
    } else if let adopting {
      m.send("start")
      m.adoptPopup(adopting,from:0)
    } else if !url.isEmpty {
      m.send("start")
      m.send("open",0,url)
    }
    if opening != nil {for engine in m.family.engines.values {engine.deliver()}}
    LaunchClock.tick("window")
    let w = BarcWindow(
      contentRect: NSRect(origin:.zero,size:little ? NSSize(width:640,height:540):regularSize),
      styleMask: [.titled, .resizable, .miniaturizable, .closable, .fullSizeContentView],
      backing: .buffered, defer: false)
    if !acceptingLinks {for engine in m.family.engines.values {engine.staging=false;engine.deliver()}}
    w.titlebarAppearsTransparent = true
    w.titleVisibility = .hidden
    w.isMovableByWindowBackground = true
    w.title = privateMode ? "Barc — Private" : (little ? "Little Barc" : "Barc")
    w.isReleasedWhenClosed = false
    w.delegate = self
    LaunchClock.tick("hosting")
    let root=NSHostingView(rootView:Browser(model:m))
    if !card {
      // The browser fills its window. Avoid speculative fitting layouts
      // at zero and unbounded sizes just to rediscover these limits.
      root.sizingOptions=[]
      w.contentMinSize=NSSize(width:little ? 400:740,height:440)
    }
    if !acceptingLinks,!m.little,!m.card,m.state.activeGroup==nil,let page=m.page {
      // A single page has a deterministic viewport before SwiftUI visits
      // its backing NSView. Let Blood navigate while the window lays out.
      let layout=PageLayout(m)
      let size=layout.viewport(in:w.contentRect(forFrameRect:w.frame).size)
      page.resize(size,w.backingScaleFactor)
      LaunchClock.tick("primed")
      page.engine.deliver()
    }
    w.contentView = root
    LaunchClock.tick("installed")
    w.tabbingMode = .disallowed
    m.window = w
    w.store = m
    w.acceptsMouseMovedEvents = true
    m.updateWindowButtons()
    models[ObjectIdentifier(w)] = m
    LaunchClock.tick("shortcuts")
    keys.refresh(m)
    m.syncThemes()
    if card {
      m.presentCard(in: w)
    } else if little {
      m.sizeLittleWindow(in: w)
    } else {
      w.center()
      if let prior = previous?.window, !fixture { w.cascadeTopLeft(from: NSPoint(x: prior.frame.minX, y: prior.frame.maxY)) }
    }
    LaunchClock.tick("layout")
    if fixture {
      w.contentView?.layoutSubtreeIfNeeded()
    } else {
      w.makeKeyAndOrderFront(nil)
      if m.active == nil && !m.state.welcome && url.isEmpty && !card && deferred==nil && selection==nil { m.handle("command") }
    }
    if !acceptingLinks {for engine in m.family.engines.values {engine.deliver()}}
    if let deferred {routeExternal(deferred)}
    return m
  }
  func windowDidMiniaturize(_ notification: Notification) {
    guard let w = notification.object as? NSWindow, let m = models[ObjectIdentifier(w)] else { return }
    for id in m.state.shown { m.pages[id]?.media.minimize(true) }
  }
  func windowDidDeminiaturize(_ notification: Notification) {
    guard let w = notification.object as? NSWindow, let m = models[ObjectIdentifier(w)] else { return }
    for p in m.pages.values { p.media.minimize(false) }
  }
  func windowDidBecomeKey(_ notification: Notification) {
    guard let w = notification.object as? NSWindow, let m = models[ObjectIdentifier(w)] else { return }
    if let questionWindow,questionWindow.review.owner !== m {questionWindow.review.retire()}
    keys.refresh(m)
    handoff.observe(m)
    if !m.isolatedList {
      m.family.writer=m
      // During activation keep the hit-tested still until the mouse-down
      // is delivered. Never retarget that click to a link under the still.
      if !m.elsewhere.isEmpty && NSApp.currentEvent?.type == .leftMouseDown {
        DispatchQueue.main.async { [weak m] in
          if let m,!m.stopped,m.window?.isKeyWindow==true {m.family.distribute(to:m)}
        }
      } else {m.family.distribute(to:m)}
    }
    for p in m.pages.values {
      for view in p.hosts.allObjects where view.window === w { view.resize() }
    }
  }
  func windowDidResize(_ notification: Notification) {
    guard let w = notification.object as? NSWindow, let m = models[ObjectIdentifier(w)],
          m.little, !m.card, !m.isPrivate, !fixture, w.inLiveResize else { return }
    UserDefaults.standard.set(NSStringFromSize(w.frame.size), forKey: "LittleWindowSize")
  }
  func windowDidResignKey(_ notification: Notification) {
    if let w = notification.object as? NSWindow, let m = models[ObjectIdentifier(w)] {
      m.switcher = []
      (w as? BarcWindow)?.shortcuts.cancel()
      m.hideEdges()
    }
  }
  func windowWillClose(_ note: Notification) {
    guard let w = note.object as? NSWindow else { return }
    let m = models.removeValue(forKey: ObjectIdentifier(w))
    if let m,questionWindow?.review.owner===m {questionWindow?.close()}
    if let m,tips?.owner===m {tips?.close()}
    if let m,chooser?.owner===m {chooser?.close()}
    if let m,preferences?.nav.model===m {preferences?.close()}
    (w as? BarcWindow)?.shortcuts.cancel()
    if let m {
      handoff.retire(m)
      littleShortcut.end(m,remaining:Array(models.values))
    }
    m?.stop()
    m?.window = nil
  }
  func applicationWillTerminate(_ notification: Notification) {
    littleShortcut.stop()
    restMonitor.stop()
    handoff.observe(nil)
    saveAtQuit()
    models.values.forEach { $0.stop() }
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    if !flag { newWindow() }
    return true
  }
  func application(_ application: NSApplication, open urls: [URL]) {
    for u in urls where PickedDocument.accepts(u) || BoardShare.recognizes(u.absoluteString) || BoostLook.looksLikeLink(u.absoluteString) || (["http", "https"].contains(u.scheme) && u.host != nil) {
      if acceptingLinks {routeExternal(u)} else {launchURLs.append(u);prepareViewport()}
    }
  }
  func setupMenu() {
    let root = NSMenu()
    NSApp.mainMenu = root
    var group = NSMenu()
    func section(_ name: String) {
      let i = NSMenuItem()
      root.addItem(i)
      group = NSMenu(title: name)
      i.submenu = group
    }
    func add(
      _ name: String, _ key: String = "", _ flags: NSEvent.ModifierFlags = .command,
      _ selector: Selector? = nil
    ) {
      let item = group.addItem(
        withTitle: name, action: selector ?? #selector(act(_:)), keyEquivalent: key)
      item.keyEquivalentModifierMask = flags
      if selector == nil { item.target = self;keys.register(item,section:group.title) }
    }
    func line() { group.addItem(.separator()) }
    let shift: NSEvent.ModifierFlags = [.command, .shift]
    let opt: NSEvent.ModifierFlags = [.command, .option]
    section("Barc")
    add("About Barc", "", [], #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
    add("Settings…", ",")
    add("Extensions…")
    add("Ask Barc…")
    for export in SidebarExport.allCases {add(export.title)}
    line()
    add("Hide Barc", "h", .command, #selector(NSApplication.hide(_:)))
    add("Quit Barc", "q", .command, #selector(NSApplication.terminate(_:)))
    section("File")
    add("New Tab", "t")
    add("New Window", "n")
    add("New Blank Window", "n", [.command, .control])
    add("Open in Space", "o")
    add("Open File…")
    add("New Private Window", "n", shift)
    add("New Local Window…")
    add("New Little Window", "n", opt)
    line()
    add("New Folder…")
    add("New Space…")
    add("New Note","n",[.control,.shift])
    add("New Note in Split View","n",[.control,.option])
    add("New Easel","e",[.control,.shift])
    line()
    add("Import from Another Browser…")
    add("Undo Sidebar Import")
    add("Restore Window Layout…")
    add("Save Page As…","s",shift)
    add("Save Page as PDF…")
    add("Print…","p")
    add("Capture…","2",shift)
    add("Capture Full Page")
    add("Capture in Portrait Mode")
    line()
    add("Close Tab", "w")
    add("Close Window", "w", shift)
    section("Edit")
    for (name, key, sel) in [
      ("Undo", "z", "undo:"), ("Redo", "Z", "redo:"), ("Cut", "x", "cut:"), ("Copy", "c", "copy:"),
      ("Paste", "v", "paste:"), ("Select All", "a", "selectAll:"),
    ] {
      add(name, key.lowercased(), key == "Z" ? shift : .command, NSSelectorFromString(sel))
    }
    line()
    add("Paste and Go","v",opt)
    add("Copy URL as Markdown", "c", [.command,.option,.shift])
    add("Copy URL as Quote", "c", [.command,.control,.shift])
    add("Share Selected Quote…")
    line()
    add("Find…", "f")
    add("Find Next", "g")
    add("Find Previous", "g", shift)
    add("Use Selection to Find")
    add("Jump to Selection", "j")
    section("View")
    add("Toggle Sidebar", "s")
    add("Show Toolbar", "d", shift)
    add("Move Sidebar to Other Side")
    add("Show Library", "l", shift)
    add("Show Reader", "r", opt)
    add("New Boost…")
    line()
    add("Zoom In", "=")
    add("Zoom Out", "-")
    add("Actual Size", "0")
    line()
    add("Add Split View", "=", [.control, .shift])
    add("Add Right Split", String(UnicodeScalar(NSUpArrowFunctionKey)!), shift)
    add("Add Bottom Split", String(UnicodeScalar(NSDownArrowFunctionKey)!), shift)
    add("Close Split Pane","-",[.control,.shift])
    add("Focus Pane Left")
    add("Focus Pane Right")
    add("Focus Pane Up","\u{f700}",[.control,.command])
    add("Focus Pane Down","\u{f701}",[.control,.command])
    add("Next Split Pane", "]", [.control, .shift])
    add("Previous Split Pane", "[", [.control, .shift])
    add("Swap Panes")
    add("Expand Current Split")
    add("Equalize Panes")
    add("Separate Tab from Split")
    add("Change Split Direction")
    add("Separate Split View")
    line()
    add("Developer Mode","d",[.control])
    add("Developer Tools","i",opt)
    add("Inspect Element","c",opt)
    add("JavaScript Console","j",opt)
    add("Network Panel")
    add(Self.scriptPreference)
    add("Pause All Media")
    add("View Source", "u", opt)
    section("History")
    add("Back", "[")
    add("Forward", "]")
    add("Reload", "r")
    add("Reload Without Cache","r",shift)
    add("Stop",".")
    add("Reopen Closed Tab", "t", shift)
    add("Show History","y")
    add("Show Downloads","j",shift)
    add("Show Archive")
    section("Tabs")
    add("Edit Address", "l")
    add("Copy URL", "c", shift)
    add("Pin Tab", "d")
    add("Duplicate Tab")
    add("Unload Tab")
    add("Mute Tab")
    add("Next Tab", "]", shift)
    add("Previous Tab", "[", shift)
    add("Clear Today","k",shift)
    add("Reveal Tab"," ",.control)
    add("Cycle Tabs", "\t", .control)
    add("Cycle Backward", "\t", [.control, .shift])
    for n in 1...9 { add("Tab \(n)", "\(n)") }
    section("Spaces")
    add("Next Space", String(UnicodeScalar(NSRightArrowFunctionKey)!), opt)
    add("Previous Space", String(UnicodeScalar(NSLeftArrowFunctionKey)!), opt)
    add("Edit Theme…")
    add("New Profile…")
    section("Window")
    add("Notes")
    add("View Easels…")
    add("View Media…")
    add("View Boosts…")
    line()
    add("Choose New Window…")
    add("New Window Without Chooser")
    line()
    add("Minimize", "m", .command, #selector(NSWindow.performMiniaturize(_:)))
    add("Enter Full Screen", "f", [.control, .command], #selector(NSWindow.toggleFullScreen(_:)))
    NSApp.windowsMenu = group
    section("Help")
    add("Essential Keyboard Shortcuts")
    add("Import Shortcuts & Gestures…")
  }
  @objc func act(_ item: NSMenuItem) {
    if let other=NSApp.keyWindow,!(other is BarcWindow) && ["Close Tab","Close Window"].contains(item.title) {
      other.performClose(nil)
      return
    }
    runAction(item.title,in:current)
  }
  func runAction(_ key:String,in target:Store?) {
    if key == "New Local Window…" {
      let alert = NSAlert()
      alert.messageText = "Open a temporary local window?"
      alert.informativeText =
        "Blood Browser needs file and local network access for unpacked extensions, local development and downloads. Use only trusted test pages and extensions. Normal windows stay separate."
      alert.addButton(withTitle: "Open Local Window")
      alert.addButton(withTitle: "Cancel")
      if alert.runModal() == .alertFirstButtonReturn { newWindow(localFiles: true) }
      return
    }
    switch key {
    case "New Window":
      if let target,target.state.flag("windowChooser") {chooseWindow(target)} else {open(.shared,from:target)}
      return
    case "Choose New Window…":chooseWindow(target ?? newWindow());return
    case "New Window Without Chooser":open(.shared,from:target);return
    case "New Blank Window":open(.blank,from:target);return
    case "New Private Window":open(.incognito,from:target);return
    case "New Little Window":open(.little,from:target);return
    default:break
    }
    let m=target ?? newWindow()
    let id = m.state.space.active
    switch key {
    case "Essential Keyboard Shortcuts":essentials(m)
    case "Import Shortcuts & Gestures…":
      if !m.isPrivate {settings(m,page:.shortcuts).nav.importKeys=true}
    case "Settings…": settings(m)
    case "Extensions…": settings(m,page:.extensions)
    case "Ask Barc…":review(m)
    case "Export Data…": SidebarExport.markdown.save(m,in:m.window)
    case "Export Bookmarks…": SidebarExport.bookmarks.save(m,in:m.window)
    case "Open File…":chooseDocument(m)
    case "Open in Space": if let preview=m.boardPeek {m.openEasel(preview)} else if m.peek != nil { m.expandPeek() } else if m.isolatedList { sendHome(m) }
    case "New Tab":
      if m.pane == .command && !m.splitNext && !m.little && m.active != nil {m.dismiss();return}
      m.send("start")
      m.handle("command")
    case "New Folder…": m.makeFolder()
    case "New Space…": m.newSpace()
    case "New Profile…": m.newSpace(true)
    case "Notes":m.openNotes()
    case "New Note","New Note in Split View":
      guard !m.isPrivate,!m.localFiles else {m.notice="Open Notes in a regular window";return}
      let split=key.hasSuffix("Split View") && m.active != nil
      if split && !m.state.canAddPane {m.notice="Cannot Add New Pane";return}
      m.dismiss()
      m.send("start")
      m.send(split ? "splitNote":"note")
    case "New Easel":
      m.dismiss()
      m.send("start")
      m.send("easel")
    case "Import from Another Browser…": m.startImport()
    case "Undo Sidebar Import": m.undoImport()
    case "Restore Window Layout…":WindowReview.present(in:m)
    case "Save Page As…":m.saveHTML()
    case "Print…":m.printPage()
    case "Save Page as PDF…": m.save("pdf")
    case "Capture Full Page":m.save("whole")
    case "Capture in Portrait Mode":m.openPortrait()
    case "Paste and Go":
      if !fixture,let text=NSPasteboard.general.string(forType:.string),
        !text.isEmpty && (text.utf8.count<=16384 || (text.utf8.count<=400000 && BoardShare.recognizes(text))) { m.handle("edit");m.submit(text) }
    case "Capture…","Capture Page…": m.save("shot")
    case "Close Tab":
      if m.boardPeek != nil && m.pane == .peek {
        m.closeBoardPeek()
      } else if m.peek != nil && m.pane == .peek {
        m.closePeek()
      } else if m.card || (id == 0 && m.pane == .command) {
        m.window?.close()
      } else if m.pane != .none {
        m.dismiss()
      } else if id > 0 {
        if let tab = m.active { m.closeTab(tab) }
      } else {
        m.window?.close()
      }
    case "Close Window": if m.boardPeek != nil {m.closeBoardPeek()} else if m.peek != nil { m.closePeek() } else { m.window?.close() }
    case "Find…": m.frontPage?.openFind()
    case "Use Selection to Find": m.frontPage?.openFind(selection:true)
    case "Jump to Selection": m.frontPage?.jumpToSelection()
    case "Find Next", "Find Previous": m.frontPage?.stepFind(reverse:key == "Find Previous")
    case "Toggle Sidebar": m.send("sidebar")
    case "Show Toolbar": m.send("flag",0,"toolbar","",m.usesToolbar ? 0:1)
    case "Move Sidebar to Other Side": m.send("flag",0,"sideRight","",m.sideRight ? 0:1)
    case "View Easels…","View Media…","View Boosts…":
      m.capture?.stop()
      m.library=key=="View Easels…" ? "Easels":key=="View Boosts…" ? "Boosts":"Media"
      m.pane = .library
    case "Show Library","Show Archive":
      m.library = "Archive"
      m.pane = .library
    case "Reader Mode","Show Reader","Hide Reader": m.handle("reader")
    case "New Boost…": m.handle("boost")
    case "Zoom In": m.zoom(10)
    case "Zoom Out": m.zoom(-10)
    case "Actual Size": m.zoom(0)
    case "New Split View", "Add Split View": m.beginSplit()
    case "Add Right Split": m.beginSplit("right")
    case "Add Bottom Split": m.beginSplit("below")
    case "Close Split Pane":if m.state.activeGroup != nil,let tab=m.active {m.closeTab(tab)}
    case "Focus Pane Left","Focus Pane Right","Focus Pane Up","Focus Pane Down":m.shiftFocus(key)
    case "Next Split Pane": m.send("nextPane")
    case "Previous Split Pane": m.send("previousPane")
    case "Swap Panes": m.send("swap")
    case "Expand Current Split": m.send("expand")
    case "Equalize Panes": m.send("balance")
    case "Separate Tab from Split": m.send("detach")
    case "Change Split Direction": m.send("flip")
    case "Separate Split View": m.send("unsplit")
    case Self.scriptPreference:toggleScriptAccess(m)
    case "Pause All Media":ScriptPause.perform(self,parameters:[:]) { report in
      m.notice="Paused \(report.paused) pages" + (report.keptPlaying.isEmpty ? "":" · Still playing " + report.keptPlaying.joined(separator:", "))
    }
    case "Developer Mode":m.toggleDeveloper()
    case "Developer Tools":m.frontPage?.inspector.toggle()
    case "Inspect Element":m.frontPage?.inspector.show(.elements,pick:true)
    case "JavaScript Console":m.frontPage?.inspector.show(.console)
    case "Network Panel":m.frontPage?.inspector.show(.network)
    case "View Source": m.handle("source")
    case "Back": m.back()
    case "Forward": m.frontPage?.history(1)
    case "Stop": m.frontPage?.command("stop")
    case "Reload": m.reload()
    case "Reload Without Cache":m.frontPage?.command("reload",["x":1])
    case "Show Downloads":m.library="Downloads";m.pane = .library
    case "Clear Today":m.send("clear")
    case "Reveal Tab":
      if !m.state.sidebar {m.send("sidebar")}
      if let tab=m.active,let folder=tab.folderID {m.folderFold.remove(folder)}
    case "Reopen Closed Tab": m.reopen()
    case "Show History":
      m.library = "History"
      m.pane = .library
    case "Edit Address": m.handle("edit")
    case "Copy URL": m.copyURL()
    case "Copy URL as Quote": m.copyQuote()
    case "Share Selected Quote…":m.shareQuote()
    case "Copy URL as Markdown": m.copyURL(markdown:true)
    case "Pin Tab": m.send("rank", id, "", "", m.active?.rank == 1 ? 0 : 1)
    case "Unload Tab": if let t = m.active, t.kind == "page" { m.closeTab(t, unload: true) }
    case "Cycle Tabs", "Cycle Backward":
      m.cycle(key == "Cycle Tabs" ? 1 : -1)
      if !NSEvent.modifierFlags.contains(.control) { m.finishCycle() }
    case "Duplicate Tab": m.send("duplicate", id)
    case "Mute Tab": m.send("mute", id)
    case "Edit Theme…": m.pane = .spaces
    case "Next Space", "Previous Space":
      let a = m.state.spaces
      let i = a.firstIndex { $0.id == m.state.current } ?? 0
      m.send("space", a[(i + a.count + (key == "Next Space" ? 1 : -1)) % a.count].id)
    default:
      let a = m.state.visible.sorted { $0.rank > $1.rank }
      guard !a.isEmpty else { return }
      let i = a.firstIndex { $0.id == id } ?? 0
      let k =
        Int(key.split(separator: " ").last ?? "").map { $0 - 1 }
        ?? ((i + a.count + (key == "Next Tab" || key == "Cycle Tabs" ? 1 : -1)) % a.count)
      if a.indices.contains(k) {
        if m.pane != .peek { m.dismiss() }
        m.send("choose", a[k].id)
      }
    }
  }
}

umask(0o077)
signal(SIGPIPE, SIG_IGN)
LaunchClock.tick("begin")
let application = NSApplication.shared
LaunchClock.tick("appkit")
application.setActivationPolicy(fixture ? .prohibited : .regular)
MainActor.assumeIsolated { application.delegate = Desktop.shared; Desktop.shared.prepareLaunch() }
application.run()
