import AppKit
import Compression
import SwiftUI

// Pi's transport uses raw deflate and unpadded base64url. Refuse
// oversized payloads before an allocation controlled by a link.
enum PackedLink {
  static func encode<T:Encodable>(_ body:T,bytes:Int=262144,limit:Int=65536)->String? {
    let encoder=JSONEncoder()
    encoder.outputFormatting=[.sortedKeys,.withoutEscapingSlashes]
    guard let raw=try? encoder.encode(body),raw.count<=bytes,
          let archive=try? (raw as NSData).compressed(using:.zlib) as Data else {return nil}
    let value=archive.base64EncodedString().replacingOccurrences(of:"+",with:"-")
      .replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
    return value.utf8.count<=limit ? value:nil
  }
  static func decode(_ payload:Substring,bytes:Int=262144,limit:Int=65536)->Data? {
    guard !payload.isEmpty,payload.utf8.count<=limit,payload.utf8.allSatisfy({
      (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0==45 || $0==95
    }) else {return nil}
    let text=payload.replacingOccurrences(of:"-",with:"+").replacingOccurrences(of:"_",with:"/")
    guard let compressed=Data(base64Encoded:text+String(repeating:"=",count:(4-text.count%4)%4)),
          !compressed.isEmpty else {return nil}
    var data=Data(count:bytes+1)
    let n=data.withUnsafeMutableBytes { (out:UnsafeMutableRawBufferPointer) in
      compressed.withUnsafeBytes { (inbox:UnsafeRawBufferPointer) in
        compression_decode_buffer(out.baseAddress!.assumingMemoryBound(to:UInt8.self),out.count,
          inbox.baseAddress!.assumingMemoryBound(to:UInt8.self),inbox.count,nil,COMPRESSION_ZLIB)
      }
    }
    guard n>0,n<=bytes else {return nil}
    data.count=n
    return data
  }
}

// Strict look-only wire format. No local grants, profile ids, enabled
// states or executable fields cross this boundary in either direction.
struct BoostLook:Codable {
  let v:Int,name:String,host:String
  var about:String?,by:String?,preview:String?
  var hue:Double?,darkHue:Double?,strength:Double?,invert:Bool?
  var contrast:Double?,brightness:Double?,saturation:Double?
  var textCase:String?,textScale:Double?,font:String?,css:String?,zapped:[String]?
  static let prefix="barc-boost:"
  static let pi="https://crabrowser.app/boost#"
  static let families=["-apple-system","ui-rounded","ui-serif","ui-monospace"]+Boost.fonts.dropFirst(4)
  init(_ b:Boost) {
    v=1;name=b.name;host=b.host
    if b.strength>0 {
      hue=b.hue;strength=b.strength
      if b.darkHue != 0.125 {darkHue=b.darkHue}
    }
    if b.invert {invert=true}
    if b.contrast != 50 {contrast=b.contrast}
    if b.brightness != 50 {brightness=b.brightness}
    if b.saturation != 50 {saturation=b.saturation}
    if b.textScale != 1 {textScale=b.textScale}
    if b.textCase != "none" {textCase=b.textCase}
    if Self.families.indices.contains(b.font) {font=Self.families[b.font]}
    if !b.css.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {css=b.css}
    if !b.zapped.isEmpty {zapped=b.zapped}
  }
  static func payload(_ link:String)->Substring? {
    if link.hasPrefix(pi) {return link.dropFirst(pi.count)}
    for scheme in [prefix,"cra-boost:"] where link.prefix(scheme.count).lowercased()==scheme {
      return link.dropFirst(scheme.count).drop(while:{$0=="/"})
    }
    return nil
  }
  static func looksLikeLink(_ link:String)->Bool {payload(link) != nil}
  static func read(_ link:String)->Self? {
    guard let payload=payload(link),let data=PackedLink.decode(payload) else {return nil}
    return try? JSONDecoder().decode(Self.self,from:data)
  }
  private static func allowsStyle(_ text:String)->Bool {
    let bytes=Array(text.utf8)
    for (i,c) in bytes.enumerated() {
      if c==92 {
        guard bytes.indices.contains(i+1),let mark=UnicodeScalar(Int(bytes[i+1])),mark.isASCII,
              CharacterSet.punctuationCharacters.union(.symbols).contains(mark) else {return false}
      }
      if c<32 && c != 9 && c != 10 && c != 13 {return false}
    }
    let plain=text.lowercased().replacingOccurrences(of:#"(?s)/\*.*?\*/|\s+"#,with:"",options:.regularExpression)
    return !["@import","@font-face","url(","src(","image(","image-set(","cross-fade(","element(",
        "expression(","paint(","javascript:","-moz-binding","behavior:"].contains(where:plain.contains)
  }
  var site:String {
    let lower=host.lowercased()
    return lower.hasPrefix("www.") ? String(lower.dropFirst(4)):lower
  }
  var problem:String? {
    guard v==1,!name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,name.count<=60,
          name.rangeOfCharacter(from:.controlCharacters)==nil,(about?.count ?? 0)<=280 else {
      return "This Boost has an invalid name, description or version."
    }
    let domain=site
    let labels=domain.split(separator:".",omittingEmptySubsequences:false)
    guard domain.utf8.count<=253,labels.count>=2,labels.allSatisfy({part in
      !part.isEmpty && part.count<=63 && !part.hasPrefix("-") && !part.hasSuffix("-") &&
      part.allSatisfy{$0.isASCII && ($0.isLetter || $0.isNumber || $0=="-")}
    }) else {return "The Boost doesn’t specify a valid site."}
    guard [hue,darkHue,strength].compactMap({$0}).allSatisfy({(0...1).contains($0)}),
          [contrast,brightness,saturation].compactMap({$0}).allSatisfy({(0...100).contains($0)}),
          (0.5...3).contains(textScale ?? 1),["none","upper","lower","capitalize"].contains(textCase ?? "none"),
          font.map({Self.families.contains($0)}) ?? true else {return "One of the Boost’s controls is out of range."}
    if let by,by.range(of:#"^[A-Za-z0-9](?:[A-Za-z0-9-]{0,37}[A-Za-z0-9])?$"#,options:.regularExpression)==nil {
      return "The Boost has an invalid author name."
    }
    if let preview,HoverAddress.link(preview)==nil {return "This preview address is invalid."}
    if let zapped {
      guard zapped.count<=200,zapped.allSatisfy({ selector in
        !selector.isEmpty && selector.count<=500 && selector.utf8.count<=1024 &&
        !selector.contains("/*") && !selector.contains(where:{"{};<>".contains($0)}) && Self.allowsStyle(selector)
      }) else {return "The Boost contains an invalid hidden element."}
    }
    if let css {
      guard css.count<=20000 else {return "This Boost’s stylesheet is too large."}
      guard Self.allowsStyle(css) else {return "Shared Boosts can’t use CSS that could load a network resource or run code."}
    }
    if item(profile:1).untouched {return "There are no visual edits to share."}
    return nil
  }
  func item(profile:Int)->Boost {
    var b=Boost(host:site,profile:profile)
    b.name=name
    b.hue=hue ?? 0;b.strength=strength ?? 0;b.darkHue=darkHue ?? 0.125;b.invert=invert ?? false
    b.contrast=contrast ?? 50;b.brightness=brightness ?? 50;b.saturation=saturation ?? 50
    b.textCase=textCase ?? "none";b.textScale=textScale ?? 1
    b.font=font.flatMap{Self.families.firstIndex(of:$0)} ?? 255
    b.css=css ?? ""
    b.zapped=zapped ?? []
    return b
  }
  var link:String? {
    guard problem==nil,let body=PackedLink.encode(self) else {return nil}
    return Self.prefix+body
  }
}

struct BoostOffer:Identifiable {
  let id=UUID()
  let look:BoostLook
  let profile:Int
  let existing:Boost?
  let source:String
}

extension Store {
  func shareBoost(_ b:Boost,to board:NSPasteboard?=nil) {
    let look=BoostLook(b)
    if let problem=look.problem {notice=problem;return}
    guard let link=look.link,let target=board ?? (fixture ? fixtureClipboard:.general) else {
      notice="The Boost couldn’t be copied."
      return
    }
    SharedLink.write(link,to:target)
    notice="Copied a Boost link without scripts."
  }
  @discardableResult func offerBoost(_ link:String,source:String)->Bool {
    guard BoostLook.looksLikeLink(link) else {return false}
    guard boostOffer==nil else {return true}
    guard let look=BoostLook.read(link) else {notice="This Boost link is invalid or too large.";return true}
    if let problem=look.problem {notice=problem;return true}
    let profile=state.space.profile
    let existing=state.boosts.first {b in b.profile==profile && b.host==look.site && b.name==look.name}
    boostOffer=BoostOffer(look:look,profile:profile,existing:existing,source:source)
    return true
  }
  func answerBoost(_ offer:BoostOffer,accept:Bool) {
    guard boostOffer?.id==offer.id else {return}
    boostOffer=nil
    guard accept else {return}
    let current=state.boosts.first {$0.host==offer.look.site && $0.name==offer.look.name && $0.profile==offer.profile}
    guard state.space.profile==offer.profile,current==offer.existing,offer.look.problem==nil else {
      notice="The profile or Boost changed. Open the link again to review it."
      return
    }
    var b=offer.look.item(profile:offer.profile)
    if let current {b.id=current.id}
    if boostEditor?.id==b.id {finishBoost(keeping:true)}
    if send("installBoost",0,b.raw),state.boosts.contains(b) {
      notice="Added \(b.name) for \(b.host)."
    } else {notice="The Boost couldn’t be saved."}
  }
}

struct BoostConfirmation:View {
  @ObservedObject var m:Store
  let offer:BoostOffer
  @State private var expanded=false
  private var accept:String {offer.existing==nil ? "Add Boost":"Replace Boost"}
  var body:some View {
    ZStack {
      Color.black.opacity(0.23).ignoresSafeArea().contentShape(Rectangle())
      VStack(alignment:.leading,spacing:15) {
        HStack(spacing:11) {
          Image(systemName:"bolt.fill").font(.title).foregroundStyle(.orange)
          VStack(alignment:.leading) {
            Text(offer.look.name).font(.title3.bold()).lineLimit(2)
            Text(offer.look.site).font(.body.monospaced()).textSelection(.enabled)
          }
        }
        Text("From "+offer.source).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        if let about=offer.look.about {Text(about).fixedSize(horizontal:false,vertical:true)}
        Text("This changes the appearance of \(offer.look.site) and its subdomains. Shared Boosts can’t run JavaScript.")
          .fixedSize(horizontal:false,vertical:true)
        if offer.existing != nil {
          Text("Replacing the existing Boost removes its edits and any local script.").foregroundStyle(.orange)
            .fixedSize(horizontal:false,vertical:true)
        }
        DisclosureGroup("Review appearance",isExpanded:$expanded) {
          ScrollView {
            Text(summary).font(.system(size:11,design:.monospaced)).textSelection(.enabled)
              .frame(maxWidth:.infinity,alignment:.leading)
          }.frame(height:115)
        }
        HStack {
          Spacer()
          Button("Cancel") {m.answerBoost(offer,accept:false)}.keyboardShortcut(.cancelAction)
          Button(accept) {m.answerBoost(offer,accept:true)}.buttonStyle(.borderedProminent)
        }
      }.frame(width:348).padding(22).glass(18,weight:0.965).shadow(radius:18,y:4)
    }
  }
  private var summary:String {
    let encoder=JSONEncoder()
    encoder.outputFormatting=[.sortedKeys,.prettyPrinted,.withoutEscapingSlashes]
    return (try? String(decoding:encoder.encode(offer.look),as:UTF8.self)) ?? ""
  }
}
