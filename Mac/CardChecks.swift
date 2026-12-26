import AppKit

extension Checks {
  func exerciseCards() async {
    m.send("width",0,"","",300)
    m.send("tabSize",0,"","",40,peer:14)
    let page=URL(string:"/page.html",relativeTo:URL(string:original)!)!.absoluteString
    for i in 0..<7 {
      m.send("background",0,page+"?n=f\(i)","Favorite \(i)")
      m.send("rank",m.state.serial,"","",2)
    }
    let favorites=m.state.visible.filter{$0.rank==2}
    check(favorites.count==7 && favorites.allSatisfy{m.pages[$0.id]==nil},
          "Seven background Favorites require no hidden page loads")
    func grid(_ n:Int=7,_ width:CGFloat=284)->TileGeometry {
      TileGeometry(width:width,count:n,settings:m.state)
    }
    var g=grid()
    check(g.columns==4 && g.rows==2 && g.tile(6).size==CGSize(width:65,height:47) && g.size.height==102,
          "Pi’s seven-tile grid uses four columns and 65 × 47 point final tiles")
    check(grid(5).columns==3 && grid(6).columns==3 && grid(2).columns==2,
          "Short rows balance without an orphan tile")
    check(grid(7,331).tile(1).minX==85 && grid(7,331).tile(2).minX==169.5,
          "Fractional column origins snap to half points")
    await wait(220)
    capture("favorites-grid")
    m.send("flag",0,"stretchLastFavoritesRow","",1)
    g=grid()
    check(g.tile(0).width==65 && Int(g.tile(6).width)==89 && abs(g.tile(6).maxX-284)<=0.25,
          "Stretched last row spans the same bounds without moving the first row")
    await wait(180)
    capture("favorites-stretch")
    m.send("tabSize",0,"favorites","",6)
    g=grid()
    check(g.columns==6 && g.height==42 && g.gap==6 && g.tile(6).width==284,
          "Six-column mode uses a square height, narrow gaps and one stretched tile")
    m.send("tabSize",0,"favorites","",8)
    g=grid()
    check(g.columns==7 && g.height==35 && g.tile(6).height==35 && g.rows==1,
          "An eight-column request fits seven icons at this width")
    let reopened=try! JSONDecoder().decode(Workspace.self,from:JSONEncoder().encode(m.state))
    check(reopened.favoriteLimit==8 && reopened.flag("stretchLastFavoritesRow"),
          "Density and final row settings survive serialization")
    await wait(180)
    capture("favorites-seven")
    m.send("tabSize",0,"favorites","",4)
    m.send("tabSize",peer:16)
    check(grid().height==54 && (16*m.state.sidebarScale).rounded()==18,"Large text grows the tile and its icon")
    m.send("tabSize",peer:11)
    check(grid().height==47 && m.state.sidebarScale==1,"Small text preserves the baseline icon")
    let picks=favorites.prefix(3).map(\.id)
    for id in picks {
      m.favoritePress(id)
      await until("Activated Favorite \(id)") {self.m.page?.loading==false && self.m.page?.title=="Window fixture"}
    }
    for id in picks.reversed() {
      check(m.active?.id==id,"Command-W walks back through distinct Favorites \(id)")
      m.closeTab(m.active!)
    }
    check(m.page===p && picks.allSatisfy {m.deselected.contains($0) && m.pages[$0] != nil},
          "Three closes return to the previous Today page without bouncing")
    let f=favorites[6]
    m.send("before",f.id,"","",favorites[1].id)
    check(m.state.visible.filter{$0.rank==2}[1].id==f.id,"Favorite reordering preserves its identity")
    await exercisePreviewCards()
  }
}

extension Checks {
  func exercisePreviewCards() async {
    let home="https://www.figma.com/"
    let folderId=m.state.space.profile
    func seen(_ path:String,_ title:String,_ time:Int,_ profile:Int=1)->Visit {
      Visit(url:home+path,title:title,profile:profile,at:time)
    }
    let first="file/Z?node-id=2"
    let views=[seen("","Home",40),seen("files/recent","Recent",41),seen("file/Z#name","Old",20),
               seen(first,"Latest – Figma",42),seen("file/one","One",14),seen("file/X","Other",99,2)]
    let recent=PreviewHistory.rows(home,profile:1,visits:views)
    check(recent.map(\.label)==["Latest","One"] && recent.first?.url==home+first,
          "Recent project cards exclude home, aggregator, repeated targets and another profile")
    check(CardSource.identify("https://linear.app/a")==(.linear) &&
          CardSource.identify("https://studio.notion.site/notes")==(.notion) &&
          CardSource.identify("https://acme.atlassian.net/wiki/a")==(.confluence) &&
          CardSource.identify("https://acme.atlassian.net/jira")==nil,
          "Discover supported document hosts and exclude adjacent products")
    check(CardSource.gmail.createURL("https://mail.google.com/mail/u/3/inbox")=="https://mail.google.com/mail/u/3/#inbox?compose=new" &&
          CardSource.googleCalendar.createURL("https://calendar.google.com/calendar/u/2")=="https://calendar.google.com/calendar/u/2/r/eventedit" &&
          CardSource.outlookCalendar.createURL("https://outlook.live.com/calendar/1/")=="https://outlook.live.com/calendar/1/deeplink/compose",
          "Compose links preserve the selected mailbox and calendar")
    let atom="""
      <?xml version="1.0"?>
      <feed><entry><title>Design &amp; review</title><summary>Draft</summary>
      <link href="https://mail.google.com/mail/u/0/#inbox/a"/>
      <issued>2026-09-03T09:22:00Z</issued><author><name>A.</name></author></entry>
      <entry><title>Duplicate</title><link href="https://mail.google.com/mail/u/0/#inbox/a"/></entry>
      <entry><link href="https://mail.google.com.example.test/"/></entry></feed>
      """
    let mail=MailFeed.read(atom)
    check(mail?.count==1 && mail?.first?.label=="Design & review" && mail?.first?.sender=="A." &&
          mail?.first?.at != nil && MailFeed.read("<html>signed out</html>")==nil && MailFeed.read("<!DOCTYPE feed><feed/>")==nil,
          "An Atom feed exposes one safe message and rejects unrelated markup")
    _=await eval(p,"""
       document.body.insertAdjacentHTML('beforeend',
       '<a data-eventid="1" href="https://calendar.google.com/event/42" aria-label="Review"><time datetime="2026-12-26T17:45:00Z">Review</time></a>'+
       '<a data-eventid="2" href="https://example.test/mismatch">Unknown</a>');
       true
       """)
    let list=await eval(p,Store.extractCard(calendar:true)) as? [Object] ?? []
    let rows=Store.cardLinks(list,base:"https://calendar.google.com/calendar/")
    check(rows.count==1 && rows.first?.label=="Review" && rows.first?.at != nil,
          "Calendar extraction from a live synthetic document only accepts event links from its host")
    // These are model-only visits. Never select or navigate these external tabs.
    m.send("background",0,home,"Design")
    let id=m.state.serial
    m.send("rank",id,"","",2)
    for i in 0..<10 {
      m.send("background",0,home+"file/\(i)","Example")
      m.send("loaded",m.state.serial,home+"file/\(i)",["Window controls","New window menu","Boost inspector","Sidebar spacing",
        "Meeting card","Design system","Downloads","Archive","Reader styles","Getting started"][i]+" – Figma",0,at:Int(Date().timeIntervalSince1970)-60*(10-i))
    }
    let a=CGRect(x:238,y:46,width:54,height:47)
    m.hoverFavorite(id,anchor:a)
    await wait(90)
    check(m.favoriteDetail==nil,"A short hover never flashes the preview")
    m.leaveFavorite(id)
    await wait(250)
    check(m.favoriteDetail==nil,"Leaving during the delay cancels presentation")
    m.hoverFavorite(id,anchor:a)
    await until("A sustained hover opens the recent page card") {self.m.favoriteDetail?.tab==id}
    guard let card=m.favoriteDetail else {return}
    check(card.rows.count==10 && card.rows.first?.label=="Getting started" && card.height==270 &&
          card.profile==folderId && card.origin(CGSize(width:800,height:480),right:false).x==288,
          "The 238-point preview overlaps its anchor by four points and caps height at 270")
    check(card.origin(CGSize(width:800,height:480),right:true).x==6 && m.pages[id]==nil,
          "Right-edge placement stays on screen and hovering leaves the site unloaded")
    await wait(140)
    capture("recent-pages")
    m.leaveFavorite(id)
    await wait(60)
    m.hoverFavorite(id,anchor:a)
    await wait(180)
    check(m.favoriteDetail?.id==card.id,"Returning during the grace interval keeps the same card")
    m.leaveFavorite(id)
    await until("The preview closes after leaving") {self.m.favoriteDetail==nil}
    m.send("flag",0,"preview.off.figma","",1)
    m.hoverFavorite(id,anchor:a)
    check(m.cardFlight.pending==nil && m.favoriteDetail==nil,"Per-service preview opt-out blocks reopening")
    m.send("flag",0,"preview.off.figma","",0)
    m.send("flag",0,"favoritePreviews","",0)
    m.hoverFavorite(id,anchor:a)
    check(m.cardFlight.pending==nil && m.favoriteDetail==nil,"The global switch disables every preview")
  }
}
