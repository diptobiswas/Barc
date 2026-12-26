import AppKit
import CryptoKit

enum PaintClock {
  static let enabled=fixture && CommandLine.arguments.contains("--time-switch")
  static func tick(_ label:String) {
    if enabled {fputs("STAMP \(DispatchTime.now().uptimeNanoseconds) \(label)\n",stderr)}
  }
}

// Only compiled with BARC_PAINT_TEST. This host uses the real release
// renderer and frame compositor. A timestamp is accepted only when every
// RGB component in the 2x synthetic canvas matches its generated value.
final class PaintCheck {
  var skipped=0
  var completed=false
  let width:Int
  let height:Int
  let folder=URL(fileURLWithPath:NSHomeDirectory())
  init() {
    width=CommandLine.arguments.contains("--paint-large") ? 720:320
    height=width*3/4
  }
  func receive(_ image:CGImage,at:UInt64) {
    guard fixture,!completed,!CommandLine.arguments.contains("--exercise") else {return}
    let w=width*2,h=height*2
    guard image.width>=w,image.height>=h,
        let area=image.cropping(to:CGRect(x:0,y:0,width:w,height:h)),
        let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
           space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {
      skipped+=1
      return
    }
    ctx.interpolationQuality = .none
    ctx.setBlendMode(.copy)
    ctx.draw(area,in:CGRect(x:0,y:0,width:w,height:h))
    let rgba=ctx.data!.assumingMemoryBound(to:UInt8.self)
    var seed:UInt32=800813
    for y in 0..<height {
      for x in 0..<width {
        seed=seed &* 1664525 &+ 1013904223
        let r=UInt8(truncatingIfNeeded:seed),g=UInt8(truncatingIfNeeded:seed>>8),b=UInt8(truncatingIfNeeded:seed>>16)
        let pixel=8*(y*w+x)
        for d in [pixel,pixel+4,pixel+w*4,pixel+w*4+4] {
          if rgba[d] != r || rgba[d+1] != g || rgba[d+2] != b || rgba[d+3] != 255 {
            if skipped<2 {
              fputs("Paint mismatch at \(x),\(y) saw \(rgba[d]) \(rgba[d+1]) \(rgba[d+2])\n",stderr)
            }
            skipped+=1
            return
          }
        }
      }
    }
    completed=true
    let data=Data("\(at) \(skipped) \(w*h)".utf8)
    try? data.write(to:folder.appendingPathComponent("verified-frame"),options:.atomic)
  }
}

// Same accumulation and delimiter search as the build 3 reader.
struct PaintInput {
  let legacy=fixture && CommandLine.arguments.contains("--previous-reader")
  var next=PipeMessages()
  var partial=Data()
  mutating func consume(_ data:Data,receive:(Data)->Void)->Bool {
    if !legacy {return next.consume(data,receive:receive)}
    partial.append(data)
    while let end=partial.firstIndex(of:0) {
      receive(partial[..<end])
      partial.removeSubrange(...end)
    }
    return partial.count<=64*1024*1024
  }
}

extension Checks {
  // Keep the same eight web processes and documents. Compare only the
  // memory held for inactive frame previews; then verify every return.
  func exerciseSurfaces() async {
    let initialWidth=p.lastFrame!.width
    let initialHeight=p.lastFrame!.height
    var list=[p]
    func fingerprint(_ image:CGImage) -> SHA256.Digest {
      let context=ParkedFrame.render(image)!
      defer {withExtendedLifetime(context) {}}
      return SHA256.hash(data:Data(bytesNoCopy:context.data!,count:context.bytesPerRow*context.height,deallocator:.none))
    }
    let compare=CommandLine.arguments.contains("--compare-pixels")
    var hashes=[SHA256.Digest]()
    for i in 1...8 {
      if i>1 {
        m.send("open",0,original+"&page=\(i)")
        let next=m.page!
        await until("Visible surface \(i)") {
          next.title=="Barc fixture" && next.surface != nil && next.lastFrame?.width==initialWidth
        }
        list.append(next)
      }
      let live=list.last!
      let serial=live.frames.full+live.frames.patches
      _=await eval(live,"document.querySelector('input').value='Tab \(i)';true")
      await until("Edited frame \(i)") {live.frames.full+live.frames.patches>serial}
      if compare { hashes.append(autoreleasepool {fingerprint(live.lastFrame!)}) }
    }
    let full=CommandLine.arguments.contains("--previous-surfaces")
    await wait(1450)
    var bytes=0,packed=0
    for (index,page) in list.enumerated() {
      let visible=index==7
      let image=page.lastFrame!
      check((visible || full ? image.width==initialWidth:max(image.width,image.height)<=420) &&
        visible==page.isCasting && page.frames.errors==0,"Preview size and stream state \(index)")
      bytes+=image.bytesPerRow*image.height
      packed+=page.parkedFrame?.count ?? 0
    }
    let marker=folder.appendingPathComponent("previews")
    try! Data("\(list.count) \(initialWidth) \(initialHeight) \(bytes) \(packed)".utf8).write(to:marker,options:.atomic)
    for _ in 0..<250 {
      if FileManager.default.fileExists(atPath:folder.appendingPathComponent("sampled").path) {break}
      await wait(20)
    }
    if compare && !full && !CommandLine.arguments.contains("--thumbnail-only") {
      for i in 0..<7 {
        let saved=list[i].parkedFrame!
        check(saved.count<=1<<20 && fingerprint(saved.unpack()!)==hashes[i],"Lossless cached frame \(i)")
      }
    }
    let mutate=CommandLine.arguments.contains("--edit-hidden")
    let verify=CommandLine.arguments.contains("--compare-pixels")
    if mutate {
      for (index,target) in list.dropLast().enumerated() {
        let change="""
        (()=>{const e=document.createElement('aside');e.id='barc-edit';
          e.style.cssText='position:fixed;left:50px;top:\(50+index*37)px;width:126px;height:10px;background:#138178;z-index:3000';
          document.body.appendChild(e);return e.offsetWidth===126})()
        """
        check(await eval(target,change) as? Bool==true,"Hidden document change \(index)")
      }
    }
    var returns=[Double](), sharp=[Double]()
    var wire=[Int](),results=[String](),pixels=0
    for i in (0..<7).reversed() {
      let target=list[i]
      let baseline=target.frames
      let initial=baseline.accepted
      let start=DispatchTime.now().uptimeNanoseconds
      PaintClock.tick("choose")
      m.send("choose",target.tabID)
      PaintClock.tick("selected")
      var first:Double?
      for _ in 0..<2000 {
        if target.lastFrame?.width==initialWidth {
          if first==nil {first=Double(DispatchTime.now().uptimeNanoseconds-start)/1e6}
          if target.frames.accepted>initial {break}
        }
        await wait(2)
      }
      PaintClock.tick("ready")
      sharp.append(first ?? -1)
      returns.append(Double(DispatchTime.now().uptimeNanoseconds-start)/1e6)
      let kind=target.frames.confirmed>baseline.confirmed ? "same":target.frames.patches>baseline.patches ? "strip":"full"
      results.append(kind)
      wire.append(target.frames.bytes-baseline.bytes)
      check(target.frames.accepted>initial && target.lastFrame?.width==initialWidth &&
        target.lastFrame?.height==initialHeight && target.frames.errors==0 &&
        target.isCasting && m.page===target,"Restored full image \(i)")
      if verify {
        let independent:CGImage?=await withCheckedContinuation {done in
          target.command("shot") {done.resume(returning:Frames.decode($0))}
        }
        check(independent.map {fingerprint($0)==fingerprint(target.lastFrame!)}==true,
          "Live result matches full independent capture \(i)")
        pixels+=1
      }
      check(await eval(target,"document.querySelector('input').value") as? String=="Tab \(i+1)",
        "Restored draft \(i)")
    }
    let evidence:Object=["response":results,"wire":wire,"matches":pixels]
    try! JSONSerialization.data(withJSONObject:evidence).write(to:folder.appendingPathComponent("responses"),options:.atomic)
    try! JSONEncoder().encode(returns).write(to:folder.appendingPathComponent("return-times"),options:.atomic)
    try! JSONEncoder().encode(sharp).write(to:folder.appendingPathComponent("sharp-times"),options:.atomic)
  }
}
