import AppKit
import ImageIO

extension Checks {
  func exercisePortrait() async {
    let board=NSPasteboard.withUniqueName()
    defer {board.releaseGlobally()}
    m.fixtureClipboard=board
    await captureFixture("portrait-capture",title:"Portrait capture")
    let key="Capture in Portrait Mode"
    Desktop.shared.runAction(key,in:m)
    await until("Popover reads the live theme colour") {self.m.portrait?.website != nil}
    let sheet=m.portrait!
    func state(_ name:String)->String {
      let prefs=m.state.prefs
      guard let open=m.portrait else {
        return "portrait capture \(name): shown=0 background=\(prefs.portraitBackground!) watermark=\(prefs.portraitWatermark==true ? 1:0)"
      }
      let bytes=open.website?.bytes.map(String.init).joined(separator:"/") ?? "none"
      let pos=String(format:"%.2f",open.position)
      return "portrait capture \(name): shown=1 background=\(open.background) position=\(pos) watermark=\(open.watermark ? 1:0) site=\(bytes) wallpaper=\(open.wallpaper==nil ? 0:1) image=5088x\(open.art.height)"
    }
    if CommandLine.arguments.contains("--reopen-portrait") {
      var rows=try! JSONDecoder().decode([String].self,from:Data(contentsOf:folder.appendingPathComponent("capture-results.json")))
      rows.append(state("persisted"))
      check(sheet.position==0.25 && !sheet.watermark && sheet.background=="color","Slider and switch survive a real process restart")
      saveCaptureResults(rows)
      sheet.close()
      return
    }
    var rows=[state("open")]
    check(sheet.website?.bytes==[31,111,235],"Website dot resolves the exact theme-color")
    check(sheet.wallpaper==nil,"Fixture has no access to personal wallpaper")
    check(PortraitTint(css:"#369")?.bytes==[51,102,153] && PortraitTint(css:"rgba(12, 125, 222, .5)")?.bytes==[12,125,222] &&
          PortraitTint(css:"rgba(0,0,0,0)")==nil,"Portrait colours handle short hex, rgb and transparency")
    check(PortraitTint(0x444444).gradient.0==PortraitTint(0x444444),"Greys stay neutral")
    let g=sheet.color.gradient
    check(g.0.bytes[1]>210 && g.1.bytes[1]<122 && g.0.bytes[2]==255 && g.1.bytes[2]==255,
          "Website colour rotates from cyan to blue")
    capture("portrait-open")
    let before=await eval(p,"[innerWidth,innerHeight,document.querySelector('.wide').offsetHeight]") as! [Int]
    check(before[0]>=700 && before[2]>0,"Wide breakpoint is active before capture")
    sheet.apply("color",at:0.25)
    rows.append(state("color"))
    check(sheet.color.bytes==[222,101,180],"Quarter stop uses the expected pink")
    sheet.apply("watermark")
    rows.append(state("nomark"))
    await wait(120)
    capture("portrait-pink")
    let scene=sheet.art
    let start=Date()
    sheet.copy()
    check(sheet.progress,"PNG encoding starts asynchronously")
    await until("Portrait reaches its own pasteboard and closes") {self.m.portrait==nil && board.data(forType:.png) != nil}
    let elapsed=Date().timeIntervalSince(start)
    let png=board.data(forType:.png)!
    let source=CGImageSourceCreateWithData(png as CFData,nil)!
    let img=CGImageSourceCreateImageAtIndex(source,0,nil)!
    fputs("PORTRAIT \(img.width)x\(img.height) \(png.count) bytes in \(elapsed)s\n",stderr)
    rows.append("portrait capture copied \(img.width)x\(img.height)")
    rows.append(state("after"))
    check(img.width==5088 && img.height==scene.height,"Full-size PNG preserves viewport proportions and both margins")
    let header=sample(img,x:3900,y:404)
    check(header==[31,111,235,255],"PNG retains the exact header colour")
    let sy=Double(scene.pageHeight)/Double(before[1])
    let y=await eval(p,"Math.round(document.querySelector('.wide').getBoundingClientRect().top+6)") as! Int
    let band=sample(img,x:3920,y:384+Int(Double(y)*sy))
    check(band==[238,51,51,255],"Desktop-only red band is present in the exported image")
    let after=await eval(p,"[innerWidth,innerHeight,document.querySelector('.wide').offsetHeight]") as! [Int]
    check(before==after,"Portrait never resizes the browsing context")
    let thumbnail=CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceThumbnailMaxPixelSize:960,
        kCGImageSourceCreateThumbnailFromImageAlways:true] as CFDictionary)!
    try! NSBitmapImageRep(cgImage:thumbnail).representation(using:.png,properties:[:])!
      .write(to:folder.appendingPathComponent("portrait-output.png"))
    m.openPortrait()
    await until("Reopening retrieves the chosen appearance") {self.m.portrait?.website != nil}
    let reopened=m.portrait!
    rows.append(state("again"))
    reopened.apply("website")
    rows.append(state("website"))
    reopened.wallpaper=sheet.frame
    reopened.apply("wallpaper")
    check(reopened.art.wallpaper===sheet.frame && reopened.art.render(preview:true)?.width==480,"A synthetic wallpaper frames the preview")
    reopened.apply("color",at:0.25)
    m.persist()
    saveCaptureResults(rows)
    let count=board.changeCount
    reopened.copy()
    reopened.close()
    await wait(max(1500,Int(elapsed*1500)))
    check(board.changeCount==count,"Dismissing while rendering suppresses a late pasteboard write")
  }
}
