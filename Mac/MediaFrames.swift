import AppKit

// Child players share the page budget. Only the browser can establish the
// mapping between a context, its embedding element and the main viewport.
final class MediaFrames {
  final class Child {
    let frame:String
    var enabled=false,activated=false
    var region:CGRect = .zero
    private var node:Int?
    private var reading=false,invalidated=false
    init(_ frame:String) {self.frame=frame}
    func measure(_ page:Page) {
      if reading {invalidated=true;return}
      reading=true
      if let node {box(page,node);return}
      page.command("frameOwner",["text":frame]) { [weak self,weak page] answer in
        guard let self,let page,!page.hasClosed else {return}
        guard let n=answer["backendNodeId"] as? Int,n>0 else {finish(page,.zero);return}
        node=n
        box(page,n)
      }
    }
    private func box(_ page:Page,_ n:Int) {
      page.command("frameBounds",["x":n]) { [weak self,weak page] answer in
        guard let self,let page,!page.hasClosed else {return}
        guard let r=(answer["model"] as? Object)?["content"] as? [Double],r.count==8,
              r.allSatisfy({$0.isFinite && abs($0)<1_000_000}),r[2]>r[0],r[5]>r[1]
        else {node=nil;finish(page,.zero);return}
        finish(page,CGRect(x:r[0],y:r[1],width:r[2]-r[0],height:r[5]-r[1]))
      }
    }
    private func finish(_ page:Page,_ value:CGRect) {
      reading=false
      if region != value {
        region=value
        page.media.layout()
      }
      if invalidated {invalidated=false;measure(page)}
    }
  }

  var children=[Int:Child]()
  func add(_ context:Int,frame:String) {
    guard context>0,context<=Int32.max,!frame.isEmpty,children.count<128 else {return}
    children[context]=Child(frame)
  }
  // Each document numbers media locally. Namespace those counters without
  // sending identifiers or state from one document to another.
  func key(_ id:Int,source:Int,root:Int)->Int {
    source==root ? id:(source<<32)|id
  }
  func realm(_ key:Int,root:Int)->Int {key>>32==0 ? root:key>>32}
  func local(_ key:Int)->Int {key & 0x7fffffff}
  func placement(_ key:Int,_ box:CGRect)->(frame:CGRect,mask:CGRect)? {
    let id=key>>32
    if id==0 {return (box,box)}
    guard let area=children[id]?.region,!area.isEmpty else {return nil}
    let frame=box.offsetBy(dx:area.minX,dy:area.minY)
    let mask=frame.intersection(area)
    guard !mask.isEmpty else {return nil}
    return (frame,mask)
  }
}

// Clip rather than shrink the movie as part of it scrolls out of the frame.
final class MediaMask:NSView {
  override var isFlipped:Bool {true}
  override var clipsToBounds:Bool {get {true} set {}}
  override func hitTest(_ point:NSPoint)->NSView? {
    guard frame.contains(point) else {return nil}
    let hit=super.hitTest(point)
    return hit===self ? nil:hit
  }
}
