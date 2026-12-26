import AppKit

struct BoardAppearance {
  let dark:Bool
  var paper:NSColor {dark ? .black.withAlphaComponent(0.5):.white}
  var text:NSColor {dark ? .white.withAlphaComponent(0.92):.black}
  var toolbar:NSColor {dark ? NSColor(srgbRed:0.06,green:0.05,blue:0,alpha:0.96):.white}
  var glyph:NSColor {dark ? text:NSColor(srgbRed:0.373,green:0.345,blue:0.502,alpha:1)}
  var picked:NSColor {dark ? .white.withAlphaComponent(0.22):NSColor(srgbRed:0.89,green:0.902,blue:0.906,alpha:1)}
  var hover:NSColor {dark ? .white.withAlphaComponent(0.145):NSColor(srgbRed:0.943,green:0.947,blue:0.952,alpha:1)}
  var popover:NSColor {dark ? .black:.white}
}

extension BoardObject {
  func fill(_ style:BoardAppearance,_ chill:Bool)->NSColor {
    if shade==nil,let labelColor,labelColor.hasPrefix("#"),labelColor.utf8.count==7,let value=Int(labelColor.dropFirst(),radix:16) {
      return NSColor(srgbRed:CGFloat((value>>16)&255)/255,green:CGFloat((value>>8)&255)/255,blue:CGFloat(value&255)/255,alpha:1)
    }
    var color=shade
    if color==nil {
      switch kind {
      case .rectangle:color = .lightGreen
      case .ellipse:color = .red
      case .arrow:color = .lightBlue
      case .freehand:color = .black
      default:break
      }
    }
    return color?.ink(chill:chill,dark:style.dark) ?? style.text
  }
  func draw(_ style:BoardAppearance,chill:Bool,picture:NSImage?,hover:Bool=false,playing:Bool=false) {
    let color=fill(style,chill)
    color.set()
    switch kind {
    case .rectangle,.ellipse:
      let r=outline ? frame.insetBy(dx:1.5,dy:1.5):frame
      let shape=kind == .rectangle ? NSBezierPath(roundedRect:r,xRadius:8,yRadius:8):NSBezierPath(ovalIn:r)
      shape.lineWidth=3
      if outline {shape.stroke()} else {shape.fill()}
    case .text:
      let attrs:[NSAttributedString.Key:Any]=[.font:typeface,.foregroundColor:color]
      (text as NSString).draw(with:frame.insetBy(dx:5,dy:0),options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:attrs)
    case .arrow,.freehand:
      guard let first=points.first else {return}
      let pen=NSBezierPath()
      pen.move(to:first)
      for point in points.dropFirst() {pen.line(to:point)}
      if points.count==1 {pen.line(to:CGPoint(x:first.x+0.01,y:first.y))}
      if kind == .arrow,let last=points.last {
        let angle=atan2(last.y-first.y,last.x-first.x)
        let length=min(17,0.35*hypot(last.x-first.x,last.y-first.y))
        for n:CGFloat in [-1,1] {
          pen.move(to:last)
          pen.line(to:CGPoint(x:last.x-length*cos(angle+n*0.51),y:last.y-length*sin(angle+n*0.51)))
        }
      }
      pen.lineWidth=4
      pen.lineCapStyle = .round
      pen.lineJoinStyle = .round
      pen.stroke()
    case .capture,.link,.image:
      drawPicture(style,picture:picture,hover:hover,playing:playing)
    }
  }
  var strip:CGRect {
    if kind == .link {return CGRect(x:frame.minX,y:frame.maxY-59,width:frame.width,height:59)}
    return CGRect(x:frame.minX+6,y:frame.maxY-42,width:max(1,frame.width-12),height:36)
  }
  var playButton:CGRect {CGRect(x:strip.maxX-57,y:strip.midY-12,width:24,height:24)}
  var openButton:CGRect {CGRect(x:strip.maxX-29,y:strip.midY-12,width:24,height:24)}
  var pictureRect:CGRect {
    if kind == .link {return CGRect(x:frame.minX,y:frame.minY,width:frame.width,height:max(1,frame.height-59))}
    return frame
  }
  func drawPicture(_ style:BoardAppearance,picture:NSImage?,hover:Bool,playing:Bool) {
    NSGraphicsContext.saveGraphicsState()
    defer {NSGraphicsContext.restoreGraphicsState()}
    let edge=NSBezierPath(roundedRect:frame,xRadius:10,yRadius:10)
    edge.addClip()
    style.hover.setFill()
    edge.fill()
    let box=pictureRect
    if let picture,let ctx=NSGraphicsContext.current {
      ctx.imageInterpolation = .high
      let ratio=min(box.width/max(1,picture.size.width),box.height/max(1,picture.size.height))
      let w=ratio*picture.size.width,h=ratio*picture.size.height
      picture.draw(in:CGRect(x:box.midX-w/2,y:box.midY-h/2,width:w,height:h),from:.zero,operation:.sourceOver,
                   fraction:1,respectFlipped:true,hints:nil)
    } else {
      let glyph=kind == .link ? "link":"photo"
      if let icon=NSImage(systemSymbolName:glyph,accessibilityDescription:nil) {
        icon.draw(in:CGRect(x:box.midX-23,y:box.midY-23,width:46,height:46),from:.zero,operation:.sourceOver,fraction:0.4,respectFlipped:true,hints:nil)
      }
    }
    guard kind == .link || (kind == .capture && (hover || playing)) else {return}
    style.popover.withAlphaComponent(0.94).setFill()
    NSBezierPath(roundedRect:strip,xRadius:8,yRadius:8).fill()
    let para=NSMutableParagraphStyle()
    para.lineBreakMode = .byTruncatingTail
    let title=text.isEmpty ? (URL(string:url)?.host ?? url):text
    let label=CGRect(x:strip.minX+11,y:strip.midY-(kind == .link ? 17:8),width:max(1,strip.width-76),height:18)
    (title as NSString).draw(in:label,withAttributes:[.foregroundColor:style.text,.font:NSFont.systemFont(ofSize:13,weight:.medium),.paragraphStyle:para])
    if kind == .link {
      ((URL(string:url)?.host ?? "") as NSString).draw(in:label.offsetBy(dx:0,dy:19),withAttributes:[.foregroundColor:style.text.withAlphaComponent(0.58),.font:NSFont.systemFont(ofSize:11),.paragraphStyle:para])
    }
    if !url.isEmpty {
      var controls=[(openButton,"arrow.up.right")]
      if kind == .link || captureLayout != nil {controls.append((playButton,playing ? "pause.fill":"play.fill"))}
      for (box,name) in controls {
        let icon=NSImage(systemSymbolName:name,accessibilityDescription:nil)?
          .withSymbolConfiguration(.init(paletteColors:[style.text]))
        icon?.draw(in:box.insetBy(dx:5,dy:5),from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
      }
    }
    style.text.withAlphaComponent(0.12).setStroke()
    edge.lineWidth=2
    edge.stroke()
  }
}
