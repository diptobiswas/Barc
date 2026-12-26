import AppKit

extension Checks {
  func exerciseHandoff() async {
    let desktop=Desktop.shared,handoff=desktop.handoff
    var lines=[String]()
    func report(_ name:String) {
      lines.append("handoff \(name): "+(handoff.offered?.absoluteString ?? "none"))
      check(handoff.activity==nil,"No published activity for fixture \(name)")
    }
    func use(_ w:Store) {
      desktop.windowDidBecomeKey(Notification(name:NSWindow.didBecomeKeyNotification,object:w.window))
    }
    func address(_ n:String)->URL {URL(string:testURL("page.html?n=pi-"+n))!}
    use(m)
    check(desktop.application(NSApp,willContinueUserActivityWithType:NSUserActivityTypeBrowsingWeb) &&
          !desktop.application(NSApp,willContinueUserActivityWithType:"com.example.unknown"),"Accept browsing activity only")
    let request=NSUserActivity(activityType:NSUserActivityTypeBrowsingWeb)
    check(!desktop.application(NSApp,continue:request,restorationHandler:{_ in}),"An activity without a page cannot navigate")
    check(WebHandoff.eligible(URL(string:"https://name:password@example.test"))==nil &&
          WebHandoff.eligible(URL(string:"custom://document"))==nil && WebHandoff.eligible(folder)==nil,
          "No credentialed, local or non-web offers")
    m.saveRoute(LinkRoute(),fallback:true)
    desktop.application(NSApp,open:[address("inbound")])
    await until("Pi inbound external link reaches a regular tab") {self.m.active?.title=="Fixture pi-inbound"}
    check(handoff.offered==address("inbound"),"Handoff tracks the committed web address")
    report("piInbound")
    let file=folder.appendingPathComponent("Pages/page.html")
    desktop.application(NSApp,open:[file])
    await until("Pi’s local file loads its real markup in Blood") {
      self.m.page?.openedFile==file && self.m.page?.lastFrame != nil && self.m.page?.title=="Fixture 0"
    }
    let local=m.page!
    check(await eval(local,"document.querySelectorAll('.row').length") as? Int==200,"Loaded the complete local page script and DOM")
    check(!local.engine.localFiles && m.active?.url=="about:blank","Keep renderer file access off and file paths out of the sidebar")
    lines.append("browser windows piFile: kind=normal tabs=\(m.state.visible.count) open="+local.url)
    report("piLocal")
    m.reload()
    await until("Reload reopens just the chosen file on the same tab") {
      self.m.page !== local && self.m.page?.title=="Fixture 0" && self.m.page?.tabID==local.tabID
    }
    m.handle("edit")
    check(m.query==file.absoluteString,"Local address shown on edit")
    m.submit(address("regular").absoluteString)
    await until("The same tab navigates back to the web") {
      self.m.active?.title=="Fixture pi-regular" && self.m.page?.openedFile==nil && handoff.offered==address("regular")
    }
    report("piRegular")
    let secret=desktop.newWindow(privateMode:true,url:address("private").absoluteString,from:m)
    use(secret)
    await until("Incognito receives a committed page") {secret.active?.title=="Fixture pi-private"}
    lines.append("browser windows piPrivateWindow: kind=\(secret.isPrivate ? "incognito":"normal") tabs=\(secret.state.visible.count) open="+(secret.page?.url ?? ""))
    report("piPrivate")
    request.webpageURL=address("resume")
    check(desktop.application(NSApp,continue:request,restorationHandler:{_ in}),"Accept an incoming browsing activity")
    await until("An incoming activity uses the external link route even with Incognito in front") {
      self.m.active?.title=="Fixture pi-resume" && secret.active?.title=="Fixture pi-private"
    }
    check(handoff.offered==nil,"A background web page cannot expose an Incognito window")
    secret.window?.close()
    use(m)
    check(handoff.offered==address("resume"),"Refocusing offers the selected regular tab")
    let text=folder.appendingPathComponent("Pages/fixture.txt")
    let sample="<input> & …"
    try! sample.write(to:text,atomically:true,encoding:.utf8)
    check(m.showFile(text),"Open a selected text file")
    let plain=m.page!
    await until("Plain text rendered") {!plain.loading && plain.lastFrame != nil}
    check(await eval(plain,"document.querySelector('pre')?.textContent") as? String==sample,"Open text literally, including markup characters")
    let alias=folder.appendingPathComponent("Pages/linked.txt")
    try! FileManager.default.createSymbolicLink(at:alias,withDestinationURL:text)
    check(PickedDocument(alias)==nil && PickedDocument(address("inbound"))==nil && PickedDocument(folder)==nil,
          "Only approved regular local documents reach the file reader")
    try! lines.joined(separator:"\n").write(to:folder.appendingPathComponent("handoff-events"),atomically:true,encoding:.utf8)
  }
}
