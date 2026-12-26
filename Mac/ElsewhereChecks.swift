import AppKit

extension Checks {
  func exerciseElsewhere() async {
    var events=[String]()
    let desktop=Desktop.shared
    func windows()->[Store] {m.family.regular.sorted{$0.born<$1.born}}
    func snapshot(_ w:Store)->ElsewhereView? {w.page?.stills?.allObjects.first{$0.window===w.window && $0.owner===w}}
    func report(_ label:String) {
      let list=windows()
      let pages=list.enumerated().map { i,w in
        let title=URL(string:w.active?.url ?? "")?.query ?? "-"
        let live=w.page?.surface?.window===w.window
        return "w\(i) live=\(live ? title:"-") blurred=\(snapshot(w) == nil ? "-":title)"
      }.joined(separator:" | ")
      let looks=list.enumerated().map { i,w->String in
        guard let view=snapshot(w),let frame=view.frozen,let layer=view.layer else {return "w\(i) -"}
        let tag=URL(string:w.active?.url ?? "")?.query ?? "-"
        let sharp=layer.filters?.isEmpty != false
        let full=frame.width>=Int(view.bounds.width) && frame.height>=Int(view.bounds.height)
        let detail=String(format:"opacity=%.2f blur=%d fill=%.2f bar=%.2f snapshot=%d full=%d",
          view.alphaValue,sharp ? 0:1,layer.backgroundColor?.alpha ?? 1,w.pageBarOpacity(w.state.space.active),
          layer.contents != nil ? 1:0,full ? 1:0)
        return "w\(i) \(tag):"+detail
      }.joined(separator:" | ")
      let key=list.firstIndex{$0 === m.family.writer} ?? -1
      events += ["pages elsewhere "+label+": "+pages,"elsewhere look "+label+": "+looks,"active window "+label+": w\(key)"]
    }
    func activate(_ w:Store) {
      desktop.windowDidBecomeKey(Notification(name:NSWindow.didBecomeKeyNotification,object:w.window))
    }
    func live(_ w:Store,_ page:Page)->Bool {
      page.surface?.window===w.window && page.hosts.allObjects.filter{$0.window != nil}.count==1 && snapshot(w)==nil
    }
    m.send("navigate",p.tabID,testURL("page.html?n=two"))
    await until("Pi's first page is live in the first window") {self.p.title=="Window fixture" && live(self.m,self.p)}
    report("two")
    m.send("open",0,testURL("whole-page-link.html?n=one"))
    let one=m.page!
    await until("Pi's whole-page link is live") {one.title=="Whole-page link" && live(self.m,one) && one.lastFrame != nil}
    _=await eval(one,"window.shared='only this document'")
    await wait(140)
    report("start")
    let other=desktop.newWindow(from:m)
    activate(other)
    other.send("choose",one.tabID)
    await until("Second window owns the page. First has a full-size still") {
      live(other,one) && snapshot(self.m)?.frozen != nil
    }
    report("taken")
    window.contentView?.layoutSubtreeIfNeeded()
    other.window?.contentView?.layoutSubtreeIfNeeded()
    let image=snapshot(m)!.frozen!
    capture("elsewhere-taken")
    capture("elsewhere-live",in:other.window)
    _=await eval(one,"document.body.style.background='rgb(82, 45, 120)';true")
    await until("The still does not subscribe to subsequent live painting") {one.lastFrame !== image && snapshot(self.m)?.frozen===image}
    other.send("choose",p.tabID)
    await until("Switching away gives the first window its page back") {live(self.m,one) && live(other,self.p)}
    report("switched")
    check(m.family.writer===other,"Background return preserves the window in use")
    other.send("choose",one.tabID)
    await until("Selecting the same tab again gives it back to the active window") {live(other,one) && snapshot(self.m)?.frozen != nil}
    report("again")
    activate(m)
    await until("Reactivating the first window swaps the still and live hosts") {live(self.m,one) && snapshot(other)?.frozen != nil}
    report("here")
    check(await eval(one,"window.shared") as? String=="only this document","The same page heap moves between windows")
    m.send("open",0,testURL("whole-page-link.html?n=link"))
    let link=m.page!
    await until("Document for the activation click is ready") {link.title=="Whole-page link" && live(self.m,link) && link.lastFrame != nil}
    await wait(130)
    activate(other)
    other.send("choose",link.tabID)
    await until("Before the click the whole link is under a frozen surface") {live(other,link) && snapshot(self.m)?.frozen != nil}
    report("before")
    let still=snapshot(m)!
    check(still.bounds.width>400 && still.bounds.height>240 && still.mouseDownCanMoveWindow==false,"The still covers the page and cannot drag the window")
    mouseIn(still,.leftMouseDown,still.bounds.midX,still.bounds.midY)
    mouseIn(still,.leftMouseUp,still.bounds.midX,still.bounds.midY)
    await until("First click returns the live page and consumes activation") {live(self.m,link) && snapshot(other)?.frozen != nil}
    report("clicked")
    check(await eval(link,"location.search") as? String=="?n=link","Activation did not click through the still")
    let third=desktop.newWindow(from:m)
    activate(third)
    third.send("choose",link.tabID)
    await until("Three windows share one live host and two stills") {
      live(third,link) && snapshot(self.m)?.frozen != nil && snapshot(other)?.frozen != nil
    }
    third.window?.close()
    await until("Closing the owner leaves exactly one live host") {live(self.m,link) || live(other,link)}
    other.window?.close()
    await until("Last window reclaims the live page") {live(self.m,link) && self.m.elsewhere.isEmpty}
    await wait(100)
    try! events.joined(separator:"\n").write(to:folder.appendingPathComponent("elsewhere-events"),atomically:true,encoding:.utf8)
  }
}
