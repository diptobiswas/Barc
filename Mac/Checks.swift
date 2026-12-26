import AppKit
import SwiftUI

// Offscreen input and assertion helpers shared by focused app tests. No
// synthesized event is posted to the system or to another application.
@MainActor final class Checks {
  let m:Store, window:NSWindow, p:Page, original:String, folder:URL
  init(_ model:Store) {
    precondition(fixture && CommandLine.arguments.contains("--exercise"))
    m=model
    window=model.window!
    p=model.page!
    original=p.url
    folder=URL(fileURLWithPath:NSHomeDirectory())
  }
  func check(_ ok:Bool, _ title:String) {
    fputs("\(ok ? "PASS":"FAIL") \(title)\n",stderr)
    if !ok {
      for store in Array(Desktop.shared.models.values) { store.stop() }
      exit(8)
    }
  }
  func wait(_ ms:Int) async { try? await Task.sleep(for:.milliseconds(ms)) }
  func until(_ title:String, _ condition:()->Bool) async {
    for _ in 0..<200 {
      if condition() { check(true,title); return }
      await wait(40)
    }
    check(condition(),title)
  }
  func eval(_ page:Page,_ code:String) async -> Any? {
    await withCheckedContinuation { continuation in
      page.eval(code) { continuation.resume(returning:$0) }
    }
  }
  func capture(_ name:String, in other:NSWindow? = nil) {
    guard let view=(other ?? window).contentView else { return }
    view.layoutSubtreeIfNeeded()
    view.displayIfNeeded()
    guard let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds) else { return }
    view.cacheDisplay(in:view.bounds,to:rep)
    guard let data=rep.representation(using:.png,properties:[:]) else { return }
    try? data.write(to:folder.appendingPathComponent(name+".png"))
  }
  func mouse(_ page:Page,_ type:NSEvent.EventType,_ x:Double,_ y:Double,
             _ keys:NSEvent.ModifierFlags = []) {
    guard let view=page.surface, let owner=view.window else { check(false,"Surface attached during input"); return }
    let scale=page.factor
    let point=view.convert(CGPoint(x:x*scale,y:y*scale),to:nil)
    let event=NSEvent.mouseEvent(with:type,location:point,modifierFlags:keys,
      timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:owner.windowNumber,
      context:nil,eventNumber:1,clickCount:type == .mouseMoved ? 0:1,pressure:1)!
    switch type {
    case .leftMouseDown: view.mouseDown(with:event)
    case .leftMouseDragged: view.mouseDragged(with:event)
    case .leftMouseUp: view.mouseUp(with:event)
    case .mouseMoved: view.mouseMoved(with:event)
    default: break
    }
  }
  func click(_ page:Page,_ x:Double,_ y:Double,_ keys:NSEvent.ModifierFlags = []) {
    mouse(page,.leftMouseDown,x,y,keys)
    mouse(page,.leftMouseUp,x,y,keys)
  }
  func key(_ page:Page, _ symbol:String, _ code:UInt16, _ flags:NSEvent.ModifierFlags = []) {
    guard let view=page.surface, let window=view.window else { check(false,"Key surface attached"); return }
    for type in [NSEvent.EventType.keyDown,.keyUp] {
      let e=NSEvent.keyEvent(with:type,location:.zero,modifierFlags:flags,
        timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,
        characters:symbol,charactersIgnoringModifiers:symbol,isARepeat:false,keyCode:code)!
      if type == .keyDown { view.keyDown(with:e) } else { view.keyUp(with:e) }
    }
  }
  func finish() -> Never {
    for store in Array(Desktop.shared.models.values) { store.stop() }
    exit(0)
  }
}

extension Checks {
  func exerciseLinks() async {
    let board=NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let target=original+"&destination"
    let long=target+"&"+String(repeating:"example",count:18)
    func insert(_ page:Page, _ url:String) async {
      let href=await eval(page,"""
      (()=>{let a=document.getElementById('test-link') || document.createElement('a');
        a.id='test-link';a.href=\(string(url));a.textContent='Open Barc fixture';
        a.style.cssText='position:fixed;left:90px;top:125px;display:block;padding:18px;background:white;width:240px;z-index:8';
        document.body.appendChild(a);return document.elementFromPoint(121,148)?.closest('a[href]')?.href})()
      """)
      check(href as? String == url,"Live anchor occupies the responder target")
    }
    let tracker="https://site.test/dir?A=1&utm_source=a&gclid=x&B=%2F#keep"
    let cleaned="https://site.test/dir?A=1&B=%2F#keep"
    check(SharedLink.clean(tracker)==cleaned &&
      SharedLink.clean("https://notreddit.com/?share_id=z")=="https://notreddit.com/?share_id=z" &&
      SharedLink.clean("https://old.reddit.com/r/example?share_id=z")=="https://old.reddit.com/r/example",
      "Copy URL strips tracker keys only on matching sites")
    check(SharedLink.preview("https://test:pass@site.test/demo/",full:false)=="site.test/demo" &&
      SharedLink.preview("https://test:pass@site.test/",full:true)=="https://site.test",
      "Previews omit credentials and shorten the displayed path")
    check(SharedLink.quote(tracker,selection:" one two three \n four five six seven eight nine ten eleven ") ==
      "“one two three four five six seven eight nine ten eleven”\nhttps://site.test/dir?A=1&B=%2F#:~:text=one%20two%20three%20four%20five,seven%20eight%20nine%20ten%20eleven",
      "Quote keeps the text and links its first and last five words")
    m.copyURL(markdown:true,to:board)
    check(board.string(forType:.string)=="[Barc fixture](\(original))","Markdown link on isolated pasteboard")
    _ = await eval(p,"getSelection().selectAllChildren(document.querySelector('button'));true")
    m.copyQuote(to:board)
    await until("Selected text is copied as a quote with a text fragment") {
      board.string(forType:.string) == "“Next”\n\(self.original)#:~:text=Next"
    }
    click(p,35,30,.shift)
    check(await eval(p,"document.querySelector('#label').textContent") as? String == "Clicked 13",
      "Modified button click reaches the page")
    await insert(p,long)
    mouse(p,.mouseMoved,121,148)
    await wait(32)
    check(p.hover.text.isEmpty,"Brief sweep leaves the page clear")
    await until("Hover displays the target") { p.hover.text==long }
    check(!p.hover.expanded,"A long hovered URL starts truncated")
    capture("link-preview")
    await until("Paused pointer expands the preview") { p.hover.expanded }
    capture("link-expanded")
    mouse(p,.mouseMoved,126,148,[.command,.shift])
    await until("Holding Shift and Command previews foreground tab intent") {
      m.previewHint(p.hover.keys,page:p)=="in a new tab and focus it"
    }
    capture("link-modifier")
    mouse(p,.mouseMoved,24,318)
    await wait(80)
    check(!p.hover.text.isEmpty,"A short exit keeps the preview visible")
    await until("Leaving the link clears the capsule") { p.hover.text.isEmpty }
    await insert(p,target)
    let start=m.state.visible.count
    _ = await eval(p,"document.querySelector('#test-link').onclick=e=>e.preventDefault(); true")
    click(p,121,148,.command)
    _ = await eval(p,"document.querySelector('#test-link').onclick=null;true")
    await wait(110)
    check(m.state.visible.count==start && p.url==original,"Sites may cancel link clicks")
    click(p,121,148,.command)
    await until("Command-click opens a linked tab in the background") {
      m.state.visible.count==start+1 && m.page===p && m.state.tabs.contains { $0.url==target }
    }
    click(p,121,148,[.shift,.command])
    await until("Shift-Command-click focuses its new page") {
      m.state.visible.count==start+2 && m.page !== p && m.active?.url==target
    }
    m.send("choose",p.tabID)
    await until("Original page is still attached") { p.surface != nil }
    click(p,121,148,.shift)
    await until("Shift-click opens Peek on top of the selected tab") {
      m.peek?.title=="Barc fixture" && m.peek?.surface != nil && m.page===p
    }
    let peek=m.peek!
    await insert(peek,target+"&insidePeek")
    mouse(peek,.mouseMoved,121,148,.shift)
    await until("Peek hover names a new window for Shift") {
      !peek.hover.text.isEmpty && m.previewHint(peek.hover.keys,page:peek)=="in a new window"
    }
    capture("peek-link")
    click(peek,121,148,.option)
    await until("Option-click in Peek splits the underlying tab") {
      m.peek==nil && m.state.shown.contains(p.tabID) && m.active?.url.hasSuffix("insidePeek")==true && m.state.shown.count==2
    }
    m.send("unsplit")
    m.send("choose",p.tabID)
    await until("Original pane returns after the split") { p.surface != nil }
    click(p,121,148,[.option,.command])
    let desktop=Desktop.shared
    await until("Option-Command-click opens a Little Window") {
      desktop.models.values.contains { $0.little && $0.page?.title=="Barc fixture" && $0.page?.surface != nil }
    }
    let little=desktop.models.values.first { $0.little }!
    let live=little.page!
    await insert(live,target+"&little")
    click(live,121,148,.option)
    await until("Option-click in a Little Window stays in that window") {
      live.url.hasSuffix("little") && little.page===live && little.state.visible.count==1 && !live.loading
    }
    await insert(live,target+"&nextWindow")
    click(live,121,148,.shift)
    await until("Shift in a Little Window opens an ordinary new window") {
      desktop.models.values.contains { $0 !== m && !$0.little && $0.active?.url.hasSuffix("nextWindow")==true }
    }
    for store in Array(desktop.models.values) where store !== m { store.window?.close() }
    check(desktop.models.count==1 && m.page===p,"Auxiliary windows close independently")
    m.send("flag",0,"littleLinks")
    click(p,121,148,[.option,.command])
    await until("Little Window preference off falls through to split") { m.state.shown.count==2 }
    m.send("unsplit")
    m.send("choose",p.tabID)
    await until("Original page survives the split") { p.surface != nil }
    mouse(p,.mouseMoved,121,148)
    await until("Returning pointer gets a fresh preview") { p.hover.text==target }
    p.navigate(original+"&fresh")
    check(p.hover.text.isEmpty,"Navigation clears an old preview immediately")
    await until("Fresh navigation loads") { !p.loading && p.title=="Barc fixture" }
    let same=original+"&blank"
    await insert(p,same)
    m.send("rank",p.tabID,"","",1)
    _ = await eval(p,"document.getElementById('test-link').target='_blank';true")
    click(p,121,148)
    await until("A new-context link from a pin peeks even on the same host") { m.peek?.url==same }
    m.dismiss()
    check(m.page===p,"Closing the Peek retains the pinned renderer")
  }
}

extension Checks {
  func exercisePeek() async {
    let first=original+"&first", second=original+"&second", third=original+"&third"
    let home=p.tabID
    let geometry=PeekGeometry(CGSize(width:985,height:834))
    check(geometry.card==CGRect(x:99,y:12,width:788,height:810) &&
      geometry.column==CGPoint(x:917,y:19),"Pi Peek insets, width and control column")
    for width in [180,240,320,450,720,1800] {
      let shape=PeekGeometry(CGSize(width:width,height:640))
      check(shape.column.x+20<=CGFloat(width) && shape.card.minX>=0,
            "Peek controls stay inside a \(width)-point area")
    }
    m.handle("peek",first)
    await until("Peek and source surfaces attached") {
      m.peek?.title=="Barc fixture" && m.peek?.surface?.window != nil && m.peek?.lastFrame != nil
    }
    let child=m.peek!
    let dim=window.contentView!.bounds
    let target=PeekGeometry(CGSize(width:dim.width-334,height:dim.height))
    await wait(480)
    let measured=child.surface!.bounds
    fputs("PEEK \(measured) expected \(target.card)\n",stderr)
    check(abs(measured.width-target.card.width)<2 && abs(measured.height-target.card.height)<2,
      "Actual Peek viewport excludes the sidebar and has no extra header")
    capture("peek")
    check(m.frontPage === child && m.page===p && m.peekToolbar==false,
          "Sidebar navigation tracks the Peek by default")
    _ = await eval(child,"document.querySelector('input').value='draft A';true")
    m.send("open",0,second)
    let other=m.state.space.active
    await until("Changing tabs parks the Peek without casting") {
      m.peek==nil && m.peeks.parked[home]===child && !child.isCasting && m.page?.title=="Barc fixture"
    }
    m.showPeek(third)
    await until("A new source has a different Peek") {
      m.peek != nil && m.peek !== child && m.peek?.title=="Barc fixture"
    }
    let another=m.peek!
    _ = await eval(another,"document.querySelector('input').value='draft B';true")
    m.send("choose",home)
    await until("The original Peek resumes on the original tab") {
      m.peek===child && child.isCasting && m.peeks.parked[other]===another && !another.isCasting
    }
    check(await eval(child,"document.querySelector('input').value") as? String=="draft A",
      "First draft retained")
    m.send("choose",other)
    check(await eval(another,"document.querySelector('input').value") as? String=="draft B",
      "Second draft retained")
    m.send("choose",home)
    m.send("close",other)
    check(another.hasClosed && m.peeks.parked[other]==nil && m.peek===child,
          "Archived source releases only its own parked Peek")
    m.send("flag",0,"toolbar","",1)
    await wait(350)
    check(abs((child.surface?.bounds.height ?? 0)-target.card.height+32)<1,"Toolbar takes 32 points from the Peek viewport")
    capture("peek-toolbar")
    m.send("flag",0,"toolbar")
    m.handle("edit")
    check(m.query==first && m.pane == .edit,"Editing the address selects the Peek URL")
    m.submit(second)
    await until("Address edit navigates only the Peek") {
      m.peek===child && child.journey?.current==second && child.canBack && p.url==original
    }
    m.handle("edit")
    m.submit(third)
    await until("Second navigation adds a distinct history entry") {
      child.journey?.current==third && child.journey?.index==2
    }
    m.back()
    await until("Back makes an entry available in each direction") {
      child.journey?.current==second && child.canBack && child.canNext && !child.loading
    }
    m.dismiss()
    check(child.hasClosed && m.peek==nil && m.peeks.closed.last?.journey?.index==1,
          "Closing stores a bounded URL record and releases the live target")
    m.reopen()
    await until("Reopen restores both navigation directions in a fresh process target") {
      m.peek != nil && m.peek !== child && m.peek?.journey?.current==second && m.peek?.canBack==true && m.peek?.canNext==true
    }
    let restored=m.peek!
    check((await eval(restored,"history.length") as? Int)==3,"The page sees its restored history length")
    restored.history(1)
    await until("Reopened Peek can traverse forward to the third URL") {
      restored.journey?.current==third && !restored.canNext
    }
    restored.history(-2)
    await until("Reopened Peek can traverse back to the first URL") {
      restored.journey?.current==first && !restored.canBack
    }
    func restore(_ values:[String], at:Int=0) async -> Bool {
      await withCheckedContinuation { done in
        restored.command("restoreHistory",["x":at,"values":values]) { r in
          done.resume(returning:r["error"]==nil)
        }
      }
    }
    for entries in [[second,"Stale"],[first,"First","file:///tmp/no-file","Invalid"],
                    [first,"First","javascript:undefined","Invalid"],[first,"Odd","missing title"]] {
      let accepted=await restore(entries)
      check(!accepted,"Rejected invalid or stale navigation record")
    }
    check(await eval(restored,"history.length===3 && location.href===\(string(first))") as? Bool==true,
      "Rejected records preserve both document and journal")
    _=m.peekGesture(dx:31,dy:0,begin:true,end:false,cancel:false,time:0)
    _=m.peekGesture(dx:31,dy:0,begin:false,end:true,cancel:false,time:0.05)
    check(m.peek===restored && m.peekTug==0,"A short swipe springs back")
    _=m.peekGesture(dx:90,dy:1,begin:true,end:false,cancel:false,time:1)
    _=m.peekGesture(dx:101,dy:1,begin:false,end:true,cancel:true,time:1.2)
    check(m.peek===restored && m.peekTug==0,"Cancelled swipe keeps the Peek")
    _=m.peekGesture(dx:40,dy:0,begin:true,end:false,cancel:false,time:2)
    _=m.peekGesture(dx:45,dy:1,begin:false,end:true,cancel:false,time:2.05)
    check(m.peek==nil && p.url==original,"A decisive right swipe dismisses the Peek")
    m.showPeek(second)
    await until("Peek ready for promotion") { m.peek?.title=="Barc fixture" }
    let split=m.peek!
    _ = await eval(split,"document.querySelector('input').value='split';true")
    m.promotePeek(split:true)
    check(m.peek==nil && m.page===split && m.state.shown.count==2 && m.state.shown.contains(home),
          "Add to Split keeps the live Peek and its source side by side")
    check(await eval(split,"document.querySelector('input').value") as? String=="split","Promoted draft remains editable")
    m.send("unsplit")
    m.send("choose",home)
    m.showPeek(third)
    await until("Peek ready to replace its tab") { m.peek?.title=="Barc fixture" }
    let replacement=m.peek!
    m.promotePeek(replace:true)
    check(m.page===replacement && m.active?.id==home && m.active?.url==third && p.hasClosed,
      "Expand in source keeps the tab identity and replaces its old page")
  }
}

extension Checks {
  func exerciseRest() async {
    let first=p.tabID, second=original+"&n=second"
    check(ActiveSite("*.Example.Org.")?.matches("https://docs.example.org/path")==true &&
      ActiveSite("[*.]example.org")?.matches("https://notexample.org")==false &&
      ActiveSite(".example.org")?.matches("https://docs.example.org")==false &&
      ActiveSite("0.0.1")?.matches(original)==false && ActiveSite("https://user@example.org")==nil,
      "Site sleep exceptions distinguish hosts, subdomains and IP addresses")
    check(await eval(p,"__barcRestOK()") as? Bool==true,"A clean page may sleep")
    p.navigate(second)
    await until("Loaded the second navigation in one live tab") {
      p.journey?.current==second && p.canBack && m.active?.url==second && !p.loading
    }
    check(await eval(p,"history.length") as? Int==2,"Two visits before sleep")
    m.send("open",0,original+"&n=front")
    let foreground=m.page!
    await until("Opening a separate tab hides the first renderer") {
      foreground.title=="Barc fixture" && foreground.surface != nil && p.hiddenAt != nil
    }
    let now=Date()
    func at(_ secs:Double)->Date {now.addingTimeInterval(secs)}
    check(m.state.prefs.sleepMinutes==240 && m.state.lifetime(1)==12,"Default sleep and archive times")
    p.hiddenAt=at(-15000)
    check(await m.putToSleep(now:now).isEmpty && !p.hasClosed,"Default timer protects recent tabs")
    m.send("sleepMinutes",0,"","",15)
    m.send("keepSite",0,"127.0.0.1","",1)
    check(await m.putToSleep(now:at(61)).isEmpty && !p.hasClosed,"Site protection blocks a shortened timer")
    m.send("keepSite",0,"127.0.0.1")
    m.send("keep",first,"","",1)
    check(await m.putToSleep(now:at(122)).isEmpty && !p.hasClosed,"Per-tab protection blocks a shortened timer")
    m.send("keep",first)
    p.audibleAt=at(120)
    check(await m.putToSleep(now:at(183)).isEmpty && !p.hasClosed,"Recently audible tabs stay live")
    p.audibleAt=nil
    let other=Desktop.shared.newWindow(from:m)
    other.send("choose",first)
    check(other.page===p && p.hiddenAt==nil,"Second window now displays the same renderer")
    check(await m.putToSleep(now:at(1250)).isEmpty && !p.hasClosed,"The other window protects its selected tab")
    other.window!.close()
    await until("Closing that window starts a new hidden interval") {p.hiddenAt != nil}
    check(await eval(p,"""
      const field=document.querySelector('input');
      field.value='set by the page';
      field.dispatchEvent(new Event('input',{bubbles:true}));
      addEventListener('beforeunload',e=>e.preventDefault());
      __barcRestOK()
    """) as? Bool==true,"A scripted input event and framework listener alone allow sleep")
    let ids=await m.putToSleep(now:at(1320))
    check(ids==[first] && m.pages[first]==nil && p.hasClosed && !foreground.hasClosed &&
      m.rest.count==1,"A timed sleep releases only the background renderer")
    check(m.state.visible.filter{$0.url==second}.count==1 && m.state.visible.count==2,
      "One sidebar row for the sleeping tab")
    m.send("choose",first)
    let awake=m.page!
    await until("Waking the same row recovers two entries on a new renderer") {
      awake !== p && awake.journey?.current==second && awake.canBack && m.rest.count==0
    }
    check(await eval(awake,"history.length") as? Int==2,"The newly loaded page sees both visits")
    awake.history(-1)
    await until("Back reaches the first document after sleep") { awake.journey?.current==original && awake.canNext }
    awake.history(1)
    await until("Forward returns to the second document after sleep") { awake.journey?.current==second && !awake.canNext }
    check(m.state.visible.filter{$0.url==second}.count==1 && m.state.visible.count==2,
      "History traversal keeps the original sidebar row")
    _=await eval(awake,"document.querySelector('input').focus();true")
    awake.command("paste",["text":"keep my draft"])
    check(await eval(awake,"__barcRestOK()") as? Bool==false,"Text inserted by the native browser stops automatic release")
    m.send("choose",foreground.tabID)
    check(await m.putToSleep(now:at(1410)).isEmpty && !awake.hasClosed,
      "Dirty form retained through the timer")
    check(await eval(awake,"document.querySelector('input').value") as? String=="keep my draft",
      "Form content stays in the renderer")
    m.send("open",0,original+"&n=third")
    await until("Foreground replacement loaded") { m.page?.title=="Barc fixture" && !foreground.isCasting }
    m.send("keep",foreground.tabID,"","",1)
    check(await m.putToSleep(level:1,now:at(1510)).isEmpty,"Warning pressure is off by default")
    let critical=await m.putToSleep(level:2,now:at(1512))
    check(critical==[foreground.tabID] && foreground.hasClosed && !awake.hasClosed,
      "Critical pressure can take a kept tab while preserving forms")
    check(await m.putToSleep(level:2,now:at(1515)).isEmpty,"Consecutive pressure events respect cooldown")
    m.send("lifetime",0,"","",0)
    m.expireInactive(now:at(86401))
    check(m.state.tab(foreground.tabID) != nil,"Never archive is profile-specific and includes sleeping tabs")
    m.send("lifetime",0,"","",12)
    m.expireInactive(now:at(86401))
    check(m.state.tab(foreground.tabID)==nil && m.state.tab(first) != nil && !awake.hasClosed,
      "A periodic archive pass spares live drafts and current pages")
    m.send("unload",first)
    check(m.rest.count==1 && awake.hasClosed,"Explicit unload retains the tab journey")
    m.send("clearHistory")
    check(m.rest.count==0,"Clear History removes saved sleeping journeys")
    m.send("choose",first)
    await until("Cleared history stays cleared after wake") { m.page?.journey?.current==second && m.page?.canBack==false }
    let idle=m.page!
    m.send("sleepMinutes",0,"","",0)
    m.send("open",0,original+"&n=current")
    await until("A recent clean page is idle with sleeping switched off") {idle.hiddenAt != nil && m.page?.title=="Barc fixture"}
    check(await m.putToSleep(now:at(10000)).isEmpty && !idle.hasClosed,"No sleep while the archive timer is pending")
    let gone=await m.putToSleep(now:at(90000))
    check(gone.contains(first) && idle.hasClosed && m.state.tab(first)==nil &&
        m.active?.url.hasSuffix("&n=current")==true,"Archive time is independent of automatic sleeping")
  }
}

extension Checks {
  // The fixture is black on white. Sample the expected part of the
  // composited surface so changes to a JS range alone cannot pass.
  func blueHighlight(_ page:Page,at row:Range<Int>)->Bool {
    guard let image=page.lastFrame,let bounds=page.surface?.bounds,bounds.width>0 else {return false}
    let scale=Double(image.width)/bounds.width
    let box=CGRect(x:15*scale,y:Double(row.lowerBound)*scale,width:85*scale,height:Double(row.count)*scale).integral
    guard let crop=image.cropping(to:box),let ctx=ParkedFrame.render(crop),let data=ctx.data else {return false}
    let b=data.assumingMemoryBound(to:UInt8.self)
    var count=0
    for i in stride(from:0,to:ctx.bytesPerRow*ctx.height,by:4) {
      if Int(b[i])>Int(b[i+2])+48 && b[i]>165 {count+=1}
    }
    withExtendedLifetime(ctx) {}
    return Double(count)>120*scale*scale
  }
  func exerciseFind() async {
    let first=p.tabID
    _=await eval(p,"""
      document.body.innerHTML='<p>Needle and hay</p><p>Needle <b>with</b> formatting</p><input value="Needle"><input type="password" value="Needle"><p hidden>Needle</p>';
      const r=document.createRange();r.setStart(document.querySelectorAll('p')[1].firstChild,0);
      r.setEnd(document.querySelectorAll('p')[1].firstChild,6);getSelection().addRange(r);true
      """)
    p.openFind()
    let bar=p.findState
    await until("Find starts on the selected second occurrence and excludes hidden and password text") {
      bar.open && bar.term=="Needle" && bar.label=="2 / 3"
    }
    await until("Selected second word is highlighted in the decoded image") {blueHighlight(p,at:45..<78)}
    p.stepFind()
    await until("Next match selects text inside an editable field") { bar.ordinal==3 }
    check(await eval(p,"document.activeElement.tagName==='INPUT' && document.activeElement.selectionEnd===6") as? Bool==true,
      "Find selects the value without editing it")
    await until("The input value has a visible highlight") {blueHighlight(p,at:78..<119) && !blueHighlight(p,at:45..<78)}
    capture("find-input")
    p.stepFind()
    await until("Next wraps to the first match") { bar.ordinal==1 }
    p.stepFind(reverse:true)
    await until("Previous wraps to the final match") { bar.ordinal==3 }
    p.find("needle with formatting")
    await until("An inline bold element does not split a phrase") { bar.label=="1 / 1" }
    p.find("No matches")
    await until("A failed Find has no ordinal") { bar.label=="0 / 0" }
    p.find("Needle")
    await until("Clearing a failed Find resets the index") {bar.label=="1 / 3"}
    await until("First match is visibly selected after retry") {blueHighlight(p,at:10..<45) && !blueHighlight(p,at:78..<119)}
    capture("find")
    m.send("open",0,original+"&other")
    let other=m.page!
    await until("The next tab has no active Find bar") {other.title=="Barc fixture" && !other.findState.open}
    m.send("choose",first)
    check(m.page===p && bar.open && bar.term=="Needle","Switching tabs restores the bar with its page")
    p.closeFind()
    check(await eval(p,"String(getSelection())") as? String=="","Escape clears the live selection")
    p.openFind()
    await until("Find reopens with its previous query") {bar.label=="1 / 3"}
    _=await eval(p,"location.hash='part';true")
    await until("An anchor navigation closes the bar") { !bar.open && p.url.hasSuffix("#part") }
    p.openFind()
    p.find("Item ")
    p.command("reload")
    await until("A reload at the same address reruns Find") {bar.open && bar.count==500 && !p.loading}
    p.closeFind()
    m.showPeek(original+"&peekFind")
    let child=m.peek!
    await until("Peek takes input for Find") {child.surface != nil && child.title=="Barc fixture"}
    _=await eval(child,"document.body.textContent='sample match / sample match';true")
    child.openFind()
    child.find("sample")
    await until("Find is inside the Peek only") { child.status=="1 / 2" && !bar.open }
    child.stepFind(reverse:true)
    await until("Previous wraps inside Peek") { child.status=="2 / 2" }
    child.stepFind()
    await until("Next wraps inside Peek") { child.status=="1 / 2" }
    await until("Peek renders the current highlight") {blueHighlight(child,at:10..<45)}
    capture("find-peek")
    key(child,"\u{1b}",53)
    check(!child.findState.open && m.peek===child,"Escape closes Find and leaves Peek")
    key(child,"\u{1b}",53,.shift)
    key(child,"\u{1b}",53,.option)
    await wait(600)
    check(!m.escapeConfirm && m.peek===child,"Modified Escape leaves Peek and its Close button alone")
    _=await eval(child,"window.escapes=0;window.onkeydown=e=>{if(e.key==='Escape'){window.escapes++;e.preventDefault()}};true")
    key(child,"\u{1b}",53)
    await until("Page-cancelled Escape offers confirmation") { m.escapeConfirm }
    check(await eval(child,"window.escapes") as? Int==1,"Peek page receives the first Escape")
    await wait(320)
    capture("confirm-peek")
    await until("Confirmation times out and keeps Peek open") { !m.escapeConfirm && m.peek===child }
    key(child,"\u{1b}",53)
    await until("Confirmation returns when the page consumes another press") {m.escapeConfirm}
    key(child,"\u{1b}",53)
    check(m.peek==nil && p===m.page && !p.hasClosed,"A second Escape closes only the Peek")
    m.showPeek(original+"&plain")
    let plain=m.peek!
    await until("Another Peek without key handlers is ready") {plain.surface != nil && plain.title=="Barc fixture"}
    key(plain,"\u{1b}",53)
    await until("An unclaimed Escape closes Peek directly") {m.peek==nil && !m.escapeConfirm}
  }
}

extension Checks {
  func field(_ name:String, in view:NSView?=nil)->NSTextField? {
    guard let root=view ?? window.contentView else {return nil}
    if let field=root as? NSTextField,field.identifier?.rawValue=="Barc."+name {return field}
    for child in root.subviews {
      if let field=field(name,in:child) {return field}
    }
    return nil
  }
  func exerciseCommands() async {
    m.send("close",p.tabID)
    let at=Int(Date().timeIntervalSince1970)
    for i in 1...6 {m.send("import",0,original+"&n=\(i)","Page \(i)",1,at:at-7+i)}
    let ids=m.state.visible.map(\.id)
    check(m.active==nil && ids.count==6,"Six pins and an empty selection")
    m.handle("command")
    let view=CommandBar(m:m)
    check(view.results.map(\.id)==Array(ids.suffix(5).reversed()),"Five recent rows in descending order")
    await until("New Tab attaches the 18-point command field") {self.field("Command")?.font?.pointSize==18}
    await wait(160)
    capture("command-five")
    let field=self.field("Command")!
    let rect=field.convert(field.bounds,to:window.contentView)
    let size=window.contentView!.bounds.size
    let y=window.contentView!.isFlipped ? rect.midY:size.height-rect.midY
    check(abs(y-(size.height/2-136.5))<3,"Input stays aligned with the top of the five-row card")
    m.dismiss()
    check(m.active==nil && m.pages.isEmpty,"Dismissing New Tab keeps an empty selection")
    m.send("choose",ids[5])
    let live=m.page!
    await until("Pin opened for editing") {live.title=="Barc fixture" && live.surface != nil}
    _=await eval(live,"window.addressGuard='same document';true")
    m.handle("edit")
    check(m.query==live.url && CommandBar(m:m).results.first?.kind=="search",
       "Edit Address pre-fills the live URL as the first result")
    m.query="localdraft"
    m.dismiss()
    check(await eval(live,"window.addressGuard") as? String=="same document" && m.page===live,
       "Cancelling the edit preserves the current document")
    m.handle("command")
    check(m.enterScope() && m.scopeName=="Actions","Tab on an empty query opens Actions")
    m.query="split"
    check(!view.results.isEmpty && view.results.allSatisfy{$0.kind=="action" && $0.title.localizedCaseInsensitiveContains("split")},
       "Action scope dispatches to matching menu commands")
    m.leaveScope(restore:false)
    m.query="%"
    check(m.enterScope() && m.scopeName=="Tabs" && view.results.count==6,
      "Percent then Tab lists only tabs from this Space")
    m.leaveScope(restore:true)
    check(m.query=="%" && m.scope.isEmpty,"Backspace at a scope returns the keyword")
    m.send("keyword",0,"docs",original+"&q=%s")
    m.query="docs"
    check(m.enterScope(),"A custom search keyword enters its profile scope")
    m.query="star + moon"
    let scoped=view.results
    check(scoped.count==1 && scoped[0].url==original+"&q=star%20%2B%20moon","Site search encodes a single query value")
    view.pick(scoped[0])
    await until("Scoped search navigates to its result") {m.page?.title=="Barc fixture" && m.page?.url==scoped[0].url}
    for n in 7...25 {m.send("import",0,original+"&n=\(n)","Page \(n)",1)}
    m.handle("command")
    m.query="Page"
    check(view.results.count==15,"Fifteen typed rows by default")
    m.send("suggestions",0,"","",20)
    check(view.results.count==20,"Custom query limit")
    m.query=""
    m.send("recents",0,"","",0)
    check(view.results.isEmpty,"Recent suggestions can be hidden")
    m.send("recents",0,"","",10)
    check(view.results.count==10,"Ten recent entries after changing preferences")
    await wait(180)
    guard let current=self.field("Command"),let delegate=current.delegate as? CommandInput.Delegate else {
      check(false,"Command input delegate remains attached");return
    }
    let expected=view.results.last!.id
    let editor=NSTextView(frame:.zero)
    let up=delegate.control(current,textView:editor,doCommandBy:#selector(NSResponder.moveUp(_:)))
    await wait(180)
    capture("command-wrap")
    let pick=delegate.control(current,textView:editor,doCommandBy:#selector(NSResponder.insertNewline(_:)))
    await until("Up wraps and Return chooses the last listed pin") {up && pick && m.active?.id==expected && m.pane == .none}
  }
}
