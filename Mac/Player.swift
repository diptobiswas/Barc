import AVFoundation
import AppKit
import SwiftUI

// One non-activating panel for the whole application. The same AVPlayer moves
// between this surface and the normal tab, keeping its clock and play state.
private final class MoviePanel: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
  override func performClose(_ sender:Any?) { FloatingPlayer.shared.close() }
}

final class FloatingPlayer: NSObject, NSWindowDelegate {
  static let shared = FloatingPlayer()
  private(set) weak var clip: MediaClip?
  private(set) var panel: NSPanel?
  private var lastOrigin: NSPoint?
  private var width: CGFloat = 356
  private var keys: Any?
  private var routed = false
  private var resizing = false
  func present(_ clip: MediaClip) {
    guard clip.isVideo, clip.player != nil else { return }
    if self.clip === clip { clip.deck?.signal(clip.id,"entered"); return }
    if let prior = self.clip { dismiss(prior) }
    let area = clip.deck?.owner?()?.window?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ??
      NSRect(x:0,y:0,width:1280,height:800)
    let aspect = clip.sizeInPixels.width / clip.sizeInPixels.height
    let size = constrained(width,aspect:aspect,area:area)
    let origin = lastOrigin ?? NSPoint(x:area.maxX-size.width-14,y:area.maxY-size.height-14)
    let w = MoviePanel(contentRect:Self.fit(origin,size,area),styleMask:[.nonactivatingPanel,.borderless,.resizable],
                       backing:.buffered,defer:false)
    w.title = "Picture in Picture"
    w.isReleasedWhenClosed = false
    w.isMovableByWindowBackground = true
    w.isOpaque = false
    w.backgroundColor = .clear
    w.hasShadow = true
    w.level = .floating
    w.hidesOnDeactivate = false
    w.isFloatingPanel = true
    w.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
    w.contentAspectRatio = size
    w.minSize = constrained(170,aspect:aspect,area:area)
    w.maxSize = constrained(area.width,aspect:aspect,area:area)
    self.clip = clip
    panel = w
    clip.floating = true
    clip.card = false
    clip.layout()
    w.contentView = NSHostingView(rootView:FloatingMovie(clip:clip))
    w.delegate = self
    if !fixture {
      w.orderFrontRegardless()
      keys = NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown,.keyDown]) { [weak self] e in
        guard let self else { return e }
        if e.type != .keyDown { self.routed = e.window === self.panel; return e }
        if self.routed, e.modifierFlags.intersection([.command,.option,.control]).isEmpty,
           self.playbackKey(e.keyCode) { return nil }
        return e
      }
    } else { w.contentView?.layoutSubtreeIfNeeded() }
    clip.deck?.signal(clip.id,"entered")
    clip.deck?.page?.onPlayback?()
  }
  func playbackKey(_ code: UInt16) -> Bool {
    guard let clip else { return false }
    switch code {
    case 49: clip.userPlay()
    case 123: clip.skip(-15)
    case 124: clip.skip(15)
    case 125: clip.userVolume(max(0,clip.volumeLevel-0.1))
    case 126: clip.userVolume(min(1,clip.volumeLevel+0.1))
    case 53: dismiss(clip)
    case 36: clip.returnHome()
    default: return false
    }
    return true
  }
  func close() {
    guard let clip else { return }
    clip.pause()
    dismiss(clip)
  }
  func dismiss(_ clip: MediaClip) {
    guard clip === self.clip else { return }
    if let keys { NSEvent.removeMonitor(keys); self.keys = nil }
    routed = false
    if let panel {
      lastOrigin = panel.frame.origin
      width = panel.frame.width
      panel.delegate = nil
      panel.orderOut(nil)
      panel.contentView = nil
      panel.close()
    }
    self.clip = nil
    panel = nil
    clip.floating = false
    clip.card = clip.deck?.visible == false
    clip.deck?.signal(clip.id,"left")
    clip.layout()
    clip.deck?.page?.onPlayback?()
  }
  static func fit(_ point: CGPoint, _ size: CGSize, _ screen: CGRect) -> CGRect {
    let x = max(screen.minX+9,min(point.x,screen.maxX-size.width-9))
    let y = max(screen.minY+9,min(point.y,screen.maxY-size.height-9))
    return CGRect(origin:CGPoint(x:x,y:y),size:size)
  }
  static func snapped(_ frame:CGRect, _ area:CGRect) -> CGRect {
    let x = frame.midX < area.midX ? area.minX+14 : area.maxX-frame.width-14
    let y = frame.midY < area.midY ? area.minY+14 : area.maxY-frame.height-14
    return fit(CGPoint(x:x,y:y),frame.size,area)
  }
  private func constrained(_ w: CGFloat,aspect:CGFloat,area:CGRect) -> CGSize {
    let maxWidth = min(area.width-24,(area.height-24)*aspect)
    let width = min(maxWidth,max(min(170,maxWidth),w))
    return CGSize(width:width,height:width/aspect)
  }
  func magnify(_ value:CGFloat) {
    guard let w = panel, let a = w.screen?.visibleFrame else { return }
    let f = w.frame, s = constrained(f.width*value,aspect:f.width/f.height,area:a)
    let p = NSPoint(x:f.midX-s.width/2,y:f.midY-s.height/2)
    w.setFrame(Self.fit(p,s,a),display:true)
  }
  func snap() {
    guard !resizing, let w = panel, let area = w.screen?.visibleFrame else { return }
    let r = Self.snapped(w.frame,area)
    if !fixture && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      NSAnimationContext.runAnimationGroup { c in
        c.duration = 0.21
        c.timingFunction = CAMediaTimingFunction(name:.easeOut)
        w.animator().setFrame(r,display:true)
      }
    } else { w.setFrame(r,display:true) }
  }
  func windowWillStartLiveResize(_ notification: Notification) { resizing = true }
  func windowDidEndLiveResize(_ notification: Notification) { resizing = false; snap() }
}

private final class MovieLayerView: NSView {
  private let film = AVPlayerLayer()
  override init(frame: CGRect) {
    super.init(frame:frame)
    wantsLayer = true
    layer?.addSublayer(film)
    film.videoGravity = .resizeAspect
  }
  required init?(coder:NSCoder) { nil }
  func bind(_ clip: MediaClip) { if film.player !== clip.player { film.player = clip.player } }
  override func layout() { super.layout(); film.frame = bounds }
  override var mouseDownCanMoveWindow: Bool { false }
  override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
  override func mouseDown(with e:NSEvent) {
    if e.clickCount >= 2 { FloatingPlayer.shared.clip?.returnHome() }
    else {
      let start = window?.frame
      window?.performDrag(with:e)
      if window?.frame != start { FloatingPlayer.shared.snap() }
    }
  }
  override func magnify(with event:NSEvent) {
    FloatingPlayer.shared.magnify(1+event.magnification)
    if event.phase == .ended { FloatingPlayer.shared.snap() }
  }
}

private struct MovieLayer: NSViewRepresentable {
  let clip: MediaClip
  func makeNSView(context:Context) -> MovieLayerView {
    let v = MovieLayerView(frame:.zero)
    v.bind(clip)
    return v
  }
  func updateNSView(_ v:MovieLayerView,context:Context) { v.bind(clip) }
}

private struct Scrubber: View {
  @ObservedObject var clip: MediaClip
  @State private var target: Double?
  @State private var resume = false
  var body: some View {
    Slider(value:Binding(get:{ target ?? clip.clock },set:{ target = $0 }),
           in:0...max(0.01,clip.duration)) { editing in
      if editing {
        resume = clip.playing
        if resume { clip.pause() }
      } else {
        if let target { clip.seek(target) }
        target = nil
        if resume { clip.play() }
      }
    }.controlSize(.mini).accessibilityLabel("Playback position")
  }
}
private struct FloatingMovie: View {
  @ObservedObject var clip: MediaClip
  @State private var hover = false
  var body: some View {
    ZStack {
      Color.black
      MovieLayer(clip:clip)
      if hover || !clip.playing {
        LinearGradient(stops:[.init(color:.black.opacity(0.68),location:0),.init(color:.clear,location:0.4),
                              .init(color:.clear,location:0.6),.init(color:.black.opacity(0.58),location:1)],
                       startPoint:.top,endPoint:.bottom).allowsHitTesting(false)
        VStack(spacing:1) {
          HStack(spacing:4) {
            Tool("Close and Pause","xmark.circle.fill") { FloatingPlayer.shared.close() }
            Tool("Minimize","minus.circle.fill") { FloatingPlayer.shared.dismiss(clip) }
            Text(clip.host).font(.caption).lineLimit(1).truncationMode(.middle)
            Spacer(minLength:0)
            Tool("Back to Tab","pip.exit") { clip.returnHome() }
          }
          Spacer(minLength:0)
          HStack(spacing:18) {
            Tool("Back 15 Seconds","gobackward.15") { clip.skip(-15) }
            Tool(clip.playing ? "Pause" : "Play",clip.playing ? "pause.fill" : "play.fill") { clip.userPlay() }
            Tool("Forward 15 Seconds","goforward.15") { clip.skip(15) }
          }.font(.system(size:20,weight:.medium)).padding(7).glass(15)
          Spacer(minLength:0)
          Scrubber(clip:clip)
        }.padding(10).foregroundStyle(.white).environment(\.colorScheme,.dark)
      }
    }.frame(minWidth:160,minHeight:85).clipShape(RoundedRectangle(cornerRadius:12))
      .onHover { hover = $0 }
      .animation(.easeOut(duration:0.13),value:hover)
  }
}

extension Store {
  var players: [MediaClip] {
    guard state.flag("player",true) else { return [] }
    return pages.values.compactMap(\.media.primary).filter { $0.card && !$0.floating }
      .sorted { $0.lastPlayed > $1.lastPlayed }
  }
}

struct PlayerTray: View {
  @ObservedObject var m: Store
  @State private var expanded = false
  @Environment(\.accessibilityReduceMotion) private var reduced
  var body: some View {
    let cards = m.players
    let artwork = m.state.flag("artPlayer")
    VStack(spacing:5) {
      ForEach(Array(cards.prefix(expanded ? 5 : 1)),id:\.object) { clip in
        PlayerCard(clip:clip,open:expanded,art:artwork)
      }
    }
    .padding(.top,expanded ? 0 : CGFloat(min(2,max(0,cards.count-1))) * 7)
    .background(alignment:.top) {
      if !expanded && cards.count > 1 {
        ForEach(1...min(2,cards.count-1),id:\.self) { i in
          RoundedRectangle(cornerRadius:6).fill(.primary.opacity(0.12))
            .frame(height:17).padding(.horizontal,CGFloat(i)*5)
            .offset(y:CGFloat(min(2,cards.count-1)-i)*7)
        }
      }
    }
    .contentShape(Rectangle())
    .onHover { expanded = $0 }
    .animation(reduced ? nil : .easeInOut(duration:0.16),value:expanded)
  }
}
extension MediaClip { var object: ObjectIdentifier { ObjectIdentifier(self) } }

private struct PlayerCard: View {
  @ObservedObject var clip: MediaClip
  let open: Bool
  let art: Bool
  @State private var adjusting = false
  private func time(_ value:Double) -> String {
    let s = Int(max(0,value))
    return String(format:"%d:%02d",s/60,s%60)
  }
  var body: some View {
    VStack(spacing:1) {
      if open || art {
        HStack(spacing:3) {
          Button { clip.returnHome() } label: {
            HStack(spacing:6) {
              if art, let image = clip.artwork {
                Image(nsImage:image).resizable().scaledToFill().frame(width:20,height:20)
                  .clipShape(RoundedRectangle(cornerRadius:4))
              } else { Image(systemName:clip.isVideo ? "play.rectangle.fill" : "waveform") }
              Text(clip.title + (art && !clip.artist.isEmpty ? " · "+clip.artist : ""))
                .font(.system(size:12,weight:.medium)).lineLimit(1)
              Spacer(minLength:0)
            }.contentShape(Rectangle())
          }.buttonStyle(.plain).help("Back to Tab")
          if open {
            if clip.isVideo {
              Tool("Picture in Picture","pip.enter") { FloatingPlayer.shared.present(clip) }
            }
            Tool("Close Player","xmark") { clip.dismissCard() }
          } else {
            Tool(clip.playing ? "Pause" : "Play",clip.playing ? "pause.fill" : "play.fill") { clip.userPlay() }
          }
        }.frame(height:28)
      }
      if !art || open {
        HStack(spacing:3) {
          Tool("Back 15 Seconds","gobackward.15") { clip.skip(-15) }
          Tool(clip.playing ? "Pause" : "Play",clip.playing ? "pause.fill" : "play.fill") { clip.userPlay() }
          Tool("Forward 15 Seconds","goforward.15") { clip.skip(15) }
          Scrubber(clip:clip)
          Tool("Volume",clip.volumeLevel > 0 ? "speaker.wave.2.fill" : "speaker.slash.fill") { adjusting.toggle() }
            .popover(isPresented:$adjusting) {
              Slider(value:Binding(get:{clip.volumeLevel},set:{clip.userVolume($0)}),in:0...1)
                .frame(width:120).padding().accessibilityLabel("Player volume")
            }
        }.frame(height:28)
      }
      if open && art {
        HStack { Text(time(clip.clock)); Spacer(); Text(time(clip.duration)) }
          .font(.caption2.monospacedDigit()).opacity(0.76)
      }
    }.font(.system(size:12,weight:.medium)).padding(.horizontal,9)
      .frame(height:open ? (art ? 85 : 65.5) : (art ? 30 : 33))
      .background(.primary.opacity(0.12),in:RoundedRectangle(cornerRadius:art ? 13 : 6))
      .glass(art ? 13 : 6)
  }
}
