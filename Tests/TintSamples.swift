import Foundation
import CoreGraphics
import ImageIO

// Convert Blood's screenshot to a fixed pixel space for comparison
// against the independent sRGB oracle in tint.py.
for path in CommandLine.arguments.dropFirst() {
  guard let file=CGImageSourceCreateWithURL(URL(fileURLWithPath:path) as CFURL,nil),
        let image=CGImageSourceCreateImageAtIndex(file,0,nil),image.width==384,image.height==128,
        let space=CGColorSpace(name:CGColorSpace.sRGB),
        let context=CGContext(data:nil,width:384,height:128,bitsPerComponent:8,bytesPerRow:384*4,space:space,
          bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {exit(2)}
  context.draw(image,in:CGRect(x:0,y:0,width:384,height:128))
  let p=context.data!.assumingMemoryBound(to:UInt8.self)
  var colors=[[Int]]()
  for row in 0..<4 {
    for col in 0..<12 {
      let i=(384*(row*32+16)+col*32+16)*4
      colors.append([Int(p[i]),Int(p[i+1]),Int(p[i+2])])
    }
  }
  print(String(decoding:try JSONEncoder().encode(colors),as:UTF8.self))
}
