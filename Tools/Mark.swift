// Barc's tab roll. Each tinted layer turns around the open space at its centre.
// Render the artwork offline at several scales for macOS and the About panel.
import AppKit
import ImageIO
import UniformTypeIdentifiers

let rgb = CGColorSpace(name:CGColorSpace.sRGB)!
func color(_ hex:Int,_ a:CGFloat=1) -> CGColor {
  CGColor(colorSpace:rgb,components:[CGFloat(hex>>16&255)/255,CGFloat(hex>>8&255)/255,CGFloat(hex&255)/255,a])!
}

func original() -> CGImage {
  let n = 2048
  let ctx = CGContext(data:nil,width:n,height:n,bitsPerComponent:8,bytesPerRow:n*4,space:rgb,
                      bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
  ctx.translateBy(x:0,y:CGFloat(n));ctx.scaleBy(x:2,y:-2)
  func block(_ x:Double,_ y:Double,_ w:Double,_ h:Double,_ r:Double) -> CGPath {
    CGPath(roundedRect:CGRect(x:x,y:y,width:w,height:h),cornerWidth:r,cornerHeight:r,transform:nil)
  }
  func gradient(_ p:CGPath,_ colors:[CGColor],_ stops:[CGFloat],_ from:CGPoint,_ to:CGPoint) {
    ctx.saveGState();ctx.addPath(p);ctx.clip()
    let paint = CGGradient(colorsSpace:rgb,colors:colors as CFArray,locations:stops)!
    ctx.drawLinearGradient(paint,start:from,end:to,options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
    ctx.restoreGState()
  }
  func fill(_ p:CGPath,_ c:CGColor) { ctx.addPath(p);ctx.setFillColor(c);ctx.fillPath() }
  func edge(_ p:CGPath,_ width:CGFloat,_ c:CGColor) {
    ctx.addPath(p);ctx.setLineWidth(width);ctx.setStrokeColor(c);ctx.strokePath()
  }
  func shadow(_ shape:CGPath,_ blur:CGFloat,_ y:CGFloat,_ c:CGColor,_ surface:CGColor) {
    ctx.saveGState()
    ctx.setShadow(offset:CGSize(width:0,height:-2*y),blur:2*blur,color:c)
    fill(shape,surface)
    ctx.restoreGState()
  }
  let tile = block(100,100,824,824,187)
  shadow(tile,15,12,color(0x0b0027,0.28),color(0x17126e))
  gradient(tile,[color(0x979aff),color(0x4e59f8),color(0x1e1dd4),color(0x17078b)],
           [0,0.16,0.73,1],CGPoint(x:366,y:95),CGPoint(x:635,y:920))
  ctx.saveGState();ctx.addPath(tile);ctx.clip()
  for i in 0..<20 {
    let d = Double(i)
    let contour = block(100+d,100+d,824-2*d,824-2*d,187-d)
    edge(contour,2,color(0x03043c,0.19*pow(1-d/20,2)))
  }
  let gloss = block(106,106,812,802,180)
  gradient(gloss,[color(0xffffff,0.86),color(0xcdd2ff,0.18),color(0xeacfff,0),color(0x9791ff,0.24)],
           [0,0.026,0.15,1],CGPoint(x:512,y:106),CGPoint(x:512,y:908))
  let centre = CGPoint(x:531,y:554)
  func ribbon(_ start:CGFloat,_ end:CGFloat,_ radius:CGFloat,_ stroke:CGFloat,_ stem:Bool=false,_ dy:CGFloat=0) -> CGPath {
    let arc = CGMutablePath()
    if stem {
      arc.move(to:CGPoint(x:centre.x-radius,y:277+dy))
      arc.addLine(to:CGPoint(x:centre.x-radius,y:centre.y+dy))
    }
    arc.addArc(center:CGPoint(x:centre.x,y:centre.y+dy),radius:radius,
               startAngle:start * .pi/180,endAngle:end * .pi/180,clockwise:true)
    return arc.copy(strokingWithWidth:stroke,lineCap:.round,lineJoin:.round,miterLimit:10)
  }
  let foot = ribbon(180,-179.99,175,178,true,10)
  shadow(foot,30,21,color(0x090348,0.62),color(0x191581))
  shadow(foot,8,10,color(0x080634,0.62),color(0x8b8fd1))
  for i in (1...20).reversed() {
    let t = Double(i)/20
    fill(ribbon(180,-179.99,175,176,true,Double(i)),color(0xacaee6))
    fill(ribbon(180,-179.99,175,176,true,Double(i)),color(0xffffff,0.5*(1-t)))
  }
  let face = ribbon(180,-179.99,175,176,true)
  gradient(face,[color(0xffffff),color(0xfefbff),color(0xf1eefe),color(0xffffff)],
           [0,0.47,0.95,1],CGPoint(x:420,y:195),CGPoint(x:528,y:827))
  edge(face,3,color(0xffffff,0.86))
  let roll = ribbon(180,-179.99,175,130,true)
  fill(roll,color(0x0d1282))
  // Offset the overlapping tabs along the roll. The first is the spine.
  func sheet(_ start:Double,_ end:Double,_ a:Int,_ b:Int,_ stem:Bool=false) {
    let p = ribbon(start,end,175,126,stem)
    let r = p.boundingBoxOfPath
    ctx.saveGState();ctx.addPath(roll);ctx.clip()
    shadow(p,11,5,color(0x1b132a,0.48),color(b))
    gradient(p,[color(a),color(b)],[0,1],CGPoint(x:r.minX,y:r.minY),CGPoint(x:r.maxX,y:r.maxY))
    edge(p,3,color(0x141d59,0.16))
    edge(ribbon(start,end,175,117,stem),2,color(0xffffff,0.32))
    ctx.restoreGState()
  }
  sheet(180,84,0x94b9ff,0x2356eb,true)
  sheet(107,17,0x60edc4,0x08a48b)
  sheet(35,-50,0xffef80,0xffad15)
  sheet(-28,-100,0xff946a,0xf93658)
  sheet(-79,-133,0xff899f,0xbb46eb)
  // A folded-over lip where the last tab runs behind the spine.
  let seam = block(293,214,126,402,63)
  ctx.saveGState();ctx.addPath(roll);ctx.clip()
  shadow(seam,13,9,color(0x160e79,0.48),color(0x355ef7))
  gradient(seam,[color(0x94caff),color(0x4a8eff),color(0x294de5),color(0x1d33c7)],
           [0,0.11,0.9,1],CGPoint(x:356,y:214),CGPoint(x:356,y:616))
  edge(block(298,219,116,392,58),2,color(0xf4ffff,0.36))
  for i in 0..<3 {
    let y = 272+Double(i)*62
    let mark=block(334,y,44,31,9)
    shadow(mark,3,3,color(0x151b81,0.34),color(0x95bcff))
    gradient(mark,[color(0xffffff),color(0xbadfff)],[0,1],CGPoint(x:350,y:y),CGPoint(x:352,y:y+31))
    edge(mark,1,color(0xffffff,0.76))
  }
  ctx.restoreGState()
  ctx.restoreGState()
  // Fine-grained moulded finish, constant across builds.
  let pixels=ctx.data!.assumingMemoryBound(to:UInt8.self)
  var random:UInt32=0xd773
  for i in stride(from:0,to:n*n*4,by:4) where pixels[i+3] == 255 {
    random = random &* 1664525 &+ 1013904223
    let grain = Int(random >> 29)-3
    for k in 0..<3 { pixels[i+k] = UInt8(clamping:Int(pixels[i+k])+grain) }
  }
  return ctx.makeImage()!
}

let artwork = original()
let folder = URL(fileURLWithPath:CommandLine.arguments[1])
for points in [16,32,128,256,512] {
  for scale in [1,2] {
    let n = points*scale
    let dst=CGContext(data:nil,width:n,height:n,bitsPerComponent:8,bytesPerRow:n*4,space:rgb,
                      bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    dst.interpolationQuality = .high
    dst.draw(artwork,in:CGRect(x:0,y:0,width:n,height:n))
    let url = folder.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x":"").png")
    let out=CGImageDestinationCreateWithURL(url as CFURL,UTType.png.identifier as CFString,1,nil)!
    CGImageDestinationAddImage(out,dst.makeImage()!,nil)
    precondition(CGImageDestinationFinalize(out))
  }
}
