import Accelerate
import AppKit
import SwiftUI

struct CaptureHit {
  let tag:String,box:CGRect,inline:Bool,shadow:Bool
  var image:Bool {["IMG","PICTURE","OBJECT"].contains(tag)}
}

struct CaptureStack {
  var size=CGSize.zero,rows=[CaptureHit]()
  init(_ answer:Object = [:]) {
    guard let width=answer["width"] as? Double,let height=answer["height"] as? Double,
      (1...1e7).contains(width),(1...1e7).contains(height) else {return}
    size=CGSize(width:width,height:height)
    for row in (answer["rows"] as? [Object] ?? []).prefix(96) {
      guard let r=row["rect"] as? [Double],r.count==4,r.allSatisfy({$0.isFinite && abs($0)<=1e7}),
        r[2]>0,r[3]>0,let tag=row["tag"] as? String else {continue}
      rows.append(CaptureHit(tag:tag,box:CGRect(x:r[0],y:r[1],width:r[2],height:r[3]),
                             inline:row["inline"] as? Bool==true,shadow:row["shadow"] as? Bool==true))
    }
  }
  func choice(deeper:Bool,image:Bool)->CaptureHit? {
    if image {return rows.first {["IMG","PICTURE","CANVAS","image"].contains($0.tag)} ?? rows.first}
    var best:CaptureHit?,score = -1.0
    for r in rows {
      let n=barc_pick_score(r.box.width,r.box.height,size.width,size.height,r.image,r.inline,r.shadow,deeper)
      if n>=0 && n>score {best=r;score=n}
    }
    return best
  }
}

// Selection owns the visible pixels from entry until dismiss. A pending
// navigation must neither block a drag nor replace the image in the menu.
final class Capture:ObservableObject {
  weak var owner:Store?
  weak var page:Page?
  let revision:UUID,profile:Int,source:String,title:String,viewport:CGSize,zoom:CGFloat
  @Published var background:CGImage
  var shade:CGImage?
  weak var surface:Surface?
  weak var pad:CapturePad?
  var scrollAt:CGPoint?,scrollDeadline=Date.distantPast
  let identity=UUID()
  var stack=CaptureStack()
  var lastHit:CaptureHit?
  var dragging=false
  @Published var deeper=false
  @Published var lens:CGRect?
  @Published var image:CGImage?
  @Published var lifted=false
  @Published var filter="" {didSet {if filter != oldValue {highlight=nil}}}
  @Published var highlight:String?
  @Published var saved:CaptureFile?
  var writing=false,sending=false
  @Published var editing:Markup?
  @Published var toast=""
  @Published var picking=false
  @Published var fieldToken=UUID()
  var context:Int?,serial=0
  var next:CGPoint?
  var querying=false
  weak var field:NSTextField?
  var away=false
  var fixtureSave:((URL?)->Void)?
  var toastTask:DispatchWorkItem?
  var share:NSSharingServicePicker?
  private static let program:String = {
    guard let file=Bundle.main.url(forResource:"Capture",withExtension:"js") else {return ""}
    return (try? String(contentsOf:file,encoding:.utf8)) ?? ""
  }()
  init?(_ m:Store,page p:Page) {
    guard let frame=p.lastFrame,let view=p.hosts.allObjects.first(where:{$0.window===m.window}) ?? p.surface else {return nil}
    let size=view.bounds.size
    guard size.width>0,size.height>0 else {return nil}
    surface=view
    owner=m
    page=p
    background=frame
    shade=Self.grey(frame)
    viewport=size
    profile=m.state.space.profile
    source=m.frontPage?.url ?? p.url
    title=m.frontPage?.title ?? p.title
    revision=p.documentRevision
    zoom=p.factor
  }
  // The native caching path can skip SwiftUI colour effects. Prepare the
  // dim layer once per page image. All exported pixels still use the source.
  static func grey(_ image:CGImage)->CGImage? {
    let w=image.width,h=image.height
    guard let rgb=CGColorSpace(name:CGColorSpace.sRGB),
          let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,space:rgb,
                            bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue),let data=ctx.data else {return nil}
    ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
    var source=vImage_Buffer(data:data,height:UInt(h),width:UInt(w),rowBytes:ctx.bytesPerRow)
    var result=source
    // Rec. 601 luminance times 0.75, with the original alpha.
    let matrix:[Int16]=[897,897,897,0, 1761,1761,1761,0, 342,342,342,0, 0,0,0,4000]
    guard vImageMatrixMultiply_ARGB8888(&source,&result,matrix,4000,nil,[0,0,0,0],0)==kvImageNoError else {return nil}
    return ctx.makeImage()
  }
  var bounds:CGRect {CGRect(origin:.zero,size:viewport)}
  var current:Bool {owner?.capture===self && page != nil && owner?.capturePage===page && page?.hasClosed==false}
  func stop() {
    serial &+= 1
    next=nil
    querying=false
    picking=false
    toastTask?.cancel()
    if let m=owner,m.capture===self {
      m.capture=nil
      if let surface,surface.window===m.window,m.capturePage===page {m.window?.makeFirstResponder(surface)}
    }
  }
  func retake() {
    guard let m=owner else {return}
    stop()
    m.startCapture()
  }
  func inspect(_ p:CGPoint,commit:Bool=false,asImage:Bool=false) {
    guard image==nil,!dragging,!picking,current,let page,page.documentRevision==revision else {return}
    if querying && !commit {next=p;return}
    serial &+= 1
    let ticket=serial
    querying=true
    next=nil
    picking=commit
    if commit {
      DispatchQueue.main.asyncAfter(deadline:.now()+0.5) { [weak self] in
        guard let self,self.serial==ticket,self.picking,self.querying else {return}
        self.serial &+= 1
        self.querying=false
        self.picking=false
        self.exit()
      }
    }
    let args="__barcCapture(\(p.x/zoom),\(p.y/zoom))"
    let finish:(Object?)->Void={ [weak self] answer in
      guard let self,self.serial==ticket,self.current else {return}
      self.querying=false
      self.picking=false
      guard self.page?.documentRevision==self.revision else {self.lens=nil;return}
      self.stack=CaptureStack(answer ?? [:])
      self.select(asImage:asImage)
      if commit,let box=self.lens {self.take(box,lift:asImage)}
      else if let next=self.next {self.inspect(next)}
    }
    func send(_ world:Int,install:Bool) {
      page.command("signal",["x":world,"text":(install ? Self.program+"\n":"")+args]) { [weak self] result in
        guard self?.serial==ticket else {return}
        if result["exceptionDetails"]==nil {self?.context=world}
        finish(result.mapAt("result")["value"] as? Object)
      }
    }
    if let context {send(context,install:false);return}
    page.command("frames") { [weak self,weak page] result in
      guard let self,self.serial==ticket,let page,page.documentRevision==self.revision,
            let frame=result.mapAt("frameTree","frame")["id"] as? String else {finish(nil);return}
      page.command("captureWorld",["text":frame]) { [weak self,weak page] result in
        guard self?.serial==ticket,page?.documentRevision==self?.revision,
          let world=result["executionContextId"] as? Int else {finish(nil);return}
        send(world,install:true)
      }
    }
  }
  func select(asImage:Bool=false) {
    guard !dragging,image==nil else {return}
    lastHit=stack.choice(deeper:deeper,image:asImage)
    let rect=lastHit?.box.applying(CGAffineTransform(scaleX:zoom,y:zoom)).intersection(bounds)
    lens=rect?.isEmpty==false ? rect:nil
  }
  func modifiers(_ option:Bool) {
    if option != deeper {deeper=option;select()}
  }
  func exit() {
    guard image==nil,!dragging,!picking else {return}
    serial &+= 1
    next=nil
    querying=false
    stack=CaptureStack()
    select()
  }
  func drag(_ a:CGPoint,_ b:CGPoint,done:Bool) {
    guard image==nil,current else {return}
    let dx=b.x-a.x,dy=b.y-a.y
    let r=CGRect(origin:a,size:CGSize(width:dx,height:dy)).standardized.intersection(bounds)
    let action=barc_pick_drag(dx,dy,r.width,r.height)
    if action==0 && !dragging {
      if done {inspect(b,commit:true)}
      return
    }
    serial &+= 1
    dragging=true
    querying=false
    picking=false
    next=nil
    lastHit=nil
    lens=r.isEmpty ? nil:r
    if done {
      dragging=false
      if action==1 {take(r)} else {lens=nil}
    }
  }
  func take(_ box:CGRect,lift:Bool=false) {
    let px=CGFloat(background.width)/viewport.width,py=CGFloat(background.height)/viewport.height
    let crop=box.intersection(bounds).applying(CGAffineTransform(scaleX:px,y:py)).integral
    guard !crop.isEmpty,let piece=background.cropping(to:crop) else {return}
    present(piece,box:box,lift:lift)
  }
  func present(_ shot:CGImage,box:CGRect,lift:Bool) {
    guard current else {return}
    serial &+= 1
    image=shot
    lens=box
    lifted=lift
    picking=false
    filter=""
    fieldToken=UUID()
  }
}
