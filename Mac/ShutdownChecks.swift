import AppKit

extension Checks {
  func exerciseShutdown() async {
    // The app often closes a temporary browser while a page is sending its
    // last state updates. Exercise a full pipe, an open target and immediate
    // cancellation without blocking the AppKit thread on a writer.
    let large=String(repeating:"x",count:384*1024)
    let total=24
    var completed=0
    var delayed=0
    for index in 0..<total {
      let browser=Engine()
      var target=""
      browser.send("create") { r in
        completed+=1
        target=r["targetId"] as? String ?? ""
      }
      if index%2==0 {
        await until("Fresh target \(index) ready before stress close") {!target.isEmpty}
        browser.send("attach",["text":target]) { _ in completed+=1 }
      }
      browser.send("attach",["text":large]) { _ in completed+=1 }
      for _ in 0..<18 {
        browser.send("extensions") { _ in completed+=1 }
      }
      browser.stop()
      browser.stop()
      browser.send("create") { r in if r["error"] != nil {delayed+=1} }
      check(browser.failed && browser.events.isEmpty,"Close \(index) leaves no live handlers")
      await wait(15)
    }
    await wait(160)
    check(completed==total*20+total/2 && delayed==total,"Every pending callback returned once and late submissions were rejected")
    check(await eval(p,"location.href") as? String==original && !p.engine.failed,
          "Other profiles still respond after 24 concurrent write and close cycles")
  }
}
