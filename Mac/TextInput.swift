import AppKit

// Serialize the first events behind realm creation, including a commit that
// arrives before the first mark reaches the page. A navigation drops the
// entire queue. Never retry an edit after the transport loses its reply.
final class EditingWorld {
  private static let script:String = {
    guard let url=Bundle.main.url(forResource:"Input",withExtension:"js") else {return ""}
    return (try? String(contentsOf:url,encoding:.utf8)) ?? ""
  }()
  private weak var page:Page?
  private var ticket=UUID()
  private var context:Int?
  private var waiting:[(Int?)->Void]=[]
  init(_ page:Page) {self.page=page}
  private func ready(_ context:Int?) {
    self.context=context
    let queue=waiting
    waiting=[]
    for command in queue {command(context)}
  }
  func invalidate() {
    ticket=UUID()
    ready(nil)
  }
  func ordered(_ body:@escaping()->Void) {
    if waiting.isEmpty {body()}
    else {waiting.append { id in if id != nil {body()} }}
  }
  func perform(_ op:String,_ text:String="",selected:NSRange=NSRange(),
    replacing:NSRange=NSRange(location:NSNotFound,length:0),done:((Any?)->Void)?=nil) {
    guard let page,text.utf8.count<=4*1024*1024 else {done?(nil);return}
    func bounds(_ range:NSRange)->String {
      guard range.location>=0,range.location<=Int(Int32.max),range.length>=0,
        range.length<=Int(Int32.max) else {return "-1,-1"}
      return "\(range.location),\(range.location+range.length)"
    }
    let source="__barcInput(\(string(op)),\(string(text)),\(bounds(selected)),\(bounds(replacing)))"
    let stamp=ticket
    let send:(Int?)->Void={ [weak self,weak page] context in
      guard let page,let context,self?.ticket==stamp else {done?(nil);return}
      page.command("signal",["x":context,"text":source]) { [weak self] reply in
        guard self?.ticket==stamp else {done?(nil);return}
        done?(reply.mapAt("result")["value"])
      }
    }
    if let context {send(context);return}
    waiting.append(send)
    guard waiting.count==1 else {return}
    page.command("frames") { [weak self,weak page] reply in
      guard let self,self.ticket==stamp else {return}
      guard let page,let frame=reply.mapAt("frameTree","frame")["id"] as? String else {self.ready(nil);return}
      page.command("editWorld",["text":frame]) { [weak self,weak page] reply in
        guard let self,self.ticket==stamp else {return}
        guard let page,let id=reply["executionContextId"] as? Int else {self.ready(nil);return}
        page.command("signal",["x":id,"text":Self.script]) { [weak self] result in
          guard let self,self.ticket==stamp else {return}
          self.ready((result.mapAt("result")["value"] as? Bool)==true ? id:nil)
        }
      }
    }
  }
}

final class Composition {
  var revision:UUID?
  var value=""
  var start=0
  var selection=NSRange()
  var caret=NSRect(x:0,y:0,width:1,height:16)
  var request=0
  var event:NSEvent?
  var interpreted=false
  var suppressed=Set<UInt16>()
  func reset(_ page:Page?) {
    revision=page?.documentRevision
    value=""
    start=0
    selection=NSRange()
    request &+= 1
  }
  func geometry(_ object:Any?)->Bool {
    guard let box=object as? [Double],box.count==6,
      box.allSatisfy({$0.isFinite && abs($0)<=Double(Int32.max)}),box[2]>0,
      box[3]>=0,box[4]>=box[3] else {return false}
    caret=NSRect(x:box[0],y:box[1],width:1,height:box[2])
    selection=NSRange(location:Int(box[3]),length:Int(box[4]-box[3]))
    if box[5]>=0 {start=Int(box[5])}
    return true
  }
}

extension Surface:NSTextInputClient {
  func hasMarkedText()->Bool {
    guard let page,composing.revision==page.documentRevision else {return false}
    return !composing.value.isEmpty
  }
  func markedRange()->NSRange {
    guard hasMarkedText() else {return NSRange(location:NSNotFound,length:0)}
    return NSRange(location:composing.start,length:composing.value.utf16.count)
  }
  func selectedRange()->NSRange {
    guard let page,composing.revision==page.documentRevision else {return NSRange()}
    return composing.selection
  }
  func validAttributesForMarkedText()->[NSAttributedString.Key] { [.underlineStyle,.markedClauseSegment] }
  func attributedSubstring(forProposedRange range:NSRange,actualRange:NSRangePointer?)->NSAttributedString? {
    let mark=markedRange()
    guard mark.location != NSNotFound,range.location>=0,range.location<=Int(Int32.max),
      range.length>=0,range.length<=Int(Int32.max) else {return nil}
    let selected=NSIntersectionRange(range,mark)
    guard selected.length>0 else {return nil}
    actualRange?.pointee=selected
    let local=NSRange(location:selected.location-mark.location,length:selected.length)
    return NSAttributedString(string:(composing.value as NSString).substring(with:local))
  }
  func firstRect(forCharacterRange range:NSRange,actualRange:NSRangePointer?)->NSRect {
    actualRange?.pointee=selectedRange()
    guard let window else {return .zero}
    let zoom=page?.factor ?? 1,caret=composing.caret
    let area=NSRect(x:clamp(caret.minX*zoom,bounds.width),y:clamp(caret.minY*zoom,bounds.height),
      width:1,height:max(1,min(bounds.height,caret.height*zoom)))
    return window.convertToScreen(convert(area,to:nil))
  }
  private func clamp(_ x:CGFloat,_ high:CGFloat)->CGFloat {max(0,min(high,x))}
  func characterIndex(for point:NSPoint)->Int {
    firstRect(forCharacterRange:selectedRange(),actualRange:nil).insetBy(dx:-4,dy:-2).contains(point)
      ? selectedRange().location:NSNotFound
  }
  private func content(_ source:Any)->String {
    (source as? NSAttributedString)?.string ?? (source as? String) ?? ""
  }
  func setMarkedText(_ string:Any,selectedRange:NSRange,replacementRange:NSRange) {
    guard let page else {return}
    composing.interpreted=true
    let text=content(string)
    guard !text.isEmpty,text.utf8.count<=4*1024*1024 else {cancelComposition();return}
    if !hasMarkedText() {
      if composing.revision != page.documentRevision {composing.reset(page)}
      composing.start=replacementRange.location==NSNotFound ? composing.selection.location:replacementRange.location
      composing.start=min(max(0,composing.start),Int(Int32.max))
    }
    let start=max(0,min(text.utf16.count,selectedRange.location))
    let inside=NSRange(location:start,length:max(0,min(text.utf16.count-start,selectedRange.length)))
    composing.selection=NSRange(location:composing.start+start,length:inside.length)
    composing.value=text
    refreshCaret("mark",text,selected:inside,replacing:replacementRange)
  }
  func refreshCaret(_ op:String="geometry",_ text:String="",selected:NSRange=NSRange(),
    replacing:NSRange=NSRange(location:NSNotFound,length:0)) {
    guard let page else {return}
    if composing.revision != page.documentRevision {composing.reset(page)}
    composing.request &+= 1
    let request=composing.request
    page.editing.perform(op,text,selected:selected,replacing:replacing) { [weak self,weak page] object in
      guard let self,let page,self.page===page,self.composing.request==request,
        self.composing.revision==page.documentRevision else {return}
      if self.composing.geometry(object) {self.inputContext?.invalidateCharacterCoordinates()}
      else if op=="mark" {self.composing.reset(page)}
    }
  }
  func cancelComposition() {
    let active=hasMarkedText()
    composing.reset(page)
    if active {page?.editing.perform("cancel")}
  }
  func unmarkText() {
    guard hasMarkedText() else {composing.reset(page);return}
    insertText(composing.value,replacementRange:NSRange(location:NSNotFound,length:0))
  }
  func insertText(_ string:Any,replacementRange:NSRange) {
    guard let page else {return}
    composing.interpreted=true
    let text=content(string)
    if !composing.value.isEmpty {
      guard hasMarkedText() else {composing.reset(page);return}
      composing.reset(page)
      page.editing.perform("complete",text)
    } else if replacementRange.location != NSNotFound {
      page.editing.perform("commit",text,replacing:replacementRange)
    } else if let e=composing.event,text==e.characters {
      composing.suppressed.remove(e.keyCode)
      key(e,false)
    } else if !text.isEmpty && text.utf8.count<=4*1024*1024 {
      page.editing.ordered { [weak page] in page?.command("paste",["text":text]) }
    }
  }
  func input(_ e:NSEvent)->Bool {
    guard !fixture,e.modifierFlags.isDisjoint(with:[.command,.control]),
      hasMarkedText() || (e.modifierFlags.isDisjoint(with:.function) &&
          (e.characters?.unicodeScalars.first?.value ?? 32)>=32 && e.keyCode != 51) else {return false}
    composing.event=e
    composing.interpreted=false
    composing.suppressed.insert(e.keyCode)
    defer {composing.event=nil}
    let accepted=inputContext?.handleEvent(e) ?? false
    if composing.interpreted || accepted {return true}
    composing.suppressed.remove(e.keyCode)
    return false
  }
  @objc func undo(_ sender:Any?) {cancelComposition();page?.editing.perform("undo")}
  @objc func redo(_ sender:Any?) {cancelComposition();page?.editing.perform("redo")}
  @objc func cut(_ sender:Any?) {transfer(to:.general,cut:true)}
  func transfer(to board:NSPasteboard,cut:Bool=false,done:(()->Void)?=nil) {
    guard let page else {done?();return}
    page.editing.perform(cut ? "cut":"copy") { value in
      defer {done?()}
      guard let text=value as? String,!text.isEmpty else {return}
      board.clearContents()
      board.setString(text,forType:.string)
    }
  }
}
