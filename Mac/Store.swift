import SwiftUI
import UniformTypeIdentifiers

struct Space: Codable, Identifiable {
  var id: Int, name: String, profile: Int, theme: Int, active: Int, other: Int, vertical: Bool,
    reversed: Bool
  let icon: String?
  var palette: SpacePalette?
  var first: Int { reversed ? other : active }
  var second: Int { reversed ? active : other }
}
struct Tab: Codable, Identifiable {
  let id: Int, space: Int, kind: String, title: String, label: String, url: String, home: String,
    body: String, folder: String
  let rank: Int, zoom: Int, touched: Int, archived: Int, muted: Bool
  let folderID: Int?
  let ownerProfile:Int?
  let closeOrder: Int?
  let favicon: String?
  let kept: Bool?
  let referrer:Int?
  var name: String { label.isEmpty ? title : label }
  var host: String { kind=="page" ? URL(string: url)?.host?.replacingOccurrences(of:"www.",with:"") ?? name:name }
  var symbol: String {
    if kind == "note" { return "note.text" }
    if kind == "easel" { return "scribble.variable" }
    for (part, icon) in [
      ("mail", "envelope.fill"), ("calendar", "calendar"), ("maps", "map.fill"),
      ("youtube", "play.rectangle.fill"), ("github", "chevron.left.forwardslash.chevron.right"),
      ("docs", "doc.text.fill"), ("news", "newspaper.fill"), ("photo", "camera.fill"),
    ] {
      if url.contains(part) { return icon }
    }
    return "globe"
  }
}
struct Visit: Codable { let url: String, title: String, profile: Int, at: Int }
struct TabFolder: Codable, Identifiable {
  let id: Int, space: Int, name: String, parent: Int, symbol: String, liveURL: String, refreshed: Int
  let today:Bool?
}
struct Workspace: Codable {
  var settings: BrowserSettings?
  var version: Int, serial: Int, current: Int, spaces: [Space], tabs: [Tab], visits: [Visit],
    boosts: [Boost], sidebar: Bool, welcome: Bool, search: String, archiveHours: Int
  let folders: [TabFolder]?
  let folderVersion: Int?, folderCards: Bool?, showLoaded: Bool?
  let lastClose: Int?
  var rules: [Rule]
  let groups: [SplitGroup]?
  let splitVersion: Int?
  let morePanes: Bool?, splitGrid: Bool?, splitStacks: Bool?
  var activeGroup: SplitGroup? { group(space.active) }
  func group(_ id: Int) -> SplitGroup? {
    groups?.first { $0.space == current && $0.slots.contains { $0.tab == id } }
  }
  var shown: [Int] { activeGroup?.slots.map(\.tab) ?? [space.active] }
  var paneLimit: Int { morePanes == true ? 8 : 4 }
  var canAddPane: Bool { shown.count < paneLimit }
  var space: Space { spaces.first { $0.id == current }! }
  func tab(_ id: Int) -> Tab? { tabs.first { $0.id == id && $0.archived == 0 } }
  func profile(_ t: Tab) -> Int { spaces.first { $0.id == t.space }?.profile ?? 1 }
  var visible: [Tab] {
    tabs.filter {
      $0.archived == 0 && ($0.space == current || ($0.rank == 2 && profile($0) == space.profile))
    }
  }
  var valid: Bool {
    version == 1 && spaces.contains { $0.id == current }
      && Set(spaces.map(\.id)).count == spaces.count && Set(tabs.map(\.id)).count == tabs.count
      && (1..<Int.max).contains(serial)
      && tabs.allSatisfy { t in
        t.id <= serial && t.id > 0 && spaces.contains { $0.id == t.space }
          && (25...500).contains(t.zoom)
      }
  }
}
struct Step: Encodable {
  let op: String, id: Int, text: String, arg: String, value: Int, now: Int, state: Workspace
  var rows: [Imported] = []
  var peer: Int = 0
  var migration: Migration?
  var payload: Tab?
  var protected: [Int] = []
}
enum Pane: String {
  case none, command, edit, library, spaces, source, peek, importing
}
final class Store: ObservableObject {
  lazy var scriptWindowID=UUID()
  lazy var ownScriptNames=ScriptNames()
  let born=ProcessInfo.processInfo.systemUptime
  var focusRevision=UUID()
  @Published var state: Workspace {
    didSet {
      if window != nil,Thread.isMainThread,oldValue.current != state.current || oldValue.space.active != state.space.active ||
          oldValue.tab(oldValue.space.active)?.url != active?.url || oldValue.welcome != state.welcome {
        MainActor.assumeIsolated {Desktop.shared.handoff.changed(self)}
      }
      if oldValue.current != state.current || oldValue.space.active != state.space.active ||
         oldValue.space.profile != state.space.profile {focusRevision=UUID()}
    }
  }
  @Published var elsewhere=Set<Int>()
  var edges = WindowEdges()
  @Published var pane: Pane = .none { didSet { if pane != oldValue { hideEdges() } } }
  @Published var query = ""
  @Published var scope=""
  @Published var content = ""
  @Published var notice = ""
  @Published var library = "Archive"
  @Published var peek: Page? {didSet {if peek !== oldValue {focusRevision=UUID()}}}
  @Published var boostEditor:BoostSession?
  @Published var boostOffer:BoostOffer?
  @Published var peekTug:CGFloat = 0
  @Published var escapeConfirm = false
  var clickOrigin:CGRect?
  let peeks=PeekState()
  @Published var importName = ""
  @Published var importList = [Imported]()
  @Published var importing = ImportPlan()
  @Published var importBusy = false
  var importTicket = UUID()
  @Published var folderFold = Set<Int>()
  @Published var capture:Capture?
  @Published var portrait:Portrait?
  var quoteReview:QuoteReview?
  let noteLibraries=NSHashTable<NoteLibrary>.weakObjects()
  var boardPeekID=UUID()
  @Published var boardPeek:BoardSession? {didSet {if boardPeek !== oldValue {boardPeekID=UUID()}}}
  @Published var boardVersion=0
  @Published var boardOffer:BoardOffer?
  let boardCanvases=NSHashTable<BoardCanvas>.weakObjects()
  let noteEditors=NSHashTable<NoteEditor>.weakObjects()
  @Published var downloads = [String]()
  @Published var transfers = [String: Transfer]()
  var senders = [String: Engine]()
  @Published var switcher: [Int] = []
  @Published var selection = 0
  var lastShown:Int?
  var recent: [Int] = []
  var deselected = Set<Int>()
  let tiles=TileRelease()
  var fixtureBadges=[String:AttentionBadge]()
  var lastSpace: [Int: Int] = [:]
  @Published var addons = [Addon]()
  var downloadDir: URL?
  let localFiles: Bool
  let family: BrowserFamily
  let blankWindow: Bool
  var returnSpace = 0
  @Published var card = false
  private(set) var stopped = false
  var newTabFolder:Int?
  let folderFlight=CardFlight()
  @Published var folderSearch:FolderSearch?
  let cardFlight=CardFlight()
  @Published var favoriteDetail:FavoriteContent?
  var pendingPage: Page?
  private var ownPages = [Int:Page]()
  private let ownRest = RestCache()
  var rest: RestCache { isolatedList ? ownRest : family.rest }
  private var engines: [Int:Engine] {
    get { family.engines }
    set { family.engines = newValue }
  }
  var pages: [Int:Page] {
    get { isolatedList ? ownPages : family.pages }
    set { if isolatedList { ownPages = newValue } else { family.pages = newValue } }
  }
  private var savedImport: Workspace?
  private var afterImport: Data?
  private var importCheckpoint: Data? {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try? encoder.encode(state)
  }
  private var autosave: DispatchWorkItem?
  var window: NSWindow?
  var file: URL? { family.writer === self ? family.archive : nil }
  let little: Bool
  let isPrivate: Bool
  var active: Tab? { state.tab(state.space.active) }
  var page: Page? { pages[state.space.active] }
  var root: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Barc", isDirectory: true)
  }
  static func initial() -> Workspace {
    try! JSONDecoder().decode(Workspace.self, from: blood(Data(#"{"op":"initial"}"#.utf8))!)
  }
  init(
    privateMode: Bool = false, little: Bool = false, persist: Bool = true, localFiles: Bool = false,
    fixturePath: URL? = nil, from opener: Store? = nil, blank: Bool = false, targetSpace: Int = 0, selection:Int?=nil
  ) {
    let source = opener.flatMap { $0.isPrivate == privateMode && $0.localFiles == localFiles ? $0 : nil }
    let shared = source?.family ?? BrowserFamily()
    let desk = shared.desk
    family = shared
    blankWindow = blank
    self.localFiles = localFiles
    self.little = little
    isPrivate = privateMode
    let path =
      fixturePath
      ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Barc/Workspace.json")
    var initial = Store.initial()
    let keep = persist && desk == nil && !localFiles && !privateMode && !little && !blank
      && (!fixture || fixturePath != nil)
    var unreadable = false
    if keep && FileManager.default.fileExists(atPath: path.path) {
      if let data = try? Data(contentsOf: path),
        let loaded = try? JSONDecoder().decode(Workspace.self, from: data), loaded.valid
      {
        initial = loaded
        shared.sessionHistory.read(path,workspace:data,model:initial,cache:shared.rest)
      } else {
        unreadable = true
      }
    }
    let previous = source.flatMap { $0.isolatedList ? desk : $0 }
    let target = previous?.state.spaces.first { $0.id == targetSpace }
      ?? source?.homeSpace.flatMap { source?.isolatedList == true ? $0 : nil } ?? previous?.state.space
    returnSpace = target?.id ?? 0
    if let previous, !little, !blank {
      initial = previous.state.keepSelection(previous.state, empty: true)
      initial.welcome = false
      if let target { initial.current = target.id }
      if let selection { initial.selectLayout(space:targetSpace,tab:selection) }
    } else if let source {
      initial.copyPreferences(source.state)
    } else if let opener {
      initial.sidebar = opener.state.sidebar
    }
    state = initial
    if keep && !unreadable { shared.archive = path }
    if !little && !blank && shared.writer == nil { shared.writer = self }
    shared.members.add(self)
    folderFold = previous?.folderFold ?? []
    downloadDir = source?.downloadDir
    if initial.space.active > 0 {
      recent = [initial.space.active]
      lastSpace[initial.space.active] = initial.current
    }
    linkOldNotes()
    migrateEasels()
    if unreadable { notice = "Saved workspace unreadable. Running in memory to preserve it." }
    if little || blank {
      send("standalone", target?.theme ?? 0, "", little ? "little" : "blank",
           target?.profile ?? source?.state.space.profile ?? 1)
    } else if previous == nil {
      if !keep { send("start") }
      else if (initial.prefs.memberSince ?? 0)==0 {send("enroll")}
      if keep && initial.flag("resetPinsAtLaunch") {send("launchPins")}
      send("expire",preserving:shared.sessionHistory.positions.map(\.tab))
    }
    sync()
  }
  func persist(quitting:Bool=false) {
    guard let file,!family.sessionHistory.finished else { return }
    do {
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700])
      let data=try JSONEncoder().encode(state)
      try data.write(to:file,options:.atomic)
      try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
      do {try family.sessionHistory.save(file,workspace:data,source:self,quitting:quitting)}
      catch {notice="Saved the sidebar. Couldn’t save the window layout."}
    } catch { notice = "Couldn’t save the workspace." }
  }
  @discardableResult func send(
    _ op: String, _ id: Int = 0, _ text: String = "", _ arg: String = "", _ value: Int = 0,
    rows: [Imported] = [], peer: Int = 0, migration: Migration? = nil, payload: Tab? = nil,
    at: Int? = nil, preserving: [Int] = []
  ) -> Bool {
    guard !stopped else { return false }
    if op=="easel",let result=routeEasel(text) {return result}
    if op=="body",state.tab(id)?.kind=="easel" {return false}
    if (op=="note" || op=="splitNote"),let answer=routeNote(op,text) {return answer}
    if op=="body",let tab=state.tab(id),tab.kind=="note" {return updateNote(tab,source:text)}
    if little, op == "open", let t = active, t.kind == "page" { return send("navigate", t.id, text) }
    let action = Step(
      op: op, id: id, text: text, arg: arg, value: value, now: at ?? Int(Date().timeIntervalSince1970),
      state: state, rows: rows, peer: peer, migration: migration, payload: payload,
      protected: op == "expire" ? Array(visibleTabs.union(preserving)) : [])
    guard let raw = try? JSONEncoder().encode(action), let out = blood(raw),
      let next = try? JSONDecoder().decode(Workspace.self, from: out), next.valid
    else {
      notice = "Barc couldn’t apply \(op). The last workspace is intact."
      return false
    }
    // Check the whole transaction, since a nested folder or a Space change
    // may carry many native documents at once.
    if next.tabs.contains(where:{ tab in
      guard tab.kind=="note" || tab.kind=="easel",let owner=tab.ownerProfile,owner>0,next.profile(tab) != owner else {return false}
      return !state.tabs.contains(where:{$0.id==tab.id && state.profile($0) != owner && $0.space==tab.space})
    }) {
      notice="Open this document in its original profile."
      return false
    }
    if (op == "split" || op == "pair") && !state.canAddPane && next.shown == state.shown {
      notice = op == "split" ? "Cannot Add New Pane. Opened in a background tab." : "Cannot Add New Pane"
    }
    let changedSpace = state.current != next.current
    let changed = state.space.active != next.space.active || changedSpace
    if changed {
      if boardPeek != nil {closeBoardPeek()}
      boardOffer=nil
      if state.space.active>0 {lastShown=state.space.active}
      let id = next.space.active
      recent.removeAll { $0 == id || next.tab($0) == nil }
      if id > 0 {
        deselected.remove(id)
        recent.insert(id, at: 0)
        lastSpace[id] = next.current
      }
    }
    if op == "clearHistory" {
      HistoryFiles.remove(catalogs(state.space.profile),family.archive)
      let profile=state.space.profile
      family.rest.forget(profile)
      for member in family.members.allObjects {
        member.rest.forget(profile)
        for page in member.pages.values where page.engine===family.engines[profile] {page.clearSavedVisits()}
      }
    }
    if op == "unload" || op == "shelve" {
      if op == "shelve",let previous = state.tab(id),
          barc_keep_favorite(UInt32(previous.rank),arg=="menu",pages[id]?.media.audible==true) {
        deselected.insert(id)
        if previous.url != previous.home { pages[id]?.navigate(previous.home) }
      } else {
        if let t = next.tab(id), let live = pages[id] { rest.remember(live,t,profile:next.profile(t)) }
        pages.removeValue(forKey: id)?.close()
      }
      recent.removeAll { $0 == id }
    }
    let transferred=op=="separatePin" && next.serial>state.serial
    state = next
    if transferred { transferToToday(id:id,newID:next.serial) }
    if ["sidebar","flag","start"].contains(op) { hideEdges() }
    if ["rank", "flag", "loaded", "fileTab", "folder"].contains(op) {
      for (k, p) in pages where k == id || op == "flag" {
        let eligible = (next.tab(k)?.rank ?? 0) > 0 || next.flag("peekEveryTab")
        let enabled = eligible && next.flag("peek",true) && !little
        p.eval("window.__barcPinned = " + (enabled ? "true" : "false"))
      }
    }
    family.update(from: self, operation: op)
    if ["boost","newBoost","deleteBoost","saveBoost","installBoost","importSelection"].contains(op) ||
      (op=="flag" && text=="boostsEnabled") {refreshBoosts()}
    if op == "clearHistory" { peeks.closed.removeAll() }
    if op=="flag" && text.hasPrefix("popup.") {
      for member in family.members.allObjects { member.syncPopupHosts() }
    }
    syncPeeks()
    if ["palette","theme","importSelection","moveSpace","spaceProfile"].contains(op) || (op=="flag" && text=="themeData") {
      for member in family.members.allObjects {member.syncThemes()}
    } else if changedSpace {syncThemes()}
    if op == "newSpace" || op == "space" { if localFiles { refreshAddons() } }
    if op == "block" {
      let filters = patterns(next.space.profile)
      for p in pages.values where p.engine === engines[next.space.profile] { p.filters = filters }
      if peek?.engine === engines[next.space.profile] { peek?.filters = filters }
    }
    if op == "navigate", let tab = next.tab(id) { pages[id]?.navigate(tab.url) }
    if window != nil,Thread.isMainThread,op=="loaded" || op=="navigate" {
      MainActor.assumeIsolated {Desktop.shared.handoff.changed(self)}
    }
    if op == "zoom", let tab = next.tab(id) {
      pages[id]?.zoom = tab.zoom
      pages[id]?.resize()
    }
    if op == "mute", let tab = next.tab(id) {
      pages[id]?.media.tabMuted = tab.muted
    }
    if !["loaded", "favicon", "title", "body", "zoom", "boost", "newBoost", "deleteBoost", "saveBoost", "installBoost", "mute", "import", "stageSpace"]
      .contains(op)
    {
      sync(space:changedSpace,claim:changed || op=="choose")
    }
    autosave?.cancel()
    if op=="clearHistory" {family.writer?.persist();return true}
    let job = DispatchWorkItem { [weak family] in family?.writer?.persist() }
    autosave = job
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: job)
    return true
  }
  func engine(_ profile: Int) -> Engine {
    if let e = engines[profile], !e.failed { return e }
    LaunchClock.tick("engine")
    let e = Engine(localFiles: localFiles)
    if let file = family.archive, !localFiles, !isPrivate {
      let sites = SiteSession(e, vault: SiteVault(workspace: file, profile: profile))
      sites.notice = { [weak family] text in family?.front?.notice = text }
      e.sites = sites
      sites.restore()
    }
    e.events[""] = { [weak family, weak e] event, args in
      guard let family, let e else { return }
      if event.hasPrefix("Target.") {
        family.targetEvent(event,args,engine:e)
        return
      }
      let id = args["guid"] as? String ?? ""
      let recipient = family.members.allObjects.first(where: { $0.senders[id] === e }) ?? family.front
      recipient?.handleTransfer(event, args, engine: e)
    }
    e.send("watch")
    if localFiles {
      if let downloadDir { e.send("downloads", ["text": downloadDir.path]) }
      else { e.send("denyDownloads") }
    } else {
      e.send("downloadBytes")
    }
    e.onError = { [weak family, weak e] reason in
      for member in family?.members.allObjects ?? [] {
        for p in member.pages.values where p.engine === e { p.failure = reason }
      }
    }
    engines[profile] = e
    return e
  }
  func sync(space: Bool = false,claim:Bool=false) {
    if let capture,!capture.current {capture.stop()}
    if let portrait,!portrait.current {portrait.close()}
    for (id, p) in pages {
      guard let t = state.tab(id), engines[state.profile(t)] === p.engine else {
        if let t=state.tabs.first(where: { $0.id==id && $0.archived>0 }),
           engines[state.profile(t)] === p.engine { rest.remember(p,t,profile:state.profile(t)) }
        p.close()
        pages.removeValue(forKey: id)
        continue
      }
    }
    let shown = isolatedList ? state.shown : Array(Set(family.regular.flatMap { $0.state.shown }))
    for (id, p) in pages { p.setVisible(shown.contains(id),space:space) }
    for id in shown {
      guard let t = state.tab(id), t.kind == "page", pages[id] == nil else { continue }
      let renderer = engine(state.profile(t))
      let p: Page
      if let pendingPage, id == state.space.active, pendingPage.engine === renderer {
        p = pendingPage
        self.pendingPage = nil
      } else {
        p = Page(renderer, t.url, zoom: t.zoom)
        p.toRestore = rest.take(t,profile:state.profile(t))
      }
      p.filters = patterns(state.profile(t))
      attach(p, id: id)
    }
    if !isolatedList {family.distribute(to:claim ? self:nil)}
  }
  func stop() {
    guard !stopped else { return }
    flushNotes()
    if Thread.isMainThread {MainActor.assumeIsolated {for view in boardCanvases.allObjects {view.detach()}}}
    capture?.stop()
    portrait?.close()
    finishBoost()
    stopped = true
    endFavoriteCard(animate:false)
    endFolderSearch()
    hideEdges()
    autosave?.cancel()
    family.writer?.persist()
    closeAllPeeks()
    senders.removeAll()
    family.leave(self)
    ownPages.removeAll()
  }
  func reload() {
    if let peek {peek.command("reload",["x":ignoresCache ? 1:0]);return}
    guard let t = active else { return }
    if let url=page?.openedFile {_=showFile(url,replacing:t.id);return}
    if page?.failure.isEmpty == false || page?.engine.failed == true {
      pages.removeValue(forKey: t.id)?.close()
      sync()
      objectWillChange.send()
    } else {
      page?.command("reload",["x":ignoresCache ? 1:0])
    }
  }
  func handle(_ kind: String, _ text: String = "") {
    switch kind {
    case "pdf", "shot": save(kind)
    case "peek":
      showPeek(text)
    case "reader":toggleReader()
    case "source":
      frontPage?.eval("document.documentElement.outerHTML") { [weak self] v in
        self?.content = v as? String ?? ""
        self?.pane = .source
      }
    case "command", "edit", "split":
      if !text.isEmpty {
        if reviewQuestion(text) {return}
        send(kind, 0, text)
        return
      }
      query = kind == "edit" ? frontPage?.url ?? active?.url ?? "" : ""
      scope = ""
      splitNext = kind == "split"
      placement = ""
      pane = kind == "edit" ? .edit : .command
    case "boost": newBoost()
    default: send(kind, 0, text)
    }
  }
  var splitNext = false
  var placement = ""
  let dragKey = UUID()
  func beginSplit(_ side: String = "") {
    guard state.canAddPane else { notice = "Cannot Add New Pane"; return }
    handle("split")
    placement = side
  }
  func dismiss() {
    if let portrait {portrait.close();return}
    if let capture {capture.stop();return}
    if boostOffer != nil {boostOffer=nil;return}
    if boardOffer != nil {boardOffer=nil;return}
    if boardPeek != nil && pane == .peek {closeBoardPeek();return}
    if folderSearch != nil {endFolderSearch();return}
    if favoriteDetail != nil {endFavoriteCard();return}
    newTabFolder=nil
    if (pane == .none || pane == .peek),showingReader {toggleReader();return}
    if (pane == .none || pane == .peek),let p=frontPage,p.findState.open { p.closeFind();return }
    if card { window?.close(); return }
    if pane == .importing { cancelImport() }
    switcher = []
    if pane == .peek {closePeek()}
    pane = peek != nil || boardPeek != nil ? .peek : .none
    splitNext = false
    scope = ""
    placement = ""
    query = ""
    if let surface = frontPage?.surface { window?.makeFirstResponder(surface) }
  }
  func submit(_ input: String) {
    let trimmed=input.trimmingCharacters(in:.whitespacesAndNewlines)
    if BoardShare.recognizes(trimmed) {
      dismiss()
      MainActor.assumeIsolated {receiveBoard(trimmed)}
      return
    }
    if trimmed.lowercased().hasPrefix("easel:") {
      dismiss()
      if let id=Easel.identifier(trimmed),let session=try? family.boards.open(id,on:easelDisk) {
        openEasel(session)
      } else {notice="This Easel is unavailable in the current profile."}
      return
    }
    if trimmed.lowercased().hasPrefix("pinote:") {
      dismiss()
      if trimmed.lowercased()==NoteItem.library {openNotes()}
      else if !isPrivate,!localFiles,let id=NoteItem.identifier(trimmed.lowercased()),let item=try? noteStore.load(id).item {
        openNote(item)
      } else {notice="Open this note in its original profile."}
      return
    }
    if BoostLook.looksLikeLink(trimmed) {
      dismiss()
      offerBoost(trimmed,source:"the Command Bar")
      return
    }
    if reviewQuestion(input) {return}
    if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
    if card, let window { sizeLittleWindow(in: window) }
    if pane == .edit,let peek {
      if let next = resolvedAddress(input) { peek.navigate(next) }
      dismiss()
      return
    }
    let edit = pane == .edit && active?.kind == "page"
    let lastID=state.serial
    send(edit ? "navigate" : (splitNext ? "split" : "open"), state.space.active, input, splitNext ? placement : "")
    if let folder=newTabFolder, !edit,!splitNext,state.serial>lastID,
       state.folderList.contains(where:{$0.id==folder}) {
      send("fileTab",state.space.active,"","",folder)
    }
    dismiss()
  }
  func prompt(_ title: String, _ initial: String = "", message: String = "") -> String? {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = message
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 26))
    field.stringValue = initial
    alert.accessoryView = field
    alert.addButton(withTitle: "OK")
    alert.addButton(withTitle: "Cancel")
    alert.window.initialFirstResponder = field
    return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
  }
  func zoom(_ step: Int) {
    if peek==nil,let view=MainActor.assumeIsolated({boardCanvases.allObjects.first{
      !$0.detached && (boardPeek==nil ? $0.tabID==active?.id:$0.peek)
    }}) {
      MainActor.assumeIsolated {view.zoom(step)}
      return
    }
    if let peek {
      peek.zoom=peek.nextZoom(step)
      objectWillChange.send()
      peek.resize()
      return
    }
    if let t=active,let page {send("zoom",t.id,"","",page.nextZoom(step))}
  }
  var fixtureClipboard:NSPasteboard?
  func copyURL(markdown:Bool = false, to destination:NSPasteboard? = nil) {
    let board=destination ?? (fixture ? fixtureClipboard:nil) ?? .general
    guard let t = active, !t.url.isEmpty else { return }
    let url = SharedLink.clean(peek?.url ?? t.url)
    SharedLink.write(markdown ? "[\(peek?.title ?? t.name)](\(url))" : url, to:board)
  }
  func copyQuote(to board:NSPasteboard = .general) {
    let page = peek ?? self.page
    guard let page else { return }
    let url = page.url
    page.readExcerpt(limit:100000) { [weak page] selection in
      guard url == page?.url, let text=selection, let quote = SharedLink.quote(url,selection:text) else { return }
      SharedLink.write(quote,to:board)
    }
  }
  func save(_ op: String) {
    if op=="shot" || op=="whole" {startCapture(whole:op=="whole");return}
    guard let page=frontPage else { return }
    let panel = NSSavePanel()
    panel.nameFieldStringValue = (active?.host ?? "Page") + (op == "pdf" ? ".pdf" : ".png")
    guard panel.runModal() == .OK, let url = panel.url else { return }
    page.command(op) { [weak self] r in
      guard let b = r["data"] as? String, let d = Data(base64Encoded: b) else {
        self?.notice = "Capture unavailable."
        return
      }
      do {
        try d.write(to: url, options: .atomic)
        self?.downloads.insert(url.path, at: 0)
      } catch { self?.notice = "Couldn’t save this page." }
    }
  }
  func setDownloadFolder(_ dir: URL) {
    downloadDir = dir
    if localFiles { for e in engines.values { e.send("downloads", ["text": dir.path]) } }
    objectWillChange.send()
  }
  func applyImport(rows: [Imported], changes: Migration) {
    let previous = state
    guard send("importSelection", rows: rows, migration: changes) else {
      HistoryFiles.remove(changes.catalogs ?? [],family.archive)
      importing.step = .spaces
      return
    }
    savedImport = previous
    afterImport = importCheckpoint
    persist()
    cancelImport()
    dismiss()
  }
  func undoImport() {
    guard let old = savedImport, let data = afterImport, data == importCheckpoint else {
      notice = "The sidebar changed. Undo would replace newer work."
      return
    }
    let keep = Set((old.settings?.catalogs ?? []).map(\.name))
    let remove = (state.settings?.catalogs ?? []).filter { !keep.contains($0.name) }
    state = old
    family.update(from: self, operation: "undoImport")
    HistoryFiles.remove(remove,family.archive)
    savedImport = nil
    afterImport = nil
    sync()
    persist()
    dismiss()
  }
}
