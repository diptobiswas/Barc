import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers

struct PortraitTint:Equatable {
  let red:CGFloat,green:CGFloat,blue:CGFloat
  var components:[CGFloat] {[red,green,blue,1]}
  var bytes:[Int] {[red,green,blue].map {Int(($0*255).rounded())}}
  var ns:NSColor {NSColor(srgbRed:red,green:green,blue:blue,alpha:1)}
  init(_ r:CGFloat,_ g:CGFloat,_ b:CGFloat) {red=r;green=g;blue=b}
  init(_ code:Int) {self.init(Double((code>>16)&255)/255,Double((code>>8)&255)/255,Double(code&255)/255)}
  init?(css:String) {
    let text=css.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
    if text.hasPrefix("#"),[4,7,9].contains(text.count) {
      let body=text.count==4 ? text.dropFirst().map {String(repeating:String($0),count:2)}.joined():String(text.dropFirst().prefix(6))
      guard body.count==6,body.allSatisfy(\.isHexDigit),let code=Int(body,radix:16) else {return nil}
      self.init(code)
      return
    }
    guard text.hasPrefix("rgb(") || text.hasPrefix("rgba("),text.hasSuffix(")"),
      let paren=text.firstIndex(of:"(") else {return nil}
    let channels=text[text.index(after:paren)...].dropLast().split(whereSeparator:{$0=="," || $0=="/" || $0.isWhitespace})
    guard channels.count==3 || channels.count==4 else {return nil}
    if channels.count==4,(Double(channels[3]) ?? 0)<=0 {return nil}
    let values=channels.prefix(3).compactMap { c->Double? in
      let percent=c.last=="%"
      guard let v=Double(percent ? c.dropLast():c),v.isFinite else {return nil}
      return max(0,min(1,v/(percent ? 100:255)))
    }
    guard values.count==3 else {return nil}
    self.init(values[0],values[1],values[2])
  }
  static let stops=[0xffd9d8,0xffc0d2,0xffa0cb,0xfe7fc3,0xee70bf,0xde65b4,0xf9609a,0xff4e6f,0xff4c4f,0xff5e37,
                    0xff7617,0xff9f03,0xffc601,0xf1e41d,0xa4fa50,0x24fe76,0x00f6b5,0x0dd9e9,0x40b5f1,0x5b8ed0,0x6274b5].map(PortraitTint.init)
  static func at(_ value:Double)->PortraitTint {
    let t=max(0,min(1,value))*Double(stops.count-1)
    let i=min(stops.count-2,Int(t)),u=t-Double(i),a=stops[i],b=stops[i+1]
    return PortraitTint(a.red+(b.red-a.red)*u,a.green+(b.green-a.green)*u,a.blue+(b.blue-a.blue)*u)
  }
  var gradient:(PortraitTint,PortraitTint) {
    let lo=min(red,green,blue),hi=max(red,green,blue),d=hi-lo
    guard hi>0,d/hi>=0.04 else {return (self,self)}
    let hue=60*(hi==red ? (green-blue)/d:hi==green ? 2+(blue-red)/d:4+(red-green)/d)
    let sat=min(1,d/hi+0.03)
    func rotate(_ by:Double)->PortraitTint {
      let angle=(hue+by+360).truncatingRemainder(dividingBy:360)/60
      func channel(_ n:Double)->Double {
        let k=(n+angle).truncatingRemainder(dividingBy:6)
        return 1-sat*max(0,min(k,4-k,1))
      }
      return PortraitTint(channel(5),channel(3),channel(1))
    }
    return (rotate(-29.5),rotate(2.5))
  }
}

struct PortraitArt {
  let frame:CGImage
  var color:PortraitTint
  var watermark:Bool
  var wallpaper:CGImage?
  var pageHeight:Int {Int((4320*Double(frame.height)/Double(frame.width)).rounded())}
  var height:Int {pageHeight+768}
  func render(preview:Bool)->CGImage? {
    let w=preview ? 480:5088,h=preview ? 256:height
    guard h>0,h<=16384,let space=CGColorSpace(name:CGColorSpace.sRGB),
      let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
        space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {return nil}
    let canvas=CGRect(x:0,y:0,width:w,height:h)
    ctx.interpolationQuality = .high
    if let wallpaper {
      let k=max(canvas.width/CGFloat(wallpaper.width),canvas.height/CGFloat(wallpaper.height))
      let size=CGSize(width:CGFloat(wallpaper.width)*k,height:CGFloat(wallpaper.height)*k)
      ctx.draw(wallpaper,in:CGRect(x:canvas.midX-size.width/2,y:canvas.midY-size.height/2,width:size.width,height:size.height))
    } else {
      let (a,b)=color.gradient
      guard let gradient=CGGradient(colorSpace:space,colorComponents:a.components+b.components,locations:[0,1],count:2) else {return nil}
      let angle=12.0*Double.pi/180.0
      let length=canvas.width*cos(angle)+canvas.height*sin(angle)
      ctx.drawLinearGradient(gradient,start:CGPoint(x:0,y:canvas.height),
                             end:CGPoint(x:length*cos(angle),y:canvas.height-length*sin(angle)),
                             options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
    }
    let fit=min(140/Double(frame.width),96/Double(frame.height))
    let pw:Double=preview ? floor(Double(frame.width)*fit)*2:4320
    let ph:Double=preview ? floor(Double(frame.height)*fit)*2:Double(pageHeight)
    let page=CGRect(x:(canvas.width-pw)/2,y:(canvas.height-ph)/2,width:pw,height:ph)
    let line:CGFloat=preview ? 1:2,border:CGFloat=preview ? 4:17
    let outer:CGFloat=preview ? 7:18,inner:CGFloat=preview ? 4:10
    func path(_ rect:CGRect,_ r:CGFloat) {ctx.addPath(CGPath(roundedRect:rect,cornerWidth:r,cornerHeight:r,transform:nil))}
    let glass=page.insetBy(dx:-border,dy:-border)
    path(glass,outer)
    ctx.setFillColor(gray:1,alpha:0.5)
    ctx.fillPath()
    path(glass.insetBy(dx:line/2,dy:line/2),outer-line/2)
    ctx.setStrokeColor(gray:1,alpha:0.88)
    ctx.setLineWidth(line)
    ctx.strokePath()
    ctx.saveGState()
    path(page,inner)
    ctx.clip()
    ctx.draw(frame,in:page)
    ctx.restoreGState()
    if !preview && watermark {
      let name=NSAttributedString(string:"B  Captured with Barc",attributes:[
        .font:NSFont.systemFont(ofSize:44,weight:.semibold),.foregroundColor:NSColor.black.withAlphaComponent(0.8)])
      let text=CTLineCreateWithAttributedString(name)
      let bounds=CTLineGetBoundsWithOptions(text,[.useGlyphPathBounds])
      let ratio=60/max(1,bounds.height)
      ctx.saveGState()
      ctx.translateBy(x:canvas.midX-bounds.midX*ratio,y:192-bounds.midY*ratio)
      ctx.scaleBy(x:ratio,y:ratio)
      ctx.textMatrix = .identity
      ctx.textPosition = .zero
      CTLineDraw(text,ctx)
      ctx.restoreGState()
    }
    return ctx.makeImage()
  }
  func png()->Data? {
    let result=NSMutableData()
    guard let cg=render(preview:false),
      let dest=CGImageDestinationCreateWithData(result,UTType.png.identifier as CFString,1,nil) else {return nil}
    CGImageDestinationAddImage(dest,cg,nil)
    guard CGImageDestinationFinalize(dest) else {return nil}
    return result as Data
  }
}
