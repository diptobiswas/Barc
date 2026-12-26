import SwiftUI
import AppKit

enum LinkIntent: UInt32 {
  case inline = 0, peek, split, behind, focus, little, window, same
  var command: String {
    switch self {
    case .inline: return "normal"
    case .peek: return "peek"
    case .split: return "split"
    case .behind: return "background"
    case .focus: return "open"
    case .little: return "little"
    case .window: return "window"
    case .same: return "here"
    }
  }
  var hint: String {
    switch self {
    case .inline, .same: return ""
    case .peek: return "in Peek"
    case .split: return "in Split View"
    case .behind: return "in a new tab"
    case .focus: return "in a new tab and focus it"
    case .little: return "in a Little Window"
    case .window: return "in a new window"
    }
  }
}

extension NSEvent.ModifierFlags {
  var cdp: Int {
    (contains(.option) ? 1 : 0) + (contains(.control) ? 2 : 0)
    + (contains(.command) ? 4 : 0) + (contains(.shift) ? 8 : 0)
  }
}

extension Store {
  func intent(_ keys: Int, page: Page) -> LinkIntent {
    let surface: UInt32 = little ? 2 : (peek === page ? 1 : 0)
    let shift = !isPrivate && state.flag("shiftPeek",true)
    return LinkIntent(rawValue:barc_link_intent(UInt32(keys & 15),surface,
      shift,state.flag("littleLinks",true),state.flag("groupShift"))) ?? .inline
  }
  func previewHint(_ keys: Int, page: Page) -> String {
    let action = intent(keys, page:page)
    if action == .window && peek !== page && !little { return "" }
    return action.hint
  }
}

enum SharedLink {
  static func clean(_ value: String) -> String {
    guard !value.isEmpty, value.utf8.count <= 256 * 1024 else { return value }
    let host = URL(string:value)?.host?.lowercased() ?? ""
    let special = host == "reddit.com" || host.hasSuffix(".reddit.com")
    let input = Array(value.utf8)
    var result = [UInt8](repeating:0,count:input.count)
    let count = barc_clean_link(input,input.count,special,&result,result.count)
    guard count > 0 && count <= result.count else { return value }
    return String(decoding:result.prefix(Int(count)),as:UTF8.self)
  }
  static func quote(_ value:String, selection:String) -> String? {
    let words = selection.split(whereSeparator:\.isWhitespace)
    guard !words.isEmpty else { return nil }
    let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn:"._~"))
    let snippet = words.joined(separator:" ")
    let chunks = words.count > 10 ?
      [words.prefix(5).joined(separator:" "), words.suffix(5).joined(separator:" ")] : [snippet]
    let part = chunks.map { $0.addingPercentEncoding(withAllowedCharacters:safe) ?? "" }.joined(separator:",")
    let base = clean(String(value.prefix(while: { $0 != "#" })))
    return "“\(snippet)”\n\(base)#:~:text=\(part)"
  }
  static func write(_ value:String, to board:NSPasteboard) {
    guard !value.isEmpty else { return }
    board.clearContents()
    board.setString(value,forType:.string)
  }
  static func preview(_ raw: String, full: Bool) -> String {
    guard let u = URLComponents(string:raw), let host = u.host, !host.isEmpty,
          let scheme = u.scheme, ["https","http"].contains(scheme) else { return raw }
    var safe = u
    safe.user = nil
    safe.password = nil
    var label = safe.string ?? ""
    if !full { label = String(label.dropFirst(scheme.utf8.count+3)) }
    if label.last == "/" && (!full || safe.path == "/") && safe.query == nil && safe.fragment == nil {
      label.removeLast()
    }
    return label
  }
}

// Local to the page, including a Peek or one pane of a split. Coalesce
// motion independently of the full-resolution mouse events delivered to JS.
final class HoverAddress: ObservableObject {
  @Published private(set) var text = ""
  @Published private(set) var expanded = false
  @Published private(set) var keys = 0
  private var hover = ""
  private var timer: DispatchWorkItem?
  private var longer: DispatchWorkItem?
  private var query: DispatchWorkItem?
  private var pending: (Int,Int)?
  private var generation = 0
  private var busy = false
  func modifiers(_ value:Int) {
    if keys != value { keys = value }
  }
  func reset() {
    timer?.cancel()
    longer?.cancel()
    query?.cancel()
    query = nil
    generation += 1
    pending = nil
    busy = false
    hover = ""
    if !text.isEmpty { text = "" }
    if expanded { expanded = false }
  }
  func update(_ href:String) {
    guard hover != href else { return }
    hover = href
    timer?.cancel()
    longer?.cancel()
    let job = DispatchWorkItem { [weak self] in
      guard let self, self.hover == href else { return }
      self.text = href
      self.expanded = false
      if !href.isEmpty {
        let grow = DispatchWorkItem { [weak self] in
          if self?.hover == href { self?.expanded = true }
        }
        self.longer = grow
        DispatchQueue.main.asyncAfter(deadline:.now()+1,execute:grow)
      }
    }
    timer = job
    DispatchQueue.main.asyncAfter(deadline:.now()+(href.isEmpty ? 0.25 : text.isEmpty ? 0.08 : 0),execute:job)
  }
  func leave() {
    generation += 1
    pending = nil
    busy = false
    query?.cancel()
    query = nil
    update("")
  }
  func pointer(_ page:Page, x:Int, y:Int, keys:Int) {
    modifiers(keys)
    pending = (x,y)
    schedule(page)
  }
  private func schedule(_ page:Page) {
    guard !busy, query == nil, pending != nil else { return }
    let epoch = generation
    let job = DispatchWorkItem { [weak self,weak page] in
      guard let self, epoch == self.generation else { return }
      self.query = nil
      guard let point = self.pending, let page else { return }
      self.pending = nil
      self.busy = true
      page.eval(Self.lookup(point.0,point.1)) { [weak self,weak page] value in
        guard let self, self.generation == epoch else { return }
        self.busy = false
        self.update(Self.link(value) ?? "")
        if let page { self.schedule(page) }
      }
    }
    query = job
    DispatchQueue.main.asyncAfter(deadline:.now()+0.016,execute:job)
  }
  static func link(_ value: Any?) -> String? {
    guard let url = value as? String, url.utf8.count <= 16384,
      let u = URL(string:url), ["http","https"].contains(u.scheme), u.host != nil else { return nil }
    return url
  }
  static func lookup(_ x:Int, _ y:Int) -> String {
    """
    (()=>{let root=document,x=\(x),y=\(y),prev=null;
      for(let i=0;i<12;++i) {
        const hit=root.elementFromPoint?.(x,y);
        if(!hit||hit===prev) break;
        prev=hit;
        const a=hit.closest?.('a[href],area[href]');
        if(a) return (typeof a.href==='string'?a.href:a.href?.baseVal)||'';
        if(hit.shadowRoot) {root=hit.shadowRoot;continue}
        if(hit.tagName==='IFRAME') {
          try {
            const bounds=hit.getBoundingClientRect();
            root=hit.contentDocument;if(!root) break;
            x-=bounds.left+hit.clientLeft;y-=bounds.top+hit.clientTop;
            continue
          } catch {}
        }
        break
      }
      return '';
    })()
    """
  }
}

struct LinkCapsule: View {
  @ObservedObject var hover:HoverAddress
  let m:Store
  let page:Page
  @Environment(\.colorScheme) var scheme
  @Environment(\.accessibilityReduceMotion) var reduced
  private var background:Color {
    guard let packed = m.palette.paint(scheme).colors.first else { return Color(white:0.07) }
    let c = [16,8,0].map { Double((packed >> $0) & 255)/255 }
    let high = c.max()!, low = c.min()!, spread = high-low
    let tone = (high+low)/2
    let saturation = spread/max(0.0001,1-abs(2*tone-1))
    if saturation <= 0.02 { return Color(white:18/255) }
    let adjusted = c.map { 0.065 + ($0-tone)*0.13*saturation/spread }
    return Color(red:adjusted[0],green:adjusted[1],blue:adjusted[2])
  }
  var body: some View {
    GeometryReader { frame in
      let hint = m.previewHint(hover.keys,page:page)
      let address = SharedLink.preview(hover.text,full:!hint.isEmpty)
      let width = max(24,frame.size.width-16)
      let limited = hover.expanded || !hint.isEmpty ? width : min(400,width)
      ZStack(alignment:.bottomLeading) {
        if !hover.text.isEmpty {
          HStack(spacing:3) {
            if !hint.isEmpty { Text("Open").fixedSize() }
            Text(address).lineLimit(1).truncationMode(.middle)
              .foregroundStyle(hint.isEmpty ? Color(white:175/255) : .white)
            if !hint.isEmpty { Text(hint).lineLimit(1).layoutPriority(1) }
          }.font(.system(size:12,weight:.medium)).foregroundStyle(Color(white:175/255))
            .padding(.horizontal,10).frame(height:24)
            .background(background,in:Capsule()).overlay(Capsule().strokeBorder(.white.opacity(0.2)))
            .frame(maxWidth:limited,alignment:.leading)
            .padding(8).transition(.opacity)
        }
      }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.bottomLeading)
        .animation(reduced ? nil:.easeOut(duration:hover.text.isEmpty ? 0.2 : 0.12),value:hover.text.isEmpty)
    }.allowsHitTesting(false)
  }
}
