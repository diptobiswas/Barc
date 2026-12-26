import AppKit

extension Checks {
  func exerciseScraps() async {
    await captureFixture()
    let c=await selection()
    let gallery=m.family.gallery
    check(gallery.list(m).isEmpty,"Library starts with no saved media")
    c.choose("library")
    await until("First save produces a library PNG") {c.saved != nil}
    let file=c.saved!,data=file.image(m)
    check(file.name.hasPrefix("Barc Capture ") && data?.width==c.image?.width && data?.height==c.image?.height,
          "Gallery reads the exact saved size")
    check(c.current && c.choices.first?.title=="Saved to Library","Saved state updates the first row in place")
    let other=Store(privateMode:true,persist:false)
    check(gallery.list(other).isEmpty && file.image(other)==nil,"Private sessions cannot load saved media")
    var temporary:CaptureFile?
    CaptureFile.store(c.image!,in:other,profile:other.state.space.profile,shelf:.media) {temporary=$0}
    check(temporary?.location(other)==nil && temporary?.image(other) != nil && other.family.gallery.list(other).count==1,
          "In a private session images stay in memory")
    check(temporary?.image(m)==nil && gallery.list(m)==[file],"Regular gallery remains independent")
    other.stop()
    c.choose("library")
    check(c.saved==nil && c.current && gallery.list(m).isEmpty,"Clicking Saved removes the image and keeps capture open")
    c.choose("library")
    await until("The same selection can be saved again") {c.saved != nil}
    _=c.route(stroke("2",19,[.command,.shift]))
    Desktop.shared.runAction("View Media…",in:m)
    await wait(180)
    check(m.pane == .library && m.library=="Media" && gallery.list(m).count==1,"Window menu opens Library Media")
    capture("capture-media")
    m.dismiss()
    m.persist()
    let copy=folder.appendingPathComponent("readback.json")
    try! JSONEncoder().encode(m.state).write(to:copy)
    let recovered=Store(fixturePath:copy)
    check(recovered.family.gallery.list(recovered)==gallery.list(m),"Fresh workspace reads saved library media")
    recovered.stop()
    let first=await selection()
    first.choose("new")
    await until("New Easel receives the frozen selection") {self.m.active?.kind=="easel" && self.m.board(self.m.active)?.board.items.isEmpty==false}
    let board=m.active!.id
    func cards()->[BoardObject] {m.board(m.state.tab(board))?.board.items ?? []}
    check(cards().count==1 && cards().first?.image?.image(m) != nil,"Easel stores an independent image")
    check(cards()[0].scroll == .zero && cards()[0].url==p.url,"Live source remembers scroll position and URL")
    await wait(260)
    capture("capture-board")
    let media=gallery.list(m).first!
    check(media.remove(m) && cards()[0].image?.image(m) != nil,"Removing a library image leaves the Easel intact")
    m.send("choose",p.tabID)
    await until("Source page returns") {self.p.surface?.window===self.window && self.p.lastFrame != nil}
    await wait(150)
    let second=await selection()
    check(second.choices.last?.id==String(board),"Recent Easel appears as a destination")
    second.choose(String(board))
    await until("Sending to an existing Easel appends a second item") {cards().count==2}
    m.send("choose",p.tabID)
    await until("Page visible before the slow navigation") {self.p.surface?.window===self.window && self.p.lastFrame != nil}
    m.send("navigate",p.tabID,testURL("capture-wait"))
    await wait(190)
    check(p.loading,"Next response is deliberately pending")
    let third=await selection()
    let start=Date()
    third.choose("new")
    await until("Pending page does not hold up the Easel") {self.m.active?.kind=="easel" && self.m.active?.id != board}
    let elapsed=Date().timeIntervalSince(start)
    check(elapsed>=0.45 && elapsed<2.5,"A stalled document waits half a second for source data")
    let delivered=m.board(m.active)?.board.items ?? []
    check(delivered.count==1 && delivered[0].image?.image(m) != nil && delivered[0].scroll==nil,
          "Delivered the picture without stale scroll coordinates")
  }
}
