import AppKit

extension BoardCanvas {
  func controlTextDidBeginEditing(_ notification:Notification) {
    titleEditing=true
    placeTitle()
  }
  func controlTextDidChange(_ notification:Notification) {placeTitle()}
  func controlTextDidEndEditing(_ notification:Notification) {saveTitle()}
  @objc func finishTitle() {
    saveTitle()
    window?.makeFirstResponder(self)
  }
  func saveTitle() {
    guard titleEditing else {return}
    let value=(title.currentEditor() as? NSTextView)?.string ?? title.stringValue
    titleEditing=false
    if board.title != value {alter("Rename Easel") {$0.title=value}}
    placeTitle()
  }
  func startText(_ world:CGPoint,object:BoardObject?=nil) {
    stopLive()
    finishTyping()
    var shown=board
    var item=object ?? BoardObject(kind:.text,frame:CGRect(x:world.x,y:max(0,world.y-12),width:160,height:26))
    let text=NSTextView()
    text.isRichText=false
    text.importsGraphics=false
    text.allowsUndo=true
    text.drawsBackground=false
    text.isHorizontallyResizable=false
    text.isVerticallyResizable=false
    text.textContainer?.widthTracksTextView=true
    text.textContainerInset = .zero
    text.isAutomaticTextReplacementEnabled=false
    text.isAutomaticQuoteSubstitutionEnabled=false
    text.isAutomaticDashSubstitutionEnabled=false
    text.textColor=item.fill(shades,board.chill)
    text.insertionPointColor=shades.text
    text.string=item.text
    text.delegate=self
    text.setAccessibilityLabel("Easel text")
    if object==nil {item.fit();shown.items.append(item)}
    startedAt=session.record.revision
    typingKey=item.id
    writing=text
    draft=shown
    selected=[]
    addSubview(text,positioned:.below,relativeTo:toolbar)
    placeWriter()
    window?.makeFirstResponder(text)
    text.setSelectedRange(NSRange(location:item.text.utf16.count,length:0))
    needsDisplay=true
  }
  func placeWriter() {
    guard let text=writing,let key=typingKey,let i=shown.index(key) else {return}
    let item=shown.items[i]
    var frame=camera.local(item.frame)
    frame.size.height+=6
    text.font=item.font.font(item.size*camera.zoom)
    text.frame=frame
    text.textContainer?.containerSize=CGSize(width:frame.width,height:1e6)
  }
  func textDidChange(_ notification:Notification) {
    guard let text=writing,let key=typingKey,let i=draft?.index(key) else {return}
    draft?.items[i].text=text.string
    draft?.items[i].fit()
    placeWriter()
  }
  func textDidEndEditing(_ notification:Notification) {finishTyping()}
  func textView(_ textView:NSTextView,doCommandBy selector:Selector)->Bool {
    if selector == #selector(NSResponder.cancelOperation(_:)) {
      finishTyping()
      window?.makeFirstResponder(self)
      return true
    }
    return false
  }
  func finishTyping() {
    guard let field=writing,let key=typingKey else {return}
    field.delegate=nil
    writing=nil
    typingKey=nil
    let body=field.string
    field.removeFromSuperview()
    var data=board
    defer {draft=nil;needsDisplay=true}
    guard var item=draft?.items.first(where:{$0.id==key}) else {return}
    item.text=body
    item.fit()
    if body.isEmpty {
      if startedAt==session.record.revision,data.index(key) != nil {
        data.items.removeAll{$0.id==key}
        commit(data,"Delete Text")
      }
      selected=[]
      return
    }
    if let i=data.index(key),startedAt==session.record.revision {data.items[i]=item}
    else {
      if data.index(key) != nil {
        item.id=UUID()
        item.shift(24,24)
        info.stringValue="Kept both edits"
      }
      data.items.append(item)
    }
    commit(data,"Edit Text")
    selected=[item.id]
  }
}
