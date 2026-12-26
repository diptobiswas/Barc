import AppKit

extension Checks {
  func exerciseQuotes() async {
    let board=NSPasteboard.withUniqueName()
    defer {board.releaseGlobally()}
    m.fixtureClipboard=board
    let key="Share Selected Quote…"
    let full=testURL("page.html?search=something#heading")
    m.send("navigate",p.tabID,full)
    await until("Quote test is on a loaded page") {self.p.title=="Window fixture" && !self.p.loading}
    _=await eval(p,captureInputs.quote+";true")
    Desktop.shared.runAction(key,in:m)
    await until("Selected text opens the quote sheet") {self.m.quoteReview?.panel != nil}
    let review=m.quoteReview!,panel=review.panel!
    check(window.attachedSheet===panel,"The sheet belongs to the correct browser window")
    check(panel.contentView?.bounds.size==CGSize(width:540,height:470),"Quote content uses the reference dimensions")
    check(review.quote.passage=="Testing a Pi quotation" && review.quote.page==full,"Pinned selection and exact source address")
    check(review.reviewed?.page==testURL("page.html") && review.reviewed?.jump==testURL("page.html#:~:text=Testing%20a%20Pi%20quotation"),
          "Default preview removes query and fragment from both addresses")
    capture("quote",in:panel)
    review.original=true
    check(review.reviewed?.page==full && review.reviewed?.jump.contains("?search=something#:~:")==true,
          "Including details updates both the source and the link to the quote")
    panel.keyDown(with:stroke("\u{1b}",53,panel:panel))
    await until("Escape closes the sheet") {self.window.attachedSheet==nil && self.m.quoteReview==nil}
    check(board.string(forType:.string)==nil,"Dismissal leaves the isolated clipboard alone")
    _=await eval(p,"window.getSelection=()=>({toString(){return 'Page override'}});true")
    Desktop.shared.runAction(key,in:m)
    await until("The real selection survives an override on the page") {self.m.quoteReview?.quote.passage=="Testing a Pi quotation"}
    let expected=m.quoteReview!.reviewed!.plain
    m.quoteReview!.copy()
    await until("Copy closes the sheet again") {self.window.attachedSheet==nil}
    check(board.string(forType:.string)==expected && !expected.contains("something"),"Copy uses the reviewed addresses")
    check(Quotation(" ",address:full)==nil && Quotation("X",address:"https://name@example.org/")==nil &&
          Quotation("X",address:"file:///tmp/test")==nil && Quotation(String(repeating:"é",count:50001),address:full)==nil,
          "Rejects empty text, user info, non-web addresses and selections over 100000 UTF-8 bytes")
    let passage="A <b>sample</b> & \"thought\".\nSecond line"
    let safe=Quotation(passage,address:full)!.reviewed(false)!
    check(safe.html.contains("&lt;b&gt;sample&lt;/b&gt; &amp; &quot;thought&quot;") &&
          !safe.html.contains("?search") && safe.html.contains("default-src 'none'"),"Offline file escapes the selection")
    let file=folder.appendingPathComponent("Quote.html")
    try! Data(safe.html.utf8).write(to:file)
    let payload=try! String(contentsOf:file,encoding:.utf8)
    let broker=Engine(publicOnly:true)
    broker.send("denyDownloads")
    let preview=Page(broker,"about:blank",article:payload)
    defer {preview.close();broker.stop()}
    preview.resize(CGSize(width:800,height:600),2)
    preview.setVisible(true)
    await until("Blood paints the offline HTML in a separate, empty profile") {!preview.loading && preview.lastFrame != nil}
    check(await eval(preview,"document.title") as? String=="Barc • Quote","The saved page has a title")
    let contents=await eval(preview,"[document.querySelector('blockquote').textContent,document.links[0].href,document.links[1].href,document.scripts.length+'',String(performance.getEntriesByType('resource').length)]") as? [String]
    check(contents==[passage,safe.jump,safe.page,"0","0"],"Offline quote includes the original text and two links, no scripts or requests")
  }
}
