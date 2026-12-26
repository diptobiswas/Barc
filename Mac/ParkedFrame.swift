import Compression
import CoreGraphics
import Foundation

// A thumbnail is sufficient for the switcher. Keep the full-resolution
// pixels as well when they fit in 1 MiB. Single-owner in-memory data only.
// Only the exact decompressed bitmap, with a matching stream and frame
// stamp at both ends, can serve as the base of a returning cast.
struct ParkedFrame {
  private static let rgb=CGColorSpace(name:CGColorSpace.sRGB)!
  private static let flags=CGImageAlphaInfo.premultipliedFirst.rawValue |
    CGBitmapInfo.byteOrder32Little.rawValue
  private let width:Int,height:Int
  private let pixels:Data
  var count:Int {pixels.count}
  var quick:Bool {width*height<=4_000_000}
  static func render(_ image:CGImage) -> CGContext? {
    let w=image.width,h=image.height
    guard w>0,h>0,w<=32768,h<=32768,w*h<=12_000_000,
      let context=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
        space:rgb,bitmapInfo:flags) else {return nil}
    context.setBlendMode(.copy)
    context.interpolationQuality = .none
    context.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
    return context
  }
  init?(_ image:CGImage) {
    guard let context=Self.render(image),let buffer=context.data else {return nil}
    let size=context.bytesPerRow*context.height
    var data=Data(count:min(1<<20,size/3))
    let written=data.withUnsafeMutableBytes { (out:UnsafeMutableRawBufferPointer) in
      compression_encode_buffer(out.baseAddress!.assumingMemoryBound(to:UInt8.self),out.count,
        buffer.assumingMemoryBound(to:UInt8.self),size,nil,COMPRESSION_LZ4_RAW)
    }
    withExtendedLifetime(context) {}
    guard written>0 else {return nil}
    width=image.width
    height=image.height
    pixels=data.withUnsafeBytes { Data(bytes:$0.baseAddress!,count:written) }
  }
  func unpack()->CGImage? {
    guard let context=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,
        space:Self.rgb,bitmapInfo:Self.flags),let output=context.data else {return nil}
    let size=width*height*4
    let decoded=pixels.withUnsafeBytes { (src:UnsafeRawBufferPointer) in
      compression_decode_buffer(output.assumingMemoryBound(to:UInt8.self),size,
        src.baseAddress!.assumingMemoryBound(to:UInt8.self),src.count,nil,COMPRESSION_LZ4_RAW)
    }
    return decoded==size ? context.makeImage():nil
  }
}
