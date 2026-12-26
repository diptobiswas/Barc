import SwiftUI

// One engine per profile and one live page per shared tab. Secondary windows
// keep their own selection, sidebar, command bar, switcher and folder disclosure.
final class BrowserFamily {
  let members = NSHashTable<Store>.weakObjects()
  weak var writer: Store?
  var archive: URL?
  let rest = RestCache()
  let sessionHistory=SessionHistory()
  let gallery=Gallery()
  lazy var scriptNames=ScriptNames()
  let boards=BoardCollection()
  let boardThumbnails=BoardThumbnails()
  var knownLiveProfiles=Set<Int>()
  let boardPaste=BoardPaste()
  var noteVersion=0 {
    didSet {
      DispatchQueue.main.async { [weak self] in
        for window in self?.members.allObjects ?? [] {
          for editor in window.noteEditors.allObjects where editor.window != nil {
            editor.refreshIfNeeded()
          }
          for library in window.noteLibraries.allObjects where library.window != nil {
            library.reloadIfNeeded()
          }
        }
      }
    }
  }
  var engines = [Int:Engine]()
  var openings=[String:String]()
  var pages = [Int:Page]()
  var regular: [Store] { members.allObjects.filter { !$0.isolatedList } }
  var front: Store? {
    let all = members.allObjects
    return all.first(where: { $0.window?.isKeyWindow == true }) ?? writer ?? all.first
  }
  var desk: Store? {
    regular.first(where: { $0.window?.isKeyWindow == true }) ?? writer ?? regular.first
  }
  func owner(of page: Page) -> Store? {
    if let held=page.liveIn,!held.stopped,held.pages[page.tabID]===page,held.state.shown.contains(page.tabID) {return held}
    let hosts = members.allObjects.filter { $0.pages[page.tabID] === page }
    return hosts.first(where: { $0.window?.isKeyWindow == true && $0.state.shown.contains(page.tabID) })
      ?? hosts.first(where: { $0.state.shown.contains(page.tabID) }) ?? hosts.first
  }

  func update(from source: Store, operation: String) {
    guard members.count > 1 else { return }
    let prefChange = ["portrait","readerSetting","keymap","memberName","memberTint","dockIcon","folderCards","showLoaded","windowOrder","width", "tabSize", "flag", "recents", "suggestions", "sleepMinutes", "keepSite", "lifetime", "archiveHours", "profileName", "siteProfile", "route", "defaultRoute",
                      "swapRoutes", "deleteRoute", "remember", "forget", "alias", "keyword", "block", "boost", "newBoost", "deleteBoost", "saveBoost", "installBoost", "search"]
      .contains(operation)
    let ownOperation = ["sidebar", "stageSpace", "standalone"].contains(operation)
    guard !ownOperation else { return }
    let others = members.allObjects.filter { $0 !== source }
    for other in others {
      if source.isolatedList || other.isolatedList {
        if prefChange || operation == "importSelection" {
          var next = other.state
          next.copyPreferences(source.state)
          other.state = next
        }
      } else {
        other.state = source.state.keepSelection(other.state)
        other.syncPeeks()
        other.recent.removeAll { other.state.tab($0) == nil }
      }
    }
  }
  func leave(_ source: Store) {
    members.remove(source)
    if writer === source { writer = regular.first }
    if source.isolatedList { source.pages.values.forEach { $0.close() } }
    if regular.isEmpty {
      pages.values.forEach { $0.close() }
      pages.removeAll()
    } else {
      desk?.sync()
    }
    if members.count == 0 {
      engines.values.forEach { $0.stop() }
      engines.removeAll()
    }
  }
}
extension Workspace {
  mutating func copyPreferences(_ original: Workspace) {
    settings = original.settings
    search = original.search
    archiveHours = original.archiveHours
    rules = original.rules
    boosts = original.boosts
  }

  // A sidebar update may close or move the page a second window had selected.
  // Select a surviving neighbor in that case. An empty window stays empty.
  func keepSelection(_ old: Workspace, empty: Bool = false) -> Workspace {
    var next = self
    if spaces.contains(where: { $0.id == old.current }) { next.current = old.current }
    next.sidebar = old.sidebar
    let open = Dictionary(tabs.filter { $0.archived == 0 }.map { ($0.id, $0) },
                          uniquingKeysWith: { a, _ in a })
    for i in spaces.indices {
      let s = spaces[i]
      guard let previous = old.spaces.first(where: { $0.id == s.id }) else { continue }
      func available(_ id: Int) -> Bool {
        guard let tab = open[id] else { return false }
        return tab.space == s.id || (tab.rank == 2 && profile(tab) == s.profile)
      }
      var selection = previous.active
      if empty && old.current == s.id { selection = 0 }
      if selection != 0 && !available(selection) {
        selection = available(previous.other) ? previous.other : s.active
      }
      let group = groups?.first { $0.space == s.id && $0.slots.contains { $0.tab == selection } }
      next.spaces[i].active = selection
      next.spaces[i].other = group?.slots.first { $0.tab != selection }?.tab ?? 0
      next.spaces[i].vertical = group?.vertical ?? false
      next.spaces[i].reversed = group?.slots.first?.tab != selection && group != nil
    }
    return next
  }
}

extension Store {
  var isolatedList: Bool { little || blankWindow }
  var homeSpace: Space? {
    guard let desk = family.desk else { return nil }
    return desk.state.spaces.first(where: { $0.id == returnSpace }) ?? desk.state.space
  }
  func attach(_ p: Page, id: Int) {
    p.tabID = id
    p.popupHosts=allowedWindows(for:p)
    p.media.tabMuted = state.tab(id)?.muted ?? false
    p.media.owner = { [weak p, weak family] in
      guard let p else { return nil }
      return family?.owner(of:p)
    }
    p.onPlayback = { [weak family] in
      for member in family?.members.allObjects ?? [] { member.objectWillChange.send() }
    }
    pages[id] = p
    theme(p)
    applyBoost(p,run:false)
    p.onLoad = { [weak p, weak family] url, title in
      guard let p, let store = family?.owner(of: p) else { return }
      store.send("loaded", id, url, title)
      store.applyBoost(p)
      store.loadIcon(p)
      p.media.tabMuted = store.state.tab(id)?.muted ?? false
    }
    p.onLink = { [weak p, weak family] kind, address in
      guard let p, let m = family?.owner(of: p) else { return }
      m.openLink(kind, address, from: id)
    }
    p.onFocus = { [weak p, weak family] in
      guard let p, let m = family?.owner(of: p), m.state.space.active != id else { return }
      m.send("choose", id)
    }
    p.onDialog = { [weak family, weak p] info, reply in
      guard let p, let store = family?.owner(of: p), store.state.space.active == id, !fixture else {
        reply(false, "")
        return
      }
      let response = store.prompt("Message from \(store.active?.host ?? "page")",
        info["defaultPrompt"] as? String ?? "", message: info["message"] as? String ?? "")
      reply(response != nil, response ?? "")
    }
    if fixture {
      #if BARC_PAINT_TEST
      let paint=PaintCheck()
      #endif
      p.onFrame = { image in
        guard image.width > 0 else { return }
        let at = DispatchTime.now().uptimeNanoseconds
        #if BARC_PAINT_TEST
        paint.receive(image,at:at)
        #endif
        try? Data(String(at).utf8).write(
          to: URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("frame"),
          options: .withoutOverwriting)
      }
    }
    p.setVisible(true)
  }
  func expandPeek() { promotePeek() }

  @discardableResult func moveLive(_ source: Int, to destination: Store, space: Int) -> Bool {
    guard self !== destination, family === destination.family,
      isolatedList || destination.isolatedList, let t = state.tab(source), t.kind == "page",
      let target = destination.state.spaces.first(where: { $0.id == space }) else { return false }
    let move = t.rank == 0
    let keep = move && state.profile(t) == target.profile
    let live = keep ? pages.removeValue(forKey: source) : nil
    let destBefore = destination.state
    if destination.state.current != space { destination.send("stageSpace", space) }
    destination.pendingPage = live
    defer { destination.pendingPage = nil }
    guard destination.send("take", payload: t) else {
      if let live { pages[source] = live }
      destination.state = destBefore
      return false
    }
    if move && !send("give", source) {
      let id = destination.state.space.active
      let page = destination.pages.removeValue(forKey: id)
      destination.state = destBefore
      destination.family.update(from: destination, operation: "undoMove")
      destination.sync()
      if let live { attach(live, id: source) } else { page?.close() }
      return false
    }
    destination.dismiss()
    return true
  }

  func openLink(_ kind:String, _ address:String, from id:Int, fromPeek:Bool = false) {
    if kind == "pdf" || kind == "shot" || kind == "source" || kind == "reader" {
      handle(kind)
      return
    }
    if BoardShare.recognizes(address) {
      MainActor.assumeIsolated {receiveBoard(address)}
      return
    }
    guard HoverAddress.link(address) != nil else { return }
    let newLittle = kind == "little" && state.flag("littleLinks",true)
    if newLittle || kind == "window" {
      Task { @MainActor [weak self] in
        guard let self, self.window != nil else { return }
        Desktop.shared.newWindow(little:newLittle,privateMode:self.isPrivate,url:address,
                                 localFiles:self.localFiles,from:self)
      }
      return
    }
    if little || kind == "here" { send("navigate",id,address); return }
    if fromPeek {
      switch kind {
      case "normal": peek?.navigate(address)
      case "background": send("background",0,address,peer:id)
      case "split": dismiss(); send("split",0,address)
      default: send("open",0,address,peer:id)
      }
      return
    }
    if kind == "normal" || kind == "newTarget" {
      let source = pages[id]?.url ?? state.tab(id)?.url ?? ""
      let eligible = (state.tab(id)?.rank ?? 0)>0 || state.flag("peekEveryTab")
      let external = URL(string:source)?.host?.lowercased() != URL(string:address)?.host?.lowercased()
      if eligible && state.flag("peek",true) && (kind == "newTarget" || external) {
        handle("peek",address)
      } else if kind == "newTarget" { send("open",0,address,peer:id) }
      else { send("navigate",id,address) }
      return
    }
    if kind=="open" || kind=="background" {send(kind,0,address,peer:id)}
    else if kind=="peek" || kind=="split" {handle(kind,address)}
  }
}

extension Desktop {
  @discardableResult func routeExternal(_ url: URL) -> Store? {
    let boostLink=BoostLook.looksLikeLink(url.absoluteString)
    let boardLink=BoardShare.recognizes(url.absoluteString)
    guard PickedDocument.accepts(url) || boardLink || boostLink || (["https","http"].contains(url.scheme) && url.host != nil) else {return nil}
    let desks = models.values.filter { !$0.isPrivate && !$0.localFiles && !$0.isolatedList }
    let source = desks.first(where: { $0.window?.isKeyWindow == true }) ??
      desks.first(where: { $0.family.writer === $0 }) ?? desks.first ?? newWindow()
    if PickedDocument.accepts(url) {
      _=source.showFile(url)
      if !fixture {source.window?.makeKeyAndOrderFront(nil)}
      return source
    }
    if boardLink {
      source.receiveBoard(url.absoluteString)
      if !fixture {source.window?.makeKeyAndOrderFront(nil)}
      return source
    }
    if boostLink {
      source.offerBoost(url.absoluteString,source:"another app")
      if !fixture {source.window?.makeKeyAndOrderFront(nil)}
      return source
    }
    let route = source.state.external(url)
    if route.little {
      return newWindow(little: true, url: url.absoluteString, from: source, targetSpace: route.space)
    }
    let desk = source.state.current == route.space ? source :
      desks.first(where: { $0.state.current == route.space }) ?? source
    desk.dismiss()
    desk.send("start")
    desk.send("stageSpace", route.space)
    desk.send("open", 0, url.absoluteString)
    if !fixture { desk.window?.makeKeyAndOrderFront(nil) }
    return desk
  }
  func tearOff(_ id: Int, from m: Store) {
    guard m.state.tab(id)?.kind == "page" else { return }
    let blank = newWindow(privateMode: m.isPrivate, localFiles: m.localFiles, from: m, blank: true)
    if !m.moveLive(id, to: blank, space: blank.state.current) { blank.window?.close() }
  }
  func sendHome(_ m: Store, space: Int? = nil, tab: Int? = nil) {
    guard m.isolatedList else { return }
    let desk = m.family.desk ?? newWindow(privateMode: m.isPrivate, localFiles: m.localFiles, from: m)
    let place = space ?? m.homeSpace?.id ?? desk.state.current
    let target = m.family.regular.first { $0.state.current == place } ?? desk
    if m.moveLive(tab ?? m.state.space.active, to: target, space: place) {
      if !fixture { target.window?.makeKeyAndOrderFront(nil) }
      if m.state.visible.isEmpty { m.window?.close() }
    }
  }
}

extension Store {
  func presentCard(in w: NSWindow) {
    w.styleMask = [.borderless, .fullSizeContentView]
    w.backgroundColor = .clear
    w.isOpaque = false
    w.hasShadow = true
    let area = (w.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x:0,y:0,width:1200,height:800)
    w.setFrame(NSRect(x: area.maxX - 510, y: area.maxY - 349, width: 490, height: 329), display: false)
    handle("command")
  }
  func sizeLittleWindow(in w: NSWindow) {
    let area = (w.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x:0,y:0,width:1200,height:800)
    let anchor = NSPoint(x: w.frame.maxX, y: w.frame.maxY)
    let fromCard = card
    var size = NSSize(width: 960, height: 700)
    if !fixture && !isPrivate, let previous = UserDefaults.standard.string(forKey: "LittleWindowSize") {
      size = NSSizeFromString(previous)
    }
    size.width = max(400, min(size.width, area.width - 40))
    size.height = max(440, min(size.height, area.height - 40))
    if fromCard {
      w.styleMask = [.titled,.resizable,.closable,.miniaturizable,.fullSizeContentView]
      w.isOpaque = true
      w.backgroundColor = .windowBackgroundColor
      w.titlebarAppearsTransparent = true
      w.titleVisibility = .hidden
      card = false
    }
    let pos = fromCard ? NSPoint(x: anchor.x - size.width, y: anchor.y - size.height)
      : NSPoint(x: area.midX - size.width/2, y: area.midY - size.height/2)
    w.setFrame(NSRect(origin: pos, size: size), display: !fixture, animate: false)
  }
}

final class BarcWindow: NSWindow {
  weak var store:Store?
  let shortcuts=ShortcutDispatch()
  private var travel:CGFloat = 0
  private var switched = false
  override func sendEvent(_ event:NSEvent) {
    if let store,store.tiles.route(event,in:self,model:store) {return}
    if store?.folderKey(event)==true {return}
    if let store, let view = contentView {
      let pt=event.locationInWindow, size=view.bounds.size
      if event.type == .scrollWheel, event.hasPreciseScrollingDeltas,store.peek != nil,
         event.momentumPhase.isEmpty {
        let sign=event.isDirectionInvertedFromDevice ? 1.0 : -1.0
        if store.peekGesture(dx:event.scrollingDeltaX*sign,dy:event.scrollingDeltaY,
            begin:event.phase == .began,end:event.phase == .ended,cancel:event.phase == .cancelled,
            time:event.timestamp) {return}
      }
      if event.type == .flagsChanged {
        for id in store.state.shown { store.pages[id]?.hover.modifiers(event.modifierFlags.cdp) }
        store.peek?.hover.modifiers(event.modifierFlags.cdp)
      }
      if event.type == .mouseMoved || event.type == .leftMouseDragged {
        if !store.state.sidebar || store.hidesToolbar { store.trackEdge(pt,in:size) }
      } else if event.type == .scrollWheel, !store.little && store.pane == .none,
                store.state.sidebar || store.edges.sidebar {
        let edge = store.sideRight ? size.width-pt.x : pt.x
        if edge < CGFloat(store.state.prefs.width), event.hasPreciseScrollingDeltas {
          if event.phase == .began { travel=0;switched=false }
          if event.momentumPhase.isEmpty && abs(event.scrollingDeltaX)>abs(event.scrollingDeltaY)*1.25 {
            travel += event.scrollingDeltaX
            if !switched && abs(travel)>68 {
              store.switchSpace(travel < 0 ? 1 : -1)
              switched=true
            }
            return
          }
        }
      }
    }
    super.sendEvent(event)
  }
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { true }
}

struct OpenInSpace: View {
  @ObservedObject var m: Store
  var body: some View {
    Menu {
      if let desk = m.family.desk {
        ForEach(desk.state.spaces) { s in
          Button(s.name + " · " + desk.state.profileName(s.profile)) {
            Desktop.shared.sendHome(m, space: s.id)
          }
        }
      }
    } label: {
      Label("Open in \(m.homeSpace?.name ?? "Barc")", systemImage: "arrow.up.forward.square")
        .lineLimit(1)
    } primaryAction: { Desktop.shared.sendHome(m) }
    .menuStyle(.borderlessButton).fixedSize()
  }
}
