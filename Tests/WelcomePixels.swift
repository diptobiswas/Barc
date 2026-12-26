import Foundation
import CoreGraphics
import ImageIO

// Compare at native resolution with no registration, rescaling or masking.
func load(_ filename: String) -> [UInt8] {
  let url = URL(fileURLWithPath:filename)
  let source = CGImageSourceCreateWithURL(url as CFURL,nil)!
  let image = CGImageSourceCreateImageAtIndex(source,0,nil)!
  precondition(image.width == 2560 && image.height == 1600)
  var data = [UInt8](repeating:0,count:2560*1600*4)
  data.withUnsafeMutableBytes { bytes in
    let ctx = CGContext(data:bytes.baseAddress,width:2560,height:1600,bitsPerComponent:8,bytesPerRow:10240,
      space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(image,in:CGRect(x:0,y:0,width:2560,height:1600))
  }
  return data
}
let a = load(CommandLine.arguments[1]), b = load(CommandLine.arguments[2])
var count = 0, sum = 0, near = 0, exact = 0
for i in stride(from:0,to:a.count,by:4) {
  let r = abs(Int(a[i])-Int(b[i]))
  let g = abs(Int(a[i+1])-Int(b[i+1]))
  let blue = abs(Int(a[i+2])-Int(b[i+2]))
  count += 1
  sum += r + g + blue
  if r + g + blue == 0 { exact += 1 }
  if max(r,g,blue) <= 5 { near += 1 }
}
let result: [String:Any] = [
  "width":2560,"height":1600,"total_pixels":count,"identical_pixels":exact,
  "max_channel_difference_at_most_5":near,"mean_absolute_8bit_channel_error":Double(sum)/Double(count*3)]
print(String(decoding:try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]),as:UTF8.self))
