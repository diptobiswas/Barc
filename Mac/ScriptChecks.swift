import AppKit
import CryptoKit

private struct ScriptFixture:Decodable {
  struct Place:Decodable {let uid:UUID,name:String}
  let spaces:[Place]
  let scripts:[String]
  let expressions:[String]
  static let approved=[
    "--scriptapp-only":"d819bbb40571aec7102a4c82e6eeb7d198903fde428c2081577f136b51dd1f7b",
    "--scripttabs-only":"9ffe12ca0bbec09044526662b5453beeb962eb654b329e75404f925465ee13e0",
    "--scriptproperties-only":"a5ad1bba2c98c9869bc3cf76a2a0248b34739bbc4442e011d8450a567337efcc",
    "--scripthistory-only":"d7c3699fd102fdaef668685f2b81a96b9ee2e545700336bb83fe378f0884145c",
    "--scriptstop-only":"297fbc579310f6832761aa9f4d8b1daee69fc269a4d419977b1bc2bfb3b95c96"
  ]
}

extension Checks {
  // The receiver and the renderer's asynchronous completion both run on the
  // main thread. Use a single sender off that thread, even for a self-event.
  private static let sender=DispatchQueue(label:"Barc.script.fixture")
  func scriptReply(_ source:String,index:Int,error:Int?=nil) async ->String {
    guard source.hasPrefix("tell current application") else {check(false,"Self-addressed Apple event");return ""}
    let reply:(Int?,String)=await withCheckedContinuation { continuation in
      Self.sender.async {
        autoreleasepool {
          var issue:NSDictionary?
          let result=NSAppleScript(source:source)?.executeAndReturnError(&issue)
          if let issue {
            let code=issue["NSAppleScriptErrorNumber"] as? Int ?? 0
            let reason=issue["NSAppleScriptErrorMessage"] as? String ?? ""
            continuation.resume(returning:(code,"error \(code) \(reason)"))
          } else {continuation.resume(returning:(nil,result?.stringValue ?? ""))}
        }
      }
    }
    fputs("ANSWER \(index) \(reply.1.prefix(175))\n",stderr)
    if let error {check(reply.0==error,"AppleScript \(index) refused with error \(error)")}
    else {check(reply.0==nil,"AppleScript \(index) received an event reply")}
    return reply.1
  }
  func exerciseScripting(_ mode:String) async {
    let raw=try! Data(contentsOf:folder.appendingPathComponent("script-input.json"))
    // Only the five reviewed, local scenarios may reach NSAppleScript.
    let digest=SHA256.hash(data:raw).map{String(format:"%02x",$0)}.joined()
    guard digest==ScriptFixture.approved[mode] else {check(false,"Pinned AppleScript fixture");return}
    let test=try! JSONDecoder().decode(ScriptFixture.self,from:raw)
    if mode=="--scriptapp-only" {await scriptCreation(test.scripts);return}
    let home=m.state.current
    let place=test.spaces[0],work=test.spaces[1]
    m.send("renameSpace",0,place.name)
    m.send("navigate",p.tabID,testURL("page.html?n=home-a"))
    await until("Script home loaded") {self.p.title=="home-a" && !self.p.loading}
    m.send("newSpace",0,work.name,"",m.state.space.profile)
    let target=m.state.current
    m.send("open",0,testURL("page.html?n=work-a"))
    let workTab=m.active!.id
    await until("Work page loaded in its own Space") {self.m.pages[workTab]?.title=="work-a" && self.m.pages[workTab]?.loading==false}
    m.send("space",home)
    let locations=["space-\(home)":place.uid,"space-\(target)":work.uid]
    try! FileManager.default.createDirectory(at:m.root,withIntermediateDirectories:true)
    try! JSONEncoder().encode(locations).write(to:m.root.appendingPathComponent("Script Objects.json"))
    // Exercise the actual NSWindow visibility getter without activating the
    // app, accepting input, displaying a pixel or moving another window.
    window.alphaValue=0
    window.ignoresMouseEvents=true
    window.animationBehavior = .none
    window.collectionBehavior=[.stationary,.transient,.ignoresCycle]
    window.setFrameOrigin(NSPoint(x:-16000,y:-16000))
    window.orderBack(nil)
    defer {window.orderOut(nil)}
    await wait(100)
    let desktop=Desktop.shared
    check(window.isVisible && !window.isKeyWindow && desktop.scriptModels.count==1 &&
          desktop.scriptWindows.first?.scriptTabs.count==2,"Two tabs exposed by one nonactivating browser window")
    var answers=[String](),pages=[String]()
    func read(_ index:Int) async {answers.append(await scriptReply(test.scripts[index],index:index))}
    func send(_ index:Int) async {_=await scriptReply(test.scripts[index],index:index)}
    func observe(_ step:Int,record:Bool=true) async {
      let outcome=await eval(p,test.expressions[step])
      if let value=outcome as? String {
        fputs("LOCATION \(step) \(value.prefix(130))\n",stderr)
        if record {pages.append(value)}
      } else {check(false,"Read page probe \(step)")}
    }
    if mode=="--scriptproperties-only" {
      for i in test.scripts.indices {await read(i)}
      let host=desktop.scriptWindows[0]
      check(host.selectedSpace?.id==place.uid.uuidString && host.scriptSpaces.map(\.title)==[place.name,work.name],
            "Window exposes focused Space and sidebar order")
      let first=host.scriptTabs[0].id
      m.send("rank",p.tabID,"","",2)
      check(host.scriptSpaces[1].scriptTabs.first?.id==first && host.scriptTabs.count==2 &&
           host.scriptTabs[0].location=="topApp","Favorite across shared-profile Spaces appears once in a window")
      m.send("rank",p.tabID,"","",1)
      check(host.scriptTabs[0].id==first && host.scriptTabs[0].location=="pinned","Pinning preserves script identity")
      check(!m.state.flag("scriptJavaScript"),"Apple event JavaScript starts disabled")
    } else {
      await read(0);await read(1);await read(2)
      check(m.state.current==target && m.state.space.active==workTab,"Select by script ID focuses the matching Space")
      if mode=="--scripttabs-only" {
        try! JSONEncoder().encode(["answers":answers,"pages":pages]).write(to:folder.appendingPathComponent("script-results.json"))
        return
      }
      await send(3)
      await until("Focus Space restores the initial page") {self.m.page===self.p && self.p.surface?.window===self.window}
      await read(4)
      await observe(0)
      await observe(1,record:false)
      await wait(440)
      await observe(2)
      await observe(3)
      await send(5)
      await wait(480)
      await observe(4)
      await send(6)
      await wait(480)
      await observe(5)
      await observe(6,record:false)
      await send(7)
      await wait(520)
      await observe(7)
      await observe(8)
      await observe(9)
      await wait(400)
      await send(8)
      await wait(3700)
      await observe(10)
      await read(9)
      await until("Closing the active tab invalidates its script reference") {self.m.state.tab(self.p.tabID)==nil}
      await read(10)
    }
    let document=["answers":answers,"pages":pages]
    try! JSONEncoder().encode(document).write(to:folder.appendingPathComponent("script-results.json"))
  }
}

extension Checks {
  func scriptCreation(_ scripts:[String]) async {
    m.send("navigate",p.tabID,testURL("page.html?n=scripted"))
    await until("Scripted tab finished loading") {self.p.title=="scripted" && !self.p.loading}
    var answers=[String]()
    for i in scripts.indices {
      if i==3 {m.send("flag",0,"scriptJavaScript","",1)}
      let answer=await scriptReply(scripts[i],index:i,error:i==2 ? -1723:nil)
      answers.append(answer)
      if i==3 {
        Desktop.shared.toggleScriptAccess(m)
        check(!m.state.flag("scriptJavaScript"),"Script authorization can be revoked from the menu")
      }
    }
    try! JSONEncoder().encode(["answers":answers,"pages":[String]()]).write(to:folder.appendingPathComponent("script-results.json"))
    let browsers=Desktop.shared.scriptWindows
    check(answers[1]=="1" && answers[3]=="42" && browsers.count==3,"One page produced a real calculation and two new windows")
    if browsers.count==3 {
      check(browsers[0].privateMode && browsers[0].owner?.family !== m.family &&
            browsers[1].owner?.family === m.family,"New private browser uses a separate session")
      check(browsers[2].selectedTab?.id==browsers[1].scriptTabs.first?.id &&
            browsers[2].selectedTab != nil,"Shared windows use one tab identity")
    }
  }
}
