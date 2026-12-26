import AppKit

private struct WindowSeed:Decodable {
  let space:UUID,name:String,profile:String?,tab:UUID,url:String
}
extension Checks {
  func testWindowLayout() async {
    do {try await layoutFlow()}
    catch {check(false,"Window layout failed \(error)")}
  }
  private func layoutFlow() async throws {
    func file(_ name:String)->URL {folder.appendingPathComponent(name)}
    let test=try JSONDecoder().decode([WindowSeed].self,from:Data(contentsOf:file("destinations.json")))
    check(test.count==2 && test[0].profile==nil && test[1].profile=="Work","Pi two-profile sidebar loaded")
    let home=m.state.current
    m.send("renameSpace",0,test[0].name)
    m.send("navigate",p.tabID,test[0].url)
    await until("Home page loaded for the workspace") {self.p.title=="workspace1" && !self.p.loading}
    _=await eval(p,"document.querySelector('input').value='Home draft'")
    m.send("newSpace",0,test[1].name)
    let work=m.state.current
    check(m.state.space.profile != 1,"Work uses an independent browser profile")
    m.send("open",0,test[1].url)
    let site=m.page!
    await until("Work page loaded for the workspace") {site.title=="workspace2" && !site.loading}
    _=await eval(site,"window.liveToken='Work draft'")
    let keys=["space-\(home)":test[0].space,"space-\(work)":test[1].space,
              "tab-\(p.tabID)":test[0].tab,"tab-\(site.tabID)":test[1].tab]
    try FileManager.default.createDirectory(at:m.root,withIntermediateDirectories:true)
    try JSONEncoder().encode(keys).write(to:m.root.appendingPathComponent("Script Objects.json"))
    let desktop=Desktop.shared
    let source=file("source-layout.json")
    let bytes=try WindowLayout.read(source)
    let review=try ReviewedLayout(bytes,in:m)
    let labels=review.choices.map(\.status)
    check(labels==["ready","confirm","missingSpace","excludedPrivate","excludedBlank"],
          "Exact match, changed profile, missing Space and two exclusions")
    let panel=WindowReview(review)
    check(panel.checked==[0] && panel.toggles.count==5 && panel.toggles[1].isEnabled &&
          panel.toggles.dropFirst(2).allSatisfy{!$0.isEnabled},"Only the exact match starts checked")
    let before=desktop.models.count
    panel.toggles[1].state = .on
    panel.toggles[3].state = .on
    check(panel.checked==[0,1],"A disabled checkbox remains excluded")
    var changed=bytes
    changed.append(32)
    do {
      _=try review.open(selected:panel.checked,verify:changed,in:m)
      check(false,"Reject a modified file")
    } catch WindowLayout.Problem.changed {check(true,"Reject a file that changed during preview")}
    m.send("renameSpace",0,"Changed")
    do {
      _=try review.open(selected:panel.checked,verify:bytes,in:m)
      check(false,"Reject a changed target")
    } catch WindowLayout.Problem.changed {check(true,"Reject a changed Space during preview")}
    m.send("renameSpace",0,test[1].name)
    check(desktop.models.count==before,"No windows opened on stale review")
    let opened=try review.open(selected:Set(0...6),verify:WindowLayout.read(source),in:m)
    let fresh=desktop.models.count-before
    let verified=opened.filter { copy in
      review.choices.contains{$0.tab==copy.active?.id && $0.space==copy.state.current && $0.eligible}
    }.count
    let report:Object=["statuses":labels.joined(separator:","),"opened":opened.count,"new":fresh,"selected":verified]
    try JSONSerialization.data(withJSONObject:report).write(to:file("layout-result.json"))
    check(opened.count==2 && fresh==2 && verified==2,"Restoring just the two reviewed rows adds two selected browser windows")
    check(opened[0].page===p && opened[1].page===site && m.page===site && m.state.tabs.count==2,
          "The original selection, both live pages and the sidebar survive")
    check(await eval(p,"document.querySelector('input').value") as? String=="Home draft","Home keeps its form contents")
    check(await eval(site,"window.liveToken") as? String=="Work draft","Work keeps its JavaScript state")
    opened[0].window?.close()
    opened[1].window?.close()
    check(desktop.models.count==before,"Closing restored windows leaves the original")
    let second=desktop.newWindow(from:m,targetSpace:home,selection:p.tabID)
    let incognito=desktop.newWindow(privateMode:true)
    incognito.send("renameSpace",0,"PrivateProbe")
    let blank=desktop.newWindow(from:m,blank:true)
    let local=desktop.newWindow(localFiles:true)
    let card=desktop.newWindow(little:true,from:m)
    let snapshot=WindowLayout.capture(desktop)
    check(snapshot.windows.count==2 && second.page===p,
          "Only regular windows go in the portable layout")
    let exported=try snapshot.encode()
    try exported.write(to:file("recovered-layout.json"))
    let loaded=try ReviewedLayout(exported,in:m)
    check(loaded.choices.map(\.status)==["ready","ready"],"The normal export restores both IDs exactly")
    let moved=WindowLayout(windows:snapshot.windows.map { r in
      var copy=r;copy.spaceID=UUID();copy.tabID=UUID()
      return copy
    })
    let remapped=try moved.preview(m)
    check(remapped.allSatisfy{$0.status=="confirm"} && Set(remapped.map(\.tab))==Set([p.tabID,site.tabID]),
          "Reassigned IDs match names, profiles and page codes only after review")
    let probe="probe_\(UUID().uuidString)"
    let declined=WindowLayout(windows:[.init(kind:"incognito",spaceTitle:probe),.init(kind:"blank",profile:probe)])
    let redacted=try WindowLayout.decode(JSONEncoder().encode(declined))
    check(redacted.windows.allSatisfy{$0.spaceTitle==nil && $0.profile==nil && $0.tabID==nil},
          "Excluded records discard their other fields")
    for name in ["false","true","2","null","\"1\""] {
      let invalid=Data("{\"piWorkspaceFormat\":\(name),\"windows\":[{}]}".utf8)
      check((try? WindowLayout.decode(invalid))==nil,"Refuse unsupported version \(name)")
    }
    let invalid=Data(#"{"piWorkspaceFormat":1,"windows":[{"kind":"regular","url":"https://example.org/"},{"kind":"regular","tabMatch":"short"}]}"#.utf8)
    let invalidRows=try WindowLayout.decode(invalid)
    check(invalidRows.windows.map(\.kind)==["unsupported","unsupported"],"A supplied address or short match key cannot open a page")
    let duplicate=WindowLayout(windows:Array(repeating:.init(),count:129))
    check((try? duplicate.encode())==nil,"Limit workspace count before presentation")
    check((try? WindowLayout.decode(Data(count:1_048_577)))==nil,"Refuse an oversized layout")
    let symlink=file("link.json")
    try FileManager.default.createSymbolicLink(at:symlink,withDestinationURL:source)
    check((try? WindowLayout.read(symlink))==nil,"Refuse a symbolic link")
    for store in [incognito,blank,card,local,second] {store.window?.close()}
    check(desktop.models.count==1,"The fixture releases all added windows")
    let cmd="Restore Window Layout…"
    check(NSApp.mainMenu?.items.contains(where:{$0.submenu?.item(withTitle:cmd) != nil})==true,"Restore Window Layout is reachable from the menu")
    WindowReview.present(in:m)
    await until("The workspace choice is attached as a native sheet") {self.window.attachedSheet != nil}
    if let sheet=window.attachedSheet {window.endSheet(sheet,returnCode:.alertThirdButtonReturn)}
    await until("Cancellation leaves both tabs untouched") {self.window.attachedSheet==nil && self.m.state.tabs.count==2}
  }
}
