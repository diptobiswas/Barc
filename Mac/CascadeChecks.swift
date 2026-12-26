import AppKit
private struct AppearanceContract:Decodable {
  let seed:[Boost],queries:[String],pages:[String],steps:[String]
}

extension Checks {
  func exerciseCascade() async {
    let source=try! Data(contentsOf:folder.appendingPathComponent("cascade-input.json"))
    let cases=try! JSONDecoder().decode([String:AppearanceContract].self,from:source)
    var values=[String:[String]]()
    var key="canvas-background"
    var test:AppearanceContract {cases[key]!}
    func record(_ p:Page) async {
      let i=values[key]?.count ?? 0
      await wait(160)
      let result=await eval(p,test.queries[i]) as? String ?? "(no answer)"
      values[key,default:[]].append(result)
      fputs("PROBE \(key) \(result)\n",stderr)
      try! JSONEncoder().encode(values).write(to:folder.appendingPathComponent("cascade-output.json"))
    }
    func seed(_ name:String) {
      key=name
      m.finishBoost()
      for b in m.state.boosts {m.deleteBoost(b)}
      for var b in test.seed {
        b.authorized = !b.js.isEmpty
        m.send("newBoost",0,b.raw)
        m.send("saveBoost",0,b.raw)
      }
      check(m.state.boosts.count==test.seed.count,"Loaded reviewed \(name) appearance")
    }
    func displayed(_ owner:Store,_ url:String) async->Page {
      await until("Loaded "+(URL(string:url)?.query ?? url)) {
        owner.page?.journey?.current==url && owner.page?.title=="Loaded" && owner.page?.loading==false
      }
      return owner.page!
    }
    func open(_ url:String) async->Page {
      m.send("open",0,url)
      return await displayed(m,url)
    }
    seed("canvas-background")
    for page in test.pages {await record(await open(page))}
    seed("script-next-site")
    let first=await open(test.pages[0])
    await record(first)
    for (i,target) in ["next","back"].enumerated() {
      _=await gesture(first,test.steps[i])
      await until("Cross-host step "+target) {first.url.hasSuffix("?n="+target) && !first.loading}
      await record(first)
    }
    seed("linked-pages")
    let linked=await open(test.pages[0])
    _=await gesture(linked,test.steps[0])
    await until("Followed a link to a styled host") {linked.url.hasSuffix("?n=linked") && !linked.loading}
    await record(linked)
    let opener=await open(test.pages[1])
    await record(opener)
    _=await gesture(opener,test.steps[1])
    await until("Adopted popup on a styled host") {self.m.frontPage?.journey?.current.hasSuffix("?n=popup")==true && self.m.frontPage?.title=="Loaded"}
    await record(m.frontPage!)
    seed("preview-off")
    let page=await open(test.pages[0])
    await record(page)
    m.editBoost(m.siteBoosts[0],on:page)
    await record(page)
    m.boostEditor?.change {$0=$0.reset}
    await record(page)
    m.finishBoost()
    await record(page)
    m.editBoost(m.siteBoosts[1],on:page)
    m.toggleBoost(m.siteBoosts[1])
    await record(page)
    m.boostEditor?.rename("Renamed")
    await record(page)
    m.finishBoost()
    await record(page)
    let other=Desktop.shared.newWindow(url:test.pages[1],from:m)
    let page2=await displayed(other,test.pages[1])
    other.editBoost(other.siteBoosts[1],on:page2)
    await record(page2)
    check(await eval(page,"getComputedStyle(document.documentElement).outlineWidth") as? String=="7px",
          "A disabled visual preview follows another window on the same site")
    other.window?.close()
    await until("The closing window retired its preview") {other.boostEditor==nil}
    await record(page)
    check(values.values.map(\.count).reduce(0,+)==21,"Collected the 21 appearance results")
  }
}
