import AppKit

extension Checks {
  func exerciseMarkup() async {
    await captureFixture()
    let c=await selection(),base=c.image!
    c.choose("edit")
    await until("Edit places the seven drawing tools on a card") {c.editing?.canvas?.window===self.window}
    let model=c.editing!,v=model.canvas!
    await wait(360)
    check(model.expanded && !model.closing && model.shapes.isEmpty,"The image finishes gliding to the editor")
    check(model.card.width>=296 && model.card.height>=68 && model.card.midX==c.viewport.width/2,"Card is centered with room for all seven tools")
    let whereText="from="+coords(c.lens!)+" card="+coords(model.card)
    var results=["capture editor open: \(whereText) gliding=\(model.expanded && !model.closing ? 0:1) text=none"]
    capture("markup-start")
    for (i,words) in captureInputs.words.enumerated() {
      let key=i==0 ? "short":"long"
      _=c.route(stroke("t",17))
      let x=(model.card.width-Caption.width)/2
      mouseIn(v,.leftMouseDown,x,70+Double(i)*80)
      mouseIn(v,.leftMouseUp,x,70+Double(i)*80)
      guard let editor=v.editor else {check(false,"Text tool attaches its text view");return}
      editor.insertText(words,replacementRange:NSRange(location:0,length:editor.string.utf16.count))
      await wait(130)
      let item=model.shapes.last!,caption=item.caption
      check(editor.string==words && item.words==words,"\(key.capitalized) label text comes from the native editor")
      let band=caption.band.bounds
      let detail="text="+coords(item.frame)+" size=\(Int(item.size)) band="+coords(band)
      fputs("MARK \(detail)\n",stderr)
      results.append("capture editor \(key): \(whereText) gliding=0 \(detail)")
      check(caption.lines.count==i+1,"\(key.capitalized) caption occupies \(i+1) line(s)")
      v.endTyping()
    }
    capture("markup-captions")
    func draw(_ tool:DrawingTool,_ a:CGPoint,_ b:CGPoint) {
      model.pick(tool)
      mouseIn(v,.leftMouseDown,a.x,a.y)
      mouseIn(v,.leftMouseDragged,b.x,b.y)
      mouseIn(v,.leftMouseUp,b.x,b.y)
      check(model.shapes.last?.tool==tool && model.tool == .pointer,"\(tool.id) drawn and pointer restored")
    }
    draw(.rectangle,CGPoint(x:15,y:25),CGPoint(x:120,y:65))
    draw(.ellipse,CGPoint(x:24,y:116),CGPoint(x:90,y:164))
    draw(.arrow,CGPoint(x:30,y:186),CGPoint(x:120,y:232))
    draw(.pen,CGPoint(x:15,y:180),CGPoint(x:42,y:245))
    model.insert(NSImage(cgImage:base,size:CGSize(width:64,height:40)))
    check(model.shapes.count==7,"Inserted a picture alongside labels and drawings")
    _=c.route(stroke("z",6,.command))
    check(model.shapes.count==6 && model.canRedo,"Undo removes the picture")
    _=c.route(stroke("Z",6,[.command,.shift]))
    check(model.shapes.count==7,"Redo puts the picture back")
    _=c.route(stroke("z",6,.command))
    mouseIn(v,.leftMouseDown,25,35)
    mouseIn(v,.leftMouseDragged,35,55)
    mouseIn(v,.leftMouseUp,35,55)
    check(model.shapes[2].frame.origin==CGPoint(x:25,y:45),"Moving a rectangle preserves its size")
    model.duplicate(model.shapes[2])
    _=c.route(stroke("\u{7f}",51))
    check(model.shapes.count==6,"Delete affects the selected copy")
    _=c.route(stroke("\u{1b}",53))
    check(c.editing===model && m.capture===c,"Escape stays in the editor")
    await wait(120)
    capture("markup-tools")
    model.finish()
    results.append("capture editor done: \(whereText) gliding=\(model.closing ? 1:0)")
    await until("Done returns to the destination menu") {c.editing==nil && c.field?.window != nil}
    results.append("capture editor after: "+(c.editing==nil ? "closed":"open"))
    saveCaptureResults(results)
    guard let image=c.image else {check(false,"Edited image exists");return}
    check(image !== base && image.width==base.width && image.height==base.height && c.current,"Markup retains the original pixel dimensions")
    let bitmap=NSBitmapImageRep(cgImage:image)
    try! bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent("marked.png"))
    let center=Int(model.card.midX-model.card.minX)
    var blacks=0,whites=0
    for y in 58..<81 {
      for x in center-17...center+17 {
        guard let color=bitmap.colorAt(x:x,y:y)?.usingColorSpace(.sRGB) else {continue}
        if color.redComponent<0.15 && color.greenComponent<0.15 {blacks+=1}
        if color.redComponent>0.93 && color.greenComponent>0.93 {whites+=1}
      }
    }
    check(blacks>100 && whites>23,"Exported short label contains white glyphs and its black backing at the expected position")
    capture("markup-done")
    c.stop()
  }
}
