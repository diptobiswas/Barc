import AppKit
import Carbon.HIToolbox

enum KeyPreference:String,Codable,CaseIterable,Identifiable {
  case browser="overrideWebView", both="promptAfterConsumedByWebView", website="low"
  var id:String {rawValue}
  var name:String {
    switch self {
    case .browser:return "Prefer Barc"
    case .both:return "Use Both"
    case .website:return "Prefer Websites"
    }
  }
  var detail:String {
    switch self {
    case .browser:return "Use Barc’s shortcut when a site uses the same keys."
    case .both:return "Press once for the website or twice for Barc."
    case .website:return "Let the website handle its shortcuts first."
    }
  }
  var tag:UInt32 { self == .browser ? 2:(self == .both ? 1:0) }
  static func standard(_ name:String)->Self {
    switch Array(name.utf8).withUnsafeBufferPointer({barc_key_priority($0.baseAddress,$0.count)}) {
    case 2: return .browser
    case 1: return .both
    default:return .website
    }
  }
}

struct Chord:Codable,Hashable {
  let key:String
  let modifiers:UInt
  static let mask:NSEvent.ModifierFlags=[.control,.option,.shift,.command]
  var flags:NSEvent.ModifierFlags {NSEvent.ModifierFlags(rawValue:modifiers).intersection(Self.mask)}
  static func caps(_ flags:NSEvent.ModifierFlags)->[String] {
    let symbols:[(NSEvent.ModifierFlags,String)]=[(.control,"⌃"),(.option,"⌥"),(.shift,"⇧"),(.command,"⌘")]
    return symbols.compactMap {flags.contains($0.0) ? $0.1:nil}
  }
  var caps:[String] {Self.caps(flags)+[name]}
  var label:String {caps.joined()}
  var name:String {
    switch key {
    case "\t":return "⇥"
    case "\u{8}":return "⌫"
    case "\u{f728}":return "⌦"
    case "\u{1b}":return "⎋"
    case "\u{f700}":return "↑"
    case "\u{f701}":return "↓"
    case "\u{f702}":return "←"
    case "\u{f703}":return "→"
    case "\r":return "↩"
    case " ":return "Space"
    default:
      if let s=key.unicodeScalars.first?.value,(0xf704...0xf71a).contains(s) { return "F\(s-0xf703)" }
      return key.uppercased()
    }
  }

  static let ansi:[UInt16:String] = [
    0:"a",1:"s",2:"d",3:"f",4:"h",5:"g",6:"z",7:"x",8:"c",9:"v",11:"b",12:"q",13:"w",14:"e",
    15:"r",16:"y",17:"t",18:"1",19:"2",20:"3",21:"4",22:"6",23:"5",24:"=",25:"9",26:"7",27:"-",
    28:"8",29:"0",30:"]",31:"o",32:"u",33:"[",34:"i",35:"p",37:"l",38:"j",39:"'",40:"k",
    41:";",42:"\\",43:",",44:"/",45:"n",46:"m",47:".",50:"\u{60}"]
  static let symbols:[String:String] = {
    let plain="1234567890-=[]\\;',./\u{60}"
    let shifted="!@#$%^&*()_+{}|:\"<>?~"
    var map=Dictionary(uniqueKeysWithValues:zip(shifted.map(String.init),plain.map(String.init)))
    map["\u{19}"]="\t"
    map["\u{7f}"]="\u{8}"
    return map
  }()
  init(_ code:String,_ flags:NSEvent.ModifierFlags) {
    key=Self.symbols[code] ?? code.lowercased()
    modifiers=flags.intersection(Self.mask).rawValue
  }
  init(event:NSEvent,record:Bool=false) {
    let flags=event.modifierFlags.intersection(Self.mask)
    let value=event.charactersIgnoringModifiers ?? ""
    if record && flags.contains(.shift), let digit=Self.ansi[event.keyCode],Int(digit) != nil {
      self.init(digit,flags)
    } else {self.init(value,flags)}
  }
  func valid(code:UInt16=0)->UInt32 {
    barc_key_record(UInt32(code),UInt64(modifiers),key.unicodeScalars.first?.value ?? 0)
  }
}

// Inspect the current keyboard map in memory. Never change the system
// input source. Position fallback is only for symbols this layout lacks.
@MainActor final class LayoutKeys {
  private var previous=""
  private var keys=Set<String>()
  var simulated:Set<String>?
  func has(_ key:String)->Bool {
    if fixture,let simulated {return simulated.contains(key)}
    guard let layout=TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
      let name=TISGetInputSourceProperty(layout,kTISPropertyInputSourceID) else {return false}
    let id=Unmanaged<CFString>.fromOpaque(name).takeUnretainedValue() as String
    if previous != id {
      previous=id
      keys.removeAll()
      guard let bytes=TISGetInputSourceProperty(layout,kTISPropertyUnicodeKeyLayoutData) else {return false}
      let data=Unmanaged<CFData>.fromOpaque(bytes).takeUnretainedValue()
      guard let ptr=CFDataGetBytePtr(data) else {return false}
      let table=UnsafeRawPointer(ptr).assumingMemoryBound(to:UCKeyboardLayout.self)
      let hardware=UInt32(LMGetKbdType())
      for code in Chord.ansi.keys {
        for shift in [UInt32(0),UInt32(shiftKey)>>8] {
          var dead:UInt32=0, count=0
          var units=[UniChar](repeating:0,count:8)
          let result=UCKeyTranslate(table,code,UInt16(kUCKeyActionDown),shift,hardware,
            OptionBits(kUCKeyTranslateNoDeadKeysBit),&dead,8,&count,&units)
          if result==noErr && count>0 { keys.insert(String(decoding:units.prefix(count),as:UTF16.self).lowercased()) }
        }
      }
      withExtendedLifetime(layout) {}
    }
    return keys.contains(key)
  }
}
