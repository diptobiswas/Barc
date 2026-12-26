import AppKit
import SwiftUI

final class PageFind: ObservableObject {
  static let script: String = {
    guard let file=Bundle.main.url(forResource:"Find",withExtension:"js") else { return "" }
    return (try? String(contentsOf:file,encoding:.utf8)) ?? ""
  }()
  @Published var open=false
  @Published var term=""
  @Published var ordinal=0
  @Published var count:Int?
  @Published var focus=0
  var ticket=0
  var address=""
  var shouldFocus=false
  var label:String {
    guard let count else { return "" }
    return "\(ordinal) / \(count)"
  }
  func didLoad(_ page:Page,url:String) {
    guard open else { return }
    if url != address {
      page.closeFind(focus:false)
    } else {
      page.find(term,step:0)
    }
  }
}

extension Page {
  func openFind(selection:Bool=false) {
    let state=findState
    let wasOpen=state.open
    state.address=url
    state.shouldFocus=true
    state.open=true
    state.focus+=1
    guard !wasOpen || selection else {return}
    state.ticket+=1
    let ticket=state.ticket
    eval("""
      (()=>{
        const e=document.activeElement;
        if(e?.type!=='password' && typeof e?.selectionStart==='number' && e.selectionEnd>e.selectionStart) {
          return e.value.slice(e.selectionStart,Math.min(e.selectionEnd,e.selectionStart+2048));
        }
        return String(getSelection()).slice(0,2048)
      })()
    """) { [weak self] value in
      guard let self,state.open,state.ticket==ticket else {return}
      let choice=(value as? String ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
      self.find(choice.isEmpty ? state.term:choice,step:0,selection:!choice.isEmpty)
      state.shouldFocus=true
      state.focus+=1
    }
  }
  func jumpToSelection() {
    eval("""
      (()=>{
        const selection=getSelection();
        if(!selection?.rangeCount)return;
        const node=selection.getRangeAt(0).startContainer;
        (node.nodeType===1 ? node:node.parentElement)?.scrollIntoView({block:"center"});
      })()
    """)
  }
  func closeFind(focus:Bool=true) {
    let state=findState
    state.ticket+=1
    state.open=false
    state.shouldFocus=false
    state.count=nil
    state.ordinal=0
    eval(PageFind.script+"('',0,0,false)")
    if focus,let surface { surface.window?.makeFirstResponder(surface) }
  }
  func stepFind(reverse:Bool=false) {
    if !findState.open { openFind(); return }
    find(findState.term,step:reverse ? -1:1)
  }
  func find(_ text:String,step:Int=0,selection:Bool=false) {
    let state=findState
    state.ticket+=1
    let ticket=state.ticket
    if state.term != text {
      state.count=nil
      state.ordinal=0
      state.term=text
    }
    let before=state.ordinal
    let js=PageFind.script+"(\(string(text)),\(step),\(before),\(selection))"
    eval(js) { [weak self] response in
      guard let self, !self.hasClosed, state.ticket==ticket else {return}
      guard let row=response as? [Int],row.count==2,(0...100000).contains(row[1]),
            (0...row[1]).contains(row[0]) else {state.count=nil;return}
      state.ordinal=row[0]
      state.count=text.isEmpty ? nil:row[1]
    }
  }
}

private struct FindField:NSViewRepresentable {
  let page:Page
  @ObservedObject var state:PageFind
  final class Delegate:NSObject,NSTextFieldDelegate {
    weak var page:Page?
    var request=0
    func controlTextDidChange(_ note:Notification) {
      guard let field=note.object as? NSTextField else {return}
      page?.find(field.stringValue)
    }
    func control(_ control:NSControl,textView:NSTextView,doCommandBy selector:Selector) -> Bool {
      switch selector {
      case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.insertBacktab(_:)):
        page?.stepFind(reverse:true)
      case #selector(NSResponder.moveDown(_:)): page?.stepFind()
      case #selector(NSResponder.insertNewline(_:)):
        page?.stepFind(reverse:NSApp.currentEvent?.modifierFlags.contains(.shift)==true)
      case #selector(NSResponder.cancelOperation(_:)): page?.closeFind()
      default:return false
      }
      return true
    }
  }
  func makeCoordinator()->Delegate {Delegate()}
  func makeNSView(context:Context)->NSTextField {
    let field=NSTextField()
    field.isBezeled=false
    field.drawsBackground=false
    field.focusRingType = .none
    field.font = .systemFont(ofSize:13)
    field.placeholderString="Find in page..."
    field.setAccessibilityLabel("Find in page")
    field.identifier=NSUserInterfaceItemIdentifier("Barc.Find")
    field.cell?.usesSingleLineMode=true
    field.cell?.isScrollable=true
    field.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
    field.delegate=context.coordinator
    return field
  }
  func updateNSView(_ field:NSTextField,context:Context) {
    context.coordinator.page=page
    if field.stringValue != state.term {field.stringValue=state.term}
    if context.coordinator.request != state.focus && state.shouldFocus {
      let id=state.focus
      context.coordinator.request=id
      DispatchQueue.main.async { [weak field,weak page] in
        guard let field,let window=field.window,let page,page.findState.open,
          page.findState.focus==id else {return}
        page.findState.shouldFocus=false
        window.makeFirstResponder(field)
        field.selectText(nil)
      }
    }
  }
}
struct FindBar:View {
  let page:Page
  @ObservedObject var state:PageFind
  @ViewBuilder private func button(_ title:String,_ symbol:String,_ action:@escaping ()->Void)->some View {
    Button(action:action) {
      Image(systemName:symbol).font(.system(size:13,weight:.bold))
        .frame(width:26,height:26).contentShape(Rectangle())
    }.buttonStyle(.plain).help(title).accessibilityLabel(title)
  }
  var body:some View {
    if state.open {
      HStack(spacing:0) {
        FindField(page:page,state:state).frame(height:18)
        if let count=state.count {
          if count>0 {
            Text("\(state.ordinal)/\(count)").monospacedDigit().foregroundStyle(.secondary)
              .padding(.horizontal,6)
            button("Previous","arrow.up"){page.stepFind(reverse:true)}
            button("Next","arrow.down"){page.stepFind()}
          } else {
            Text("NOT FOUND").font(.system(size:10,weight:.bold)).foregroundStyle(.red)
          }
        }
        button("Close Find","xmark"){ page.closeFind() }.padding(.leading,6)
      }.font(.system(size:12)).padding(.leading,10).padding(.trailing,3)
        .frame(width:300,height:32)
        .background(.background,in:RoundedRectangle(cornerRadius:9,style:.continuous))
        .shadow(color:.black.opacity(0.22),radius:6,y:2)
    }
  }
}
