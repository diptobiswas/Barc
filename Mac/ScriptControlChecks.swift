import AppKit

extension Checks {
  func scriptControl() async {
    let window="«class WiND» 1"
    let tab="«class acTa» of \(window)"
    let address="«property URL » of \(tab)"
    let destination=testURL("bench?entry=tab")
    func command(_ source:String,_ index:Int,error:Int?=nil) async ->String {
      await scriptReply("tell current application to "+source,index:index,error:error)
    }
    let before=Desktop.shared.scriptWindows.first?.selectedTab?.id
    _=await command("set «property mode» of \(window) to \"incognito\"",20,error:-10006)
    check(!m.isPrivate,"A script cannot change the privacy of an open window")
    _=await command("set \(address) to \"javascript:void(0)\"",21,error:-1700)
    check(p.url==original,"A JavaScript URL cannot bypass script consent")
    let inserted=await command("get «property ID  » of (make new «class tAbB» at end of «class tAbB» of \(window) with properties {«class URL »:\"\(destination)\"})",22)
    let second=m.page
    check(second !== p && inserted.count==36 && inserted != before,"Make tab at end selects a new tab")
    await until("Inserted tab loads its address in Blood") {second?.loading==false && second?.url==destination}
    let next=testURL("bench?entry=changed")
    _=await command("set \(address) to \"\(next)\"",23)
    await until("Changing URL preserves the target") {self.m.page===second && second?.url==next && second?.loading==false}
    check(await command("get \(address)",24)==next && Desktop.shared.scriptWindows[0].selectedTab?.id==inserted,
          "Script URL getter sees the committed page and same identifier")
    m.send("flag",0,"scriptJavaScript","",1)
    let execute="«event CrSuExJa» \(tab) given «class JvSc»:"
    let result=await command(execute+"\"Promise.resolve({text:'Résumé',rows:[12,3],ok:true})\"",25)
    check(result==#"{"ok":true,"rows":[12,3],"text":"Résumé"}"#,"JavaScript waits for a promise and returns JSON")
    Desktop.shared.toggleScriptAccess(m)
    _=await command(execute+"\"window.unapproved=1\"",26,error:-1723)
    check(await eval(second!,"typeof window.unapproved") as? String=="undefined","Revocation prevents execution")
    let little=testURL("bench?entry=little")
    _=await command("make new «class tAbB» with properties {«class URL »:\"\(little)\"}",27)
    await until("The application’s write-only tab collection opens a Little Window") {
      Desktop.shared.scriptModels.contains{$0.little && $0.page?.url==little && $0.page?.loading==false}
    }
    let rows=Desktop.shared.scriptWindows
    check(rows.first?.owner?.little==true && rows.first?.scriptTabs.count==1 && rows.last?.scriptTabs.count==2,
          "Little Window maintains a separate tab list")
    _=await command("«event coreclos» \(window)",28)
    await until("Close retires only the Little Window") {Desktop.shared.scriptModels.count==1 && self.m.page===second}
  }
}

extension Checks {
  func scriptMedia() async {
    let window="«class WiND» 1"
    let tab="«class acTa» of \(window)"
    @discardableResult func pause(_ params:String,_ index:Int,error:Int?=nil) async ->String {
      let line="«event CrSuPaMe»"+(params.isEmpty ? "":" given "+params)
      let source="""
      tell current application
        set report to \(line)
        set amt to «class PaPd» of report
        set ongoing to «class PaKp» of report
        return (amt as text) & "/" & (count ongoing)
      end tell
      """
      return await scriptReply(source,index:index,error:error)
    }
    func sound(_ page:Page) async {
      page.media.activate()
      _=await eval(page,"window.track=new Audio('/silence.wav');track.loop=true;track.play();true")
      await until("Silent fixture is playing through the native bridge") {page.media.active && page.media.silent}
    }
    await sound(p)
    m.send("open",0,testURL("bench?entry=movie"))
    let movie=m.page!
    await until("Video page receives media commands") {movie !== self.p && !movie.loading && movie.media.context != 0}
    _=await eval(movie,"window.clip=document.createElement('video');clip.muted=true;clip.loop=true;clip.src='/fixture.mp4';document.body.append(clip);clip.play();true")
    await until("A second media session is playing") {movie.media.active && movie.media.video != nil}
    let id=movie.tabID
    await pause("«class prFl»:\"Unknown Profile\"",30,error:-1728)
    check(p.media.active && movie.media.active,"An unknown profile is rejected without pausing")
    let current=movie.media.video!
    FloatingPlayer.shared.present(current)
    let own=await pause("«class PaOn»:\(tab)",31)
    check(own=="1/0" && p.media.active && !movie.media.active && current.floating,"Only the active video paused and Picture in Picture stayed open")
    let omit=await pause("«class PaOn»:{\(window)}, «class PaEx»:{last «class tAbB» of \(window)}, «class PaPi»:true",32)
    check(omit=="0/0" && p.media.active && !current.floating,"Window inclusion honors an excluded tab and explicit player dismissal")
    let all=await pause("«class prFl»:\"Default\"",33)
    check(all=="1/0" && !p.media.active && m.active?.id==id,"Profile pause leaves selection unchanged")
    check(await eval(p,"window.track.paused") as? Bool==true,"The DOM also reports that the audio is paused")
    m.showPeek(testURL("bench?entry=peek"))
    let peek=m.peek!
    await until("Peek media context is ready") {!peek.loading && peek.media.context != 0}
    await sound(peek)
    _=await eval(peek,"window.accidentalPauses=0;window.rewinds=0;track.addEventListener('pause',()=>accidentalPauses++);track.addEventListener('seeked',()=>rewinds++);true")
    check(await pause("«class PaOn»:«class acSp» of \(window)",34)=="0/0" && peek.media.active,
          "Space targeting does not count Peek as a regular tab")
    var repeated=false
    for _ in 0..<70 {
      if await eval(peek,"rewinds>=2 && track.currentTime>0 && !track.paused") as? Bool==true {
        repeated=true;break
      }
      await wait(45)
    }
    let count=await eval(peek,"accidentalPauses") as? Int
    check(repeated && peek.media.active,"A looping track advances after two automatic rewinds")
    check(count==0,"Two automatic loop boundaries emit no spurious pause")
    check(await pause("«class PaOn»:\(window)",35)=="1/0" && !peek.media.active && m.peek===peek,
          "Window targeting also pauses the Peek")
    _=await eval(p,"track.addEventListener('pause',()=>setTimeout(()=>track.play(),40),{once:true});track.play();true")
    await until("Page with a new play request begins playback") {self.p.media.active}
    check(await pause("",36)=="0/1" && p.media.active,"A page that resumes itself is reported as still playing")
    m.dismiss()
    m.handle("command")
    m.query="Pause All Media"
    let best=CommandBar(m:m).results.first
    check(best?.kind=="action" && best?.title=="Pause All Media","The command bar can pause all media")
    m.dismiss()
    Desktop.shared.runAction("Pause All Media",in:m)
    await until("A second pause succeeds without restarting other pages") {!self.p.media.active && self.m.notice.contains("Paused 1")}
    check(!movie.media.active && m.active?.id==id,"Paused video stays paused and selected")
  }
}

extension Checks {
  func scriptFrames() async {
    var labels=[String]()
    func remember(_ page:Page,_ text:String) async {
      let value=await eval(page,text) as? String ?? "no reply"
      fputs("REPORT \(value.prefix(144))\n",stderr)
      labels.append(value)
    }
    m.send("navigate",p.tabID,testURL("pause-media.html?tab=one"))
    await until("Pi’s shadow media fixture loaded") {self.p.title=="Pause one" && !self.p.loading}
    p.media.activate()
    await remember(p,"start('')")
    check(p.media.count==2 && p.media.active,"Shadow audio and muted video are both loaded")
    let little=Desktop.shared.newWindow(little:true,url:testURL("pause-media.html?tab=four"),from:m)
    let other=little.page!
    await until("Little Window loads an independent document") {other.title=="Pause four" && !other.loading}
    other.media.activate()
    let child=testURL("pause-media.html?child=1").replacingOccurrences(of:"127.0.0.1",with:"localhost")
    await remember(other,"start('\(child)')")
    check(labels[1].contains("frame:playing"),"A cross-site player signalled playback through postMessage")
    await until("The tab owns three live players across two documents") {
      other.media.count==3 && other.media.embedded.first?.attached==true
    }
    let movie=other.media.embedded[0]
    let realm=movie.id>>32
    guard let childFrame=other.media.frameMap.children[realm] else {check(false,"Frame context");return}
    check(!other.media.authorized(movie.id) && movie.silent,"A subframe does not inherit activation from its parent")
    let rect=movie.frameOnPage!,r=childFrame.region
    check(rect.width>50 && r.insetBy(dx:-2,dy:-2).contains(rect),"Child video stays inside its measured iframe")
    _=await eval(other,"document.querySelector('iframe').style.width='73px';document.body.offsetWidth")
    await until("Resizing a frame clips its player") {movie.frameOnPage.map{$0.width>40 && $0.width<=75}==true}
    let desktop=Desktop.shared
    let report=await withCheckedContinuation { c in
      ScriptPause.perform(desktop,parameters:[:]){c.resume(returning:$0)}
    }
    check(report.paused==2 && report.keptPlaying.isEmpty,"Count two pages across five players")
    await wait(3160)
    await remember(other,"report('four')")
    await remember(p,"report('one')")
    await remember(p,"resume()")
    check(p.media.active && !other.media.active,"Explicit resume affects just the page that requested it")
    _=await eval(other,"document.querySelector('iframe').remove();true")
    await until("Detaching a frame drops the child session and player") {
      other.media.count==2 && other.media.frameMap.children[realm]==nil && movie.player==nil
    }
    try! JSONEncoder().encode(labels).write(to:folder.appendingPathComponent("pause-results.json"))
  }
}
