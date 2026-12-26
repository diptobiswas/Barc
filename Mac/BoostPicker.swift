import AppKit
import SwiftUI

struct ZapCandidate {
  let selector:String, rectangles:[CGRect]
  var count:Int {rectangles.count}
}

final class BoostPicker:ObservableObject {
  private static let source:String = {
    guard let file=Bundle.main.url(forResource:"Zap",withExtension:"js") else {return ""}
    return (try? String(contentsOf:file,encoding:.utf8)) ?? ""
  }()
  weak var page:Page?
  @Published private(set) var session:BoostSession?
  @Published private(set) var target:CGRect?
  @Published private(set) var options=[ZapCandidate]()
  @Published var fraction:Double?
  @Published var restoring:String?
  @Published var sample:String?
  @Published var pointer=CGPoint.zero
  private var context:Int?
  private var serial=0
  private var busy=false
  private var latest:(Int,Int)?
  var current:ZapCandidate? {
    guard !options.isEmpty else {return nil}
    return options[max(0,min(options.count-1,Int((fraction ?? 0)*Double(options.count))))]
  }
  init(_ page:Page) {self.page=page}
  func begin(_ editor:BoostSession) {
    if let active=session,active !== editor {active.endTools()}
    page?.inspector.stopPicker()
    page?.hover.reset()
    cancel()
    session=editor
  }
  func end() {
    session=nil
    cancel()
  }
  func clearDocument() {
    context=nil
    if let session {session.endTools()}
    else if busy {cancel()}
  }
  func cancel() {
    serial &+= 1
    busy=false
    latest=nil
    target=nil
    options=[]
    fraction=nil
    restoring=nil
    sample=nil
  }
  func escape() {
    if options.isEmpty {session?.endTools()} else {cancel()}
  }
  func zap(_ option:ZapCandidate) {
    guard let s=session,let page,s.item.matches(page.url) else {return}
    if !s.item.zapped.contains(option.selector) {s.change {$0.zapped.append(option.selector)}}
    cancel()
  }
  func restore(_ selector:String) {
    guard let s=session else {return}
    s.change {$0.zapped.removeAll {$0==selector}}
    cancel()
  }
  private func evaluate(_ x:Int,_ y:Int,freeze:Bool,reply:@escaping(Object?)->Void) {
    guard let page else {return}
    let ticket=serial,revision=page.documentRevision
    let action="__barcZap(\(x),\(y),\(freeze))"
    func send(_ id:Int,install:Bool) {
      page.command("signal",["x":id,"text":(install ? Self.source+"\n":"")+action]) { [weak self,weak page] response in
        guard let self,self.serial==ticket,page?.documentRevision==revision else {return}
        if response["exceptionDetails"]==nil {self.context=id}
        reply(response.mapAt("result")["value"] as? Object)
      }
    }
    if let context {send(context,install:false);return}
    page.command("frames") { [weak self,weak page] replyFrame in
      guard let self,self.serial==ticket,let page,page.documentRevision==revision else {return}
      guard let frame=replyFrame.mapAt("frameTree","frame")["id"] as? String else {reply(nil);return}
      page.command("boostWorld",["text":frame]) { [weak self,weak page] result in
        guard self?.serial==ticket,page?.documentRevision==revision else {return}
        if let id=result["executionContextId"] as? Int {send(id,install:true)}
        else {reply(nil)}
      }
    }
  }
  private func box(_ values:[Double])->CGRect? {
    guard values.count==4,values.allSatisfy({$0.isFinite && abs($0)<1e7}),let scale=page?.factor else {return nil}
    return CGRect(x:values[0]*scale,y:values[1]*scale,width:max(0,values[2]*scale),height:max(0,values[3]*scale))
  }
  func hit(_ x:Int,_ y:Int,click:Bool) {
    guard let editor=session,let page,editor.item.matches(page.url) else {return}
    if editor.picking {
      pointer=CGPoint(x:Double(x)*page.factor,y:Double(y)*page.factor)
      sample=color(at:pointer)
      if click,let sample {
        let view=editor.codeView
        editor.endTools()
        if let view {
          view.insertText(sample,replacementRange:view.selectedRange())
          if !fixture {view.window?.makeKey()}
          view.window?.makeFirstResponder(view)
        }
      }
      return
    }
    if !options.isEmpty {
      if click {cancel()}
      return
    }
    if click {cancel()}
    if busy {latest=(x,y);return}
    busy=true
    evaluate(x,y,freeze:click) { [weak self] result in
      guard let self else {return}
      self.busy=false
      self.target=self.box(result?["rect"] as? [Double] ?? [])
      if click {
        let choices=result?.arrayAt("groups") ?? []
        self.options=choices.compactMap { option in
          let selector=option.textAt("selector")
          let boxes=(option["boxes"] as? [[Double]] ?? []).compactMap {self.box($0)}
          guard !selector.isEmpty,selector.utf8.count<=1024,!boxes.isEmpty,boxes.count<=100 else {return nil}
          return ZapCandidate(selector:selector,rectangles:boxes)
        }
        if self.options.first?.count != 1 {self.cancel()}
      }
      if let latest=self.latest {
        self.latest=nil
        self.hit(latest.0,latest.1,click:false)
      }
    }
  }
  // Sample only the page's current bitmap. No access to the display,
  // other windows, system pasteboard or screen-recording permission.
  private func color(at p:CGPoint)->String? {
    guard let frame=page?.lastFrame,let bounds=page?.surface?.bounds,
          bounds.width>0,bounds.height>0,bounds.contains(p) else {return nil}
    let x=floor(p.x*CGFloat(frame.width)/bounds.width)
    let y=floor(p.y*CGFloat(frame.height)/bounds.height)
    guard let pixel=frame.cropping(to:CGRect(x:x,y:y,width:1,height:1)),
          let space=CGColorSpace(name:CGColorSpace.sRGB),
          let ctx=CGContext(data:nil,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,space:space,
            bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue),
          let raw=ctx.data?.assumingMemoryBound(to:UInt8.self) else {return nil}
    ctx.draw(pixel,in:CGRect(x:0,y:0,width:1,height:1))
    return String(format:"#%02X%02X%02X",Int(raw[0]),Int(raw[1]),Int(raw[2]))
  }
}
