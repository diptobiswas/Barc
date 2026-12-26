import AppKit

extension Checks {
  func exerciseKeyfiles() async {
    let book=Desktop.shared.keys
    let originalState=KeySnapshot(m)
    let little=Chord("n",[.option,.command])
    let special=Chord("\u{f700}",.control)
    check(LittleShortcut.eligible([Chord("j",.shift),little],enabled:true)==little &&
      LittleShortcut.eligible([little],enabled:false)==nil && LittleShortcut.eligible([Chord("a",[])],enabled:true)==nil,
      "Global bindings skip normal typing and require explicit opt-in")
    check(LittleShortcut.physical(special)==126 && LittleShortcut.carbon(little)==2304,
      "Carbon key code and modifier mapping without installing a hot key")
    func load(_ text:String)->ShortcutPlan {
      let data=Data(text.utf8)
      return ShortcutPlan(try! ShortcutFile.decode(data),in:m)
    }
    let example=load(#"""
    {"format":"pi.shortcuts.v1","shortcuts":{
      "newWindow":[{"key":"n","modifiers":1703936,"priority":"overrideWebView"}],
      "newBlankWindow":[],"newLittleWindow":[{"key":"n","modifiers":1572864}],
      "unrecognizedCommand":[{"key":"x","modifiers":1048576}]},
      "gestures":{"shiftClickModalEntryPointEnabled":false}}
    """#)
    let checked=example.preview(example.valid)
    check(example.items.count==5 && example.valid.count==4 && checked.count==4 && checked.errors.isEmpty,
      "Import previews commands, removals and gestures while disabling an unknown action")
    check(KeySnapshot(m)==originalState && m.state.prefs.keyUndo=="","Preview leaves the original bindings unchanged")
    try! example.commit(example.valid,to:m)
    let changed=KeySnapshot(m)
    check(changed==checked.after && !m.state.flag("shiftPeek",true) && book["newBlankWindow"]!.chords(m).isEmpty &&
      book["newWindow"]!.menu.keyEquivalentModifierMask.rawValue==1703936,"Keyboard and gesture changes commit together")
    let data=try! ShortcutFile.encode(changed)
    let destination=folder.appendingPathComponent("keys.json")
    try! data.write(to:destination)
    let exported=try! ShortcutFile.decode(ShortcutFile.read(destination))
    let reloaded=ShortcutPlan(exported,in:m)
    check(reloaded.preview(reloaded.valid).count==0 && !data.isEmpty && !String(decoding:data,as:UTF8.self).contains(original),
      "Export and reload are idempotent and contain no page address")
    let saved=try! JSONDecoder().decode(Workspace.self,from:Data(contentsOf:m.file!))
    check(saved.prefs.keyUndo==m.state.prefs.keyUndo && !(saved.prefs.keyUndo ?? "").isEmpty,
      "An undo journal survives the on-disk round trip")
    let unrelated=book["reload"]!
    book.change(unrelated,in:m,keys:[Chord("p",[.control,.shift,.option])])
    try! KeyJournal.restore(m)
    check(unrelated.custom(m) != nil && book["newWindow"]!.custom(m)==nil && m.state.flag("shiftPeek",true)
       && m.state.prefs.keyUndo=="","Undo restores gestures and keeps unrelated edits")
    check((try? example.commit(example.valid,to:m))==nil,"An outdated review cannot overwrite subsequent changes")
    book.change(unrelated,in:m,reset:true)
    try! example.commit(example.valid,to:m)
    book.change(book["newWindow"]!,in:m,keys:[])
    let edited=KeySnapshot(m)
    check((try? KeyJournal.restore(m))==nil && KeySnapshot(m)==edited,"Undo refuses to overwrite a later edit of the same command")
    try! edited.apply(originalState,to:m,undo:true)
    let swap=load(#"""
    {"format":"pi.shortcuts.v1","shortcuts":{
      "newTab":[{"key":"n","modifiers":1048576}],
      "newWindow":[{"key":"t","modifiers":1048576}]}}
    """#)
    let reverse=ShortcutPlan(Array(swap.items.reversed()),in:m)
    check(swap.preview(swap.valid).errors.isEmpty && swap.preview(swap.valid).after==reverse.preview(reverse.valid).after,
      "Real swaps resolve after collecting assignments in either order")
    let moves=swap.preview([0])
    check(moves.remapped.count==1 && moves.after.entries["newWindow"]?.keys==[],"Claiming a default previews the displaced binding")
    let duplicates=load(#"""
    {"format":"pi.shortcuts.v1","shortcuts":{
      "newWindow":[{"key":"e","modifiers":1048576}],"newTab":[{"key":"e","modifiers":1048576}]}}
    """#)
    check(!duplicates.preview(duplicates.valid).errors.isEmpty && (try? duplicates.commit(duplicates.valid,to:m))==nil &&
           originalState==KeySnapshot(m),"Two simultaneous claims are blocked before writing")
    let bad=load(#"""
    {"format":"pi.shortcuts.v1","shortcuts":{
      "newWindow":[{"key":"x","modifiers":true}],"newTab":[{"key":"x","modifiers":0}],
      "closeTab":[{"key":"x","modifiers":1048576,"extra":1}],
      "editURL":[{"key":"q","modifiers":1048576}],
      "reload":[{"key":"k","modifiers":1048576,"priority":"mystery"}]},
      "gestures":{"modalEnabled":1,"unknown":true}}
    """#)
    check(bad.valid.isEmpty && bad.items.count==7,"Reject bare typing, reserved Quit, booleans as integers and unknown fields")
    let arc=load(#"""
    {"version":1,"userOverrides":[
      {"action":{"identifier":"addressBar"},"state":{"valid":{"_0":{"keyEquivalent":"e","deviceIndependentModifierFlags":1703936}}},"priority":"low","source":"userDefined"},
      {"action":{"identifier":"showLittleArc"},"state":{"unset":{}},"priority":"low","source":"userDefined"},
      {"action":{"identifier":"archiveTab"},"state":{"unset":{"extra":true}},"priority":"low","source":"userDefined"},
      {"action":{"identifier":"reloadPage"},"state":{"conflict":{}},"source":"userDefined","priority":"low"}]}
    """#)
    let plan=arc.preview(arc.valid)
    check(arc.valid.count==2 && plan.after.entries["newLittleWindow"]?.keys==[] &&
      plan.after.entries["editURL"]?.keys.first?.label=="⌥⇧⌘E","Arc v1 aliases, personal assignments and explicit unset only")
    check((try? ShortcutFile.decode(Data(#"{"userOverrides":[],"version":true}"#.utf8)))==nil &&
          (try? ShortcutFile.decode(Data(repeating:32,count:2_000_001)))==nil,"Malformed versions and oversized input rejected")
    let pin=m.state.space.active
    m.send("rank",pin,"","",1)
    let desk=Desktop.shared.settings(m,page:.shortcuts),nav=desk.nav
    let action=book.pin(m.state.tab(pin)!)
    nav.beginRecord(action.id)
    _=nav.handle(stroke("k",40,.option,panel:desk))
    check(!nav.problem.isEmpty && action.custom(m)==nil,"Pins require Command or Control")
    _=nav.handle(stroke("t",17,.command,panel:desk))
    check(nav.problem.contains("New Tab") && nav.recording==action.id,"Pins cannot silently displace built-in shortcuts")
    let flags:NSEvent.ModifierFlags=[.control,.shift,.option,.command]
    _=nav.handle(stroke("y",16,flags,panel:desk))
    await wait(290)
    capture("pin-keys",in:desk)
    check(action.chords(m).first?.label=="⌃⌥⇧⌘Y" && nav.capsWidth==344,"All five hyper-key caps are rendered")
    desk.close()
    m.send("rename",pin,"New name")
    m.send("open",0,original+"&other")
    let target=m.state.space.active
    await until("Second page loaded for pin routing") {m.active?.title=="Barc fixture"}
    check(route(stroke("y",16,flags)) && m.state.space.active==pin && m.active?.name=="New name",
      "Pin binding follows the tab identity after renaming")
    m.send("rank",pin,"","",0)
    m.send("choose",target)
    check(book.lookup(action.id,m)?.available==false && book.match(stroke("y",16,flags),in:m)==nil,
       "Unpinned tabs become unavailable without hijacking keystrokes")
    m.send("rank",pin,"","",2)
    check(book.match(stroke("y",16,flags),in:m)?.id==action.id,"Restoring a Favorite restores its shortcut")
  }
}
