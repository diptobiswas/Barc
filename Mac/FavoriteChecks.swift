import AppKit

private struct FavoriteCase:Decodable {
  let home:String,away:String,mask:UInt,xy:[Int],probes:[String]
}

extension Checks {
  // Dispatch to this synthetic offscreen window alone. Never
  // post to a system event tap or another application.
  private func tileClick(_ point:[Int],count:Int=1,flags:NSEvent.ModifierFlags=[]) async {
    guard fixture,window.contentView != nil,window.windowNumber != 0 else {check(false,"Local test window exists");return}
    let origin=NSPoint(x:CGFloat(point[0]),y:window.contentView!.bounds.height-CGFloat(point[1]))
    for kind in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
      let e=NSEvent.mouseEvent(with:kind,location:origin,modifierFlags:flags,
        timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
        context:nil,eventNumber:1,clickCount:count,pressure:kind == .leftMouseDown ? 1:0)!
      check(e.window===window,"Mouse event belongs to the disposable window")
      window.sendEvent(e)
    }
    await wait(180)
  }
  func exerciseFavorites() async {
    let data=try! Data(contentsOf:folder.appendingPathComponent("favorite-input.json"))
    let test=try! JSONDecoder().decode(FavoriteCase.self,from:data)
    let modifiers=NSEvent.ModifierFlags(rawValue:test.mask)
    var results=[Any]()
    func record(_ i:Int,_ page:Page) async {
      results.append(await eval(page,test.probes[i]) ?? NSNull())
    }
    func shown(_ url:String) async {
      await until("Showing "+(URL(string:url)?.query ?? "Favorite")) {
        self.m.page?.url==url && self.m.active?.url==url &&
          self.m.page?.loading==false && self.m.page?.lastFrame != nil && self.m.page?.title.isEmpty==false
      }
    }
    if m.developerBar {m.toggleDeveloper()}
    m.send("flag",0,"toolbar","",0)
    m.send("open",0,test.home)
    await shown(test.home)
    let id=m.active!.id, live=m.page!, renderer=live.target
    m.send("rank",id,"","",2)
    live.navigate(test.away)
    await shown(test.away)
    await record(0,live)
    await record(1,live)
    await until("The Favorite reflects same-document navigation") {self.m.active?.url.hasSuffix("?n=awaystep")==true}
    await record(2,live)
    await wait(180)
    capture("favorite-before-move")
    let before=m.state.serial
    check(m.tiles.bounds[id]?.contains(CGPoint(x:test.xy[0],y:test.xy[1]))==true,
          "Pi's reference point hits the Favorite within its actual frame")
    await tileClick(test.xy,flags:modifiers)
    check(m.state.serial>before,"Pi’s Command-click at the specified tile coordinates created a new Today tab")
    await shown(test.home)
    let moved=m.state.serial
    check(m.state.space.active==id && m.state.tab(id)?.rank==2 && m.page !== live,
          "The selected Favorite now has an independent home document")
    check(m.state.visible.first{$0.rank==0}?.id==moved && m.state.tab(moved)?.url.hasSuffix("?n=awaystep")==true,
          "The first Today tab is the exact away step")
    check(m.pages[moved]===live && live.target==renderer && live.hiddenAt != nil,
          "The existing Blood target moved to Today in the background")
    await record(3,m.page!)
    m.send("choose",moved)
    await record(4,m.page!)
    let bytes=try! JSONSerialization.data(withJSONObject:results)
    try! bytes.write(to:folder.appendingPathComponent("favorite-result.json"))
    check(results.last as? String=="live|kept|unsaved|350|?n=awaystep|3","The draft, script, session, scroll, pushed URL and all history entries survived")
    check(m.page===live && live.tabID==moved,"Selecting Today reuses the moved page")
    m.favoritePress(id)
    await shown(test.home)
    let firstHome=m.page!
    m.favoritePress(id,modifiers:modifiers)
    await shown(test.home)
    check(m.pages[m.state.serial]===firstHome && m.page !== firstHome && m.state.visible.filter{$0.rank==0}.prefix(2).map(\.url)==[test.home,live.url],
          "Command-click at home keeps the Favorite selected and puts a second Today entry first")
    let fav=m.page!
    let other=test.home.replacingOccurrences(of:"n=home",with:"n=details")
    m.send("navigate",id,other)
    await shown(other)
    m.showPeek(test.home+"&peek")
    await until("Peek is attached to the Favorite") {self.m.hasPeek(id) && self.m.peek?.loading==false}
    m.send("choose",moved)
    check(m.hasPeek(id) && m.peek==nil,"Parked Peek remains marked")
    capture("parked-favorite")
    m.favoritePress(id)
    check(m.hasPeek(id) && m.peek != nil,"Single click restores the parked Peek")
    await tileClick(test.xy,count:2)
    await shown(test.home)
    check(!m.hasPeek(id) && m.peek==nil && m.page===fav,"Double-click closes Peek and resets the live pin")
    _=await eval(fav,"window.etag='alive'")
    m.closeTab(m.active!)
    check(m.pages[id]===fav && !fav.hasClosed && m.deselected.contains(id),"Closing a quiet Favorite retains its target")
    m.favoritePress(id)
    check(await eval(fav,"window.etag") as? String=="alive","Quiet target retains its page state")
    m.send("navigate",id,other)
    await shown(other)
    m.closeTab(m.active!)
    await until("A hidden Favorite returns home in place") {
      self.m.pages[id]===fav && !fav.loading && fav.url==test.home && self.m.state.tab(id)?.url==test.home
    }
    m.favoritePress(id)
    m.closeTab(m.active!,fromMenu:true)
    check(m.pages[id]==nil && fav.hasClosed && m.state.tab(id)?.rank==2,"Close Tab from the menu unloads even a silent target")
    m.favoritePress(id)
    await shown(test.home)
    let audio=m.page!
    audio.media.activate()
    _=await eval(audio,"window.track=new Audio('/silence.wav');track.loop=true;track.play();true")
    await until("Unmuted media indicates audio while fixture output remains suppressed") {audio.media.audible}
    m.send("mute",id)
    check(audio.media.tabMuted && !audio.media.audible,"Tile mute silences playback without stopping it")
    m.closeTab(m.active!)
    check(m.pages[id]===audio && !audio.hasClosed && m.state.tab(id)?.muted==true,"Muted playback survives Command-W")
    m.favoritePress(id)
    m.send("mute",id)
    await until("Unmuting restores sound eligibility") {audio.media.audible}
    m.closeTab(m.active!)
    check(m.pages[id]==nil && audio.hasClosed && m.state.tab(id)?.rank==2,"Command-W unloads an audible target and keeps its Favorite")
    await exerciseFavoriteBadges()
  }

  private func redDot(_ name:String) -> Bool {
    guard let data=try? Data(contentsOf:folder.appendingPathComponent(name+".png")),
          let image=NSBitmapImageRep(data:data) else {return false}
    let ratio=CGFloat(image.pixelsWide)/(window.contentView?.bounds.width ?? 1319)
    var red=[CGPoint]()
    for y in Int(ratio*39)..<Int(ratio*195) {
      for x in Int(ratio*12)..<Int(ratio*324) {
        if let c=image.colorAt(x:x,y:y)?.usingColorSpace(.sRGB),c.redComponent>0.82,
           c.greenComponent<0.50,c.blueComponent<0.42 {
          red.append(CGPoint(x:CGFloat(x)/ratio,y:CGFloat(y)/ratio))
        }
      }
    }
    guard !red.isEmpty else {return false}
    let w=red.map(\.x),h=red.map(\.y)
    let dx=w.max()!-w.min()!+1/ratio,dy=h.max()!-h.min()!+1/ratio
    return (3...6).contains(dx) && (3...6).contains(dy)
  }

  func exerciseFavoriteBadges() async {
    check(AttentionBadge.gmail.count("Inbox (3,016+) - me@example.com - Gmail")==3016 &&
          AttentionBadge.gmail.count("Inbox - (9)")==nil && AttentionBadge.gmail.count("Inbox (0)")==nil,
          "Only a positive trailing label count marks Gmail")
    check(AttentionBadge.x.count("(12+) History")==12 &&
          AttentionBadge.messenger.count("(1\u{202f}325) Chats")==1325 &&
          AttentionBadge.whatsapp.count("Chat (1)")==nil && AttentionBadge.x.count("(2a)")==nil,
          "Message and social title counts accept separators and reject lookalikes")
    check(AttentionBadge.kind("https://www.facebook.com/messages/t/123")==(.messenger) &&
          AttentionBadge.kind("https://www.facebook.com/profile")==nil &&
          AttentionBadge.kind("https://mail.google.com.attacker.invalid/")==nil &&
          AttentionBadge.kind("https://mobile.x.com/")==(.x),"Unread badges recognize exact hosts and message paths")
    m.fixtureBadges["127.0.0.1"] = .gmail
    let page=URL(string:"/tab-icon.html",relativeTo:URL(string:original)!)!.absoluteString
    m.send("open",0,page)
    let mail=m.page!, id=mail.tabID
    await until("Same-site favicon decoded to a small PNG") {
      !mail.loading && self.m.active?.title=="Inbox" && self.m.active?.favicon?.isEmpty==false
    }
    let icon=m.active!.favicon
    check(SiteArt.highlight(icon) != nil && SiteArt.png(Data(repeating:0,count:9))==nil,
          "A saturated tile rim comes from the declared image and invalid data is rejected")
    m.send("rank",id,"","",2)
    func badge()->AttentionBadge? {m.state.tab(id).flatMap(m.badge)}
    check(badge()==nil,"A Favorite without mail starts quiet")
    _=await eval(mail,"document.title='Inbox (12) - me@example.com - Gmail'")
    await until("A changed title activates the unread dot") {badge() == .gmail}
    await wait(410)
    capture("unread-favorite")
    check(redDot("unread-favorite"),"An unread badge appears in the captured Favorite grid")
    m.send("choose",p.tabID)
    check(badge() == .gmail,"The badge persists on an inactive Favorite")
    m.send("flag",0,"badge.off.127.0.0.1","",1)
    check(badge()==nil,"Disable unread dots for just one host")
    m.send("flag",0,"badge.off.127.0.0.1","",0)
    check(badge() == .gmail,"Restore that host’s unread dot")
    _=await eval(mail,"document.title='Inbox'")
    await until("The badge clears when a background title changes") {badge()==nil}
    m.closeTab(m.state.tab(id)!,unload:true)
    m.send("flag",0,"fadeUnloadedFavorites","",1)
    check(m.faded(m.state.tab(id)!) && !m.faded(m.active!),"Only unloaded Favorites fade with this setting")
    m.send("flag",0,"fadeUnloadedFavorites","",0)
    check(!m.faded(m.state.tab(id)!),"Unloaded Favorites can remain at full opacity")
  }
}
