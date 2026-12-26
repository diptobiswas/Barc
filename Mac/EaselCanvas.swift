import AppKit

final class BoardCanvas:NSView,NSTextFieldDelegate,NSTextViewDelegate {
  weak var m:Store?
  let session:BoardSession,tabID:Int,peek:Bool
  let toolbar=BoardToolbar(frame:.zero)
  let title=NSTextField()
  let info=NSTextField(labelWithString:"")
  var selected=Set<UUID>() {didSet{needsDisplay=true}}
  var mouse=CGPoint(x:-1e6,y:-1e6)
  var tool:DrawingTool {get{toolbar.current}set{toolbar.current=newValue}}
  var camera=BoardViewpoint()
  var shades:BoardAppearance {BoardAppearance(dark:effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua)}
  var board:Easel {session.board}
  var shown:Easel {draft ?? board}
  var draft:Easel?
  var drag:BoardDrag?
  var band:CGRect?
  var lines=[BoardGuide]()
  var writing:NSTextView?
  var typingKey:UUID?
  var startedAt=0
  var tracking:NSTrackingArea?
  var imageCache=[CaptureFile:NSImage]()
  var detached=false
  var titleEditing=false
  var observer:NSObjectProtocol?
  var sessions=[UUID:BoardPlayback]()
  var playback:BoardPlayback? {sessions.values.first}
  var question:BoardLivePrompt?
  override var acceptsFirstResponder:Bool {true}
  override var isFlipped:Bool {true}
  override var isOpaque:Bool {false}
  init(_ model:Store,_ session:BoardSession,id:Int,preview:Bool) {
    m=model
    self.session=session
    tabID=id
    peek=preview
    camera=session.view
    super.init(frame:.zero)
    wantsLayer=true
    setAccessibilityLabel("Easel canvas")
    title.stringValue=board.title
    title.usesSingleLineMode=true
    title.isBordered=false
    title.drawsBackground=false
    title.cell?.isScrollable=true
    title.focusRingType = .none
    title.delegate=self
    title.target=self
    title.action=#selector(finishTitle)
    title.setAccessibilityLabel("Easel title")
    info.alignment = .right
    info.lineBreakMode = .byTruncatingHead
    info.font = .systemFont(ofSize:11,weight:.medium)
    if session.recovered {info.stringValue="Recovered a local backup"}
    addSubview(title)
    addSubview(info)
    addSubview(toolbar)
    toolbar.onPick={ [weak self] tool in self?.pick(tool) }
    registerForDraggedTypes(BoardPaste.types)
    observer=NotificationCenter.default.addObserver(forName:BoardSession.updated,object:nil,queue:.main) { [weak self] note in
      MainActor.assumeIsolated {
        guard let self,let source=note.object as? BoardSession,source===self.session else {return}
        self.readChanges()
      }
    }
    applyAppearance()
  }
  required init?(coder:NSCoder) {nil}
  deinit {if let observer {NotificationCenter.default.removeObserver(observer)}}
  func pick(_ kind:DrawingTool?) {
    focus()
    guard let kind else {duplicate();return}
    if kind == .image {chooseImage();return}
    if kind != .pointer {selected.removeAll()}
    tool=kind
    window?.invalidateCursorRects(for:self)
  }
  func focus() {
    if let m,!peek,m.state.shown.contains(tabID),m.active?.id != tabID {m.send("choose",tabID)}
    window?.makeFirstResponder(self)
    finishTyping()
  }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil {
      detached=false
      applyAppearance()
      DispatchQueue.main.async { [weak self] in
        guard let self,let m=self.m,(self.peek ? m.pane == .peek && m.boardPeek===self.session:
                m.pane == .none && m.active?.id==self.tabID) else {return}
        self.window?.makeFirstResponder(self)
        self.resumeLive()
      }
    } else {detach()}
  }
  func detach() {
    guard !detached else {return}
    detached=true
    question?.removeFromSuperview()
    question=nil
    finishTyping()
    saveTitle()
    session.view=camera
    stopLive()
    imageCache.removeAll()
  }
  func refreshVisibility() {
    guard let m else {return}
    if !peek && !m.state.shown.contains(tabID) {stopLive()}
  }
  func readChanges() {
    if session.deleted {stopLive();return}
    if !titleEditing {title.stringValue=board.title}
    if drag != nil && drag?.revision != session.record.revision {abortDrag()}
    if let question,question.revision != session.record.revision {cancelLivePrompt()}
    for (id,live) in Array(sessions) {
      guard let i=board.index(id),board.items[i].url==live.original else {stopLive(id);continue}
      if board.items[i].kind == .capture && board.items[i].live != true && !live.refreshing {stopLive(id)}
    }
    if board.items.contains(where:{$0.live==true}) {DispatchQueue.main.async { [weak self] in self?.resumeLive() }}
    selected.formIntersection(board.items.map(\.id))
    if imageCache.count>32 {imageCache.removeAll()}
    needsDisplay=true
    needsLayout=true
  }
  func picture(_ item:BoardObject)->NSImage? {
    guard let file=item.image,let m else {return nil}
    if let image=imageCache[file] {return image}
    let limit=Int(max(256,min(2048,max(item.frame.width,item.frame.height)*2)))
    guard let frame=file.image(m,maxPixels:limit) else {return nil}
    let image=NSImage(cgImage:frame,size:NSSize(width:frame.width,height:frame.height))
    imageCache[file]=image
    return image
  }
  func applyAppearance() {
    toolbar.style=shades
    title.textColor=shades.text
    title.placeholderAttributedString=NSAttributedString(string:"Untitled Easel",attributes:[.foregroundColor:shades.text.withAlphaComponent(0.44)])
    info.textColor=shades.text.withAlphaComponent(0.54)
    needsLayout=true
    needsDisplay=true
  }
  override func viewDidChangeEffectiveAppearance() {super.viewDidChangeEffectiveAppearance();applyAppearance()}
  override func setFrameSize(_ newSize:NSSize) {
    let old=bounds.size
    super.setFrameSize(newSize)
    camera.resize(old,newSize)
    needsLayout=true
  }
  override func layout() {
    super.layout()
    toolbar.frame=CGRect(x:16,y:bounds.height-60,width:max(1,min(bounds.width-32,313)),height:44)
    info.frame=CGRect(x:max(4,bounds.width-248),y:12,width:min(232,bounds.width),height:18)
    placeTitle()
    placeWriter()
    question?.frame=bounds
    placeLive()
  }
  func placeTitle() {
    let font=board.titleStyle.font(max(3,board.titleSize*camera.zoom))
    if title.font != font {title.font=font}
    let editor=title.currentEditor() as? NSTextView
    let empty=(editor?.string ?? title.stringValue).isEmpty
    let width=max(1,min(894,camera.home-40))
    let maxWidth=width*camera.zoom
    let prompt=ceil(("Untitled Easel" as NSString).size(withAttributes:[.font:font]).width)+8
    let w=empty ? min(prompt,maxWidth):maxWidth
    let anchor=camera.local(CGPoint(x:camera.home/2,y:76))
    let r=CGRect(x:anchor.x-w/2,y:anchor.y,width:w,height:max(48,board.titleSize*1.3)*camera.zoom)
    if title.frame != r {title.frame=r}
    let alignment:NSTextAlignment=empty ? .left:.center
    if let editor {
      if editor.alignment != alignment {editor.alignment=alignment}
      editor.insertionPointColor=shades.text
    } else if title.alignment != alignment {title.alignment=alignment}
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let tracking {removeTrackingArea(tracking)}
    let area=NSTrackingArea(rect:.zero,options:[.activeInActiveApp,.inVisibleRect,.mouseMoved,.mouseEnteredAndExited],owner:self)
    addTrackingArea(area)
    tracking=area
  }
  override func resetCursorRects() {
    if tool != .pointer {addCursorRect(visibleRect,cursor:tool == .text ? .iBeam:.crosshair)}
  }
  override func draw(_ dirtyRect:NSRect) {
    let style=shades
    (peek && style.dark ? NSColor(white:11/255,alpha:1):style.paper).setFill()
    dirtyRect.fill()
    NSGraphicsContext.saveGraphicsState()
    let transform=NSAffineTransform()
    transform.scale(by:camera.zoom)
    transform.translateX(by:-camera.origin.x,yBy:-camera.origin.y)
    transform.concat()
    let cursor=camera.world(mouse)
    let data=shown
    for item in data.items where item.id != typingKey && camera.local(item.frame).insetBy(dx:-10,dy:-10).intersects(dirtyRect) {
      item.draw(style,chill:data.chill,picture:picture(item),hover:item.frame.contains(cursor),playing:sessions[item.id] != nil)
    }
    NSGraphicsContext.restoreGraphicsState()
    drawSelection()
  }
  override func mouseMoved(with event:NSEvent) {mouse=convert(event.locationInWindow,from:nil);needsDisplay=true}
  override func mouseExited(with event:NSEvent) {mouse=CGPoint(x:-1e6,y:-1e6);needsDisplay=true}
  override func mouseDown(with event:NSEvent) {
    begin(convert(event.locationInWindow,from:nil),flags:event.modifierFlags,clicks:event.clickCount)
  }
  override func mouseDragged(with event:NSEvent) {pull(convert(event.locationInWindow,from:nil),flags:event.modifierFlags)}
  override func mouseUp(with event:NSEvent) {release(convert(event.locationInWindow,from:nil),flags:event.modifierFlags)}
  override func selectAll(_ sender:Any?) {selected=Set(board.items.map(\.id))}
  override func keyDown(with event:NSEvent) {if !key(event) {super.keyDown(with:event)}}
  override func menu(for event:NSEvent)->NSMenu? {menu(at:convert(event.locationInWindow,from:nil))}
  override func draggingEntered(_ sender:any NSDraggingInfo)->NSDragOperation {canDrop(sender)}
  override func performDragOperation(_ sender:any NSDraggingInfo)->Bool {drop(sender)}
  override func scrollWheel(with event:NSEvent) {
    let scale:CGFloat=event.hasPreciseScrollingDeltas ? 1:30
    camera.pan(CGPoint(x:-event.scrollingDeltaX*scale,y:-event.scrollingDeltaY*scale),in:bounds.size,content:board.bounds())
    cameraChanged()
  }
  override func magnify(with event:NSEvent) {magnifyBy(event.magnification,at:convert(event.locationInWindow,from:nil))}
  func magnifyBy(_ delta:CGFloat,at p:CGPoint) {
    camera.magnify(delta,at:p,in:bounds.size)
    cameraChanged()
  }
  func zoom(_ step:Int) {
    let factor=step==0 ? 1/camera.zoom:pow(1.2,CGFloat(step.signum())/2)
    magnifyBy(factor-1,at:CGPoint(x:bounds.midX,y:bounds.midY))
  }
  func cameraChanged() {
    session.view=camera
    if board.items.contains(where:{$0.live==true}) {resumeLive()}
    info.stringValue=camera.zoom==1 ? "":String(Int((camera.zoom*100).rounded()))+"%"
    needsLayout=true
    needsDisplay=true
  }
}
