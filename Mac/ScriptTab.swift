import AppKit

@MainActor @objc(BarcScriptTab) final class ScriptTab:NSObject {
  private(set) var number=0
  private(set) var host:ScriptWindow?
  private var requested=""
  override init() {super.init()}
  init(_ tab:Tab,in window:ScriptWindow) {
    super.init()
    attach(tab,in:window)
  }
  func attach(_ tab:Tab,in window:ScriptWindow) {number=tab.id;host=window;requested=""}
  var model:Store? {host?.owner}
  var tab:Tab? {model?.state.tab(number)}
  var page:Page? {
    guard let m=model,!m.stopped,tab?.kind=="page",let p=m.pages[number],!p.hasClosed else {return nil}
    return p
  }
  static func deny(_ code:Int,_ message:String,_ command:NSScriptCommand?=nil) {
    let event=command ?? NSScriptCommand.current()
    event?.scriptErrorNumber=code
    event?.scriptErrorString=message
  }
  static func accept(_ url:String)->Bool {
    guard url.utf8.count<=16384,let parts=URLComponents(string:url),parts.user==nil,parts.password==nil,
          ["http","https"].contains(parts.scheme?.lowercased() ?? ""),parts.host?.isEmpty==false,
          !BoardShare.recognizes(url),!BoostLook.looksLikeLink(url) else {
      deny(-1700,"Use a complete HTTP or HTTPS page address.")
      return false
    }
    return true
  }
  @objc var id:String {
    guard let m=model,tab != nil else {return ""}
    return m.scriptNames.name("tab-\(number)",in:m)
  }
  @objc var title:String {tab?.name ?? ""}
  @objc var address:String {
    get {tab?.url ?? requested}
    set {
      guard let m=model else {requested=newValue;return}
      guard tab?.kind=="page" else {Self.deny(-10006,"Choose a webpage tab.");return}
      guard Self.accept(newValue) else {return}
      m.send("navigate",number,newValue)
    }
  }
  @objc var loading:Bool {page?.loading ?? false}
  @objc var location:String {
    switch tab?.rank {
    case 2:return "topApp"
    case 1:return "pinned"
    default:return "unpinned"
    }
  }
  @objc func activateTab(_ command:NSScriptCommand)->Any? {
    guard let m=model,tab != nil else {Self.deny(-1728,"The tab has closed.",command);return nil}
    m.dismiss()
    m.send("choose",number)
    if !fixture {m.window?.makeKeyAndOrderFront(nil)}
    return nil
  }
  @objc func back(_ command:NSScriptCommand)->Any? {page?.history(-1);return nil}
  @objc func forward(_ command:NSScriptCommand)->Any? {page?.history(1);return nil}
  @objc func reload(_ command:NSScriptCommand)->Any? {page?.command("reload");return nil}
  @objc func cancelLoad(_ command:NSScriptCommand)->Any? {page?.command("stop");return nil}
  @objc func closeTab(_ command:NSScriptCommand)->Any? {
    if let tab {model?.closeTab(tab)}
    return nil
  }
  @objc func execute(_ command:NSScriptCommand)->Any? {
    guard let m=model,m.state.flag("scriptJavaScript") else {
      Self.deny(-1723,"To run page scripts, choose View → Allow JavaScript from Apple Events",command)
      return nil
    }
    guard let page,let source=command.evaluatedArguments?["scriptText"] as? String,
          !page.loading,page.failure.isEmpty,source.utf8.count<=1048576 else {
      Self.deny(-1728,"Choose a loaded webpage.",command)
      return nil
    }
    let revision=page.documentRevision
    let number=self.number
    command.suspendExecution()
    var completed=false
    func finish(_ text:String) {
      guard !completed else {return}
      completed=true
      command.resumeExecution(withResult:text)
    }
    page.command("eval",["text":source]) { [weak page,weak m] response in
      guard let m,let page,!page.hasClosed,m.pages[number]===page,revision==page.documentRevision,
            m.state.flag("scriptJavaScript") else {finish("");return}
      let result=response["result"] as? Object
      guard let value=result?["value"] else {finish(result?["description"] as? String ?? "");return}
      if let text=value as? String {finish(text)}
      else if let encoded=try? JSONSerialization.data(withJSONObject:value,options:[.fragmentsAllowed,.sortedKeys]) {
        finish(String(decoding:encoded,as:UTF8.self))
      } else {finish("")}
    }
    DispatchQueue.main.asyncAfter(deadline:.now()+15) {finish("")}
    return nil
  }
  override var objectSpecifier:NSScriptObjectSpecifier? {host?.reference("scriptTabs",id)}
}
