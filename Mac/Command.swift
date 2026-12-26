import AppKit
import SwiftUI

struct CommandLocation {
  let x:CGFloat,y:CGFloat,width:CGFloat
  init(_ m:Store,_ size:CGSize) {
    if m.pane == .edit,m.peek==nil,m.developerBar,let target=m.page?.surface {
      let rect=target.convert(target.bounds,to:nil)
      if rect.width>260 {
        width=max(200,min(rect.width,size.width-12))
        x=min(max(6,rect.minX),size.width-width-6)
        y=max(6,size.height-rect.maxY-44)
        return
      }
    }
    let w=max(200,min(m.little ? 500:766,size.width-80))
    width=w
    var center=CGPoint(x:size.width/2,y:size.height/2)
    if m.state.shown.count>1,let view=m.page?.surface {
      let rect=view.convert(view.bounds,to:nil)
      let limit=80+w/2
      if size.width>=2*limit {center.x=min(size.width-limit,max(limit,rect.midX))}
      if size.height>=488 {center.y=min(size.height-240,max(248.5,size.height-rect.midY))}
    }
    x=center.x-w/2
    y=max(8,center.y-168.5)
  }
}
extension Store {
  var scopeName:String {scope==":" ? "Actions":(scope=="%" ? "Tabs":scope)}
  var nextScope:String? {
    if !scope.isEmpty || splitNext {return nil}
    let q=query.lowercased().trimmingCharacters(in:.whitespacesAndNewlines)
    if q.isEmpty {return ":"}
    if q=="%" {return q}
    return state.rules.first { $0.kind=="keyword" && $0.profile==state.space.profile && $0.name==q }?.name
  }
  var scopeHint:String? {
    guard let nextScope,nextScope != ":" else {return nil}
    return nextScope=="%" ? "Tabs":nextScope
  }
  func enterScope() -> Bool {
    guard let nextScope else {return false}
    scope=nextScope
    query=""
    return true
  }
  func leaveScope(restore:Bool) {
    query=restore && scope != ":" ? scope:""
    scope=""
  }
}

struct CommandInput:NSViewRepresentable {
  let m:Store
  let move:(Int)->Void
  let submit:()->Void
  final class Delegate:NSObject,NSTextFieldDelegate {
    var input:CommandInput
    init(_ view:CommandInput) {input=view}
    func controlTextDidChange(_ note:Notification) {
      guard let field=note.object as? NSTextField else {return}
      input.m.query=field.stringValue
      if input.m.state.flag("spaceKeywords"),field.stringValue.hasSuffix(" "),input.m.scopeHint != nil {
        _=input.m.enterScope()
        field.stringValue=""
      }
    }
    func control(_ control:NSControl,textView:NSTextView,doCommandBy selector:Selector)->Bool {
      guard !textView.hasMarkedText() else {return false}
      switch selector {
      case #selector(NSResponder.moveDown(_:)):input.move(1)
      case #selector(NSResponder.moveUp(_:)):input.move(-1)
      case #selector(NSResponder.insertNewline(_:)):input.submit()
      case #selector(NSResponder.cancelOperation(_:)):
        if input.m.scope.isEmpty {input.m.dismiss()}
        else {input.m.leaveScope(restore:false)}
      case #selector(NSResponder.insertTab(_:)):
        return input.m.enterScope()
      case #selector(NSResponder.deleteBackward(_:)):
        guard input.m.query.isEmpty && !input.m.scope.isEmpty else {return false}
        input.m.leaveScope(restore:true)
      default:return false
      }
      return true
    }
  }
  func makeCoordinator()->Delegate {Delegate(self)}
  func makeNSView(context:Context)->NSTextField {
    let field=NSTextField()
    field.isBezeled=false
    field.drawsBackground=false
    field.focusRingType = .none
    field.font = .systemFont(ofSize:18,weight:.medium)
    field.setAccessibilityLabel("Command Bar")
    field.identifier=NSUserInterfaceItemIdentifier("Barc.Command")
    field.cell?.usesSingleLineMode=true
    field.cell?.isScrollable=true
    field.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
    field.delegate=context.coordinator
    DispatchQueue.main.async { [weak field] in
      guard let field else {return}
      field.window?.makeFirstResponder(field)
      field.selectText(nil)
    }
    return field
  }
  func updateNSView(_ field:NSTextField,context:Context) {
    context.coordinator.input=self
    field.placeholderString=m.splitNext ? "Add to Split View…" :
       (!m.scope.isEmpty ? "Search…":"Search or Enter URL…")
    if field.stringValue != m.query {field.stringValue=m.query}
  }
}

struct CommandOptions:View {
  @ObservedObject var m:Store
  @State private var key=""
  @State private var url=""
  private var valid:Bool {
    guard !key.isEmpty,!key.contains(where:\.isWhitespace),key != "%",key != ":",
      url.contains("%s"),let u=URLComponents(string:url.replacingOccurrences(of:"%s",with:"barc")),
      ["https","http"].contains(u.scheme),u.host != nil,u.user==nil,u.password==nil else {return false}
    return true
  }
  var body:some View {
    Section("Command bar") {
      Picker("Recent tabs",selection:Binding(get:{ m.state.prefs.recents ?? 5 },
          set:{m.send("recents",0,"","",$0)})) {
        ForEach([0,5,10,15,20],id:\.self){ Text($0==0 ? "None":"\($0)") }
      }
      Picker("Results",selection:Binding(get:{m.state.prefs.suggestions ?? 15},
          set:{m.send("suggestions",0,"","",$0)})) {
        ForEach([15,20,30],id:\.self){Text("\($0)")}
      }
      Toggle("Only this Space’s tabs",isOn:m.flagBinding("spaceResults",true))
      Toggle("Activate keywords with Space or Tab",isOn:m.flagBinding("spaceKeywords"))
    }
    Section("Site search") {
      TextField("Keyword",text:$key,prompt:Text("docs"))
      TextField("Search URL",text:$url,prompt:Text("https://example.com/search?q=%s"))
      Button("Add Site Search") {
        m.send("keyword",0,key,url)
        key=""
        url=""
      }.disabled(!valid)
      Rules(m:m).list("keyword")
    }
  }
}
