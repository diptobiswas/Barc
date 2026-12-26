import AppKit

private struct BoostFixture:Decodable {
  let page:String, probes:[String:[String]], seeds:[Boost], navigation:[String], points:[[Int]], popup:String
}

extension Checks {
  private func dragPanel(_ panel:BoostPanel,_ point:[Int]) async {
    let frame=panel.frame
    let types:[NSEvent.EventType]=[.leftMouseDown]+Array(repeating:.leftMouseDragged,count:8)+[.leftMouseUp]
    for (i,kind) in types.enumerated() {
      let progress=Double(min(8,i))/8
      let local=CGPoint(x:frame.minX+Double(point[0])+40*progress-panel.frame.minX,
                        y:frame.maxY-Double(point[1])-30*progress-panel.frame.minY)
      let event=NSEvent.mouseEvent(with:kind,location:local,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
        windowNumber:panel.windowNumber,context:nil,eventNumber:i+1,clickCount:1,pressure:kind == .leftMouseUp ? 0:1)!
      guard event.window===panel,fixture else {check(false,"Panel mouse isolation");return}
      panel.sendEvent(event)
      await wait(32)
    }
    let dx=panel.frame.minX-frame.minX,dy=frame.maxY-panel.frame.maxY
    let wheel=point[1]==120
    check(abs(dx-(wheel ? 0:40))<1 && abs(dy-(wheel ? 0:30))<1,
          "Panel drag at \(point) moved \(dx), \(dy)")
  }
  private func typeBoost(_ text:String,_ s:BoostSession) async {
    guard let view=s.codeView,let win=s.panel else {check(false,"Live code input");return}
    check(win.firstResponder===view && view.window===win,"Native editor owns first responder in the disposable panel")
    view.insertText(text,replacementRange:view.selectedRange())
    await wait(90)
  }
  func exerciseBoost() async {
    let fixtureData=try! Data(contentsOf:folder.appendingPathComponent("boost-input.json"))
    let test=try! JSONDecoder().decode(BoostFixture.self,from:fixtureData)
    var answers=[String:[String]]()
    func record(_ key:String,_ page:Page) async {
      let i=answers[key]?.count ?? 0
      await wait(110)
      let value=await eval(page,test.probes[key]![i]) as? String ?? "<nil>"
      answers[key,default:[]].append(value)
      fputs("PROBE \(key) \(value)\n",stderr)
      try! JSONEncoder().encode(answers).write(to:folder.appendingPathComponent("boost-result.json"))
    }
    func install(_ b:Boost,in store:Store) {
      var initial=Boost(host:b.host,profile:store.state.space.profile)
      initial.id=b.id
      store.send("newBoost",0,initial.raw)
      initial.name=b.name
      initial.css=b.css
      initial.js=b.js
      initial.authorized=true
      store.send("saveBoost",0,initial.raw)
      check(store.state.boosts.contains(initial),"Pinned \(b.name) fixture saved after explicit script grant")
    }
    func open(_ name:String,_ model:Store) async->Page {
      let url=test.page+"?n="+name
      model.send("open",0,url)
      await until("Loaded "+name) {
        model.page?.journey?.current==url && model.page?.title=="Window fixture" && model.page?.loading==false
      }
      return model.page!
    }
    let saved=test.seeds[0]
    install(saved,in:m)
    let home=m.state.current
    m.send("flag",0,"peekEveryTab","",1)
    let source=await open("under",m)
    await record("peek",source)
    check(await gesture(source,test.popup) as? String=="true","Page created a Peek")
    await until("Adopted a live Peek with a real opener") {
      self.m.peek?.journey?.current.hasSuffix("?n=peek")==true && self.m.peek?.title=="Window fixture"
    }
    let adopted=m.peek!
    await record("peek",adopted)
    m.expandPeek()
    await until("Expanded the same page without another script execution") {self.m.page===adopted}
    await record("peek",adopted)
    m.toggleBoost(m.siteBoosts[0])
    await record("peek",adopted)
    let rev=adopted.documentRevision
    m.reload()
    await until("Reloaded with the Boost off") {adopted.documentRevision != rev && !adopted.loading}
    await record("peek",adopted)
    m.toggleBoost(m.siteBoosts[0])
    m.send("newSpace",0,"Work")
    let work=m.state.current
    install(test.seeds[1],in:m)
    let first=await open("first",m)
    await record("profiles",first)
    check(m.siteBoosts.count==1 && m.siteBoosts[0].name=="Work","Only the active profile appears in site controls")
    m.toggleBoost(m.siteBoosts[0])
    await record("profiles",first)
    m.send("space",home)
    let second=await open("second",m)
    await record("profiles",second)
    m.persist()
    let path=folder.appendingPathComponent("boost-reopen.json")
    try! FileManager.default.copyItem(at:m.file!,to:path)
    let fresh=Store(fixturePath:path)
    fresh.send("space",work)
    let third=await open("third",fresh)
    await record("profiles",third)
    fresh.send("space",home)
    let fourth=await open("fourth",fresh)
    await record("profiles",fourth)
    fresh.stop()
    let hidden=Store(privateMode:true,persist:false,from:m)
    let incognito=await open("private",hidden)
    await record("profiles",incognito)
    hidden.stop()
    guard let active=m.siteBoosts.first else {check(false,"Returned Home Boost");return}
    m.deleteBoost(active)
    m.handle("boost")
    guard let s=m.boostEditor,let panel=s.panel else {check(false,"Native Boost panel appeared");return}
    await wait(250)
    capture("boost-editor",in:panel)
    check(s.fresh && !s.canEditName && s.item.name=="My Boost","Untouched name and switches")
    check(panel.frame.size==CGSize(width:183,height:588),"Compact editor dimensions")
    s.setCode(true)
    await until("Code expands to 480 pt and acquires a text view") {panel.frame.width==480 && s.codeView?.window===panel}
    await wait(120)
    await typeBoost("hello",s)
    check(s.item.css=="hello" && s.canEditName,"Typing updates live saved CSS")
    capture("boost-code",in:panel)
    s.setCode(false)
    await wait(200)
    for point in test.points {
      let editor=m.boostEditor!
      await dragPanel(editor.panel!,point)
      m.editBoost(editor.item,on:second)
      await wait(230)
      let rect=m.boostEditor!.panel!.frame
      check(abs(window.frame.maxX-rect.maxX-10)<1 && abs(window.frame.maxY-rect.maxY-215)<1,
            "Opening again restores the editor’s top-right inset")
    }
    let editor=m.boostEditor!
    m.toggleBoost(editor.item)
    check(!editor.item.enabled,"Site controls switch the current Boost off")
    m.toggleBoost(editor.item)
    editor.setCode(true)
    await until("Reopened CSS editor") {editor.codeView?.window != nil}
    await wait(110)
    await typeBoost("x",editor)
    check(editor.item.css.contains("x") && editor.item.css.count==6,"Edit survives reopening")
    editor.setCode(false)
    m.newBoost()
    check(m.siteBoosts.map(\.enabled)==[false,true] && m.siteBoosts.last?.name=="My Boost 2","Only the second custom Boost is enabled")
    m.finishBoost()
    check(m.siteBoosts.map(\.enabled)==[true],"Untouched second Boost restores the original")
    m.editBoost(m.siteBoosts[0],on:second)
    let current=m.boostEditor!
    current.rename("Home")
    current.change {$0.css="html{--pi-profile:tested!important}"}
    for (i,mode) in ["light","dark"].enumerated() {
      window.appearance=NSAppearance(named:i==0 ? .aqua:.darkAqua)
      if i>0 {m.editBoost(m.siteBoosts[0],on:second)}
      let owner=m.boostEditor!
      owner.shuffle()
      owner.change{$0.invert=false;$0.textScale=1}
      await wait(140)
      check(owner.canEditName && !owner.item.untouched && owner.panel?.appearance?.name == .aqua,"Editor keeps a light appearance in \(mode) mode")
      capture("boost-"+mode,in:owner.panel)
      _=await gesture(second,test.navigation[i*2])
      await until("Redirected to the other host") {second.url.contains("localhost") && !second.loading}
      await record("editor-return",second)
      owner.change {$0=$0.reset}
      check(owner.canEditName && owner.item.untouched,"Reset keeps the existing name and delete action")
      _=await gesture(second,test.navigation[i*2+1])
      await until("Returned to original host after reset") {second.url.contains("127.0.0.1") && !second.loading}
      await record("editor-return",second)
      m.finishBoost()
    }
    m.editBoost(m.siteBoosts[0],on:second)
    let inversion=m.boostEditor!
    inversion.change {$0.invert=true}
    m.finishBoost()
    m.send("open",0,test.page+"?slowimg=6&n=switched-off")
    let pending=m.page!
    await until("Painted the incomplete page while a picture is pending") {pending.lastFrame != nil}
    await record("canvas-switched-off",pending)
    m.toggleBoost(m.siteBoosts[0])
    _=await eval(second,"fetch('/release').then(x=>x.text())")
    await until("Finished pending picture") {pending.title=="Pending" && !pending.loading}
    await record("canvas-switched-off",pending)
    check(answers.values.map(\.count).reduce(0,+)==17,"Collected all reviewed page results")
  }
}
