import SwiftUI

struct Boost:Identifiable, Codable, Equatable {
  let host:String, profile:Int
  var id=UUID().uuidString
  var name="My Boost"
  var enabled=true
  var hue=0.0
  var darkHue=0.125
  var strength=0.0
  var invert=false
  var contrast=50.0
  var brightness=50.0
  var saturation=50.0
  var font=255
  var textScale=1.0
  var textCase="none"
  var zapped=[String]()
  var css=""
  var js=""
  var authorized=false
  init(host:String,profile:Int) {
    self.host=host
    self.profile=profile
  }

  // Upgrade CSS-only entries without losing the id on the next state change.
  init(from decoder: Decoder) throws {
    let values=try decoder.container(keyedBy:CodingKeys.self)
    host=try values.decode(String.self,forKey:.host)
    profile=try values.decodeIfPresent(Int.self,forKey:.profile) ?? 1
    id=try values.decodeIfPresent(String.self,forKey:.id) ?? "local-\(profile)-\(host)"
    name=try values.decodeIfPresent(String.self,forKey:.name) ?? "My Boost"
    enabled=try values.decodeIfPresent(Bool.self,forKey:.enabled) ?? true
    hue=try values.decodeIfPresent(Double.self,forKey:.hue) ?? 0.0
    darkHue=try values.decodeIfPresent(Double.self,forKey:.darkHue) ?? 0.125
    strength=try values.decodeIfPresent(Double.self,forKey:.strength) ?? 0.0
    invert=try values.decodeIfPresent(Bool.self,forKey:.invert) ?? false
    contrast=try values.decodeIfPresent(Double.self,forKey:.contrast) ?? 50.0
    brightness=try values.decodeIfPresent(Double.self,forKey:.brightness) ?? 50.0
    saturation=try values.decodeIfPresent(Double.self,forKey:.saturation) ?? 50.0
    font=try values.decodeIfPresent(Int.self,forKey:.font) ?? 255
    textScale=try values.decodeIfPresent(Double.self,forKey:.textScale) ?? 1.0
    textCase=try values.decodeIfPresent(String.self,forKey:.textCase) ?? "none"
    zapped=try values.decodeIfPresent([String].self,forKey:.zapped) ?? [String]()
    css=try values.decodeIfPresent(String.self,forKey:.css) ?? ""
    js=try values.decodeIfPresent(String.self,forKey:.js) ?? ""
    authorized=try values.decodeIfPresent(Bool.self,forKey:.authorized) ?? false
  }
  static func site(_ url:String)->String? {
    guard let address=URL(string:url),["http","https"].contains(address.scheme?.lowercased()),
          let host=address.host?.lowercased(),!host.isEmpty else {return nil}
    return host.hasPrefix("www.") ? String(host.dropFirst(4)):host
  }
  func matches(_ url:String)->Bool {
    guard let domain=Self.site(url),!host.isEmpty else {return false}
    return domain==host || domain.hasSuffix("."+host)
  }
  var untouched:Bool { reset==self }
  var reset:Self {
    var clean=Self(host:host,profile:profile)
    clean.id=id
    clean.name=name
    clean.enabled=enabled
    return clean
  }
  var raw:String {
    // The switchboard in Blood owns all persistence.
    if let encoded=try? JSONEncoder().encode(self) {return String(decoding:encoded,as:UTF8.self)}
    return ""
  }
  var visual:Self {
    var b=self
    b.authorized=false
    b.js=""
    b.name=""
    b.enabled=true
    return b
  }
  static let faces=[0,4,20,6,21,1,22,23,24,25,11,26,10,27,28,15,29,30,31,32]
  static let fonts=["System","Rounded","Serif","Monospaced","Helvetica Neue",
    "Avenir Next","Futura","Gill Sans","Optima","Georgia","Palatino","Baskerville","Didot",
    "American Typewriter","Menlo","Snell Roundhand","Copperplate","Chalkboard SE","Rockwell",
    "Marker Felt","Avenir","DIN Alternate","PT Mono","Courier","Times New Roman","Charter",
    "Hoefler Text","Chalkboard","SignPainter","Papyrus","Apple Chancery","Luminari","Wingdings"]
}

// One visual subscription per real Blood target, including a Peek that is
// promoted or parked. No rule is injected as a page-owned style node.
final class BoostRuntime {
  private var visible=[Boost]()
  private var attached=false
  private var extra:Boost?
  private var attempt=0
  func invalidate(_ page:Page) {
    attempt &+= 1
    if extra != nil {
      extra=nil
      publish(page)
    }
  }
  private var lastScale:Int?
  private var previous=100
  private var applied=[String:(body:String,token:String)]()

  func attach(_ page:Page) {
    attached=true
    if !visible.isEmpty {publish(page)}
  }
  private func publish(_ page:Page) {
    var rules=visible.map(\.raw)
    if let extra {rules.append(extra.raw)}
    page.command("boosts",["values":rules]) { [weak page] result in
      if result["error"] != nil {page?.failure="Barc couldn’t apply this site’s Boosts."}
    }
  }
  func apply(_ page:Page, rules:[Boost], preview:String?, run:Bool) {
    let previewed=rules.first { $0.id==preview && !$0.enabled }
    let next=rules.filter { b in
      if let previewed,b.host==previewed.host {return b.id==previewed.id}
      return b.enabled
    }.map(\.visual)
    if next != visible {
      attempt &+= 1
      extra=nil
      visible=next
      if attached {publish(page)}
    }
    if !visible.isEmpty || lastScale != nil {
      let size=visible.last { $0.textScale != 1 && $0.matches(page.url) }
        .map { Int(($0.textScale*100).rounded()) }
      if size != lastScale {
        if let size {
          if lastScale==nil || page.zoom != lastScale {previous=page.zoom}
          page.zoom=size
        } else if page.zoom==lastScale {page.zoom=previous}
        lastScale=size
        page.resize()
      }
    }
    guard attached, run, !rules.isEmpty, let domain=Boost.site(page.url) else {return}
    if extra==nil,next.contains(where:{ $0.matches(page.url) && ($0.invert ||
      ($0.strength==0 && ($0.contrast != 50 || $0.brightness != 50 || $0.saturation != 50))) }) {
      applyCanvasIfNeeded(page,domain:domain)
    }
    for b in rules where b.enabled && b.authorized && b.matches(page.url) && !b.js.isEmpty {
      // The document's lifetime can outlive a location change. Never
      // repeat a script for a pushState, an inspector refresh or a tab move.
      // Check the address again in the actual document after redirects.
      if applied[b.id]?.body != b.js {
        applied[b.id]=(b.js,"barc."+UUID().uuidString)
      }
      guard let stamp=applied[b.id]?.token else {continue}
      page.eval("""
        (() => {
          if(window !== top || (location.protocol !== 'http:' && location.protocol !== 'https:')) return;
          if(location.hostname.toLowerCase().replace(/^www\\./,'') !== \(string(domain))) return;
          const mark=\(string(stamp));
          if(Object.prototype.hasOwnProperty.call(window,mark)) return;
          Object.defineProperty(window,mark,{value:true});
          return (function(){
        \(b.js)
          }).call(window);
        })()
        """)
    }
  }
  // Filter an otherwise transparent page against the system Canvas color
  // without changing authored backgrounds. Wait for late sheets and discard
  // replies after a navigation, disabling the Boost or another live edit.
  private func applyCanvasIfNeeded(_ page:Page,domain:String) {
    attempt &+= 1
    let ticket=attempt,revision=page.documentRevision
    page.command("frames") { [weak self,weak page] tree in
      guard let self,self.attempt==ticket,let page,page.documentRevision==revision,
        let frame=tree.mapAt("frameTree","frame")["id"] as? String else {return}
      page.command("boostWorld",["text":frame]) { [weak self,weak page] reply in
        guard let self,self.attempt==ticket,let page,page.documentRevision==revision,
              let id=reply["executionContextId"] as? Int else {return}
        let code="""
          (()=>{
            if(document.readyState!=='complete'||!document.body)return false;
            const top=getComputedStyle(document.documentElement);
            const blank=s=>s.backgroundImage==='none' &&
              (s.backgroundColor==='transparent'||s.backgroundColor==='rgba(0, 0, 0, 0)');
            return top.filter!=='none'&&blank(top)&&blank(getComputedStyle(document.body));
          })()
          """
        page.command("signal",["x":id,"text":code]) { [weak self,weak page] update in
          guard let self,self.attempt==ticket,let page,page.documentRevision==revision,
              Boost.site(page.url)==domain,update.mapAt("result").boolAt("value")==true else {return}
          var fill=Boost(host:domain,profile:0)
          fill.css="html { background-color:Canvas; }"
          self.extra=fill
          self.publish(page)
        }
      }
    }
  }
}

extension Store {
  var siteBoosts:[Boost] {
    guard let frontPage else {return []}
    return state.boosts.filter { $0.profile==state.space.profile && $0.matches(frontPage.url) }
  }
  func applyBoost(_ p:Page,run:Bool=true) {
    guard !p.articleOnly else {return}
    let choices=state.flag("boostsEnabled",true) ? state.boosts.filter {family.engines[$0.profile] === p.engine}:[]
    let preview: String? = choices.isEmpty ? nil:family.members.allObjects.compactMap(\.boostEditor)
      .first { $0.previewsOff && $0.page?.engine===p.engine }?.id
    p.boosts.apply(p,rules:choices,preview:preview,run:run)
  }
  func refreshBoosts() {
    var seen=Set<ObjectIdentifier>()
    for m in family.members.allObjects {
      if let editor=m.boostEditor {
        if let saved=m.state.boosts.first(where:{$0.id==editor.id}) {editor.sync(saved)}
        else {m.finishBoost(keeping:true)}
      }
    }
    for m in family.members.allObjects {
      let candidates=Array(m.pages.values)+Array(m.peeks.parked.values)+[m.peek].compactMap{$0}
      for page in candidates where seen.insert(ObjectIdentifier(page)).inserted {
        m.applyBoost(page)
      }
    }
  }
}
