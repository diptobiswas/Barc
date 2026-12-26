import AppKit
import Foundation

typealias Object = [String: Any]
typealias Callback = (Object) -> Void
let fixture = CommandLine.arguments.dropFirst().first == "--fixture"
func string(_ value: String) -> String {
  String(decoding: try! JSONEncoder().encode(value), as: UTF8.self)
}
func blood(_ input: Data, packet: Bool = false) -> Data? {
  var count = max(2048, input.count + 1024)
  while count <= 32 * 1024 * 1024 {
    var out = Data(count: count)
    let n = input.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
      out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
        let a = src.bindMemory(to: UInt8.self)
        let b = dst.bindMemory(to: UInt8.self)
        return packet
          ? barc_packet(a.baseAddress, a.count, b.baseAddress, b.count)
          : barc_run(a.baseAddress, a.count, b.baseAddress, b.count)
      }
    }
    if n == 0 { return nil }
    if n <= count {
      out.count = Int(n)
      return out
    }
    count = Int(n)
  }
  return nil
}

// One Blood Browser front process per profile, one renderer per tab.
// Only the two inherited descriptors carry control messages. No listener.
final class Engine {
  // Blood validates path, size and mtime before it can use each entry. Pages
  // never supply the seed or a filesystem path. A newer local index wins.
  private static let cache: URL = {
    let fm = FileManager.default
    let root = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("com.dipto.studio.barc", isDirectory: true)
    let dir = root.appendingPathComponent("blood-browser", isDirectory: true)
    let path = dir.appendingPathComponent("fonts.idx")
    if let seed = Bundle.main.url(forResource: "SystemFonts", withExtension: "idx"),
      !fm.fileExists(atPath: path.path)
    {
      try? fm.createDirectory(
        at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      try? fm.copyItem(at: seed, to: path)
    }
    return root
  }()
  let localFiles: Bool
  private let process = Process()
  private let tx = Pipe(), rx = Pipe()
  private let writer = DispatchQueue(label: "Barc.write")
  private let replies=NSLock()
  private var batch=[Object]()
  private var stopping=false
  var staging=false
  private let reader = DispatchQueue(label: "Barc.read")
  private var serial = 0
  private var pending = [Int: Callback]()
  var events = [String: (String, Object) -> Void]()
  var sites: SiteSession?
  var failed = false
  var onError: ((String) -> Void)?
  init(localFiles: Bool = false, publicOnly: Bool = false) {
    self.localFiles = localFiles
    LaunchClock.tick("broker")
    let bundle = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/blood-browser")
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    // Fixed program, the path is a positional argument, never shell source.
    process.arguments = [
      "-c", "exec 3<&0 4>&1 </dev/null >/dev/null; exec \"$@\"", "Barc",
      bundle.path, "--remote-debugging-pipe", "--no-startup-window",
      "--process-per-page", "--enable-back-forward-cache", "--barc-popup-policy",
    ]
    if fixture && !publicOnly { process.arguments?.append("--allow-private-networks") }
    if localFiles { process.arguments?.append("--enable-automation") }
    // Blood disables file URLs and private networks in token mode.
    process.environment = [
      "XDG_CACHE_HOME": Self.cache.path,
      "HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin", "TMPDIR": NSTemporaryDirectory(),
    ]
    if !localFiles { process.environment?["BLOOD_BROWSER_TOKEN"] = UUID().uuidString }
    process.standardInput = tx
    process.standardOutput = rx
    process.standardError = FileHandle.nullDevice
    LaunchClock.tick("spawning")
    do { try process.run() } catch {
      failed = true
      return
    }
    LaunchClock.tick("running")
    let pipe = rx.fileHandleForReading
    reader.async { [weak self] in
      #if BARC_PAINT_TEST
      var stream=PaintInput()
      #else
      var stream=PipeMessages()
      #endif
      while true {
        // This read loop lasts as long as the profile. Drain intermediate
        // Foundation objects after each chunk, including partial messages.
        let valid=autoreleasepool { ()->Bool in
          let data=pipe.availableData
          if data.isEmpty {return false}
          return stream.consume(data) { raw in
            if let obj=try? JSONSerialization.jsonObject(with:raw) as? Object {
              #if BARC_LAUNCH_TEST
              if (obj["result"] as? Object)?["targetId"] != nil {LaunchClock.tick("available")}
              if obj["method"] as? String=="Page.screencastFrame" {LaunchClock.tick("received")}
              #endif
              #if BARC_PAINT_TEST
              if PaintClock.enabled,obj["method"] as? String=="Page.screencastFrame" {PaintClock.tick("wire")}
              #endif
              self?.enqueue(obj)
            }
          }
        }
        if !valid {break}
      }
      DispatchQueue.main.async { self?.lost() }
    }
  }
  // AppKit may spend a full layout pass on the main thread while the
  // renderer replies. Keep ownership on the main thread and let window
  // construction drain already decoded data at its own safe boundaries.
  private func enqueue(_ message:Object) {
    let first=replies.withLock {
      batch.append(message)
      return batch.count==1
    }
    if first {DispatchQueue.main.async { [weak self] in if self?.staging==false {self?.deliver()} }}
  }
  func deliver() {
    dispatchPrecondition(condition:.onQueue(.main))
    let available=replies.withLock {
      var packets=[Object]()
      swap(&packets,&batch)
      return packets
    }
    for obj in available {
      if failed {break}
      autoreleasepool {receive(obj)}
    }
  }
  private func lost() {
    if failed { return }
    failed = true
    let callbacks = pending.values
    pending.removeAll()
    callbacks.forEach { $0(["error": "Blood Browser closed"]) }
    onError?("Blood Browser stopped. Reload to reconnect.")
  }
  func send(_ op: String, session: String = "", _ args: Object = [:], done: Callback? = nil) {
    // Rendering callbacks, media ticks, native controls and async command
    // clients share the id space. Keep registration, delivery and timeout on
    // one queue. Only the actual byte-level I/O is concurrent.
    if !Thread.isMainThread {
      DispatchQueue.main.async { [self] in send(op,session:session,args,done:done) }
      return
    }
    serial += 1
    let id = serial
    var request = args
    request["id"] = id
    request["session"] = session
    request["op"] = op
    guard !failed, let data = try? JSONSerialization.data(withJSONObject: request),
      var line = blood(data, packet: true)
    else {
      done?(["error": "Cannot issue \(op)"])
      return
    }
    if let done {
      pending[id] = done
      DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
        self?.pending.removeValue(forKey: id)?(["error": "Request timed out"])
      }
    }
    if fixture && CommandLine.arguments.contains("--trace") { fputs("send \(id) \(op)\n", stderr) }
    line.append(0)
    let packet = line
    let output=tx.fileHandleForWriting
    writer.async { [weak self] in
      do { try output.write(contentsOf: packet) } catch {
        DispatchQueue.main.async { self?.lost() }
      }
    }
  }
  private func receive(_ message: Object) {
    if fixture && CommandLine.arguments.contains("--trace") {
      fputs(
        "receive \(message["id"] ?? message["method"] ?? "?") \(message["error"] ?? "")\n", stderr)
    }
    if let id = message["id"] as? Int {
      pending.removeValue(forKey: id)?(
        message["result"] as? Object ?? [
          "error": (message["error"] as? Object)?["message"] as? String ?? "Request failed"
        ])
    } else if let method = message["method"] as? String {
      if method == "Browser.barcStorageChanged" { sites?.changed(); return }
      events[message["sessionId"] as? String ?? ""]?(method, message["params"] as? Object ?? [:])
    }
  }
  func stop() {
    if stopping {return}
    stopping=true
    sites?.finish()
    events.removeAll()
    let callbacks = Array(pending.values)
    pending.removeAll()
    failed = true
    for reply in callbacks { reply(["error":"Blood Browser stopped"]) }
    // Foundation raises an exception for a concurrent close and write.
    // Keep the handle alive through the last queued packet. An exited
    // renderer can report EPIPE, but no queued write touches a closed fd.
    let output=tx.fileHandleForWriting
    writer.async {try? output.close()}
    if process.isRunning { process.terminate() }
  }
  deinit { stop() }
}

final class Page: ObservableObject {
  let engine: Engine
  lazy var media = MediaDeck(self)
  var hiddenAt: Date?
  var audibleAt: Date?
  var lastActivity = UUID()
  let colorSheet=PageTheme()
  let boosts=BoostRuntime()
  lazy var picker=BoostPicker(self)
  lazy var editing=EditingWorld(self)
  lazy var reading=Reading(self)
  let articleOnly:Bool
  private(set) var openedFile:URL?
  private var localMarkup:String?
  private var markup:String?
  var iconAddress=""
  private(set) var declaresIcon=false
  private(set) var documentRevision=UUID() {
    didSet {
      editing.invalidate()
      picker.clearDocument()
      if !articleOnly {reading.reset()}
    }
  }
  lazy var inspector=WebInspection(self)
  var inspecting:Bool {inspector.open}
  @Published var isPlaying = false
  var onPlayback: (() -> Void)?
  private(set) var target = ""
  private var session = ""
  private(set) var adopted=false
  @Published var blockedWindows=[String]()
  var reopenedWindows=Set<String>()
  var popupHosts=[String]() {
    didSet {
      if !session.isEmpty && popupHosts != oldValue {command("popupHosts",["values":popupHosts])}
    }
  }
  var url: String, title = ""
  private var visible = false, closed = false
  private var dimensions = CGSize(width: 980, height: 780)
  private var scale = 1.0
  private var lastSize = "", streaming = false
  private var initial = true
  private var canDraw = false
  var filters: [String] = [] {
    didSet { if !session.isEmpty { command("block", ["values": filters]) } }
  }
  @Published var chooser: FileRequest?
  func provide(_ request: FileRequest, urls: [URL], done: @escaping Callback) {
    guard chooser == request, url == request.address, !closed,
      urls.allSatisfy({ $0.isFileURL }), request.many || urls.count == 1
    else {
      done(["error": "File request expired."])
      return
    }
    chooser = nil
    do {
      let files = try PickedFiles.encode(urls)
      command("upload", ["x": request.node, "values": files], done: done)
    } catch {
      done(["error": "Choose up to 64 regular files totaling 16 MiB or less."])
    }
  }
  private func firstPaint(awaitLoad:Bool=false) {
    guard !initial && !closed && !canDraw else { return }
    canDraw = true
    stream(awaitLoad:awaitLoad)
  }
  var zoom = 100
  var tabID = 0
  var journey:PageJourney?
  private var documentOffset=CGPoint.zero
  private var replay:PageJourney?
  private var forgotten=Set<String>()
  func clearSavedVisits() {
    // Keep the live document and Back stack usable in memory. Clearing
    // history also forbids re-saving pre-clear visits on sleep or quit.
    for record in [toRestore,replay,journey].compactMap({$0}) {
      for i in stride(from:0,to:record.entries.count,by:2) {forgotten.insert(record.entries[i])}
    }
    toRestore=nil
    replay=nil
  }
  var sessionJourney:PageJourney? {
    if let pending=toRestore ?? replay,pending.current==url {return pending}
    guard var record=journey,record.current==url else {return nil}
    if !forgotten.isEmpty {
      var first=record.index,last=first
      while first>0 && !forgotten.contains(record.entries[(first-1)*2]) {first-=1}
      while last+1<record.entries.count/2 && !forgotten.contains(record.entries[(last+1)*2]) {last+=1}
      record.index-=first
      record.entries=Array(record.entries[(first*2)..<((last+1)*2)])
    }
    record.left=documentOffset.x
    record.top=documentOffset.y
    return record
  }
  var toRestore:PageJourney?
  var isCasting:Bool { streaming }
  var hasClosed:Bool { closed }
  var onLoad: ((String, String) -> Void)?
  var onLink: ((String, String) -> Void)?
  let hover = HoverAddress()
  var onFrame: ((CGImage) -> Void)?
  var onFocus: (() -> Void)?
  var onDialog: ((Object, @escaping (Bool, String) -> Void) -> Void)?
  var onTitle: ((String) -> Void)?
  var lastFrame: CGImage?
  private(set) var parkedFrame:ParkedFrame?
  private var refreshWork: DispatchWorkItem?
  private var frameSerial = 0
  private var castGeneration=0
  private var parkedBase:(stamp:String,width:Int,height:Int)?
  private(set) var frames = Frames()
  private func present(_ image: CGImage) {
    frameSerial += 1
    lastFrame = image
    if let stills {for view in stills.allObjects where view.frozen==nil {view.show(image)}}
    for view in hosts.allObjects {
      view.show(image)
      (view.window as? BarcWindow)?.store?.capture?.frame(image,from:view)
    }
    media.measureFrames()
    onFrame?(image)
  }
  // Blood can cast before reflow on a scrolled document. Reconcile once
  // after a live resize settles. Never replace a newer streaming frame.
  private func reconcile() {
    refreshWork?.cancel()
    let requested=frameSerial
    let job = DispatchWorkItem { [weak self] in
      guard let self, self.visible, !self.closed,self.frameSerial==requested else { return }
      let previous = self.frameSerial
      self.command("shot") { [weak self] r in
        if let self, self.visible, self.frameSerial == previous && !self.closed, let frame = Frames.decode(r) { self.present(frame) }
      }
    }
    refreshWork = job
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: job)
  }
  let hosts = NSHashTable<Surface>.weakObjects()
  weak var liveIn:Store?
  var stills:NSHashTable<ElsewhereView>?
  var surface: Surface? {
    if let owner=liveIn?.window,let match=hosts.allObjects.first(where:{$0.window===owner}) {return match}
    return hosts.allObjects.first { $0.window != nil }
  }

  @Published var failure = ""
  @Published var loading = true
  @Published var canBack = false
  @Published var canNext = false
  var findState = PageFind()
  var status: String { findState.label }
  init(_ engine: Engine, _ address: String, zoom: Int = 100, adopting existing:String?=nil,article:String?=nil,file:PickedDocument?=nil) {
    openedFile=file?.file
    localMarkup=file?.markup
    articleOnly=article != nil
    markup=article
    self.engine = engine
    self.url = address
    self.zoom = zoom
    if let existing {
      adopted=true
      connect(existing)
      return
    }
    LaunchClock.tick("create")
    engine.send("create") { [weak self, weak engine] result in
      guard let t = result["targetId"] as? String else {
        self?.fail(result)
        return
      }
      guard let self, !self.closed else {
        engine?.send("close", ["text": t])
        return
      }
      self.connect(t)
    }
  }
  private func connect(_ t:String) {
    LaunchClock.tick("created")
    target=t
    engine.send("attach", ["text": t]) { [weak self] result in
        guard let self, !self.closed else { return }
        guard let id = result["sessionId"] as? String else {
          self.fail(result)
          return
        }
        LaunchClock.tick("attached")
        self.session = id
        self.engine.events[id] = { [weak self] in self?.event($0, $1) }
        self.command("enable")
        self.command("events")
        if let html=self.markup {
          self.markup=nil
          self.resize()
          self.initial=false
          self.command("content",["text":html]) { [weak self] result in
            guard let self,!self.closed else {return}
            if result["error"] != nil {self.fail(result);return}
            self.eval(Page.navigation)
            self.loading=false
            self.firstPaint()
          }
          return
        }
        self.command("bridge")
        self.command("requestFiles")
        if !self.filters.isEmpty { self.command("block", ["values": self.filters]) }
        self.resize()
        if !self.popupHosts.isEmpty {self.command("popupHosts",["values":self.popupHosts])}
        self.command(self.adopted || self.localMarkup != nil ? "initNow":"init", ["text": Page.navigation + "\n" + MediaDeck.bootstrap + "\n" + RestCache.observer + "\n" + AudioGraph.entry])
        self.colorSheet.attach(self)
        self.boosts.attach(self)
        if self.adopted {
          // An opener may already have submitted a form, changed location or
          // written the document. Connecting must never replay that request.
          self.initial=false
          self.firstPaint()
          self.refresh()
          return
        }
        if let body=self.localMarkup,let path=self.openedFile {
          self.localMarkup=nil
          self.initial=false
          self.command("content",["text":body]) { [weak self] result in
            guard let self,!self.closed,self.openedFile==path else {return}
            if result["error"] != nil {self.fail(result);return}
            self.eval("document.title") { [weak self] name in
              guard let self,self.openedFile==path else {return}
              let title=name as? String ?? ""
              self.title=title.isEmpty ? path.lastPathComponent:String(title.prefix(2048))
              self.loading=false
            }
            self.firstPaint()
          }
          return
        }
        self.navigate(self.url)
        // Begin on the renderer's load signal, including while AppKit is
        // presenting the window. Slow documents get a frame after 180 ms.
        self.firstPaint(awaitLoad:true)
    }
  }
  private func fail(_ result: Object) {
    failure = result["error"] as? String ?? result["errorText"] as? String ?? "Page unavailable"
    loading = false
  }
  func command(_ op: String, _ args: Object = [:], done: Callback? = nil) {
    if !Thread.isMainThread {
      DispatchQueue.main.async { [self] in command(op,args,done:done) }
      return
    }
    guard !session.isEmpty, !closed else {
      done?(["error": "Page is closed"])
      return
    }
    if op=="go" || op=="reload" || op=="jump" {documentRevision=UUID()}
    engine.send(op, session: session, args, done: done)
  }
  func eval(_ script: String, done: ((Any?) -> Void)? = nil) {
    command("eval", ["text": script]) { response in done?((response["result"] as? Object)?["value"])
    }
  }
  private func event(_ op: String, _ args: Object) {
    guard !closed else { return }
    if inspector.open {inspector.event(op,args)}
    switch op {
    case "Page.screencastFrame":
      // Late events belong to an obsolete stream. Acknowledging one on
      // the new stream would prematurely release its first frame slot.
      guard visible,streaming,args.mapAt("metadata")["barcGeneration"] as? Int==castGeneration else {return}
      let metadata=args.mapAt("metadata")
      if let left=metadata["scrollOffsetX"] as? Double,let top=metadata["scrollOffsetY"] as? Double,
         left.isFinite,top.isFinite,abs(left)<1_000_000_000,abs(top)<1_000_000_000 {
        documentOffset=CGPoint(x:left,y:top)
      }
      let number = args["sessionId"] as? Int ?? 0
      #if BARC_PAINT_TEST
      PaintClock.tick("receive")
      #endif
      LaunchClock.tick("raster")
      let image = frames.accept(args)
      #if BARC_PAINT_TEST
      PaintClock.tick("decode")
      #endif
      command("ack", ["x": number])
      LaunchClock.tick("decoded")
      if let image { present(image) }
      else if streaming {
        command("pause")
        if frames.errors < 4 { startCast() }
        else { fail(["error": "Page image was interrupted. Reload to reconnect."]) }
      }
    case "Page.frameNavigated", "Page.frameDetached", "Runtime.executionContextCreated", "Runtime.executionContextDestroyed",
      "Runtime.executionContextsCleared", "Runtime.bindingCalled":
      media.handle(op, args)
    case "Page.barcPopup":
      handlePopup(args)
    case "Page.fileChooserOpened":
      if let node = args["backendNodeId"] as? Int {
        chooser = FileRequest(
          node: node, many: args["mode"] as? String == "selectMultiple", address: url)
      }
    case "Page.frameStartedLoading":
      LaunchClock.tick("loading")
      documentOffset = .zero
      replay=nil
      boosts.invalidate(self)
      if !blockedWindows.isEmpty {blockedWindows.removeAll()}
      reopenedWindows.removeAll()
      documentRevision=UUID()
      lastActivity = UUID()
      hover.reset()
      chooser = nil
      loading = true
    case "Page.loadEventFired", "Page.navigatedWithinDocument":
      LaunchClock.tick("loaded")
      if op=="Page.navigatedWithinDocument" {documentRevision=UUID()}
      hover.reset()
      firstPaint()
      refresh()
    case "Page.frameStoppedLoading":
      loading = false
    case "Page.javascriptDialogOpening":
      let reply: (Bool, String) -> Void = { [weak self] ok, text in
        self?.command("dialog", ["x": ok ? 1 : 0, "text": text])
      }
      if let onDialog, visible { onDialog(args, reply) } else { reply(false, "") }
    case "Inspector.targetCrashed": fail(["error": "The page stopped responding."])
    default: break
    }
  }
  func refresh() {
    command("history") { [weak self] r in
      guard let self, let entries = r["entries"] as? [Object], let i = r["currentIndex"] as? Int,
        entries.indices.contains(i), let u = entries[i]["url"] as? String,
        ["http", "https"].contains(URL(string: u)?.scheme) || (self.adopted && u=="about:blank")
      else { return }
      if let record=self.toRestore {
        self.toRestore=nil
        if u==record.current {
          self.replay=record
          let current=self.documentRevision
          self.command("restoreHistory",["x":record.index,"values":record.entries]) { [weak self] answer in
            guard let self,!self.closed,self.documentRevision==current else {return}
            if answer["error"]==nil && (record.top>=100 || abs(record.left)>=100) {
              self.eval("scrollTo(\(record.left),\(record.top<100 ? 0:record.top));true") { [weak self] _ in
                if let self,!self.closed,self.documentRevision==current {self.refresh()}
              }
            } else {self.refresh()}
          }
          return
        }
      }
      self.journey=PageJourney(entries:entries,at:i)
      if let pending=self.replay,pending.current==u {self.documentOffset=CGPoint(x:pending.left,y:pending.top)}
      self.replay=nil
      self.canBack = i > 0 && entries[i - 1]["url"] as? String != "about:blank"
      self.canNext = i + 1 < entries.count
      self.openedFile=nil
      self.url = u
      self.findState.didLoad(self, url:u)
      if !self.articleOnly {self.reading.probe()}
      self.loading = false
      let stamp=self.documentRevision
      self.eval(#"[document.title,!!document.querySelector('link[rel~="icon" i][href],link[rel="apple-touch-icon" i][href]')]"#) { [weak self] value in
        guard let self,!self.closed,self.url==u,self.documentRevision==stamp else {return}
        let metadata=value as? [Any]
        self.declaresIcon=metadata?.count==2 && metadata?[1] as? Bool==true
        let name=metadata?.first as? String ?? ""
        self.title=name.isEmpty ? URL(string:u)?.host ?? u:String(name.prefix(2048))
        self.onLoad?(u, self.title)
      }
    }
  }
  func navigate(_ address: String) {
    openedFile=nil
    localMarkup=nil
    hover.reset()
    url = address
    if session.isEmpty { return }
    initial = false
    loading = true
    failure = ""
    LaunchClock.tick("navigate")
    command("go", ["text": address]) { [weak self] r in
      if r["error"] != nil || !(r["errorText"] as? String ?? "").isEmpty { self?.fail(r) }
    }
  }
  func history(_ delta: Int) {
    command("history") { [weak self] r in
      guard let list = r["entries"] as? [Object], let i = r["currentIndex"] as? Int,
        list.indices.contains(i + delta), let id = list[i + delta]["id"] as? Int,
        list[i + delta]["url"] as? String != "about:blank"
      else { return }
      self?.command("jump", ["x": id])
    }
  }
  func setVisible(_ new: Bool, space: Bool = false) {
    if visible != new {
      hiddenAt = new ? nil : Date()
      lastActivity = UUID()
    }
    visible = new
    if !new { hover.reset() }
    media.show(new,space:space)
    stream()
    if !articleOnly {
      reading.document?.setVisible(new,space:space)
      if new && !loading {reading.probe()}
    }
  }
  private func stream(awaitLoad:Bool=false) {
    guard canDraw, !session.isEmpty, visible != streaming else { return }
    streaming = visible
    if visible {
      if !awaitLoad {command("layout")}
      restorePreview()
      startCast(awaitLoad:awaitLoad)
      if lastFrame != nil {reconcile()}
    } else {
      parkedBase=nil
      if frames.sequence>0,let image=frames.image,image===lastFrame {
        parkedBase=("\(castGeneration):\(frames.sequence)",image.width,image.height)
      }
      frames.reset()
      command("pause",["x":parkedBase==nil ? 0:1])
      deferThumbnail()
    }
  }
  private func startCast(awaitLoad:Bool=false) {
    castGeneration=castGeneration==Int(UInt32.max) ? 1:castGeneration+1
    #if BARC_PAINT_TEST
    if fixture && (CommandLine.arguments.contains("--cold-cast") || CommandLine.arguments.contains("--previous-surfaces")) {
      parkedBase=nil
    }
    #endif
    var token=""
    if let parkedBase,let image=lastFrame,parkedBase.width==image.width,parkedBase.height==image.height {
      token=parkedBase.stamp
      frames.reset(resuming:image)
    } else {frames.reset()}
    parkedBase=nil
    #if BARC_PAINT_TEST
    PaintClock.tick("stream")
    #endif
    var direct=frames.lastFullBytes>0 && frames.lastFullBytes<=512*1024
    #if BARC_PAINT_TEST
    if fixture && CommandLine.arguments.contains("--patch-cast") {direct=false}
    #endif
    command("stream",["x":castGeneration,"y":direct ? 1:0,"text":token,"count":awaitLoad ? 1:0])
  }
  // The tab switcher displays a small preview. Preserve the last image
  // through fast switches and transitions, then release the full bitmap.
  private static let thumbnailQueue=DispatchQueue(label:"Barc.previews",qos:.utility)
  private func restorePreview() {
    guard let saved=parkedFrame else {return}
    parkedFrame=nil
    // Unpack ordinary windows before SwiftUI draws the new selection.
    // Larger screens decode asynchronously to cap main-thread work.
    if saved.quick {
      if let image=saved.unpack() {
        lastFrame=image
        for view in hosts.allObjects {view.show(image)}
      }
      return
    }
    let stamp=lastActivity,serial=frameSerial
    DispatchQueue.global(qos:.userInitiated).async { [weak self] in
      guard let image=saved.unpack() else {return}
      DispatchQueue.main.async {
        guard let self,!self.closed,self.visible,self.lastActivity==stamp,self.frameSerial==serial else {return}
        self.lastFrame=image
        for view in self.hosts.allObjects {view.show(image)}
      }
    }
  }
  private func deferThumbnail() {
    refreshWork?.cancel()
    #if BARC_PAINT_TEST
    if fixture && CommandLine.arguments.contains("--previous-surfaces") {return}
    #endif
    let stamp=lastActivity
    DispatchQueue.main.asyncAfter(deadline:.now()+0.5) { [weak self] in
      guard let self,!self.visible,!self.closed,self.lastActivity==stamp,
        let image=self.lastFrame,max(image.width,image.height)>420 else {return}
      Self.thumbnailQueue.async { [weak self] in
        let small=Frames.preview(image)
        #if BARC_PAINT_TEST
        let saved=fixture && CommandLine.arguments.contains("--thumbnail-only") ? nil:ParkedFrame(image)
        #else
        let saved=ParkedFrame(image)
        #endif
        DispatchQueue.main.async { [weak self] in
          guard let self,!self.visible,!self.closed,self.lastActivity==stamp else {return}
          if let small {self.lastFrame=small;self.parkedFrame=saved}
        }
      }
    }
  }
  func resize(_ size: CGSize? = nil, _ density: Double? = nil) {
    if let size, size.width > 10, size.height > 10 { dimensions = size }
    if let density { scale = density }
    if session.isEmpty { return }
    let w = max(1, Int(dimensions.width / factor))
    let h = max(1, Int(dimensions.height / factor))
    let d = min(2.0, scale) * factor
    let key = "\(w)x\(h)@\(d)"
    if key == lastSize { return }
    lastSize = key
    #if BARC_LAUNCH_TEST
    LaunchClock.tick("viewport-"+key)
    #endif
    media.layout()
    command("size", ["x": w, "y": h, "scale": d])
    if canDraw && visible { command("layout"); reconcile() }
  }
  func close(destroyed:Bool=false) {
    if closed { return }
    inspector.close()
    picker.session?.endTools()
    if !articleOnly {reading.reset()}
    closed = true
    editing.invalidate()
    refreshWork?.cancel()
    frames.reset()
    lastFrame=nil
    parkedFrame=nil
    hover.reset()
    media.reset()
    if !session.isEmpty { engine.events.removeValue(forKey: session) }
    if !destroyed && !target.isEmpty { engine.send("close", ["text": target]) }
  }
  // Leave ordinary event dispatch and default prevention to the web page.
  // The host consumes at most one request after its own button release.
  static let navigation = """
    (() => {
      let request;
      Object.defineProperty(window,'__barcReadClick',{value:()=>{
        const previous=request; request=null; return previous||null;
      }});
      window.addEventListener('mousedown',e=>{if(e.isTrusted)request=null},true);
      window.addEventListener('click',e=>{
        if(!e.isTrusted || e.defaultPrevented || e.button!==0 || e.ctrlKey) return;
        const a=e.composedPath?.().find(n=>n?.matches?.('a[href],area[href]'))||e.target?.closest?.('a[href],area[href]');
        if(!a || a.hasAttribute('download')) return;
        if(/^(barc|cra)-easel:/i.test(a.href)||a.href.startsWith('https://crabrowser.app/easel#')) {
          e.preventDefault();
          if(a.href.length<=400000)request=['easel',a.href,0,0,0,0];
          return;
        }
        if(/^(barc|cra)-boost:/i.test(a.href)||a.href.startsWith('https://crabrowser.app/boost#')) {
          e.preventDefault();
          if(a.href.length<=65600)request=['boost',a.href,0,0,0,0];
          return;
        }
        if(!/^https?:/.test(a.href)) return;
        const blank=a.target?.toLowerCase()==='_blank';
        if(e.metaKey||e.altKey||e.shiftKey||blank||
           (window.__barcPinned && location.hostname!==new URL(a.href).hostname)) {
          e.preventDefault();
          const b=a.getBoundingClientRect();
          request=[blank?'newTarget':'normal',a.href,b.left,b.top,b.width,b.height];
        }
      });
    })();
    """
}
