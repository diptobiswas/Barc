import AppKit
import UniformTypeIdentifiers

class NoteSurface:NSView {
  override var isFlipped:Bool {true}
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    wantsLayer=true
    syncColor()
  }
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    syncColor()
  }
  func syncColor() {
    effectiveAppearance.performAsCurrentDrawingAppearance {layer?.backgroundColor=NSColor.textBackgroundColor.cgColor}
  }
  func icon(_ title:String,_ glyph:String,_ action:Selector)->NSButton {
    let b=NSButton(title:title,target:self,action:action)
    b.image=NSImage(systemSymbolName:glyph,accessibilityDescription:title)
    b.bezelStyle = .accessoryBarAction
    b.imagePosition = .imageOnly
    b.toolTip=title
    b.setAccessibilityLabel(title)
    addSubview(b)
    return b
  }
  func place(_ button:NSButton,_ x:CGFloat,_ y:CGFloat) {
    button.frame=CGRect(x:x,y:y,width:23,height:26)
  }
  let status=NSTextField(labelWithString:"")
  func message(_ text:String,warning:Bool=false) {
    status.stringValue=text
    status.toolTip=text
    status.font = .systemFont(ofSize:11)
    status.lineBreakMode = .byTruncatingTail
    status.textColor=warning ? .systemOrange:.secondaryLabelColor
  }
}

final class NoteEditor:NoteSurface,NSTextViewDelegate,NSTextFieldDelegate {
  weak var m:Store?
  let store:NoteStore,tabID:Int
  var item:NoteItem
  var dirty=false,recovered:Bool,failed=false
  var timer:Timer?
  var version = -1
  let title=NSTextField(),source=MarkdownView(),preview=NSTextView()
  let page=NSScrollView(),rendered=NSScrollView(),divider=NSBox(),history=UndoManager()
  var top=[NSButton](),tools=[NSButton](),bottom=[NSButton]()
  var previewing:Bool {!rendered.isHidden}
  init(_ m:Store,tab:Tab,record:NoteStore.Record) {
    self.m=m
    self.store=m.noteStore
    self.item=record.item
    self.tabID=tab.id
    recovered=record.recovered
    super.init(frame:CGRect(x:0,y:0,width:660,height:480))
    title.stringValue=item.title
    title.placeholderString="Untitled Note"
    title.font = .systemFont(ofSize:24,weight:.semibold)
    title.isBordered=false
    title.drawsBackground=false
    title.usesSingleLineMode=true
    title.cell?.isScrollable=true
    title.setAccessibilityLabel("Note title")
    title.target=self
    title.delegate=self
    title.action=#selector(focusBody)
    divider.boxType = .separator
    for v in [title,divider,page,rendered,status] as [NSView] {addSubview(v)}
    top=[icon("All Notes","square.grid.2x2",#selector(library)),
         icon("Preview Markdown","eye",#selector(toggle)),
         icon("Export Markdown","square.and.arrow.up",#selector(export))]
    for tool in NoteTool.allCases {
      let b=icon(tool.title,tool.symbol,#selector(format(_:)))
      b.tag=tool.rawValue
      tools.append(b)
    }
    bottom=[icon("Undo","arrow.uturn.backward",#selector(undo)),
            icon("Redo","arrow.uturn.forward",#selector(redo)),
            icon("Save now","checkmark.circle",#selector(flush))]
    source.owner=m
    source.string=item.body
    source.font = .systemFont(ofSize:15)
    source.textColor = .labelColor
    source.notice={ [weak self] value in self?.message(value) }
    for (container,view) in [(page,source as NSTextView),(rendered,preview)] {
      container.hasVerticalScroller=true
      container.autohidesScrollers=true
      container.drawsBackground=false
      view.drawsBackground=false
      view.frame=CGRect(x:0,y:0,width:632,height:240)
      view.autoresizingMask=[.width]
      view.isHorizontallyResizable=false
      view.isVerticallyResizable=true
      view.maxSize=CGSize(width:1e7,height:1e7)
      view.textContainer?.containerSize=CGSize(width:632,height:1e7)
      view.textContainer?.widthTracksTextView=true
      view.textContainerInset=NSSize(width:2,height:6)
      view.isEditable=view===source
      view.isSelectable=true
      view.isRichText=view===preview
      view.importsGraphics=false
      view.allowsUndo=view===source
      view.usesFindBar=true
      view.isAutomaticQuoteSubstitutionEnabled=false
      view.isAutomaticDashSubstitutionEnabled=false
      view.isAutomaticTextReplacementEnabled=false
      view.isAutomaticLinkDetectionEnabled=false
      view.isAutomaticDataDetectionEnabled=false
      view.setAccessibilityLabel(view===source ? "Markdown note":"Note preview")
      view.delegate=self
      container.documentView=view
    }
    rendered.isHidden=true
    if recovered {message("Recovered a local backup. Save to restore it.",warning:true)}
    else {message("Saved on this Mac")}
  }
  required init?(coder:NSCoder) {nil}
  override func layout() {
    super.layout()
    let w=bounds.width,h=bounds.height
    guard top.count==3,bottom.count==3 else {return}
    place(top[0],14,20)
    title.frame=CGRect(x:43,y:18,width:max(1,w-115),height:31)
    place(top[1],w-66,20)
    place(top[2],w-37,20)
    let pitch=min(26,max(16,(w-25)/7))
    for (i,tool) in tools.enumerated() {place(tool,14+pitch*Double(i),59)}
    divider.frame=CGRect(x:14,y:95,width:max(1,w-28),height:1)
    let content=CGRect(x:14,y:106,width:max(1,w-28),height:max(1,h-154))
    for box in [page,rendered] {
      if box.frame != content {box.frame=content}
      if let view=box.documentView as? NSTextView {
        let size=box.contentSize
        view.minSize=NSSize(width:0,height:size.height)
        if view.frame.width != size.width || view.frame.height<size.height {
          view.setFrameSize(NSSize(width:size.width,height:max(size.height,view.frame.height)))
        }
      }
    }
    for (i,b) in bottom.enumerated() {place(b,w-89+26*Double(i),h-38)}
    status.frame=CGRect(x:14,y:h-32,width:max(1,w-111),height:16)
  }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil {
      refresh()
      DispatchQueue.main.async { [weak self] in
        guard let self,self.m?.active?.id==self.tabID,self.m?.pane == Pane.none else {return}
        self.window?.makeFirstResponder(self.source)
      }
    }
  }
  func undoManager(for view:NSTextView)->UndoManager? {history}
  func refreshIfNeeded() {
    if m?.family.noteVersion != version {refresh()}
  }
  func refresh() {
    version=m?.family.noteVersion ?? version
    guard !dirty,let latest=try? store.load(item.id),latest.item != item else {return}
    item=latest.item
    recovered=latest.recovered
    title.stringValue=item.title
    source.string=item.body
    history.removeAllActions()
    if previewing {render()}
  }
  @objc func focusBody() {
    if previewing {toggle()}
    window?.makeFirstResponder(source)
  }
  @objc func library() {flush();m?.openNotes()}
  func render() {preview.textStorage?.setAttributedString(NoteMarkdown.render(source.string))}
  @objc func toggle() {
    let show = !previewing
    if show {flush();render()}
    rendered.isHidden = !show
    page.isHidden=show
    let action=show ? "Edit Markdown":"Preview Markdown"
    top[1].image=NSImage(systemSymbolName:show ? "pencil":"eye",accessibilityDescription:action)
    top[1].toolTip=action
    top[1].setAccessibilityLabel(action)
    window?.makeFirstResponder(show ? preview:source)
  }
  @objc func format(_ button:NSButton) {
    guard let tool=NoteTool(rawValue:button.tag) else {return}
    focusBody()
    source.format(tool)
  }
  private func replay(_ forward:Bool) {
    focusBody()
    source.breakUndoCoalescing()
    if forward {history.redo()} else {history.undo()}
    // AppKit can coalesce delegate notifications when two history steps
    // happen before the next run loop, including after a forced save.
    if !dirty && !source.string.utf8.elementsEqual(item.body.utf8) {changed()}
  }
  @objc func undo() {replay(false)}
  @objc func redo() {replay(true)}
  func textView(_ textView:NSTextView,clickedOnLink link:Any,at charIndex:Int)->Bool {
    guard let m,!m.isPrivate,m.state.space.profile==store.profile,m.state.shown.contains(tabID),
      let url=NoteMarkdown.link(link) else {return true}
    m.send("open",0,url.absoluteString)
    return true
  }
  func controlTextDidChange(_ obj:Notification) {changed()}
  func controlTextDidEndEditing(_ obj:Notification) {flush()}
  func textDidChange(_ notification:Notification) {if (notification.object as? NSTextView)===source {changed()}}
  func textDidEndEditing(_ notification:Notification) {flush()}
  func changed() {
    dirty=true
    if !failed {message("Saving…")}
    guard timer==nil else {return}
    timer=Timer.scheduledTimer(withTimeInterval:0.35,repeats:false) { [weak self] _ in
      MainActor.assumeIsolated {self?.flush()}
    }
  }
  @objc func flush() {
    timer?.invalidate()
    timer=nil
    guard dirty || recovered else {return}
    if source.hasMarkedText() {changed();return}
    do {
      do {
        item=try store.save(item,title:title.stringValue,body:source.string)
        failed=false
        dirty=false
        recovered=false
        message("Saved on this Mac")
      } catch NoteStore.Problem.conflict {
        var draft=item
        draft.title=title.stringValue+" (recovered)"
        draft.body=source.string
        _=try store.create(draft)
        dirty=false
        failed=false
        refresh()
        message("Reloaded the newer edit. Your copy is in All Notes.",warning:true)
      }
      m?.family.noteVersion &+= 1
      if let m,m.state.tab(tabID)?.title != item.name {
        let item=item,tabID=tabID,profile=store.profile
        DispatchQueue.main.async { [weak m] in
          guard let m,(try? NoteStore(root:m.root,profile:profile).load(item.id).item.revision)==item.revision else {return}
          m.send("linkNote",tabID,item.address,item.name,profile)
        }
      }
    } catch {
      failed=true
      message("Save failed. Export before closing. "+error.localizedDescription,warning:true)
    }
  }
  @objc func export() {
    guard let window,!fixture else {return}
    flush()
    var draft=item
    draft.title=title.stringValue
    draft.body=source.string
    if draft.pictures?.isEmpty==false {
      let panel=NSOpenPanel()
      panel.canChooseDirectories=true
      panel.canChooseFiles=false
      panel.beginSheetModal(for:window) { [weak self] response in
        guard let self,response == .OK,let folder=panel.url else {return}
        do {let location=try self.store.export([draft],to:folder);self.message("Exported "+location.lastPathComponent)}
        catch {self.message(error.localizedDescription,warning:true)}
      }
    } else {
      let panel=NSSavePanel()
      panel.allowedContentTypes=[UTType(filenameExtension:"md") ?? .plainText]
      panel.nameFieldStringValue=draft.filename
      panel.beginSheetModal(for:window) { [weak self] response in
        guard let self,response == .OK,let file=panel.url else {return}
        do {try draft.markdown.write(to:file,options:.atomic);self.message("Exported "+file.lastPathComponent)}
        catch {self.message(error.localizedDescription,warning:true)}
      }
    }
  }
}
