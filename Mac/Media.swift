import AppKit
import AVFoundation
import AVKit
import UniformTypeIdentifiers

final class MediaClip: ObservableObject, Identifiable {
  private(set) var sizeInPixels = CGSize.zero
  private(set) var duration = 0.0
  private(set) var hasSound = false
  private(set) var lastPlayed = 0.0
  @Published private(set) var clock = 0.0
  @Published var caption = ""
  @Published var artist = ""
  @Published var artwork: NSImage?
  @Published var card = false
  @Published var floating = false
  var dismissed = false
  private var endJob: DispatchWorkItem?
  var isVideo: Bool { sizeInPixels.width > 0 && sizeInPixels.height > 0 }
  var title: String {
    let raw = caption.isEmpty ? (deck?.page?.title ?? "") : caption
    return String(raw.drop(while: { "▶︎▶▷ ⏵".contains($0) }))
  }
  var host: String { deck?.page.flatMap { URL(string:$0.url)?.host } ?? "" }
  var audible: Bool { hasSound && !muted && level > 0 && deck?.tabMuted == false && deck?.authorized(id) == true }
  var volumeLevel: Double { Double(level) }
  weak var deck: MediaDeck?
  let id: Int
  var size = 0
  private var bytes = Data()
  private var file: MediaBytes?
  private(set) var player: AVPlayer?
  private var output: AVPlayerItemVideoOutput?
  private var view: MediaView?
  private var mask:MediaMask?
  var frameOnPage:CGRect? {attached ? (mask?.frame ?? view?.frame):nil}
  private var observations = [NSKeyValueObservation]()
  private var token: Any?
  private var ended: NSObjectProtocol?
  private var pendingSeek: Double?
  private(set) var wantsPlay = false
  private var playbackTurn:UInt64=0
  private var loop = false, muted = false, controls = false
  private var box = CGRect.zero
  private var fit = ""
  private var speed: Float = 1, level: Float = 1
  private var complete = false, ready = false
  @Published private(set) var playing = false
  var attached: Bool { view?.superview != nil && view?.isHidden == false }
  var silent: Bool { player?.isMuted != false || player?.volume == 0 }
  private var canPlay: Bool { muted || level == 0 || deck?.authorized(id) == true }
  init(_ deck: MediaDeck, _ id: Int) { self.deck = deck; self.id = id }
  func append(_ chunk: Data) -> Bool {
    guard file == nil, chunk.count <= size - bytes.count else { return false }
    bytes.append(chunk)
    return true
  }
  func load() -> Bool {
    guard bytes.count == size, file == nil, let resource = MediaBytes(bytes) else { return false }
    bytes = Data()
    file = resource
    let asset = resource.asset()
    let item = AVPlayerItem(asset:asset)
    Task { @MainActor [weak self] in
      self?.hasSound = (try? await asset.loadTracks(withMediaType:.audio).isEmpty) == false
    }
    if fixture && (resource.content == .mpeg4Movie || resource.content == .quickTimeMovie) {
      let pixels = AVPlayerItemVideoOutput(pixelBufferAttributes:[
        kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA
      ])
      item.add(pixels)
      output = pixels
    }
    let player = AVPlayer(playerItem:item)
    self.player = player
    player.allowsExternalPlayback = false
    player.preventsDisplaySleepDuringVideoPlayback = !fixture
    volume()
    layout()
    observations = [
      item.observe(\.status,options:[.initial,.new]) { [weak self] _,_ in
        DispatchQueue.main.async { self?.status() }
      },
      player.observe(\.timeControlStatus,options:[.new]) { [weak self] _,_ in
        DispatchQueue.main.async { self?.timeControl() }
      },
      player.observe(\.isMuted,options:[.new]) { [weak self] _,_ in
        DispatchQueue.main.async {
          if let self, self.deck?.tabMuted == true || self.deck?.authorized(self.id) == false || fixture {
            self.volume()
          }
        }
      }
    ]
    token = player.addPeriodicTimeObserver(forInterval:CMTime(value:1,timescale:5),queue:.main) {
      [weak self] time in
      guard let self, self.ready, !self.complete, time.seconds.isFinite else { return }
      self.clock = time.seconds
      self.deck?.signal(self.id,"time",time.seconds)
    }
    ended = NotificationCenter.default.addObserver(forName:AVPlayerItem.didPlayToEndTimeNotification,
      object:item,queue:.main) { [weak self] _ in self?.end() }
    return true
  }
  private func status() {
    guard let item = player?.currentItem, !ready else { return }
    switch item.status {
    case .failed:
      if fixture { fputs("MEDIA failed \(String(describing:item.error))\n",stderr) }
      deck?.signal(id,"error")
    case .readyToPlay:
      let duration = item.duration.seconds, size = item.presentationSize
      guard duration.isFinite && duration > 0 else { deck?.signal(id,"error"); return }
      ready = true
      self.duration = duration
      sizeInPixels = size
      deck?.signal(id,"ready",["duration":duration,"width":size.width,"height":size.height])
      if let time = pendingSeek { seek(time) }
      if wantsPlay { play() }
    default: break
    }
  }
  private func timeControl() {
    guard ready, let player else { return }
    playbackTurn &+= 1
    switch player.timeControlStatus {
    case .playing:
      complete = false
      setPlaying(true)
    case .paused:
      // AVPlayer pauses at the loop boundary before it posts the end
      // notification. Do not expose a spurious DOM pause or flash the
      // sidebar indicator. An explicit pause always clears wantsPlay.
      if loop && wantsPlay && playing {
        let turn=playbackTurn
        DispatchQueue.main.asyncAfter(deadline:.now()+0.15) { [weak self] in
          guard let self,playbackTurn==turn,let player=self.player,player.timeControlStatus == .paused else {return}
          wantsPlay=false
          setPlaying(false)
        }
      } else {
        if playing && !loop {wantsPlay=false}
        setPlaying(false)
      }
    default: break
    }
  }
  private func setPlaying(_ value: Bool) {
    guard playing != value else { return }
    playing = value
    if value {
      dismissed = false
      lastPlayed = ProcessInfo.processInfo.systemUptime
      endJob?.cancel()
    }
    deck?.signal(id,value ? "play" : "pause")
    deck?.changed()
  }
  func skip(_ jump: Double) { seek(min(duration,max(0,clock+jump))) }
  func userPlay() { deck?.activatePlayer(id); if playing { pause() } else { play() } }
  func userVolume(_ value: Double) {
    guard (0...1).contains(value) else { return }
    deck?.activate()
    level = Float(value)
    muted = value == 0
    volume()
    deck?.signal(id,"volume",value)
    objectWillChange.send()
  }
  func returnHome() {
    let store = deck?.owner?()
    let tab = deck?.page?.tabID
    FloatingPlayer.shared.dismiss(self)
    guard let store, let tab else { return }
    store.dismiss()
    store.send("choose",tab)
    if !fixture { store.window?.makeKeyAndOrderFront(nil) }
  }
  func dismissCard() {
    dismissed = true
    card = false
    pause()
    deck?.changed()
  }
  func volume() {
    guard let player else { return }
    let silent = fixture || muted || deck?.tabMuted == true || deck?.authorized(id) != true
    if player.isMuted != silent { player.isMuted = silent }
    if player.volume != level { player.volume = level }
    deck?.soundChanged()
  }
  func configure(_ msg: Object) {
    if let value = msg["muted"] as? Bool { muted = value }
    if let value = msg["loop"] as? Bool { loop = value }
    if let value = msg["volume"] as? Double, (0...1).contains(value) { level = Float(value) }
    if let value = msg["rate"] as? Double, (0.25...4).contains(value), speed != Float(value) {
      speed = Float(value)
      if playing { player?.rate = speed }
    }
    volume()
  }
  func play() {
    playbackTurn &+= 1
    guard canPlay else { wantsPlay = false; deck?.signal(id,"blocked"); return }
    wantsPlay = true
    guard ready else { return }
    if complete { seek(0) }
    if playing { deck?.signal(id,"play") }
    volume()
    player?.rate = speed
  }
  func pause() {
    playbackTurn &+= 1
    wantsPlay = false
    player?.pause()
    setPlaying(false)
  }
  func seek(_ time: Double) {
    guard ready else { pendingSeek = time; return }
    pendingSeek = nil
    complete = false
    player?.seek(to:CMTime(seconds:time,preferredTimescale:600),toleranceBefore:.zero,toleranceAfter:.zero) {
      [weak self] ok in
      if ok { DispatchQueue.main.async {
        guard let self, let current = self.player?.currentTime().seconds, current.isFinite else { return }
        self.clock = current
        self.deck?.signal(self.id,"seeked",current)
      } }
    }
  }
  private func end() {
    complete = true
    // An end notification can arrive just after an explicit pause.
    if loop && wantsPlay {
      play()
    } else {
      wantsPlay = false
      setPlaying(false)
      clock = duration
      deck?.signal(id,"end")
      let job = DispatchWorkItem { [weak self] in
        if let self, self.complete { self.card = false; self.deck?.changed() }
      }
      endJob = job
      DispatchQueue.main.asyncAfter(deadline:.now()+2.5,execute:job)
    }
  }
  func position(_ msg: Object) {
    guard let r = msg["box"] as? [Double], r.count == 4, r.allSatisfy({ abs($0) < 1_000_000 }),
      (0...16384).contains(r[2]), (0...16384).contains(r[3]) else { return }
    controls = msg["controls"] as? Bool ?? false
    fit = msg["fit"] as? String ?? ""
    box = CGRect(x:r[0],y:r[1],width:r[2],height:r[3])
    deck?.measure(id)
    layout()
  }
  func layout() {
    if floating { view?.player = nil }
    guard !floating, let player, let deck, deck.visible, let page = deck.page, let host = page.surface,
      !box.isEmpty,let frames=deck.frameMap.placement(id,box) else { view?.isHidden = true; return }
    let scale = page.factor
    let transform=CGAffineTransform(scaleX:scale,y:scale)
    var rect=frames.frame.applying(transform).integral
    let area=frames.mask.applying(transform).integral
    guard area.intersects(host.bounds) else { view?.isHidden = true; return }
    let panel: MediaView
    if let view { panel = view }
    else {
      panel = MediaView(frame:rect)
      panel.deck = deck
      panel.key=id
      panel.player = player
      panel.showsFullScreenToggleButton = true
      panel.allowsPictureInPicturePlayback = false
      panel.allowsMagnification = true
      view = panel
    }
    if panel.player !== player { panel.player = player }
    if id>>32 != 0 {
      let slice=mask ?? MediaMask(frame:area)
      mask=slice
      if slice.superview !== host {host.addSubview(slice)}
      if slice.frame != area {slice.frame=area}
      if panel.superview !== slice {slice.addSubview(panel)}
      rect=rect.offsetBy(dx:-area.minX,dy:-area.minY)
    } else if panel.superview !== host { host.addSubview(panel) }
    if panel.frame != rect { panel.frame = rect }
    let style: AVPlayerViewControlsStyle = controls ? .inline : .none
    if panel.controlsStyle != style { panel.controlsStyle = style }
    let gravity: AVLayerVideoGravity = fit == "cover" ? .resizeAspectFill :
      (fit == "fill" ? .resize : .resizeAspect)
    if panel.videoGravity != gravity { panel.videoGravity = gravity }
    panel.isHidden = false
  }
  func detach(_ host: Surface) {
    if mask?.superview === host {mask?.removeFromSuperview()}
    if view?.superview === host { view?.removeFromSuperview() }
  }
  func decodedSize() -> CGSize? {
    guard fixture, let output else { return nil }
    let stamp = output.itemTime(forHostTime:CACurrentMediaTime())
    guard let frame = output.copyPixelBuffer(forItemTime:stamp,itemTimeForDisplay:nil) else { return nil }
    CVPixelBufferLockBaseAddress(frame,.readOnly)
    defer { CVPixelBufferUnlockBaseAddress(frame,.readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(frame) else { return nil }
    let w = CVPixelBufferGetWidth(frame), h = CVPixelBufferGetHeight(frame)
    let row = base.assumingMemoryBound(to:UInt8.self)
    var colors = Set<UInt8>()
    for x in stride(from:0,to:w,by:3) { colors.insert(row[x*4+1]) }
    return colors.count > 3 ? CGSize(width:w,height:h) : nil
  }
  func stop() {
    endJob?.cancel()
    if floating { FloatingPlayer.shared.dismiss(self) }
    observations.removeAll()
    if let token { player?.removeTimeObserver(token); self.token = nil }
    if let ended { NotificationCenter.default.removeObserver(ended); self.ended = nil }
    view?.player = nil
    view?.removeFromSuperview()
    view = nil
    mask?.removeFromSuperview()
    mask=nil
    player?.pause()
    player?.replaceCurrentItem(with:nil)
    player = nil
    file = nil
    output = nil
    deck = nil
  }
}

// Only self-contained, already-fetched files enter AVFoundation. The loader
// owns one immutable resource. It has no network or filesystem fallback.
private final class MediaBytes: NSObject, AVAssetResourceLoaderDelegate {
  let data: Data
  let url: URL
  let content: UTType
  init?(_ input: Data) {
    guard input.count >= 12 else { return nil }
    if input[4..<8] == Data("ftyp".utf8) {
      switch String(decoding: input[8...11], as: UTF8.self) {
      case "M4A ", "M4B ": content = .mpeg4Audio
      case "qt  ": content = .quickTimeMovie
      case "isom", "iso2", "iso4", "iso5", "iso6", "avc1", "mp41", "mp42", "M4V ", "dash":
        content = .mpeg4Movie
      default: return nil
      }
    } else if input.starts(with: "RIFF".utf8) && input[8..<12] == Data("WAVE".utf8) {
      content = .wav
    } else if input.starts(with: "ID3".utf8) || (input[0] == 0xff && (input[1] & 0xe6) == 0xe2) {
      content = .mp3
    } else { return nil }
    guard let ext = content.preferredFilenameExtension,
      let address = URL(string:"barc-media://player/\(UUID().uuidString).\(ext)") else { return nil }
    data = input
    url = address
  }
  func resourceLoader(_ loader: AVAssetResourceLoader,
    shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool
  {
    guard request.request.url == url else {
      request.finishLoading(with:NSError(domain:NSURLErrorDomain,code:NSURLErrorUnsupportedURL))
      return true
    }
    if let info = request.contentInformationRequest {
      info.contentType = content.identifier
      info.contentLength = Int64(data.count)
      info.isByteRangeAccessSupported = true
    }
    if let read = request.dataRequest {
      let offset = max(read.requestedOffset, read.currentOffset)
      guard read.requestedOffset >= 0, offset <= data.count, read.requestedLength >= 0 else {
        request.finishLoading(with:NSError(domain:NSURLErrorDomain,code:NSURLErrorCannotDecodeRawData))
        return true
      }
      let i = Int(offset)
      let count = read.requestsAllDataToEndOfResource ? data.count - i :
        min(data.count - i, max(0, read.requestedLength - Int(offset - read.requestedOffset)))
      if count > 0 { read.respond(with: data.subdata(in:i..<(i+count))) }
    }
    request.finishLoading()
    return true
  }
  func asset() -> AVURLAsset {
    let asset = AVURLAsset(url:url,options:[
      AVURLAssetReferenceRestrictionsKey:NSNumber(value:AVAssetReferenceRestrictions.forbidAll.rawValue)
    ])
    asset.resourceLoader.setDelegate(self,queue:DispatchQueue(label:"Barc.media.bytes"))
    return asset
  }
}

private final class MediaView: AVPlayerView {
  weak var deck: MediaDeck?
  var key=0
  override func hitTest(_ point: NSPoint) -> NSView? {
    guard controlsStyle != .none else { return nil }
    let hit = super.hitTest(point)
    if hit != nil && NSApp.currentEvent?.type == .leftMouseDown { deck?.activatePlayer(key) }
    return hit
  }
}

final class MediaDeck {
  static let bootstrap: String = {
    guard let url = Bundle.main.url(forResource:"Bootstrap",withExtension:"js") else { return "" }
    return (try? String(contentsOf:url,encoding:.utf8)) ?? ""
  }()
  private var enabled = false
  let frameMap=MediaFrames()
  lazy var graph=AudioGraph(self)
  lazy var peers=PeerService(self)
  private var currentAddress=""
  static let bridge: String = {
    guard let url = Bundle.main.url(forResource:"Media",withExtension:"js") else { return "" }
    return (try? String(contentsOf:url,encoding:.utf8)) ?? ""
  }()
  private(set) weak var page: Page?
  private var clips = [Int:MediaClip]()
  var owner: (() -> Store?)?
  var primary: MediaClip? {
    clips.values.filter { $0.duration > 0 }.max { a,b in
      let aRank = a.floating ? 3 : (a.card || a.duration > 5 ? 2 : 1)
      let bRank = b.floating ? 3 : (b.card || b.duration > 5 ? 2 : 1)
      return (aRank,a.lastPlayed) < (bRank,b.lastPlayed)
    }
  }
  var video: MediaClip? { clips.values.filter(\.isVideo).max { $0.lastPlayed < $1.lastPlayed } }
  private var minimized = false
  private var frame = ""
  private(set) var context = 0
  private(set) var visible = false
  private(set) var activated = false
  var tabMuted = false { didSet { if tabMuted != oldValue { volume() } } }
  var count: Int { clips.count }
  var embedded:[MediaClip] {clips.values.filter{$0.id>>32 != 0}}
  var active: Bool { graph.playing || clips.values.contains { $0.playing } }
  var requested:Bool {graph.playing || clips.values.contains{$0.playing || $0.wantsPlay}}
  var audible: Bool { graph.audible || clips.values.contains { $0.playing && $0.audible } }
  private var lastSound=false
  func soundChanged() {
    guard audible != lastSound else {return}
    lastSound=audible
    page?.audibleAt=Date()
  }
  var attached: Bool { clips.values.contains { $0.attached } }
  var silent: Bool { clips.values.allSatisfy { $0.silent } }
  var decodedSize: CGSize { clips.values.compactMap { $0.decodedSize() }.first ?? .zero }
  init(_ page: Page) { self.page = page }
  func authorized(_ id:Int)->Bool {
    id>>32==0 ? activated:frameMap.children[id>>32]?.activated==true
  }
  func activatePlayer(_ key:Int) {
    if let child=frameMap.children[key>>32] {
      child.activated=true
      volume()
    } else if key>>32==0 {activate()}
  }
  func activate(at point:CGPoint) {
    let matches=frameMap.children.values.filter{$0.region.contains(point)}
    if matches.count==1 {matches[0].activated=true;volume()}
    activate()
  }
  func measure(_ key:Int) {
    if let page,visible {frameMap.children[key>>32]?.measure(page)}
  }
  func measureFrames() {
    guard !frameMap.children.isEmpty,visible,let page else {return}
    for id in Set(clips.keys.map{$0>>32}) where id>0 {
      frameMap.children[id]?.measure(page)
    }
  }
  func activate() {
    guard !activated else { return }
    activated = true
    volume()
  }
  func pauseAll(closePlayer:Bool) {
    graph.pauseAll()
    let sources=Set(clips.values.filter{$0.playing || $0.wantsPlay}.map{frameMap.realm($0.id,root:context)})
    for id in sources where id>0 {
      page?.command("signal",["text":"window.__barcPauseSession?.()","x":id])
    }
    for clip in Array(clips.values) {
      if closePlayer && clip.floating {FloatingPlayer.shared.dismiss(clip)}
      if clip.playing || clip.wantsPlay {clip.pause()}
    }
  }
  func volume() { graph.sync();for clip in clips.values { clip.volume() } }
  func layout() { for clip in clips.values { clip.layout() } }
  func detach(_ view: Surface) { for clip in clips.values { clip.detach(view) } }
  func show(_ value: Bool, space: Bool = false) {
    guard value != visible else { return }
    visible = value
    if visible {measureFrames()}
    follow(leave:!value,space:space,reenter:value)
    layout()
  }
  func minimize(_ value:Bool) {
    guard minimized != value else { return }
    minimized = value
    follow(leave:value,space:false,reenter:!value)
  }
  private func follow(leave:Bool,space:Bool,reenter:Bool) {
    let prefs = owner?()?.state
    for clip in clips.values {
      let next = barc_playback(visible && !minimized, clip.playing, clip.audible, clip.isVideo,
        clip.duration > 5 && !clip.dismissed, clip.card, clip.floating, leave,
        prefs?.flag("autoPiP",true) == true, space, prefs?.flag("spacePiP") == true)
      switch next {
      case 1: clip.card = true
      case 2: FloatingPlayer.shared.present(clip)
      case 3: break
      default:
        clip.card = false
        if reenter && clip.floating { FloatingPlayer.shared.dismiss(clip) }
      }
    }
    if !clips.isEmpty { page?.onPlayback?() }
  }
  func signal(_ id:Int, _ event:String, _ extra:Any = NSNull()) {
    let target=frameMap.realm(id,root:context)
    guard target>0,target==context || frameMap.children[target] != nil,clips[id] != nil || event=="error",
      let data=try? JSONSerialization.data(withJSONObject:[frameMap.local(id),event,extra]) else {return}
    page?.command("signal",["text":"window.__barcMedia?.(...\(String(decoding:data,as:UTF8.self)))","x":target])
  }
  func changed() {
    guard let page else { return }
    if page.isPlaying != active { page.isPlaying = active }
    soundChanged()
    follow(leave:false,space:false,reenter:false)
    if clips.isEmpty { page.onPlayback?() }
  }
  func reset() {
    graph.stop()
    peers.stop()
    context = 0
    frameMap.children.removeAll()
    enabled = false
    activated = false
    for clip in clips.values { clip.stop() }
    clips.removeAll()
    changed()
  }
  private func discard(_ id: Int, error: Bool = false) {
    clips.removeValue(forKey:id)?.stop()
    if error { signal(id,"error") }
    changed()
  }
  private func retire(_ frame:String) {
    for (source,child) in frameMap.children where child.frame==frame {
      frameMap.children[source]=nil
      graph.stop(source)
      peers.stop(source)
      for id in Array(clips.keys) where id>>32==source {discard(id)}
    }
  }
  func handle(_ op:String, _ args:Object) {
    switch op {
    case "Page.frameNavigated":
      guard let f = args["frame"] as? Object, f["parentId"] == nil, let id = f["id"] as? String else { return }
      reset()
      currentAddress=f["url"] as? String ?? ""
      frame = id
    case "Runtime.executionContextCreated":
      guard let c=args["context"] as? Object,let aux=c["auxData"] as? Object,
            !frame.isEmpty,aux["isDefault"] as? Bool==true,let document=aux["frameId"] as? String,
            let id=c["id"] as? Int else {return}
      if document==frame {
        if context != id {reset();context=id;peers.navigate(currentAddress)}
      } else if id != context,frameMap.children[id]==nil {
        retire(document)
        frameMap.add(id,frame:document)
      }
    case "Page.frameDetached":
      if let name=args["frameId"] as? String {retire(name)}
    case "Runtime.executionContextDestroyed":
      if let source=args["executionContextId"] as? Int {
        if source==context {reset()}
        else if let child=frameMap.children[source] {retire(child.frame)}
      }
    case "Runtime.executionContextsCleared": reset()
    case "Runtime.bindingCalled":
      guard context>0,let source=args["executionContextId"] as? Int,
            source==context || frameMap.children[source] != nil,
            args["name"] as? String == "__barcNative", let raw = args["payload"] as? String,
            raw.utf8.count <= 66000,
            let msg = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? Object,
            let action = msg["op"] as? String
      else {return}
      if action=="media" {
        if source==context {
          if enabled {return}
          enabled=true
        } else if let child=frameMap.children[source] {
          if child.enabled {return}
          child.enabled=true
          if let page {child.measure(page)}
        }
        page?.command("signal",["text":Self.bridge,"x":source])
        return
      }
      guard let local=msg["id"] as? Int,(1...Int(Int32.max)).contains(local) else {return}
      let id=frameMap.key(local,source:source,root:context)
      if action=="audio" {graph.handle(msg,id:id);return}
      if action=="peer" {peers.handle(raw,msg,source:source,id:local);return}
      if fixture && CommandLine.arguments.contains("--trace") && action != "data" {
        fputs("MEDIA \(source) \(local) \(action)\n",stderr)
      }
      if action == "new" {
        guard clips.count < 12, clips[id] == nil else { signal(id,"error"); return }
        clips[id] = MediaClip(self,id)
        return
      }
      guard let clip = clips[id] else { return }
      switch action {
      case "drop": discard(id)
      case "start":
        guard let n = msg["length"] as? Int, n > 0, clip.size == 0,
          n <= 32 * 1024 * 1024 - clips.values.reduce(0,{ $0+$1.size }) else {
          discard(id,error:true); return
        }
        clip.size = n
      case "data":
        guard let encoded = msg["bytes"] as? String, let bytes = Data(base64Encoded:encoded),
          !bytes.isEmpty, clip.append(bytes) else { discard(id,error:true); return }
      case "finish":
        if !clip.load() { discard(id,error:true) }
      case "settings": clip.configure(msg)
      case "metadata":
        clip.caption = String((msg["title"] as? String ?? "").prefix(512))
        clip.artist = String((msg["artist"] as? String ?? "").prefix(512))
      case "art":
        if let raw = msg["bytes"] as? String, let data = Data(base64Encoded:raw),
           let image = NSImage(data:data), image.size.width > 0 && image.size.width <= 4096,
           image.size.height > 0 && image.size.height <= 4096 { clip.artwork = image }
      case "float":
        if authorized(id) && visible && clip.isVideo { FloatingPlayer.shared.present(clip) }
        else { signal(id,"pipBlocked") }
      case "dock": FloatingPlayer.shared.dismiss(clip)
      case "box": clip.position(msg)
      case "play": clip.play()
      case "pause": clip.pause()
      case "seek":
        if let time = msg["time"] as? Double, time.isFinite && (0...864000).contains(time) {
          clip.seek(time)
        }
      default: break
      }
    default: break
    }
  }
  deinit { for clip in clips.values { clip.stop() } }
}
