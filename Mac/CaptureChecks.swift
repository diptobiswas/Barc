import AppKit

struct CaptureInputs:Decodable {
  struct Point:Decodable {var x:Double,y:Double,option:Bool}
  var points:[Point],words:[String],quote:String
}
extension Checks {
  func sample(_ image:CGImage,x:Int,y:Int)->[Int] {
    var pixel=[UInt8](repeating:0,count:4)
    guard let part=image.cropping(to:CGRect(x:x,y:y,width:1,height:1)) else {return []}
    pixel.withUnsafeMutableBytes { bytes in
      let ctx=CGContext(data:bytes.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,
        space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
      ctx.draw(part,in:CGRect(x:0,y:0,width:1,height:1))
    }
    return pixel.map(Int.init)
  }
  var captureInputs:CaptureInputs {
    try! JSONDecoder().decode(CaptureInputs.self,from:Data(contentsOf:folder.appendingPathComponent("capture-input.json")))
  }
  func saveCaptureResults(_ values:[String]) {
    try! JSONEncoder().encode(values).write(to:folder.appendingPathComponent("capture-results.json"))
  }
  func testURL(_ path:String)->String {URL(string:"/"+path,relativeTo:URL(string:original)!)!.absoluteString}
  func captureFixture(_ name:String="capture-pick",title:String="Capture pick") async {
    m.send("navigate",p.tabID,testURL(name+".html"))
    await until("Pinned \(name) fixture loaded in Blood") {
      self.p.title==title && !self.p.loading && self.p.lastFrame != nil && self.p.surface?.window != nil
    }
    await wait(240)
  }
  func coords(_ box:CGRect)->String {
    "\(Int(box.minX.rounded())),\(Int(box.minY.rounded())) \(Int(box.width.rounded()))x\(Int(box.height.rounded()))"
  }
  func mouseIn(_ view:NSView,_ type:NSEvent.EventType,_ x:Double,_ y:Double,_ flags:NSEvent.ModifierFlags=[]) {
    let loc=view.convert(CGPoint(x:x,y:y),to:nil)
    let e=NSEvent.mouseEvent(with:type,location:loc,modifierFlags:flags,timestamp:ProcessInfo.processInfo.systemUptime,
      windowNumber:view.window!.windowNumber,context:nil,eventNumber:1,clickCount:type == .mouseMoved ? 0:1,pressure:1)!
    switch type {
    case .leftMouseDown:view.mouseDown(with:e)
    case .leftMouseDragged:view.mouseDragged(with:e)
    case .leftMouseUp:view.mouseUp(with:e)
    case .mouseMoved:view.mouseMoved(with:e)
    default:break
    }
  }
  func selection(_ box:CGRect=CGRect(x:40,y:40,width:320,height:200)) async ->Capture {
    m.save("shot")
    await until("Capture accepts native page-local input") {self.m.capture?.pad?.window===self.window}
    let c=m.capture!,pad=c.pad!
    mouseIn(pad,.leftMouseDown,box.maxX,box.maxY)
    mouseIn(pad,.leftMouseDragged,box.minX,box.minY)
    mouseIn(pad,.leftMouseUp,box.minX,box.minY)
    await until("Reverse drag shows the capture menu") {c.image != nil && c.field?.window != nil}
    return c
  }
  func exerciseCapture() async {
    let board=NSPasteboard.withUniqueName()
    defer {board.releaseGlobally()}
    m.fixtureClipboard=board
    await captureFixture()
    if m.state.sidebar {m.send("sidebar")}
    await wait(230)
    check(!m.state.sidebar && !m.edges.sidebar,"Sidebar tucked away")
    check(route(stroke("2",19,[.shift,.command])),"Shift Command 2 selects the capture command")
    await until("Capture overlay attaches to the front page") {self.m.capture?.pad?.window===self.window}
    let c=m.capture!,pad=c.pad!
    m.trackEdge(CGPoint(x:0,y:180),in:window.contentView!.bounds.size)
    await wait(220)
    check(!m.edges.sidebar && !m.hovering,"At the edge, capture keeps the floating sidebar closed")
    var rows=[String]()
    for input in captureInputs.points {
      mouseIn(pad,.mouseMoved,input.x,input.y,input.option ? .option:[])
      await until("Capture resolves \(Int(input.x)),\(Int(input.y)) with Option \(input.option)") {!c.querying}
      if let row=c.lastHit,let lens=c.lens {
        rows.append("capture pick: \(row.tag) "+coords(lens))
      } else {rows.append("capture pick: nothing")}
    }
    saveCaptureResults(rows)
    check(c.context != nil,"Capture script has a separate execution context")
    let leaked=await eval(p,"typeof __barcCapture")
    check(leaked as? String=="undefined","Page cannot see the picker")
    mouseIn(pad,.mouseMoved,60,230)
    await until("Hover picked the card") {c.lens==CGRect(x:40,y:40,width:300,height:300)}
    let ctx=c.context,serial=c.serial
    c.modifiers(true)
    check(c.lastHit?.tag=="A" && c.context==ctx && c.serial==serial,"Option changes the hit without another page round trip")
    c.modifiers(false)
    await wait(300)
    capture("capture-hover")
    mouseIn(pad,.leftMouseDown,60,230)
    mouseIn(pad,.leftMouseUp,61,231)
    await until("A short click picks the element") {c.image != nil && c.field?.window===self.window}
    let layout=CaptureLayout(c,size:c.viewport)
    check(layout.area==CGRect(x:38,y:38,width:304,height:304) && layout.menu.minX==350.5 && layout.menu.minY==34,
          "Two point clearance, four point ring and 4.5 point gap")
    let scale=CGFloat(c.background.width)/c.viewport.width
    check(c.image!.width==Int((300*scale).rounded()) && c.image!.height==c.image!.width,
          "Card output excludes the lens and its padding")
    check(c.choices.map(\.title)==["Save to Library","Copy","Save...","Send via iMessage...","Edit","Retake","New Easel"],
          "Seven default destination rows and no duplicate share action")
    check(c.selected==nil,"Return on an empty filter takes no action")
    await until("Send To starts editing after the field attaches") {c.field?.currentEditor() != nil && c.field?.currentEditor()===self.window.firstResponder}
    await wait(140)
    capture("capture-menu")
    let shaded=sample(c.shade!,x:Int(650*scale),y:Int(100*scale))
    let paper=sample(c.shade!,x:Int(910*scale),y:Int(90*scale))
    check(shaded[0]==shaded[1] && shaded[1]==shaded[2] && abs(shaded[0]-169)<=1 && paper==[191,191,191,255],
          "Outside the lens only dimmed Rec. 601 grey remains")
    c.filter="s"
    check(!c.choices.contains{$0.id=="share"},"One letter keeps Share out of results")
    c.filter="sh"
    check(c.choices.map(\.id)==["share"] && c.selected=="share","A share prefix becomes a keyboard destination")
    c.filter=""
    _=c.route(stroke("",126))
    check(c.selected=="new","Up from an empty filter reaches the last action")
    _=c.route(stroke("",125))
    check(c.selected=="library","Down wraps to the top")
    check(board.data(forType:.png)==nil,"Private capture pasteboard starts empty")
    c.filter="copy"
    _=c.route(stroke("\r",36))
    let shot=NSBitmapImageRep(data:board.data(forType:.png)!)!
    check(shot.pixelsWide==c.image!.width && shot.pixelsHigh==c.image!.height,"Copy keeps the full crop resolution")
    let color=sample(shot.cgImage!,x:20,y:15)
    fputs("CROP RGBA \(color)\n",stderr)
    check(color==[204,68,68,255],
          "Copied crop has the original red card pixels")
    check(c.toast=="Screenshot Copied to Clipboard" && m.capture===c,"Copy leaves the destination menu open and confirms it")
    c.filter=""
    _=c.route(stroke("c",8,.command))
    check(c.current && board.data(forType:.png) != nil,"Command C can copy again")
    _=c.route(stroke("s",1,.command))
    check(c.away && c.current && c.fixtureSave != nil,"Save keeps the capture open during destination selection")
    window.makeFirstResponder(pad)
    c.fixtureSave?(nil)
    await until("Cancel returns focus to the destination field") {c.field?.currentEditor() != nil && c.field?.currentEditor()===self.window.firstResponder}
    check(!c.away && c.image != nil,"Cancelling the file selection leaves the image untouched")
    let file=folder.appendingPathComponent("saved-selection.png")
    c.choose("save")
    window.makeFirstResponder(pad)
    c.fixtureSave?(file)
    await until("Save writes the crop and returns to the menu") {c.current && c.toast=="Screenshot Saved"}
    let exported=NSBitmapImageRep(data:try! Data(contentsOf:file))!
    check(exported.pixelsWide==shot.pixelsWide && sample(exported.cgImage!,x:20,y:15)==color,
          "Disk and clipboard PNGs preserve the same dimensions and colour")
    await until("Send To field receives editing focus") {c.field?.currentEditor() != nil && c.field?.currentEditor()===self.window.firstResponder}
    check(!c.route(stroke("v",9,.command)) && m.capture===c,"Command V stays with the filter")
    mouseIn(pad,.leftMouseDown,400,400)
    mouseIn(pad,.leftMouseDragged,402,474)
    mouseIn(pad,.leftMouseUp,402,474)
    check(c.image==nil && c.lens==nil,"A narrow second drag resets the menu and selects nothing")
    mouseIn(pad,.leftMouseDown,160,100)
    mouseIn(pad,.leftMouseDragged,-10,-8)
    mouseIn(pad,.leftMouseUp,-10,-8)
    check(c.lens==CGRect(x:0,y:0,width:160,height:100),"The page clips reverse drags")
    c.choose("retake")
    check(m.capture != nil && m.capture !== c && m.capture?.image==nil,"Retake starts with a clean screen")
    _=m.capture?.route(stroke("2",19,[.shift,.command]))
    check(m.capture==nil,"Shift Command 2 closes the mode")
    m.startCapture(at:CGPoint(x:60,y:100))
    await until("Lifted element places the menu beside the image") {self.m.capture?.lifted==true}
    let lift=CaptureLayout(m.capture!,size:m.capture!.viewport)
    check(lift.menu.minX-lift.ring.maxX==10,"Context image has its own ten point gap")
    capture("capture-lift")
    _=m.capture?.route(stroke("\u{1b}",53))
    check(m.capture==nil,"Escape dismisses the captured image")
    _=await eval(p,"document.body.style.height='1680px';document.body.style.background='white';true")
    await wait(120)
    m.startCapture()
    let scrolling=m.capture!
    let bg=scrolling.background
    scrolling.wheel(CGPoint(x:45,y:90),dx:0,dy:120)
    await until("Wheel updates the dimmed image and the element map") {scrolling.background !== bg && scrolling.lastHit != nil && scrolling.lens?.minY==0}
    check((await eval(p,"scrollY") as? Double ?? 0)>0,"Page scroll advances underneath capture")
    scrolling.take(CGRect(x:20,y:10,width:160,height:100))
    let frozen=scrolling.background
    scrolling.wheel(CGPoint(x:45,y:90),dx:0,dy:120)
    await wait(100)
    check(scrolling.background===frozen,"After selection, wheel input keeps the same picture")
    scrolling.stop()
    m.save("whole")
    await until("Full page action returns a PNG") {self.m.capture?.image != nil}
    let full=m.capture!
    let png=full.image!
    check(png.height>full.background.height && png.width>=Int(full.viewport.width),"Full page includes the region below the fold")
    full.stop()
  }
}
