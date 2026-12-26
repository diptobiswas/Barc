import AppKit

extension Checks {
  private func sessionEvent(_ line:String) {
    let path=folder.appendingPathComponent("session-events")
    let prior=(try? String(contentsOf:path,encoding:.utf8)) ?? ""
    try! (prior+line+"\n").write(to:path,atomically:true,encoding:.utf8)
  }

  func exerciseSession() async {
    let desktop=Desktop.shared,args=CommandLine.arguments
    let cycle=args.contains("--cycle-1") ? 1:args.contains("--cycle-2") ? 2:0
    await until("Launch \(cycle) has a committed document and a native page surface") {
      !self.p.loading && self.p.surface != nil && self.p.journey != nil && self.p.lastFrame != nil
    }
    if cycle==0 {await until("Isolated initial window") {self.p.title=="Barc fixture"}}
    else {check(!m.family.sessionHistory.positions.isEmpty,"Read a layout matching these exact workspace bytes")}
    if args.contains("--session-only") {await twice(cycle)}
    if args.contains("--privatehistory-only") {await privacySession(cycle)}
    if args.contains("--restorewindows-only") {await manyWindows(cycle)}
    desktop.saveAtQuit()
    check(m.family.sessionHistory.finished,"Workspace and navigation state saved before tearing down windows")
  }

  private func twice(_ cycle:Int) async {
    func record(_ stage:String,_ name:String,back:Bool,count:Int) {
      let tabs=m.state.visible.filter{$0.rank==0}.count
      let enabled=m.page?.canBack==true || (m.active?.referrer ?? 0)>0
      let url=m.active?.url ?? ""
      sessionEvent("back \(stage): selected=\(url) back=\(enabled ? 1:0) today=\(tabs)")
      check(url==testURL("page.html?n="+name) && enabled==back && tabs==count,"Back state at \(stage)")
    }
    func scroll(_ stage:String) async {
      let y=(await eval(m.page!,"window.scrollY") as? NSNumber)?.intValue ?? -1
      sessionEvent("scroll \(stage): \(y)")
      check(y==1500,"Scroll offset at \(stage)")
    }
    func span(_ page:Page)->Int { (page.journey?.entries.count ?? 0)/2 }
    if cycle==0 {
      let actions=try! JSONDecoder().decode([String].self,from:Data(contentsOf:folder.appendingPathComponent("gestures.json")))
      m.send("open",0,testURL("page.html?n=first"))
      let owner=m.page!
      m.send("close",p.tabID)
      await until("First entry opens on its own tab") {owner.title=="first" && span(owner)==1}
      _=await gesture(owner,actions[0])
      await until("Pi's location change appends a history entry") {owner.title=="second" && span(owner)==2 && owner.canBack}
      _=await eval(owner,"document.querySelector('input').value='do-not-restore'")
      check(await gesture(owner,actions[1]) as? String=="scrolled","Pi's scroll gesture")
      await until("Blood reports the committed root scroll offset") {owner.sessionJourney?.top==1500}
      await scroll("before")
      check(await gesture(owner,actions[2]) as? String=="clicked","Pi's target blank link gesture")
      await until("A click opens its destination in another tab") {
        self.m.page?.title=="link" && self.m.active?.referrer==owner.tabID && self.m.page?.loading==false
      }
      record("before","link",back:true,count:2)
    } else {
      let n=span(p)
      sessionEvent("opens with \(n) page\(n==1 ? "":"s") of history")
      check(n==1,"A linked tab starts with one committed entry only")
      record(cycle==1 ? "firstRestart":"relaunched","link",back:true,count:2)
      if cycle==2 {
        m.back()
        await until("Back reopens the source page with both visits") {
          guard let page=self.m.page else {return false}
          return page.title=="second" && page.canBack && !page.loading && span(page)==2
        }
        sessionEvent("opens with \(span(m.page!)) pages of history")
        record("returned","second",back:true,count:1)
        await until("The restored surface has scrolled") {self.m.page?.sessionJourney?.top==1500}
        await scroll("returned")
        check(await eval(m.page!,"document.querySelector('input').value") as? String=="","Page form data stays out of the history file")
        m.back()
        await until("Back navigates to the first document") {self.m.active?.title=="first" && self.m.page?.canBack==false}
        record("history","first",back:false,count:1)
        check(m.page?.canNext==true,"The forward entry survives navigation")
        m.page!.history(1)
        await until("Forward works after two launches") {self.m.active?.title=="second" && self.m.page?.canBack==true}
        validateSavedJourneys()
        let live=m.page!
        check(m.send("clearHistory"),"Clear History for this profile")
        let saved=try! JSONDecoder().decode(SessionHistory.Saved.self,from:Data(contentsOf:folder.appendingPathComponent("workspace.resume")))
        check(!saved.visits.contains{$0.history.entries.contains(testURL("page.html?n=first"))},"Cleared visits cannot return through a quit or sleep")
        check(live.canBack && live.sessionJourney?.entries.count==2,"Live Back remains available in memory after clearing saved visits")
      }
    }
  }

  private func validateSavedJourneys() {
    let entries:[Object]=(0..<24).map {["url":testURL("entry-\($0)"),"title":"Entry \($0)"]}
    var a=PageJourney(entries:entries,at:11)!
    let addr=a.current
    a.top=99
    let trimmed=a.persistent(at:addr)
    check(trimmed?.entries.count==26 && trimmed?.index==6 && trimmed?.top==0 && trimmed?.current==addr,
          "Limit to six entries on each side and skip tiny offsets")
    check(a.persistent(at:testURL("changed"))==nil,"Reject stale history")
    a.entries[20]="https://user:secret@example.test/"
    check(a.persistent(at:addr)==nil,"Reject credentials in a journal")
    a.entries[20]="file:///tmp/local"
    check(a.persistent(at:addr)==nil,"Reject a local URL in a journal")
    a.index=Int.max
    check(a.persistent(at:addr)==nil,"Reject an invalid current entry before indexing")
    let cache=RestCache()
    m.family.sessionHistory.read(m.file!,workspace:Data(),model:m.state,cache:cache)
    check(cache.count==0,"Mismatched sidebar bytes cannot attach stale history")
  }

  private func privacySession(_ cycle:Int) async {
    let desktop=Desktop.shared
    func report(_ stage:String) {
      sessionEvent("browser windows \(stage): count=\(desktop.models.count)")
      for store in desktop.models.values {
        let tabs=store.state.tabs.filter{$0.archived==0}.count
        let open=store.state.space.active>0
        let group=store.isPrivate ? "incognito":"normal"
        let listed=store.file != nil
        sessionEvent("browser windows \(stage): kind=\(group) listed=\(listed ? 1:0) tabs=\(tabs) open=\(open ? 1:0) commandBar=\(store.pane == .command ? 1:0) pages=\(store.pages.count)")
      }
    }
    if cycle==0 {
      m.send("navigate",p.tabID,testURL("page.html?n=main"))
      await until("Loaded the normal window") {self.p.title=="main"}
      desktop.open(.incognito,from:m)
      guard let secret=desktop.models.values.first(where:{$0.isPrivate}) else {check(false,"Create Incognito");return}
      check(secret.family !== m.family && secret.file==nil && secret.pane == .command,"Incognito starts in an unsaved family")
      report("opened")
      secret.dismiss()
      report("dismissed")
      secret.handle("command")
      secret.query=testURL("page.html?n=pi-incognito-47953")
      secret.submit(secret.query)
      await until("Loaded the isolated Incognito marker") {secret.page?.title=="pi-incognito-47953"}
      report("page")
      secret.window?.close()
      await until("Closing the last private window releases its pages") {secret.family.engines.isEmpty && desktop.models.count==1}
      report("closed")
    } else {
      check(desktop.models.count==1 && m.active?.title=="main" && !m.isPrivate,"Normal window only after restart \(cycle)")
      report(cycle==1 ? "restored":"twice")
      if cycle==2 {
        report("audited")
        m.handle("command")
        m.query="pi-incognito"
        let rows=CommandBar(m:m).results
        sessionEvent("command bar rows audited: open=\(m.pane == .command ? 1:0)")
        check(rows.allSatisfy{!($0.url+$0.title).contains("pi-incognito-47953")},"No private URL in normal suggestions after either restart")
        m.dismiss()
      }
    }
  }
  private func manyWindows(_ cycle:Int) async {
    let desktop=Desktop.shared
    let homeURL=testURL("page.html?n=home")
    let workURL=testURL("page.html?n=work")
    let deepURL=testURL("page.html?n=deep")
    if cycle==0 {
      let home=m.state.current
      m.send("navigate",p.tabID,homeURL)
      await until("Home loaded") {self.m.active?.title=="home"}
      m.send("rank",p.tabID,"","",1)
      m.send("navigate",p.tabID,deepURL)
      await until("Pin took a detour") {self.m.active?.title=="deep" && self.m.active?.home==homeURL}
      m.send("newSpace",0,"Work")
      m.send("open",0,workURL)
      await until("Work loaded in a second profile") {self.m.active?.title=="work"}
      let linked=desktop.newWindow(from:m,targetSpace:home,selection:p.tabID)
      linked.send("sidebar")
      let privateStore=desktop.newWindow(privateMode:true,from:m)
      _=desktop.newWindow(little:true,url:testURL("page.html?n=fresh"),from:m)
      _=desktop.newWindow(from:m,blank:true)
      check(m.family.regular.count==2 && privateStore.family !== m.family && desktop.models.count==5,
            "Two normal windows, Little, Blank and Incognito")
      linked.window?.setContentSize(NSSize(width:905,height:639))
      sessionEvent("normal=\(m.family.regular.count) total=\(desktop.models.count)")
    } else if cycle==1 {
      guard let linked=m.family.regular.first(where:{$0 !== m}) else {check(false,"Restored companion window");return}
      check(desktop.models.count==2 && m.active?.url==workURL && linked.active?.url==deepURL &&
            linked.state.space.profile != m.state.space.profile,"Independent Space, profile and selection restored")
      check(linked.state.sidebar != m.state.sidebar && linked.window?.frame.width==905,
            "Restored window size and sidebar visibility")
      await until("Both documents finish loading") {linked.page?.title=="deep" && self.p.title=="work"}
      check(m.family.engines.count==2,"A renderer per restored profile")
      m.send("flag",0,"restoreWindows","",0)
      m.send("flag",0,"resetPinsAtLaunch","",1)
      sessionEvent("restored=\(desktop.models.count) profiles=\(m.family.engines.count)")
    } else {
      check(desktop.models.count==1 && m.active?.url==workURL,"Restore only the active window when requested")
      guard let item=m.state.tabs.first(where:{$0.home==homeURL}) else {check(false,"Retained pin");return}
      check(item.url==homeURL,"Reset pinned tab at launch")
      m.send("choose",item.id)
      await until("Opening a reset pin shows its own document") {self.m.page?.title=="home" && self.m.page?.canBack==false}
      sessionEvent("activeOnly=\(desktop.models.count) home=\(m.active?.url==homeURL)")
    }
  }
}
