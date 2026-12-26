import AppKit
import ImageIO

/// A new stream starts in full unless both endpoints agree on the prior
/// stream and frame. Export and resize screenshots cannot become a base.
struct Frames {
  private(set) var image: CGImage?
  private(set) var sequence = 0
  private(set) var confirmed = 0
  private(set) var resumed = 0
  var accepted:Int {full+patches+confirmed}
  private var prepared=false
  private(set) var full = 0
  private(set) var lastFullBytes = 0
  private(set) var patches = 0
  private(set) var bytes = 0
  private(set) var errors = 0

  static func decode(_ packet: Object) -> CGImage? {
    guard let src = packet["data"] as? String, let data = Data(base64Encoded: src),
      let decoder = CGImageSourceCreateWithData(data as CFData, nil),
      let props = CGImageSourceCopyPropertiesAtIndex(decoder, 0, nil) as? [String: Any],
      let w = props[kCGImagePropertyPixelWidth as String] as? Int,
      let h = props[kCGImagePropertyPixelHeight as String] as? Int,
      w > 0 && h > 0 && w <= 32768 && h <= 32768 && w * h <= 33_554_432
    else { return nil }
    return CGImageSourceCreateImageAtIndex(
      decoder, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
  }

  static func preview(_ image:CGImage) -> CGImage? {
    let scale=min(1,420.0/Double(max(image.width,image.height)))
    let w=max(1,Int((Double(image.width)*scale).rounded()))
    let h=max(1,Int((Double(image.height)*scale).rounded()))
    guard let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
      space:CGColorSpace(name:CGColorSpace.sRGB)!,
      bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    else {return nil}
    ctx.interpolationQuality = .medium
    ctx.setBlendMode(.copy)
    ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
    return ctx.makeImage()
  }
  mutating func reset(resuming prior:CGImage?=nil) {
    image = prior
    prepared=prior != nil
    sequence = 0
  }
  private mutating func dropped() -> CGImage? {
    errors += 1
    reset()
    return nil
  }
  mutating func accept(_ packet: Object) -> CGImage? {
    let meta = packet["metadata"] as? Object
    let restart=meta?["barcResume"] as? Bool == true
    let same=meta?["barcSame"] as? Bool == true
    let number=packet["sessionId"] as? Int ?? 0
    guard number>0,!restart || (prepared && sequence==0 && number==1) else {return dropped()}
    prepared=false
    if same {
      guard restart,let base=image,base.width==meta?["barcWidth"] as? Int,base.height==meta?["barcHeight"] as? Int,
            (packet["data"] as? String)=="" else {return dropped()}
      sequence=number
      confirmed+=1
      resumed+=1
      return base
    }
    guard let patch = Self.decode(packet) else { return dropped() }
    let top = meta?["barcTop"] as? Int ?? 0
    let width = meta?["barcWidth"] as? Int ?? patch.width
    let height = meta?["barcHeight"] as? Int ?? patch.height
    let next = number
    guard width == patch.width, height >= patch.height, height <= 32768,
      top >= 0 && top <= height - patch.height
    else { return dropped() }
    bytes += (packet["data"] as? String)?.utf8.count ?? 0
    if patch.height == height {
      image = patch
      lastFullBytes=(packet["data"] as? String)?.utf8.count ?? 0
      full += 1
      if restart {resumed+=1}
    } else {
      guard next == sequence + 1,sequence>0 || restart, let previous = image, previous.width == width,
        previous.height == height,
        let ctx = CGContext(
          data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
          space: CGColorSpace(name: CGColorSpace.sRGB)!,
          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
      else { return dropped() }
      ctx.interpolationQuality = .none
      ctx.setBlendMode(.copy)
      ctx.draw(previous, in: CGRect(x: 0, y: 0, width: width, height: height))
      ctx.draw(patch, in: CGRect(x: 0, y: height - top - patch.height, width: width, height: patch.height))
      guard let result = ctx.makeImage() else { return dropped() }
      image = result
      patches += 1
      if restart {resumed+=1}
    }
    sequence = next
    return image
  }
}
