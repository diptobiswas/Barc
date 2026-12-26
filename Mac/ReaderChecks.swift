import AppKit
import SwiftUI

extension Checks {
  func exerciseReader() async {
    func address(_ path:String)->String {URL(string:"/"+path,relativeTo:URL(string:original)!)!.absoluteString}
    func visit(_ path:String) async {
      m.send("navigate",p.tabID,address(path))
      await until("Fixture loaded "+path) {p.journey?.current==address(path) && !p.loading && p.lastFrame != nil}
    }
    func open(_ title:String,byKey:Bool=true) async->Page {
      if byKey {route(stroke("r",15,[.command,.option]),through:p)}
      else {m.handle("reader")}
      await until("Reader presents "+title) {
        p.reading.document?.lastFrame != nil && p.reading.document?.surface != nil && !p.reading.busy
      }
      let q=p.reading.document!
      check(q.engine !== p.engine && q.engine.sites==nil && q.articleOnly,"Independent article has no site vault")
      check(p.reading.article?.title==title,"Reader uses the article title")
      await until("Reader has keyboard focus") {window.firstResponder===q.surface}
      return q
    }
    func eventually(_ q:Page,_ text:String,_ name:String) async {
      var value:Any?
      for _ in 0..<80 {
        value=await eval(q,text)
        if value as? Bool==true {check(true,name);return}
        await wait(40)
      }
      check(false,name)
    }
    func close(_ q:Page) async {
      key(q,"\u{1b}",53)
      await until("Escape closes the article and restores the source responder") {
        q.hasClosed && p.reading.document==nil && window.firstResponder===p.surface
      }
    }
    await visit("pi-flags.html")
    await until("Pi signal flags fixture offers Reader") {p.reading.offered}
    let headings="Array.from(document.querySelectorAll('h1,h2,h3'),h=>h.tagName+'-'+h.textContent).join('/')"
    let images="Array.from(document.images,i=>[i.alt,i.complete,i.naturalWidth,i.naturalHeight].join(':')).join('/')"
    let expected="H1-Signal flags"+(1...6).map{"/H2-Passage \($0)/H3-Beacon \($0)"}.joined()
    let sizes="blue:true:32:32/orange:true:32:32"
    check(await eval(p,headings) as? String==expected,"All 13 reference headings exist in order on the source")
    await eventually(p,images+"==="+string(sizes),"Both source illustrations loaded at their natural size")
    let select="""
    (()=>{const e=document.querySelector('strong');e.scrollIntoView({block:'center'});
    const range=document.createRange();range.selectNodeContents(e);
    const s=getSelection();s.removeAllRanges();s.addRange(range);return String(s)})()
    """
    let signal="Follow the blue channel at dawn"
    check(await eval(p,select) as? String==signal,"Source selection is on the intended passage")
    let snapshot="JSON.stringify([location.href,scrollY,history.length,document.querySelector('strong').getBoundingClientRect().top,String(getSelection())])"
    let start=await eval(p,snapshot) as? String
    let desktop=Desktop.shared,menu=desktop.keys["readerMode"]!.menu
    check(desktop.validateMenuItem(menu) && menu.title=="Show Reader","The View menu offers Show Reader")
    check(!m.state.flag("showReaderButton"),"Reader button is optional by default")
    m.send("flag",0,"showReaderButton","",1)
    let signalPage=await open("Signal flags")
    check(desktop.validateMenuItem(menu) && menu.title=="Hide Reader","The View menu offers Hide Reader while reading")
    check(await eval(signalPage,headings) as? String==expected,"Reader retains all headings without duplicating the title")
    await eventually(signalPage,images+"==="+string(sizes),"Reader retains illustration order, names and natural dimensions")
    check(await eval(signalPage,select) as? String==signal,"The original bold passage remains selectable")
    check(await eval(signalPage,"scrollTo(0,100);[scrollY,getSelection().toString()].join(':')") as? String=="100:"+signal,
          "Reader scroll is independent and retains the selection")
    await wait(150)
    capture("reader")
    await close(signalPage)
    check(start?.contains(signal)==true,"Original selection snapshot is populated")
    check(await eval(p,snapshot) as? String==start,"Original URL, position, history, passage coordinates and selection are unchanged")
    await visit("reader-article.html")
    await until("Pi lighthouse article offers Reader") {p.reading.offered}
    let lighthouse=await open("Lighthouses of the North Sea")
    let text="""
    (()=>{const value=document.body.innerText;
      return ['two hundred years','town museum','Copyright','Most read','Advertisement'].map(v=>value.includes(v))
        .concat(document.querySelectorAll('nav,footer,script,form,aside').length).join(':')})()
    """
    check(await eval(lighthouse,text) as? String=="true:true:false:false:false:0",
          "Article body retains the story and removes navigation, ads, footer, forms and scripts")
    check(await eval(lighthouse,"typeof window.tracked==='undefined'&&document.querySelectorAll('h1').length===1") as? Bool==true,
          "The original article script never runs in Reader")
    let initial=ReadingStyle(m.state.prefs)
    check(initial.font=="serif" && initial.size==19 && initial.width=="medium" && initial.theme=="automatic",
          "Initial settings are serif, 19, medium and automatic")
    m.send("readerSetting",0,"font","sans")
    m.send("readerSetting",0,"size","",23)
    m.send("readerSetting",0,"width","wide")
    m.send("readerSetting",0,"theme","sepia")
    let look="""
    [getComputedStyle(document.body).backgroundColor,getComputedStyle(document.body).fontSize,
      getComputedStyle(document.querySelector("main")).maxWidth].join('|')==='rgb(245, 236, 217)|23px|840px'
    """
    await eventually(lighthouse,look,"Sepia background, 23px body and 840px column applied in place")
    await wait(150)
    capture("reader-sepia")
    m.persist()
    let stored=try! JSONDecoder().decode(Workspace.self,from:Data(contentsOf:m.file!))
    check(ReadingStyle(stored.prefs)==ReadingStyle(m.state.prefs) && stored.prefs.readerFont=="sans",
          "The four preferences persist to the actual workspace")
    await close(lighthouse)
    let again=await open("Lighthouses of the North Sea",byKey:false)
    await eventually(again,look,"Reopened Reader retains settings")
    await visit("pi-short.html")
    await wait(540)
    check(again.hasClosed && !p.reading.offered && !m.showingReader,"New document dismisses Reader and a short page has no offer")
    let short=await open("Index",byKey:false)
    check(await eval(short,"document.body.innerText.includes('List of ports')") as? Bool==true,
          "Manual Reader displays a short page")
    await close(short)

    // Recompute the article at open time, even when a single-page app has
    // changed its content without starting a navigation.
    let story="""
    document.body.innerHTML='<article><h1>Signal &amp; Sea</h1>'+
      '<a href="/reader-article.html" onclick="window.leak=true">Further reading</a>'+
      '<p><a href="javascript:void(0)">Invalid destination</a></p>'+
      '<p hidden>Private paragraph</p><p>Journal</p></article>'
    """
    _=await eval(p,story)
    let links=await open("Signal & Sea",byKey:false)
    check(await eval(links,"document.querySelectorAll('a[href]').length===1 && !document.body.innerText.includes('Private paragraph') && !document.querySelector('[onclick]')") as? Bool==true,
          "Extraction strips event handlers, invalid destinations and hidden paragraphs")
    let rect=await eval(links,"(()=>{let b=document.querySelector('a').getBoundingClientRect();return [b.x+b.width/2,b.y+b.height/2]})()") as? [Double]
    check(rect?.count==2,"Link has an interactive position")
    let x=rect![0],y=rect![1]
    let earlier=m.state.serial
    click(links,x,y,.command)
    await until("Command-click in Reader makes a background tab") {
      m.state.serial>earlier && m.page===p && m.state.visible.contains {
        $0.id != p.tabID && $0.url==address("reader-article.html")
      }
    }
    check(m.reading?.document===links && !links.hasClosed,"Background link preserves the article")
    let newTab=m.state.tabs.first(where:{$0.id>earlier})!
    m.send("choose",newTab.id)
    await until("The background link becomes a normal tab") {m.page?.journey?.current==newTab.url}
    m.send("choose",p.tabID)
    await until("Switching back restores the same article") {
      m.reading?.document===links && links.surface != nil && links.isCasting
    }
    click(links,x,y)
    await until("An ordinary Reader click follows the link on the original tab") {
      links.hasClosed && p.journey?.current==address("reader-article.html") && m.page===p
    }
  }
}
