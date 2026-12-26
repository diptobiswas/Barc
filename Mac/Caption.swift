import AppKit

// Use the same font and container width for editing, wrapping and export.
struct Caption {
  static let placeholder="Start typing to enter text"
  static let width=ceil((placeholder as NSString).size(withAttributes:[.font:NSFont.boldSystemFont(ofSize:24)]).width)+14
  var lines:[CGRect]
  var height:CGFloat
  let text:NSTextStorage,layout:NSLayoutManager,container:NSTextContainer
  init(_ words:String,width:CGFloat,fontSize:CGFloat) {
    let font=NSFont.boldSystemFont(ofSize:fontSize)
    let style=NSMutableParagraphStyle()
    style.alignment = .center
    style.lineBreakMode = .byWordWrapping
    let color=NSColor.white.withAlphaComponent(words.isEmpty ? 0.60:1)
    let text=NSTextStorage(string:words.isEmpty ? Self.placeholder:words,
                           attributes:[.font:font,.paragraphStyle:style,.foregroundColor:color])
    let lm=NSLayoutManager()
    lm.usesFontLeading=true
    let box=NSTextContainer(containerSize:NSSize(width:max(1,width-14),height:1e6))
    box.lineFragmentPadding=0
    lm.addTextContainer(box)
    text.addLayoutManager(lm)
    lm.ensureLayout(for:box)
    var result=[CGRect]()
    lm.enumerateLineFragments(forGlyphRange:lm.glyphRange(for:box)) { frame,used,_,_,_ in
      result.append(CGRect(x:(width-used.width)/2-7,y:frame.minY,
                           width:used.width>0 ? used.width+14:0,height:frame.height))
    }
    lines=result
    height=ceil(max(result.last?.maxY ?? 0,lm.usedRect(for:box).height))
    self.text=text
    layout=lm
    container=box
  }
  var band:NSBezierPath {
    let out=NSBezierPath()
    var batch=[CGRect]()
    func finish() {
      guard let first=batch.first,let last=batch.last else {return}
      var nodes=[CGPoint(x:first.minX,y:first.minY),CGPoint(x:first.maxX,y:first.minY)]
      for (a,b) in zip(batch,batch.dropFirst()) where abs(a.maxX-b.maxX)>=1 {
        nodes.append(CGPoint(x:a.maxX,y:b.minY))
        nodes.append(CGPoint(x:b.maxX,y:b.minY))
      }
      nodes += [CGPoint(x:last.maxX,y:last.maxY),CGPoint(x:last.minX,y:last.maxY)]
      for (b,a) in zip(batch.reversed(),batch.reversed().dropFirst()) where abs(a.minX-b.minX)>=1 {
        nodes.append(CGPoint(x:b.minX,y:b.minY))
        nodes.append(CGPoint(x:a.minX,y:b.minY))
      }
      func retreat(_ p:CGPoint,_ next:CGPoint)->CGPoint {
        let dx=next.x-p.x,dy=next.y-p.y
        let k=min(0.5,8/max(1,hypot(dx,dy)))
        return CGPoint(x:p.x+dx*k,y:p.y+dy*k)
      }
      for i in nodes.indices {
        let a=nodes[(i+nodes.count-1)%nodes.count],b=nodes[i],c=nodes[(i+1)%nodes.count]
        let from=retreat(b,a),end=retreat(b,c)
        if i==0 {out.move(to:from)} else {out.line(to:from)}
        out.curve(to:end,controlPoint1:CGPoint(x:(from.x+2*b.x)/3,y:(from.y+2*b.y)/3),
                  controlPoint2:CGPoint(x:(end.x+2*b.x)/3,y:(end.y+2*b.y)/3))
      }
      out.close()
      batch=[]
    }
    for line in lines {if line.width>0 {batch.append(line)} else {finish()}}
    finish()
    return out
  }
  func draw(at point:CGPoint,typing:Bool) {
    NSGraphicsContext.saveGraphicsState()
    defer {NSGraphicsContext.restoreGraphicsState()}
    NSGraphicsContext.current?.cgContext.translateBy(x:point.x,y:point.y)
    NSColor.black.setFill()
    band.fill()
    if !typing || text.string==Self.placeholder {
      layout.drawGlyphs(forGlyphRange:layout.glyphRange(for:container),at:CGPoint(x:7,y:0))
    }
  }
}
