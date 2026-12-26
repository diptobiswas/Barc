import AppKit
import Foundation

typealias Object = [String: Any]

@main struct CompareFrames {
  static func pixels(_ img: CGImage) -> Data {
    let w = img.width, h = img.height
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .none
    ctx.setBlendMode(.copy)
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    return Data(bytes: ctx.data!, count: w * h * 4)
  }

  static func png(_ rows: [UInt8]) -> String {
    let w = 18, h = rows.count
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    for (y, row) in rows.enumerated() {
      ctx.setFillColor(red: CGFloat(row) / 255, green: 0, blue: 0, alpha: 1)
      ctx.fill(CGRect(x: 0, y: h - y - 1, width: w, height: 1))
    }
    return NSBitmapImageRep(cgImage: ctx.makeImage()!)
      .representation(using: .png, properties: [:])!.base64EncodedString()
  }

  static func main() throws {
    func input(_ serial: Int, _ rows: [UInt8], _ top: Int = 0, _ height: Int = 4) -> Object {
      ["sessionId": serial, "data": png(rows), "metadata": ["barcTop": top, "barcWidth": 18, "barcHeight": height]]
    }
    var unit = Frames()
    precondition(unit.accept(input(1, [140, 0, 50, 100])) != nil)
    let rebuilt = unit.accept(input(2, [22, 29], 1))!
    let correct = Frames.decode(input(2, [140, 22, 29, 100]))!
    precondition(pixels(rebuilt) == pixels(correct))
    precondition(unit.accept(input(4, [40], 1)) == nil)
    precondition(unit.accept(input(5, [40], 1)) == nil)
    precondition(unit.accept(input(6, [20, 20, 20], 0, 3)) != nil)
    precondition(unit.accept(input(7, [10], 3, 3)) == nil)
    precondition(unit.accept(input(8, [10, 20, 30, 40])) != nil)
    precondition(unit.accept(input(9, [10], -1)) == nil)
    print("PASS strip direction, lost frame, resize, out-of-bounds and recovery")
    var same:Object=["sessionId":1,"data":"","metadata":["barcWidth":18,"barcHeight":4,"barcResume":true,"barcSame":true] as Object]
    var strip=input(1,[20,25],1)
    var meta=strip["metadata"] as! Object
    meta["barcResume"]=true
    strip["metadata"]=meta
    precondition(unit.accept(same)==nil)
    precondition(unit.accept(strip)==nil)
    unit.reset(resuming:correct)
    precondition(unit.accept(same)===correct && unit.confirmed==1 && unit.sequence==1)
    precondition(unit.accept(same)==nil)
    unit.reset(resuming:correct)
    let resumed=unit.accept(strip)!
    precondition(unit.resumed==2 && unit.sequence==1 && pixels(resumed)==pixels(Frames.decode(input(1,[140,20,25,100]))!))
    let next=unit.accept(input(2,[77],3))!
    precondition(unit.sequence==2 && pixels(next)==pixels(Frames.decode(input(2,[140,20,25,77]))!))
    precondition(unit.accept(strip)==nil)
    unit.reset(resuming:correct)
    same["data"]="unexpected"
    precondition(unit.accept(same)==nil)
    unit.reset(resuming:correct)
    same["data"]=""
    same["sessionId"]=2
    precondition(unit.accept(same)==nil)
    unit.reset(resuming:correct)
    same["sessionId"]=1
    same["metadata"]=["barcWidth":18,"barcHeight":3,"barcResume":true,"barcSame":true] as Object
    precondition(unit.accept(same)==nil)
    unit.reset(resuming:correct)
    precondition(unit.accept(input(1,[12],1))==nil)
    unit.reset(resuming:correct)
    precondition(unit.accept(input(1,[12,8,99,66])) != nil && unit.sequence==1)
    print("PASS explicit resume, pixels, sequence, stale metadata, dimension mismatch and fallback")
    for path in CommandLine.arguments.dropFirst() {
      let data = try Data(contentsOf: URL(fileURLWithPath: path))
      let rows = try JSONSerialization.jsonObject(with: data) as! [Object]
      var frames = Frames()
      var count = 0
      for row in rows {
        if let cast = row["cast"] as? Object {
          guard frames.accept(cast) != nil else { throw Failure.badCast }
        }
        if let shot = row["shot"] as? Object, let image = frames.image, let ref = Frames.decode(shot) {
          guard image.width == ref.width, image.height == ref.height else { throw Failure.size }
          let a = pixels(image), b = pixels(ref)
          if a != b {
            let mismatch = zip(a, b).reduce(0) { $0 + ($1.0 == $1.1 ? 0 : 1) }
            print("FAIL", count, mismatch, "channels", image.width, image.height)
            throw Failure.pixels
          }
          count += 1
        }
      }
      guard frames.errors == 0 && count > 0 else { throw Failure.noReference }
      print("PASS", count, "reference images", frames.full, "full", frames.patches, "strips", frames.bytes, "base64 bytes")
    }
  }
  enum Failure: Error { case badCast, size, pixels, noReference }
}
