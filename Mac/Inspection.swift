import AppKit
import SwiftUI

enum InspectTab:String,CaseIterable {
  case elements="Elements",console="Console",network="Network",sources="Sources"
}
enum DockEdge:String,CaseIterable {
  case below="Bottom",leading="Left",trailing="Right",separate="Separate Window"
  var icon:String {
    switch self {
    case .below:return "rectangle.bottomthird.inset.filled"
    case .leading:return "rectangle.leftthird.inset.filled"
    case .trailing:return "rectangle.rightthird.inset.filled"
    case .separate:return "macwindow.on.rectangle"
    }
  }
}

struct InspectNode:Decodable,Identifiable {
  var id:Int,depth:Int,tag:String
}
struct ElementInfo:Decodable {
  var id:Int,tag:String,attributes:[String],styles:[[String]],rect:[Double],text:String,inline:String
}
struct Inspection:Decodable {
  var rows:[InspectNode],selected:ElementInfo,count:Int,undo:Int
}
struct ConsoleLine:Identifiable {
  let id=UUID()
  let kind:String,text:String
}
struct ResourceLine:Identifiable {
  var id:String,method:String,url:String,kind:String
  var start:Double,end:Double?=nil
  var status:Int?,mime="",finished=false,error="",bytes=0
  var elapsed:String {
    guard let end else {return "…"}
    return String(format:"%.1f ms",max(0,(end-start)*1000))
  }
}

final class WebInspection:ObservableObject {
  static let helper:String = {
    guard let file=Bundle.main.url(forResource:"Inspect",withExtension:"js") else {return ""}
    return (try? String(contentsOf:file,encoding:.utf8)) ?? ""
  }()
  weak var page:Page?
  var panel:InspectWindow?
  @Published private(set) var open=false
  @Published private(set) var dock=DockEdge.below
  @Published var tab=InspectTab.elements
  @Published var picking=false
  @Published var hover:CGRect?
  @Published var label=""
  @Published var document:Inspection?
  @Published var issue=""
  @Published var selector=""
  @Published var style=""
  @Published var source=""
  @Published var prompt=""
  @Published var console:[ConsoleLine]=[]
  @Published var requests:[ResourceLine]=[]
  @Published var preserve=false
  @Published var filter=""
  @Published var height:CGFloat=266
  @Published var width:CGFloat=380
  private var serial=0
  private var ticket=UUID()
  private var context:(UUID,Int)?
  private var hovering=false
  private var latest:CGPoint?
  init(_ p:Page) {page=p}
  func show(_ tab:InspectTab?=nil,pick:Bool=false) {
    guard let page,!page.hasClosed else {return}
    if !open {
      open=true
      page.command("monitor")
    }
    select(tab ?? self.tab)
    picking=pick
    if pick {chooseFocus()}
  }
  func select(_ tab:InspectTab) {
    self.tab=tab
    picking=false
    hover=nil
    issue=""
    if tab == .elements {request("tree")}
    if tab == .sources {loadSource()}
  }
  func chooseFocus() {
    DispatchQueue.main.async { [weak self] in
      guard let view=self?.page?.surface else {return}
      view.window?.makeFirstResponder(view)
    }
  }
  func toggle() {
    if open {close();chooseFocus()} else {show()}
  }
  func close() {
    guard open else {return}
    open=false
    page?.command("quiet")
    ticket=UUID()
    clearDocument()
    console=[]
    requests=[]
    prompt=""
    selector=""
    filter=""
    preserve=false
    dock = .below
    if let panel {
      self.panel=nil
      MainActor.assumeIsolated {panel.orderOut(nil);panel.close()}
    }
  }
  @MainActor func move(_ edge:DockEdge) {
    guard edge != dock,open else {return}
    dock=edge
    if let panel {
      self.panel=nil
      panel.orderOut(nil)
      panel.close()
    }
    if edge == .separate {
      let window=InspectWindow(self)
      panel=window
      if !fixture {window.center();window.makeKeyAndOrderFront(nil)}
    }
  }
  private func clearDocument() {
    context=nil
    serial &+= 1
    document=nil
    hover=nil
    latest=nil
    hovering=false
    picking=false
    style=""
    source=""
    issue=""
  }
  // Network logging is opt-in for this one renderer. No headers, bodies,
  // credentials, query strings or console history are written to disk.
  private static func address(_ raw:String)->String {
    guard var parts=URLComponents(string:raw),let scheme=parts.scheme else {return "Request"}
    guard ["https","http","wss","ws"].contains(scheme) else {return scheme+" resource"}
    parts.user=nil
    parts.password=nil
    parts.query=nil
    parts.fragment=nil
    return String((parts.string ?? "Request").prefix(2048))
  }
  func event(_ name:String,_ args:Object) {
    guard open else {return}
    switch name {
    case "Page.frameStartedLoading":
      if let frame=args["frameId"] as? String,!pageFrame.isEmpty,frame != pageFrame {return}
      clearDocument()
      if !preserve {console=[];requests=[]}
    case "Page.frameNavigated":
      let frame=args.mapAt("frame")
      if frame["parentId"]==nil {pageFrame=frame.textAt("id")}
    case "Page.loadEventFired":
      if tab == .elements {request("tree")}
      if tab == .sources {loadSource()}
    case "Runtime.consoleAPICalled":
      let values=args.arrayAt("args").prefix(30).map {Self.describe($0)}
      append(args.textAt("type"),values.joined(separator:" "))
    case "Runtime.exceptionThrown":
      let details=args.mapAt("exceptionDetails")
      append("error",details.mapAt("exception")["description"] as? String ?? details.textAt("text"))
    case "Network.requestWillBeSent":
      let id=args.textAt("requestId"),req=args.mapAt("request")
      guard !id.isEmpty else {return}
      requests.removeAll(where:{$0.id==id})
      requests.append(ResourceLine(id:id,method:req.textAt("method"),url:Self.address(req.textAt("url")),
        kind:args.textAt("type"),start:args["timestamp"] as? Double ?? 0))
      if requests.count>350 {requests.removeFirst(requests.count-350)}
    case "Network.responseReceived","Network.loadingFinished","Network.loadingFailed":
      guard let i=requests.lastIndex(where:{$0.id==args.textAt("requestId")}) else {return}
      var row=requests[i]
      if name=="Network.responseReceived" {
        let response=args.mapAt("response")
        row.status=response["status"] as? Int
        row.mime=response.textAt("mimeType")
      } else {
        row.finished=true
        row.error=args.textAt("errorText")
        row.bytes=args["encodedDataLength"] as? Int ?? 0
      }
      row.end=args["timestamp"] as? Double
      requests[i]=row
    default:break
    }
  }
  private var pageFrame=""
  private static func describe(_ value:Object)->String {
    if let s=value["value"] as? String {return String(s.prefix(8192))}
    if let v=value["value"],
       let d=try? JSONSerialization.data(withJSONObject:v,options:[.fragmentsAllowed,.sortedKeys,.withoutEscapingSlashes]) {
      return String(decoding:d.prefix(8192),as:UTF8.self)
    }
    return String(((value["unserializableValue"] ?? value["description"] ?? value["type"]) as? String ?? "undefined").prefix(8192))
  }
  private func append(_ kind:String,_ message:String) {
    console.append(ConsoleLine(kind:kind,text:String(message.prefix(8192))))
    if console.count>300 {console.removeFirst(console.count-300)}
  }
  func execute() {
    guard let page,open,!prompt.isEmpty,prompt.utf8.count<=64*1024 else {return}
    let stamp=ticket,document=page.documentRevision,expression=prompt
    append("input",expression)
    prompt=""
    page.command("eval",["text":expression]) { [weak self,weak page] result in
      guard let self,self.open,self.ticket==stamp,page?.documentRevision==document else {return}
      if let message=result["error"] as? String {self.append("error",message);return}
      if let detail=result["exceptionDetails"] as? Object {
        self.append("error",detail.mapAt("exception")["description"] as? String ?? detail.textAt("text"))
      } else {self.append("result",Self.describe(result.mapAt("result")))}
    }
  }
  private func loadSource() {
    guard let page else {return}
    let stamp=ticket,revision=page.documentRevision
    page.eval("document.documentElement?.outerHTML.slice(0,2097152)") { [weak self,weak page] value in
      guard let self,self.ticket==stamp,page?.documentRevision==revision else {return}
      self.source=value as? String ?? ""
    }
  }

  private func isolated(_ js:String,done:@escaping(Object?)->Void) {
    guard let page else {done(nil);return}
    let revision=page.documentRevision,stamp=ticket
    func send(_ id:Int,_ install:Bool) {
      let code=install ? Self.helper+"\n;"+js:js
      page.command("signal",["x":id,"text":code]) { [weak self,weak page] result in
        guard let self,self.ticket==stamp,page?.documentRevision==revision else {return}
        self.context=(revision,id)
        done(result.mapAt("result")["value"] as? Object)
      }
    }
    if let (rev,id)=context,rev==revision {send(id,false);return}
    page.command("frames") { [weak self,weak page] result in
      guard let self,self.ticket==stamp,let page,page.documentRevision==revision else {return}
      guard let frame=result.mapAt("frameTree","frame")["id"] as? String else {done(nil);return}
      self.pageFrame=frame
      page.command("inspectWorld",["text":frame]) { [weak self,weak page] result in
        guard self?.ticket==stamp,page?.documentRevision==revision else {return}
        if let id=result["executionContextId"] as? Int {send(id,true)} else {done(nil)}
      }
    }
  }
  func request(_ op:String,key:String="",x:Int=0,y:Int=0) {
    guard open else {return}
    serial &+= 1
    let mark=serial
    let action="__barcInspect(\(string(op)),\(string(key)),\(x),\(y))"
    isolated(action) { [weak self] result in
      guard let self,self.serial==mark else {return}
      guard let result,let data=try? JSONSerialization.data(withJSONObject:result),
            let tree=try? JSONDecoder().decode(Inspection.self,from:data) else {
        self.issue=result?["error"] as? String ?? "This document is unavailable."
        return
      }
      self.issue=""
      self.document=tree
      self.style=tree.selected.inline
      if op=="pick" || op=="select" || op=="search" {
        self.showOutline(tree.selected.rect,tree.selected.tag)
        DispatchQueue.main.asyncAfter(deadline:.now()+1.0) { [weak self] in
          guard let self,self.serial==mark,!self.picking else {return}
          self.hover=nil
        }
      }
    }
  }
  private func showOutline(_ row:[Double],_ name:String) {
    guard row.count==4,row.allSatisfy({$0.isFinite && abs($0)<1000000}),let scale=page?.factor else {
      hover=nil
      return
    }
    hover=CGRect(x:row[0]*scale,y:row[1]*scale,width:row[2]*scale,height:row[3]*scale)
    label=name
  }
  func movePointer(_ x:Int,_ y:Int) {
    guard picking else {return}
    if hovering {latest=CGPoint(x:x,y:y);return}
    hovering=true
    isolated("__barcInspect('hover','',\(x),\(y))") { [weak self] result in
      guard let self else {return}
      self.hovering=false
      if self.picking {
        self.showOutline(result?["rect"] as? [Double] ?? [],result?.textAt("tag") ?? "")
        if let p=self.latest {
          self.latest=nil
          self.movePointer(Int(p.x),Int(p.y))
        }
      }
    }
  }
  func stopPicker() {
    hover=nil
    picking=false
    latest=nil
  }
  func pick(_ x:Int,_ y:Int) {
    guard open else {return}
    tab = .elements
    stopPicker()
    request("pick",x:x,y:y)
  }
}

final class InspectWindow:NSWindow,NSWindowDelegate {
  weak var owner:WebInspection?
  init(_ tools:WebInspection) {
    owner=tools
    super.init(contentRect:CGRect(x:0,y:0,width:820,height:560),
      styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
    isReleasedWhenClosed=false
    title="Developer Tools · "+(URL(string:tools.page?.url ?? "")?.host ?? "Barc")
    minSize=CGSize(width:380,height:220)
    delegate=self
    contentView=NSHostingView(rootView:InspectPanel(tools:tools))
  }
  func windowWillClose(_ notification:Notification) {
    if let owner,owner.panel===self {owner.panel=nil;owner.close();owner.chooseFocus()}
  }
}
