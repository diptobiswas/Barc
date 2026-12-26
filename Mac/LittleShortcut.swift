import AppKit
import Carbon.HIToolbox
import SwiftUI

// Register one explicit shortcut with Carbon. There is no keyboard monitor
// outside Barc and the fixture process never installs a system shortcut.
@MainActor final class LittleShortcut:ObservableObject {
  @Published private(set) var error=""
  private var handler:EventHandlerRef?
  private var registration:EventHotKeyRef?
  private var observer:NSObjectProtocol?
  private var code:UInt32?
  private var active:Chord?
  private var serial:UInt32=0
  private weak var owner:Store?
  private static let signature:UInt32=0x4272634c

  static func eligible(_ keys:[Chord],enabled:Bool)->Chord? {
    guard enabled else {return nil}
    return keys.first {!$0.key.isEmpty && !$0.flags.intersection([.command,.option,.control]).isEmpty}
  }
  static func carbon(_ chord:Chord)->UInt32 {
    UInt32((chord.flags.contains(.command) ? cmdKey:0) | (chord.flags.contains(.shift) ? shiftKey:0)
      | (chord.flags.contains(.option) ? optionKey:0) | (chord.flags.contains(.control) ? controlKey:0))
  }
  static func physical(_ chord:Chord)->UInt32? {
    let special:[String:UInt32]=["\t":48,"\r":36,"\u{8}":51,"\u{1b}":53," ":49,"\u{f728}":117,
      "\u{f700}":126,"\u{f701}":125,"\u{f702}":123,"\u{f703}":124]
    if let fixed=special[chord.key] {return fixed}
    if let scalar=chord.key.unicodeScalars.first?.value,(0xf704...0xf70f).contains(scalar) {
      let codes:[UInt32]=[122,120,99,118,96,97,98,100,101,109,103,111]
      return codes[Int(scalar-0xf704)]
    }
    func find(_ source:TISInputSource?)->UInt32? {
      guard let source,let address=TISGetInputSourceProperty(source,kTISPropertyUnicodeKeyLayoutData) else {return nil}
      let data=Unmanaged<CFData>.fromOpaque(address).takeUnretainedValue()
      guard let ptr=CFDataGetBytePtr(data) else {return nil}
      defer {withExtendedLifetime(source) {}}
      let layout=UnsafeRawPointer(ptr).assumingMemoryBound(to:UCKeyboardLayout.self)
      let hardware=UInt32(LMGetKbdType())
      for key in UInt16(0)...127 {
        var dead:UInt32=0,n=0,units=[UniChar](repeating:0,count:8)
        guard UCKeyTranslate(layout,key,UInt16(kUCKeyActionDown),0,hardware,
          OptionBits(kUCKeyTranslateNoDeadKeysMask),&dead,8,&n,&units)==noErr,n>0 else {continue}
        if String(decoding:units.prefix(n),as:UTF16.self).lowercased()==chord.key {return UInt32(key)}
      }
      return nil
    }
    return find(TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue())
      ?? find(TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue())
      ?? Chord.ansi.first(where:{$0.value==chord.key}).map {UInt32($0.key)}
  }
  private func install()->Bool {
    if handler != nil {return true}
    guard !fixture else {return false}
    var spec=EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
    let outcome=InstallEventHandler(GetApplicationEventTarget(),{ _,event,_ in
      guard let event else {return OSStatus(eventNotHandledErr)}
      var id=EventHotKeyID()
      let status=GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),
        nil,MemoryLayout<EventHotKeyID>.size,nil,&id)
      guard status==noErr,id.signature==0x4272634c else {return OSStatus(eventNotHandledErr)}
      let token=id.id
      Task { @MainActor in Desktop.shared.littleShortcut.pressed(token) }
      return noErr
    },1,&spec,nil,&handler)
    if observer==nil {
      observer=DistributedNotificationCenter.default().addObserver(forName:
        Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),object:nil,queue:.main) { [weak self] _ in
          Task { @MainActor in if let self,let m=self.owner {self.update(m)} }
        }
    }
    return outcome==noErr
  }
  private func pressed(_ token:UInt32) {
    guard !fixture,token==serial,registration != nil,let owner,owner.state.flag("globalLittle") else {return}
    let source=owner.family.desk ?? owner
    NSApp.activate()
    Desktop.shared.open(.little,from:source)
  }
  func update(_ m:Store) {
    guard !fixture,!m.localFiles,!m.isPrivate,!m.isolatedList else {return}
    owner=m
    let opted=m.state.flag("globalLittle")
    let chord=Self.eligible(Desktop.shared.keys["newLittleWindow"]?.chords(m) ?? [],enabled:opted)
    let next=chord.flatMap(Self.physical)
    if active==chord && next==code && registration != nil {return}
    unregister()
    guard opted else {return}
    guard let chord,let next else {error="Assign a Little Window shortcut with Command, Control or Option.";return}
    let id=EventHotKeyID(signature:Self.signature,id:serial)
    guard install(),RegisterEventHotKey(next,Self.carbon(chord),id,GetApplicationEventTarget(),0,&registration)==noErr
      else {error="This shortcut is unavailable in other apps. Try a different combination.";return}
    active=chord
    code=next
  }
  private func unregister() {
    serial &+= 1
    if let existing=registration {UnregisterEventHotKey(existing)}
    registration=nil
    active=nil
    code=nil
    if !error.isEmpty {error=""}
  }
  func end(_ m:Store,remaining:[Store]) {
    guard owner===m else {return}
    if let desk=remaining.first(where:{!$0.localFiles && !$0.isPrivate && !$0.isolatedList}) {update(desk)}
    else {stop()}
  }
  func stop() {
    unregister()
    owner=nil
    if let observer {DistributedNotificationCenter.default().removeObserver(observer)}
    observer=nil
    if let handler {RemoveEventHandler(handler)}
    handler=nil
  }
}

struct LittleEverywhere:View {
  @ObservedObject var m:Store
  @ObservedObject var registration=Desktop.shared.littleShortcut
  var body:some View {
    let keys=Desktop.shared.keys["newLittleWindow"]?.chords(m) ?? []
    let chord=LittleShortcut.eligible(keys,enabled:true)
    Toggle("Open Little Barc in other apps"+(chord.map {" with "+$0.label} ?? ""),isOn:Binding(
      get:{m.state.flag("globalLittle")},set:{enabled in
        m.send("flag",0,"globalLittle","",enabled ? 1:0)
        registration.update(m)
      })).disabled(m.isPrivate || m.localFiles || m.isolatedList)
    if !registration.error.isEmpty {Text(registration.error).foregroundStyle(.orange).font(.caption)}
  }
}
