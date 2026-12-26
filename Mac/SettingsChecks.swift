import SwiftUI

extension Checks {
  func exerciseSettings() async {
    let app=Desktop.shared,keys=app.keys
    m.send("memberName",0,"  Mira Sample  ")
    let pref=app.settings(m),nav=pref.nav
    let size=CGSize(width:684,height:650)
    func classic()->Bool {pref.frame.size==size && !pref.styleMask.contains(.resizable) && pref.contentView?.bounds.size==size}
    await wait(320)
    capture("account",in:pref)
    check(!pref.isVisible && classic() && nav.page == .sync && nav.title=="Mira" && nav.sections.count==8,
          "Classic Settings opens on a first-name member card at 684 by 650")
    check(m.pane == .none && m.page===p && app.settings(m)===pref,"Settings uses one separate window and keeps the browser intact")
    check(Set(nav.sections.flatMap(\.pages))==Set(PreferencePage.allCases),"All 21 pages remain reachable")
    for page in PreferencePage.allCases where page != .shortcuts && page != .sync {
      nav.show(page)
      await wait(page == .appIcon ? 360:85)
      check(classic() && nav.section.pages.contains(page) && pref.title==nav.title,"Classic "+page.rawValue+" title and geometry")
      if [.general,.appIcon,.sidebar,.views,.privacy,.reports,.pages,.profiles,.commandBar,.max].contains(page) {
        capture("settings-"+page.rawValue.replacingOccurrences(of:" ",with:"-"),in:pref)
      }
    }
    nav.show(.shortcuts)
    await wait(300)
    capture("shortcuts",in:pref)
    let motion=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    check(nav.keyPaneWidth==684 && nav.keycaps==["⌘","☺"] && nav.appearances==(motion ? 0:1),
          "Centered shortcuts pane measures 684 points and respects Reduce Motion")
    let target=keys["captureFullPage"]!
    keys.change(target,in:m,keys:[])
    nav.beginRecord(target.id)
    check(nav.recording==target.id && target.chords(m).isEmpty,"Record an explicitly cleared custom command")
    let held:NSEvent.ModifierFlags=[.shift,.control]
    let modifiers=NSEvent.keyEvent(with:.flagsChanged,location:.zero,modifierFlags:held,
      timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:pref.windowNumber,context:nil,
      characters:"",charactersIgnoringModifiers:"",isARepeat:false,keyCode:56)!
    _=nav.handle(modifiers)
    await wait(170)
    capture("recording",in:pref)
    check(nav.keycaps==["⌃","⇧"] && nav.capsWidth==134,"Two held modifiers draw 134 points of keycaps")
    _=nav.handle(stroke("=",24,held,panel:pref))
    await wait(180)
    capture("conflict",in:pref)
    check(nav.drawn[target.id]=="⌃⇧=!" && nav.drawn["addSplitView"]=="⌃⇧=!","Live list chips update and mark both affected rows")
    check(nav.recording==nil && nav.keycaps==["⌃","⇧","="] && nav.capsWidth==204,"Record immediately and draw 204 points of keycaps")
    check(keys.conflicts(m,for:target).map(\.id)==["addSplitView"] &&
      keys.conflicts(m,for:keys["addSplitView"]!).map(\.id)==[target.id],"Both involved commands identify the conflict")
    nav.beginRecord(target.id)
    _=nav.handle(stroke("u",32,panel:pref))
    check(nav.invalidKey && nav.recording != nil,"Plain typing cannot become a command")
    _=nav.handle(stroke("\u{1b}",53,panel:pref))
    check(nav.recording==nil && target.chords(m).first?.label=="⌃⇧=","Escape cancels recording without closing Settings")
    nav.beginRecord(target.id)
    _=nav.handle(stroke("\u{7f}",51,panel:pref))
    check(target.custom(m)?.keys==[] && keys.conflicts(m,for:keys["addSplitView"]!).isEmpty,"Delete clears and removes the warning")
    keys.change(target,in:m,reset:true)
    nav.selectedKey=nil
    for _ in 0..<2 {
      nav.show(.general);await wait(125)
      nav.show(.shortcuts);await wait(125)
    }
    check(nav.appearances==(motion ? 0:2),"Smiley plays on the first two visits only")
    app.essentials(m)
    await wait(160)
    if let tips=app.tips {
      check(tips.frame.size==CGSize(width:475,height:462) && !tips.isVisible,"Essential shortcuts uses a 475 by 462 panel")
      capture("essentials",in:tips)
      tips.close()
    } else {check(false,"Essential shortcuts panel")}
    _=nav.handle(stroke("f",3,.command,panel:pref))
    nav.query="website profile"
    check(nav.searching && nav.searchResults.contains(.containers),"Settings search reaches the correct child page")
    _=nav.handle(stroke("\u{1b}",53,panel:pref))
    _=nav.handle(stroke("\t",48,.control,panel:pref))
    check(nav.page == .appIcon && !nav.searching,"Escape leaves search and Control-Tab moves forward")
    _=nav.handle(stroke("\t",48,[.control,.shift],panel:pref))
    check(nav.page == .shortcuts,"Control-Shift-Tab moves back")
    nav.resize(false)
    nav.show(.sidebar)
    await wait(180)
    capture("expanded",in:pref)
    check(nav.sections.count==10 && nav.section.title=="Design" && pref.frame.size==CGSize(width:864,height:650)
      && pref.styleMask.contains(.resizable) && pref.windowWillResize(pref,to:CGSize(width:1100,height:690))==CGSize(width:864,height:690)
      && pref.contentView?.constraints.contains(where:{$0.firstAttribute == .width && $0.constant==864 && $0.isActive})==true,"Expanded Settings has ten sections and vertical resizing")
    m.send("dockIcon",0,"Lagoon")
    m.send("memberTint",0,"","",2)
    m.send("memberName",0,String(repeating:"x",count:241))
    m.persist()
    let state=try! JSONDecoder().decode(Workspace.self,from:Data(contentsOf:m.file!))
    check(state.prefs.dockIcon=="Lagoon" && state.prefs.memberName=="Mira Sample" && state.prefs.memberTint==2
          && (state.prefs.memberSince ?? 0)>0 && state.flag("expandedSettings"),"Read back the layout, member and icon from disk")
    _=nav.handle(stroke("w",13,.command,panel:pref))
    check(app.preferences==nil && m.page===p,"Closing Settings leaves the same web page")
    let reopened=app.settings(m)
    check(!reopened.nav.compact && reopened.nav.page == .sync && reopened.nav.title=="Mira","Reopen on Account in the saved layout")
    reopened.nav.resize(true)
    check(reopened.frame.size==size && !reopened.styleMask.contains(.resizable),"Return to the fixed classic size")
    reopened.close()
    let first=m.state.space.active
    m.send("rank",first,"","",2)
    m.send("flag",0,"recentRing","",1)
    m.send("flag",0,"edgeSplit","",1)
    m.send("open",0,original+"&pin=2")
    let other=m.state.space.active
    await until("Second page opens for classic controls") {m.active?.title=="Barc fixture"}
    check(m.highlighted(first) && !m.highlighted(other) && m.showsNewSplit,"Previous favicon and right-edge New Split are opt-in")
    capture("classic")
    m.handle("command")
    check(!m.showsNewSplit,"Edge action is unavailable under the command bar")
    m.dismiss()
    m.send("rank",other,"","",1)
    m.send("newFolder",0,"Tools & Reading")
    let parent=m.state.folderList.last!.id
    m.send("newFolder",parent,"<Today>")
    m.send("fileTab",other,"","",m.state.folderList.last!.id)
    m.send("rename",other,"A & B <script>")
    m.send("background",0,original+"&today=1")
    m.send("background",0,original+"&private-archive")
    let gone=m.state.tabs.first {$0.url.contains("private-archive")}!
    m.send("close",gone.id)
    m.send("note")
    m.send("body",m.state.space.active,"do not export this document")
    let bookmarks=SidebarExport.bookmarks.text(m.state)
    let markdown=SidebarExport.markdown.text(m.state)
    check(bookmarks.contains("&lt;script&gt;") && !bookmarks.contains("<script>") && !bookmarks.contains("today=1"),
      "Bookmark HTML escapes labels and excludes unpinned pages")
    check(markdown.contains("## Favorites\n- "+original) && markdown.contains("### <Today>\n- "+original+"&pin=2")
       && markdown.contains("- "+original+"&today=1") && !markdown.contains("private-archive")
       && !markdown.contains("do not export"),"Markdown preserves ordering and depth without archives or documents")
    let html=ImportReader.bookmarks(Data(bookmarks.utf8)),md=ImportReader.bookmarks(Data(markdown.utf8))
    check(html.count==2 && html.last?.title=="A & B <script>" && html.last?.folders.last=="<Today>",
       "Bookmark round trip retains HTML-sensitive names")
    check(md.count==3 && md.last?.folders==["Tools & Reading","<Today>"],"Markdown round trip reads Pi-style bare addresses")
  }
}
