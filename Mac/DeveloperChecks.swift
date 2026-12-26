import AppKit

extension Checks {
  func exerciseDeveloper() async {
    func js(_ text:String) async->Any? { await eval(p,text) }
    func eventually(_ title:String,_ text:String) async {
      for _ in 0..<120 {
        if await js(text) as? Bool==true {check(true,title);return}
        await wait(35)
      }
      check(false,title)
    }
    let tools=p.inspector,desktop=Desktop.shared
    let site=DeveloperSite(original)!
    check(site.automatic && m.developerBar && !m.usesToolbar,"A local developer page gets a bar with toolbar disabled")
    check(m.developer("https://shop.localhost:3010/a") && !m.developer("https://shop.localhost.invalid")
      && !m.developer("https://[::1]") && !m.developer("file:///dev"),
      "Developer defaults use canonical host boundaries")
    await wait(170)
    let firstHeight=p.surface!.bounds.height
    desktop.runAction("Developer Mode",in:m)
    await until("Developer mode can be disabled for one local host") {
      !m.developerBar && (p.surface?.bounds.height ?? 0)>firstHeight+35
    }
    check(m.developer("http://localhost:4152") && !m.developer("http://127.0.0.1:4152"),
      "A per-site override ignores ports and leaves other local hosts intact")
    let archive=folder.appendingPathComponent("dev/Workspace.json")
    let prior=Store(fixturePath:archive)
    prior.state=m.state
    prior.persist()
    prior.stop()
    let restored=Store(fixturePath:archive)
    check(!restored.developer(original),"Developer mode override survives a workspace reopen")
    restored.stop()
    m.toggleDeveloper()
    await until("Switching the developer bar on restores its height") {
      m.developerBar && abs((p.surface?.bounds.height ?? 0)-firstHeight)<1
    }
    m.handle("edit")
    await wait(100)
    let input=field("Command")
    let selection=input?.currentEditor()?.selectedRange
    if CommandLine.arguments.contains("--trace") {
      fputs("developer field \(String(describing:selection)) expected \(p.url.utf16.count) attached \(input != nil)\n",stderr)
    }
    check(m.query==p.url && input?.stringValue==p.url && selection==NSRange(location:0,length:p.url.utf16.count),
      "Edit Address selects the entire developer URL")
    capture("developer-address")
    m.dismiss()
    check(await js("typeof __barcColor==='undefined' && !document.documentElement.hasAttribute('style')") as? Bool==true,
      "Page theme is separate from inline style and script globals")
    let theme="getComputedStyle(document.documentElement).getPropertyValue('--arc-palette-title').trim()"
    let first=await js(theme) as? String ?? ""
    check(first.count==9 && first.first=="#","Page can read an eight-digit semantic color")
    let names=PagePalette.slots.map {string("--arc-palette-"+$0)}.joined(separator:",")
    await eventually("All twelve palette slots reach the page",
      "[\(names)].every(k=>/^#[0-9A-F]{8}$/.test(getComputedStyle(document.documentElement).getPropertyValue(k).trim()))")
    _=await js("window.testCSS=new CSSStyleSheet();testCSS.replaceSync(':root {--author: present}');document.adoptedStyleSheets=[...document.adoptedStyleSheets,testCSS]")
    m.send("flag",0,"themeData","",0)
    await eventually("Disabling theme access removes only the browser stylesheet",
      "\(theme)==='' && getComputedStyle(document.documentElement).getPropertyValue('--author').trim()==='present'")
    let context=p.media.context
    _=await js("window.beforeReload=42")
    m.send("flag",0,site.cacheKey,"",1)
    check(m.ignoresCache,"Reload preference is per host")
    m.reload()
    await until("Reload replaces the inspected document") {p.media.context != 0 && p.media.context != context && !p.loading}
    check(await js("typeof beforeReload==='undefined' && \(theme)===''") as? Bool==true,
      "Page theme remains unavailable after reload")
    m.changePalette(SpacePalette(mode:"light",light:SpacePaint(colors:[0x010220]),dark:SpacePaint(colors:[0xc8caff])))
    check(m.palette.lightInk(.light) && m.palette.lightInk(.dark) &&
      !SpacePalette(mode:"dark",dark:SpacePaint(colors:[0xfefefe])).lightInk(.dark),
      "Sidebar contrast follows a custom color in either system appearance")
    m.send("flag",0,"themeData","",1)
    await eventually("Color opt-in applies the new Space theme without navigation",
      "getComputedStyle(document.documentElement).getPropertyValue('--arc-background-simple-color').trim()==='#010220FF' && \(theme)==='#090D4EFF'")
    m.zoom(10)
    check(p.zoom==110,"First zoom stop is 110 percent")
    m.zoom(10)
    check(p.zoom==125 && m.active?.zoom==125,"Second zoom stop is 125 percent")
    await eventually("Zoom reaches Blood's physical raster scale","Math.abs(devicePixelRatio-2.5)<0.01")
    capture("developer")
    m.send("split",0,original+"&other","right")
    guard let other=m.page,other !== p else {check(false,"Independent second pane");return}
    await until("Both developer panes live") {other.media.context != 0 && other.surface != nil && p.surface != nil && !other.loading}
    check(other.zoom==100 && p.zoom==125,"A new pane is independent of the first zoom level")
    m.zoom(10)
    m.send("choose",p.tabID)
    m.zoom(0)
    check(other.zoom==110 && p.zoom==100,"Actual Size resets only the selected pane")
    _=await js("""
      document.body.innerHTML='<button id=pick style="position:fixed;left:20px;top:20px;width:90px;height:34px">Inspect this</button><input id=edit>';
      window.taps=0;document.querySelector('#pick').onclick=()=>taps++;true
      """)
    desktop.runAction("Inspect Element",in:m)
    await until("Element picker opened for the intended pane") {tools.picking && tools.document != nil && !other.inspecting}
    mouse(p,.mouseMoved,42,38)
    await until("Picker outlines the real button") {tools.label=="button#pick" && tools.hover != nil}
    click(p,42,38)
    await until("Click selects the node and closes only the picker") {
      !tools.picking && tools.open && tools.document?.selected.tag=="button#pick"
    }
    check(await js("taps===0 && typeof __barcInspect==='undefined'") as? Bool==true,"Picking never activates the link or exposes the inspector")
    guard let node=tools.document?.selected else {check(false,"Selected element details");return}
    check(node.text=="Inspect this" && node.styles.contains(["width","90px"]),"Selected text and computed width are live")
    tools.request("style",key:node.inline+";background-color:rgb(23, 112, 91)",x:node.id)
    await until("Inline CSS changes computed style") {tools.document?.selected.styles.contains(["background-color","rgb(23, 112, 91)"])==true}
    await eventually("The page itself sees the style change","getComputedStyle(document.querySelector('#pick')).backgroundColor==='rgb(23, 112, 91)'")
    capture("inspector")
    tools.request("undo")
    await until("Undo restores the original inline style") {tools.document?.selected.inline==node.inline && tools.document?.undo==0}
    tools.request("search",key:"#edit")
    await until("Select a node by CSS") {tools.document?.selected.tag=="input#edit"}
    tools.request("search",key:"[")
    await until("Invalid selectors show a local error") {!tools.issue.isEmpty}
    desktop.runAction("JavaScript Console",in:m)
    _=await eval(other,"console.log('sibling-log');fetch('/bench?siblingHidden');true")
    _=await js("console.warn('selected-log',42);true")
    await until("Console received a real log from the selected tab") {tools.console.contains(where:{$0.text=="selected-log 42"})}
    tools.prompt="document.querySelector('#pick').textContent"
    tools.execute()
    await until("Console evaluation runs in the inspected document") {tools.console.last?.text=="Inspect this" && tools.console.last?.kind=="result"}
    tools.prompt="throw Error('inspector-check')"
    tools.execute()
    await until("Console reports the JavaScript exception") {tools.console.last?.kind=="error"}
    check(!tools.console.contains(where:{$0.text.contains("sibling-log")}),"Unselected renderer does not leak console output")
    desktop.runAction("Network Panel",in:m)
    _=await js("fetch('/bench?privateToken').then(r=>r.text()).then(t=>t.length)")
    await until("Network panel observes a completed page request") {tools.requests.contains(where:{$0.status==200 && $0.finished})}
    check(tools.requests.count==1 && tools.requests[0].url.hasSuffix("/bench") && !tools.requests[0].url.contains("?"),
      "Other panes and query strings stay out of the network list")
    capture("inspector-network")
    tools.select(.sources)
    await until("Sources reflects the inspected markup") {tools.source.contains("Inspect this")}
    m.send("unsplit")
    await until("Active page retained after leaving split") {m.page===p && (p.surface?.bounds.width ?? 0)>600}
    tools.select(.elements)
    let whole=p.surface!.bounds.width
    tools.move(.trailing)
    await until("Side docking changes the page viewport") {(p.surface?.bounds.width ?? whole)<whole-150}
    capture("inspector-trailing")
    tools.move(.leading)
    await wait(100)
    check(tools.open && tools.dock == .leading && p.isCasting,"Changing dock side preserves the live page")
    tools.move(.separate)
    check(tools.panel?.owner===tools && tools.panel?.isVisible==false && m.page===p,"Detached tools own no extra browser tab")
    if let panel=tools.panel {capture("inspector-window",in:panel)}
    tools.panel?.close()
    await until("Closing detached tools clears their transient state and restores focus") {
      !p.inspecting && tools.panel==nil && tools.requests.isEmpty && tools.console.isEmpty && self.window.firstResponder===p.surface
    }
    _=await js("document.querySelector('#edit').focus()")
    key(p,"z",6)
    check(await js("document.querySelector('#edit').value") as? String=="z","Web page still accepts typing after tool closure")
    desktop.runAction("Developer Tools",in:m)
    tools.move(.separate)
    if let tab=m.active {m.closeTab(tab)}
    await until("Closing the inspected tab releases detached tools") {p.hasClosed && tools.panel==nil && !tools.open}
  }
}
