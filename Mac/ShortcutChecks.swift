import AppKit

extension Checks {
  func stroke(_ key:String,_ code:UInt16,_ flags:NSEvent.ModifierFlags=[],repeatKey:Bool=false,
              panel:NSWindow?=nil)->NSEvent {
    NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:ProcessInfo.processInfo.systemUptime,
      windowNumber:(panel ?? window).windowNumber,context:nil,characters:key,charactersIgnoringModifiers:key,
      isARepeat:repeatKey,keyCode:code)!
  }
  @discardableResult func route(_ event:NSEvent,through page:Page?=nil)->Bool {
    let host=window as! BarcWindow
    if let page,let surface=page.surface { host.makeFirstResponder(surface) }
    let taken=host.shortcuts.run(event,in:host,desktop:.shared)
    if !taken {page?.surface?.keyDown(with:event)}
    page?.surface?.keyUp(with:event)
    return taken
  }
  func exerciseBindings() async {
    let host=Desktop.shared,keys=host.keys
    var allKeys=[Chord:String](), duplicates=[String]()
    for row in keys.items {
      for key in row.chords(m) {
        if let other=allKeys[key] {duplicates.append(other+" and "+row.id)}
        allKeys[key]=row.id
      }
    }
    check(duplicates.isEmpty && allKeys.count>=45,"No duplicate default shortcuts")
    check(keys["newWindow"]!.chords(m).first?.label=="⌘N" &&
      keys["openLibrary"]!.priority(m) == .website && keys["toggleSidebar"]!.priority(m) == .both,
      "First-run priorities distinguish app, shared and website shortcuts")
    let open=keys["newWindow"]!, little=keys["newLittleWindow"]!, library=keys["openLibrary"]!
    let alternate=Chord("n",[.option,.shift,.command])
    let second=Chord("k",[.control,.shift,.command])
    keys.change(open,in:m,keys:[alternate],priority:.browser)
    keys.change(little,in:m,keys:[second],priority:.both)
    keys.change(library,in:m,priority:.website)
    check(open.menu.keyEquivalent=="n" && open.menu.keyEquivalentModifierMask==alternate.flags &&
      little.chords(m).first?.label=="⌃⇧⌘K" && little.priority(m)==KeyPreference.both,"Customized menu and preferences agree")
    m.persist()
    let saved=try! JSONDecoder().decode(Workspace.self,from:Data(contentsOf:m.file!))
    check(saved.prefs.bindings==m.state.prefs.bindings && saved.prefs.bindings?.count==3,"Three preferences survive disk reload")
    check(!route(stroke("n",45,.command),through:p) && host.models.count==1,"Replacing a shortcut removes the old one")
    keys.layout.simulated=["n","t","k","l"]
    func verifyWindow(_ name:String) async {
      await until(name+" opens exactly one new window") {host.models.count==2}
      let other=host.models.values.first {$0 !== m}!
      check(!other.little && !other.isPrivate && !other.blankWindow && other.pane == .command,
        name+" opens a regular window on the command bar")
      host.runAction("Close Tab",in:other)
      await until(name+" closes without disturbing the original") {host.models.count==1 && m.page===p}
    }
    route(stroke("N",45,alternate.flags),through:p)
    await verifyWindow("US character")
    let fallback=stroke("Т",45,alternate.flags)
    check(keys.match(fallback,in:m)==nil,"A typable Latin N never falls back to position")
    keys.layout.simulated=["т","е","л"]
    route(fallback,through:p)
    await verifyWindow("Cyrillic layout position")
    keys.change(open,in:m,keys:[])
    check(keys.match(fallback,in:m)==nil && open.menu.keyEquivalent.isEmpty &&
      open.custom(m) != nil && little.chords(m).first==second,"An explicit clear keeps other assignments")
    keys.layout.simulated=nil
    keys.change(open,in:m,reset:true)
    let sidebar=keys["toggleSidebar"]!
    _=await eval(p,"""
      window.hits=[];window.trap=true;
      document.querySelector('input').focus();
      window.addEventListener('keydown',e=>{hits.push(e.key);if(trap)e.preventDefault()});true
    """)
    let was=m.state.sidebar
    let press=stroke("s",1,.command)
    keys.change(sidebar,in:m,priority:.website)
    check(route(press,through:p),"Offer website-first shortcut to the focused page")
    await wait(260)
    check(await eval(p,"hits.join('|')") as? String=="s" && was==m.state.sidebar,"The website consumed its shortcut")
    _=await eval(p,"trap=false;true")
    route(press,through:p)
    await until("An unclaimed shortcut reaches Barc once") {m.state.sidebar != was}
    _=await eval(p,"trap=true;true")
    keys.change(sidebar,in:m,priority:.browser)
    route(press,through:p)
    check(await eval(p,"hits.length") as? Int==2 && was==m.state.sidebar,"Prefer Barc runs before the page")
    keys.change(sidebar,in:m,priority:.both)
    route(press,through:p)
    await until("Use Both offers a second press") {m.notice.contains("⌘S again")}
    route(stroke("s",1,.command,repeatKey:true),through:p)
    check(m.state.sidebar==was,"A held key cannot accept the offer")
    route(press,through:p)
    check(m.state.sidebar != was && m.notice.isEmpty,"The second physical press accepts exactly once")
    check(await eval(p,"hits.length") as? Int==4,"The page received the first and repeated key but not the accepted one")
    m.send("sidebar")
    let right=keys["focusPaneRight"]!,left=keys["focusPaneLeft"]!
    let leftArrow=Chord("\u{f702}",[.command,.control])
    let rightArrow=Chord("\u{f703}",[.command,.control])
    let modifiers:NSEvent.ModifierFlags=[.command,.control,.numericPad,.function]
    let leftEvent=stroke(leftArrow.key,123,modifiers), rightEvent=stroke(rightArrow.key,124,modifiers)
    keys.change(keys["previousTab"]!,in:m,keys:[])
    keys.change(keys["nextTab"]!,in:m,keys:[])
    keys.change(left,in:m,keys:[leftArrow])
    keys.change(right,in:m,keys:[rightArrow])
    check(route(leftEvent,through:p),"With no split, dispatch the arrow to the page before AppKit menus")
    check(await eval(p,"hits.at(-1)") as? String=="ArrowLeft","Editor observed an unbound left arrow")
    m.send("split",0,original+"&side","right")
    let other=m.page!
    await until("Both keyboard target panes are live") {p.surface != nil && other.surface != nil && other.title=="Barc fixture"}
    _=await eval(other,"document.querySelector('input').focus();window.hits=[];onkeydown=e=>{hits.push(e.key);e.preventDefault()};true")
    route(leftEvent,through:other)
    check(m.page===p && window.firstResponder===p.surface,"Move to the left pane through focused text")
    check(await eval(other,"hits.length") as? Int==0,"Pane focus shortcut is taken before the website")
    route(rightEvent,through:p)
    check(m.page===other && window.firstResponder===other.surface,"Return to the right pane")
    keys.change(left,in:m,priority:.website)
    route(leftEvent,through:other)
    check(await eval(other,"hits.join()") as? String=="ArrowLeft" && m.page===other,
          "Site-first arrow stays in the editor")
    keys.change(left,in:m,keys:[])
    check(!route(leftEvent,through:other),"Cleared arrow passes through the normal responder")
    check(await eval(other,"hits.length") as? Int==2 && m.page===other,"Cleared arrow still reaches the page")
    check(keys.save([],in:m) && open.chords(m)==open.defaults,"Reset all restores original menu chords")
    check(keys["piNewNote"]!.chords(m).isEmpty && keys["piNewNoteSplit"]!.chords(m).isEmpty,"Note bindings start disabled")
    m.send("flag",0,"noteKeys","",1)
    keys.refresh(m)
    check(keys["piNewNote"]!.chords(m).first?.label=="⌃⇧N" && keys["piNewNoteSplit"]!.chords(m).first?.label=="⌃⌥N",
      "Both optional note shortcuts can be enabled")
    keys.change(keys["newTab"]!,in:m,keys:[Chord("n",[.control,.option])])
    check(keys["piNewNoteSplit"]!.chords(m).isEmpty && keys["piNewNote"]!.chords(m).count==1,
      "An explicit binding takes precedence over an optional note default")
    keys.change(keys["newTab"]!,in:m,reset:true)
    route(stroke("n",45,[.control,.option]),through:other)
    check(await eval(other,"hits.at(-1)") as? String=="n" && m.page===other,"The site can claim an optional note shortcut")
    _=await eval(other,"onkeydown=null;true")
    route(stroke("n",45,[.control,.option]),through:other)
    await until("Control-Option-N creates a note in the same split") { m.active?.kind=="note" && m.state.shown.count==3 }
  }
}

extension Checks {
  func exerciseChooser() async {
    let host=Desktop.shared
    let originalProfile=m.state.space.profile
    m.send("newSpace",0,"Work")
    let profile=m.state.space.profile
    m.send("open",0,original+"&work")
    let work=m.page!
    await until("Work opened in a new profile") {work.surface != nil && work.title=="Barc fixture" && profile != originalProfile}
    check(await eval(work,"document.cookie='who=work; path=/';document.cookie") as? String=="who=work","Work has an independent cookie")
    m.send("flag",0,"windowChooser","",1)
    let new=host.keys["newWindow"]!
    let override=Chord("n",[.control,.option,.shift])
    for scenario in ["fresh","assigned","cleared"] {
      if scenario=="assigned" {host.keys.change(new,in:m,keys:[override])}
      if scenario=="cleared" {host.keys.change(new,in:m,keys:[])}
      let required=["fresh":"⌘N","assigned":"⌃⌥⇧N","cleared":""][scenario]!
      check((new.chords(m).first?.label ?? "")==required,scenario+" chooser binding")
      if scenario=="cleared" {
        check(!route(stroke("n",45,.command),through:work) && host.chooser==nil,"Removed New Window shortcut stays clear")
        host.runAction("Choose New Window…",in:m)
      } else {
        route(stroke("n",45,scenario=="fresh" ? .command:override.flags),through:work)
      }
      check(host.chooser != nil && host.models.count==1,scenario+" chooser opens without creating a window")
      let panel=host.chooser!
      if scenario=="fresh" {
        check(panel.contentView?.bounds.size==CGSize(width:496,height:416),"Chooser dimensions")
        capture("chooser",in:panel)
      }
      _=panel.handle(stroke("\u{1b}",53,panel:panel))
      check(host.chooser==nil && host.models.count==1,scenario+" chooser cancels")
      host.runAction("Choose New Window…",in:m)
      let next=host.chooser!
      _=next.handle(stroke("2",19,panel:next))
      check(host.chooser==nil && host.models.count==2,scenario+" number two opens one window")
      let blank=host.models.values.first { $0 !== m }!
      check(blank.blankWindow && blank.pane == .command && blank.state.space.profile==profile &&
          blank.state.visible.isEmpty,scenario+" blank window inherits Work with an independent list")
      blank.submit(original+"&blank")
      await until(scenario+" blank window displays the page") {blank.page?.title=="Barc fixture"}
      check(await eval(blank.page!,"document.cookie") as? String=="who=work",scenario+" blank window shares the Work cookie")
      blank.window?.close()
      check(m.state.visible.count==1 && m.page===work && host.models.count==1,scenario+" blank page stays out of Work’s list")
    }
    host.chooseWindow(m)
    let panel=host.chooser!
    panel.move(.little,by:-1)
    check(panel.choices==[.shared,.blank,.little,.incognito],"Window type moves by one row")
    panel.close()
    host.chooseWindow(m)
    let later=host.chooser!
    _=later.handle(stroke("\u{f700}",126,panel:later))
    check(later.index==3 && later.choices[3] == .incognito,"Up wraps to the saved last choice")
    _=later.handle(stroke("\r",36,panel:later))
    let incognito=host.models.values.first { $0 !== m }!
    check(incognito.isPrivate && incognito.file==nil && incognito.pane == .command,"Return opens an Incognito command bar")
    incognito.submit(original+"&incognito")
    await until("Private page loaded") {incognito.page?.title=="Barc fixture"}
    check(await eval(incognito.page!,"document.cookie") as? String=="","Incognito cannot see the Work cookie")
    incognito.window!.close()
    host.runAction("New Window Without Chooser",in:m)
    check(host.models.count==2 && host.chooser==nil,"Direct command bypasses the enabled chooser")
    host.models.values.first {$0 !== m}!.window?.close()
  }
}
