import AppKit

extension Stroke {
  func draw(typing:Bool=false) {
    let outline=NSBezierPath()
    outline.lineCapStyle = .round
    outline.lineJoinStyle = .round
    outline.lineWidth=weight
    switch tool {
    case .pointer:return
    case .text:caption.draw(at:frame.origin,typing:typing);return
    case .image:
      photo?.draw(in:frame,from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
      return
    case .ellipse:outline.appendOval(in:frame)
    case .rectangle:outline.appendRect(frame)
    case .arrow,.pen:
      guard let a=path.first,let b=path.last else {return}
      outline.move(to:a)
      for p in path.dropFirst() {outline.line(to:p)}
      if tool == .arrow {
        let theta=atan2(b.y-a.y,b.x-a.x)
        let length=min(hypot(b.x-a.x,b.y-a.y)*0.55,max(14,weight*4.4))
        for angle in [theta-0.54,theta+0.54] {
          outline.move(to:b)
          outline.line(to:CGPoint(x:b.x-cos(angle)*length,y:b.y-sin(angle)*length))
        }
      }
    }
    ink.setStroke()
    outline.stroke()
  }
}

extension Markup {
  func flatten()->CGImage? {
    let w=base.width,h=base.height
    guard w<=8192,h<=32768,w*h<=64_000_000,let color=CGColorSpace(name:CGColorSpace.sRGB),
      let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,space:color,
                        bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {return nil}
    ctx.draw(base,in:CGRect(x:0,y:0,width:w,height:h))
    ctx.translateBy(x:0,y:CGFloat(h))
    ctx.scaleBy(x:CGFloat(w)/card.width,y:-CGFloat(h)/card.height)
    NSGraphicsContext.saveGraphicsState()
    defer {NSGraphicsContext.restoreGraphicsState()}
    NSGraphicsContext.current=NSGraphicsContext(cgContext:ctx,flipped:true)
    for shape in shapes {shape.draw()}
    return ctx.makeImage()
  }
}

final class DrawingView:NSView,NSTextViewDelegate {
  weak var model:Markup?
  var start:CGPoint?
  var saved:Stroke?
  var drawing=false,resizing=false,moved=false
  var editor:NSTextView?
  override var acceptsFirstResponder:Bool {true}
  override var isFlipped:Bool {true}
  override func draw(_ dirtyRect:NSRect) {
    guard let model else {return}
    for item in model.shapes {item.draw(typing:item.id==model.editing)}
    if let i=model.active {
      let rect=model.shapes[i].frame.insetBy(dx:-3,dy:-3)
      NSColor.controlAccentColor.setStroke()
      let line=NSBezierPath(rect:rect)
      line.lineWidth=1.5
      line.stroke()
      let knob=NSBezierPath(ovalIn:CGRect(x:rect.maxX-4,y:rect.maxY-4,width:8,height:8))
      NSColor.white.setFill()
      knob.fill()
      knob.stroke()
    }
  }
  func editText(at point:CGPoint,existing:UUID?=nil) {
    guard let model else {return}
    endTyping()
    if let existing {model.selected=existing;model.snapshot()}
    else {
      var item=Stroke(tool:.text,frame:CGRect(x:point.x,y:point.y,width:Caption.width,height:29))
      item.fitText()
      item.frame.origin.y-=item.frame.height/2
      model.add(item)
    }
    guard let i=model.active else {return}
    let item=model.shapes[i]
    model.editing=item.id
    let text=NSTextView(frame:item.frame)
    text.isRichText=false
    text.isVerticallyResizable=false
    text.isHorizontallyResizable=false
    text.drawsBackground=false
    text.textContainerInset=CGSize(width:7,height:0)
    text.textContainer?.lineFragmentPadding=0
    text.textContainer?.widthTracksTextView=true
    text.textContainer?.heightTracksTextView=false
    text.textContainer?.containerSize=NSSize(width:max(1,item.frame.width-14),height:1e6)
    text.font = .boldSystemFont(ofSize:item.size)
    text.textColor = .white
    text.insertionPointColor = .white
    text.allowsUndo=true
    text.isAutomaticQuoteSubstitutionEnabled=false
    text.string=item.words
    text.alignment = .center
    text.delegate=self
    editor=text
    addSubview(text)
    window?.makeFirstResponder(text)
    text.setSelectedRange(NSRange(location:text.string.utf16.count,length:0))
    needsDisplay=true
  }
  func textDidChange(_ notification:Notification) {
    guard let text=editor,let model,let i=model.active,model.editing==model.shapes[i].id else {return}
    var item=model.shapes[i]
    item.words=text.string
    item.fitText()
    text.frame=item.frame
    model.shapes[i]=item
    needsDisplay=true
  }
  func endTyping() {
    guard let editor,let model else {return}
    editor.delegate=nil
    window?.makeFirstResponder(self)
    editor.removeFromSuperview()
    self.editor=nil
    if let i=model.active,model.shapes[i].words.isEmpty {model.shapes.remove(at:i);model.selected=nil}
    model.editing=nil
    needsDisplay=true
  }
  override func mouseDown(with event:NSEvent) {
    guard let model,!model.closing else {return}
    endTyping()
    window?.makeFirstResponder(self)
    let p=convert(event.locationInWindow,from:nil)
    start=p
    drawing=false
    resizing=false
    moved=false
    saved=nil
    switch model.tool {
    case .image:model.fromFile()
    case .text:editText(at:p);start=nil
    case .pointer:
      if let i=model.active {
        let item=model.shapes[i]
        if hypot(p.x-item.frame.maxX-3,p.y-item.frame.maxY-3)<=10 {
          saved=item
          resizing=true
          return
        }
      }
      let item=model.shapes.last(where:{$0.hit(p)})
      model.selected=item?.id
      if event.clickCount>1,let item,item.tool == .text {editText(at:p,existing:item.id);start=nil}
      else {saved=item}
    default:
      let free=model.tool == .arrow || model.tool == .pen
      let item=Stroke(tool:model.tool,frame:CGRect(origin:p,size:.zero),ink:model.ink,
                      weight:model.weight,path:free ? [p]:[])
      model.add(item)
      drawing=true
      saved=item
    }
    needsDisplay=true
  }
  override func mouseDragged(with e:NSEvent) {
    guard let model,let start,let saved,let i=model.active else {return}
    let p=convert(e.locationInWindow,from:nil)
    var dx=p.x-start.x,dy=p.y-start.y
    if !moved && !drawing {model.snapshot()}
    moved=true
    var item=model.shapes[i]
    if drawing {
      if e.modifierFlags.contains(.shift),item.tool == .ellipse || item.tool == .rectangle {
        let width=max(abs(dx),abs(dy))
        dx=dx<0 ? -width:width
        dy=dy<0 ? -width:width
      }
      let rect=CGRect(origin:start,size:CGSize(width:dx,height:dy)).standardized
      if item.tool == .arrow {item.path=[start,p]}
      if item.tool == .pen {
        item.path.append(p)
        item.frame=item.frame.union(CGRect(x:p.x,y:p.y,width:0.01,height:0.01))
      } else {
        item.frame=CGRect(origin:rect.origin,size:CGSize(width:max(0.01,rect.width),height:max(0.01,rect.height)))
      }
    } else if resizing {
      var rect=saved.frame
      rect.size=CGSize(width:max(item.tool == .text ? 44:8,rect.width+dx),height:max(8,rect.height+dy))
      if item.tool == .image,!e.modifierFlags.contains(.shift) {
        rect.size.height=rect.width*saved.frame.height/max(1,saved.frame.width)
      }
      item=saved
      item.move(to:rect)
    } else {
      item=saved
      item.move(to:saved.frame.offsetBy(dx:dx,dy:dy))
    }
    model.shapes[i]=item
    needsDisplay=true
  }
  override func mouseUp(with event:NSEvent) {
    if drawing,let model,let i=model.active {
      let item=model.shapes[i]
      if !moved || hypot(item.frame.width,item.frame.height)<2 {
        model.shapes.remove(at:i)
        model.selected=nil
        _=model.undoStack.popLast()
      }
    }
    start=nil
    saved=nil
    drawing=false
    needsDisplay=true
  }
  override func keyDown(with event:NSEvent) {if model?.key(event) != true {super.keyDown(with:event)}}
}
