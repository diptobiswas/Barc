import AppKit

private struct ReferenceCase:Decodable {
  struct Step:Decodable {
    let action:String
    let value:String?
    let code:UInt16?
    let flags:UInt?
    let target:String?
  }
  let name:String
  let toolbar:Bool
  let peek:Bool
  let little:Bool
  let steps:[Step]
}

extension Checks {
  func gesture(_ page:Page,_ expression:String) async ->Any? {
    await withCheckedContinuation { continuation in
      page.command("gesture",["text":expression]) { result in
        continuation.resume(returning:result.mapAt("result")["value"])
      }
    }
  }
  func exerciseReference() async {
    // The runner supplies literal URL and key data. Expected results stay
    // in the parent process and never enter the app's action queue.
    let file=folder.appendingPathComponent("reference-actions.json")
    let cases=try! JSONDecoder().decode([ReferenceCase].self,from:Data(contentsOf:file))
    let desktop=Desktop.shared
    var results=[String:[String:String]]()
    if m.developerBar {m.toggleDeveloper()}
    for sample in cases {
      let board=NSPasteboard.withUniqueName()
      defer {board.releaseGlobally();m.fixtureClipboard=nil}
      m.fixtureClipboard=board
      m.send("flag",0,"toolbar","",sample.toolbar ? 1:0)
      m.send("flag",0,"peekEveryTab","",sample.peek ? 1:0)
      m.saveRoute(LinkRoute(little:sample.little),fallback:true)
      check(m.usesToolbar==sample.toolbar && !m.developerBar,sample.name+" layout")
      var values=[String:String]()
      var little:Store?
      for step in sample.steps {
        let value=step.value ?? ""
        switch step.action {
        case "open","external":
          let store:Store
          if step.action=="external" {
            store=desktop.routeExternal(URL(string:value)!)!
            check(store.little,sample.name+" routes to a Little Window")
            store.fixtureClipboard=board
            little=store
          } else {
            m.send("open",0,value)
            store=m
          }
          await until(sample.name+" committed exact address") {
            store.page?.journey?.current==value && store.page?.surface != nil && store.page?.lastFrame != nil
          }
        case "copy":desktop.runAction("Copy URL",in:m)
        case "key":
          let owner=step.target=="little" ? (little ?? m):m
          let sender=Checks(owner)
          let event=sender.stroke(value,step.code!,NSEvent.ModifierFlags(rawValue:step.flags!))
          sender.route(event,through:owner.frontPage)
          if step.code==53 {await until(sample.name+" Escape dismissed Peek") {owner.peek==nil}}
        case "popup":
          let result=await gesture(m.page!,"String(!!window.open(\(string(value))))")
          check(result as? String=="true",sample.name+" created a window from a gesture")
          await until(sample.name+" committed Peek") {
            m.peek?.journey?.current==value && m.peek?.lastFrame != nil && m.peek?.surface != nil
          }
          capture(sample.name)
        case "read":
          values[value]=board.string(forType:.string) ?? ""
          board.clearContents()
        case "peek":
          values[value]=m.peek.map {"shown "+$0.url} ?? "none"
        case "little":
          values[value]="windows="+String(desktop.models.values.filter {$0.little}.count)
        default:check(false,"Unsupported reference action")
        }
      }
      little?.window?.close()
      results[sample.name]=values
    }
    let data=try! JSONEncoder().encode(results)
    try! data.write(to:folder.appendingPathComponent("reference-values.json"),options:.atomic)
  }
}
