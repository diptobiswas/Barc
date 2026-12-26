import AppKit
extension Checks {
  func exerciseZap() async {
    let url=URL(string:"/zap",relativeTo:URL(string:original)!)!.absoluteString
    m.send("open",0,url)
    await until("Loaded synthetic link grid") {self.m.page?.title=="Zap" && self.m.page?.surface?.window != nil}
    let page=m.page!
    m.newBoost()
    let editor=m.boostEditor!,picker=page.picker
    editor.toggleZap()
    await wait(250)
    mouse(page,.mouseMoved,60,30)
    await until("Hover highlights a single link") {picker.target?.width==240}
    click(page,60,30)
    await until("Click proposes selectable groups") {picker.options.count>1}
    check(picker.options.map(\.count)==[1,2,3],"Slider has unique, ordered groups")
    check(picker.current?.selector=="#one","The individual id stays stable")
    picker.fraction=0.55
    check(picker.current?.count==2,"Middle slice highlights both related elements")
    await wait(170)
    capture("zap-related")
    picker.cancel()
    check(await eval(page,"clicked") as? Int==0 && page.url==url,"Selecting a link never activates it")
    click(page,75,30)
    await until("Second click proposes an individual id") {picker.options.first?.count==1}
    picker.zap(picker.options[0])
    await wait(130)
    check(await eval(page,"getComputedStyle(document.querySelector('#one')).display") as? String=="none",
          "A single Zap hides the chosen element")
    editor.undo()
    await wait(120)
    check(await eval(page,"getComputedStyle(document.querySelector('#one')).display") as? String=="block",
          "Undo restores the original site's display value")
    editor.undo(true)
    check(editor.item.zapped==["#one"],"Redo restores the saved selector")
    picker.restore("#one")
    await wait(160)
    click(page,41,23)
    await until("Related query after restoration") {picker.options.count==3}
    picker.zap(picker.options[1])
    await wait(140)
    let visible="Array.from(document.links,a=>getComputedStyle(a).display).join(',')"
    check(await eval(page,visible) as? String=="none,none,block","Zap all related hides the matching siblings only")
    picker.restoring=editor.item.zapped.first!
    await wait(120)
    capture("zap-shelf")
    picker.restore(editor.item.zapped.first!)
    check(await eval(page,visible) as? String=="block,block,block","Shelf restores both matching siblings")
    key(page,"\u{1b}",53)
    check(!editor.zapping && picker.session==nil,"Escape ends the picker")
    editor.setCode(true)
    await until("Color picker has a code editor") {editor.codeView?.window != nil}
    await wait(300)
    editor.togglePicker()
    mouse(page,.mouseMoved,282,80)
    check(picker.sample=="#1549BD","Color sampled from the display surface is \(picker.sample ?? "nil")")
    click(page,282,80)
    await wait(160)
    check(editor.item.css=="#1549BD" && !editor.picking,"A click inserts the sampled sRGB hex code")
    editor.change {$0.css="body{--preview:yes}";$0.js="window.piSample=(window.piSample||0)+1"}
    check(!editor.item.authorized,"Script edits start off")
    editor.change {$0.authorized=true}
    await wait(100)
    check(await eval(page,"window.piSample") as? Int==1,"Approved code ran on the intended page")
    _=await eval(page,"history.pushState(null,'','/zap?changed=1');true")
    page.refresh()
    await wait(200)
    check(await eval(page,"window.piSample") as? Int==1,"PushState does not replay code")
    editor.setCode(false)
    editor.setScale(1.25)
    check(page.zoom==125,"Size maps to page zoom")
    m.zoom(10)
    let picked=page.zoom
    check(picked>125,"Keyboard zoom starts from the Boost zoom")
    editor.change {$0.textCase="upper";$0.font=22}
    let attrs=await eval(page,"[getComputedStyle(document.body).textTransform,getComputedStyle(document.body).fontFamily]") as? [String]
    check(attrs?.first=="uppercase" && attrs?.last?.contains("PT Mono")==true,"Face and case apply through the cascade")
    m.toggleBoost(editor.item)
    m.finishBoost()
    check(page.zoom==picked,"Disabling a Boost preserves a later manual zoom")
    m.editBoost(m.siteBoosts.first!,on:page)
    let again=m.boostEditor!
    again.change {$0.js="window.previewOnly=true"}
    check(!again.item.enabled && !again.item.authorized,"Changing JS revokes its prior grant")
    again.change {$0.authorized=true}
    let preview="getComputedStyle(document.body).getPropertyValue('--preview').trim()+'/'+String(!!window.previewOnly)"
    check(await eval(page,preview) as? String=="yes/false","Preview of disabled Boost shows its CSS alone")
    m.finishBoost()
    check(await eval(page,preview) as? String=="/false","Closing the preview removes its styling")
    m.toggleBoost(m.siteBoosts.first!)
    check(await eval(page,preview) as? String=="yes/true","Enable runs the explicitly approved edit")
    let parsed=try! JSONDecoder().decode(Boost.self,from:Data(#"{"host":"site.test","css":"body{}","profile":2}"#.utf8))
    check(parsed.id=="local-2-site.test" && parsed.enabled && parsed.css=="body{}" && parsed.js.isEmpty,"Migrates a CSS-only Boost")
  }
}
