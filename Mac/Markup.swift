import AppKit
import SwiftUI

enum DrawingTool:String,CaseIterable,Identifiable,Codable {
  case pointer,image,text,ellipse,rectangle,arrow,pen
  var id:String {rawValue}
  var symbol:String {
    switch self {
    case .pointer:return "cursorarrow"
    case .image:return "photo"
    case .text:return "textformat"
    case .ellipse:return "circle"
    case .rectangle:return "square"
    case .arrow:return "arrow.up.right"
    case .pen:return "pencil.tip"
    }
  }
  var letter:String {
    switch self {
    case .pointer:return "v"
    case .image:return "i"
    case .text:return "t"
    case .ellipse:return "o"
    case .rectangle:return "r"
    case .arrow:return "a"
    case .pen:return "p"
    }
  }
}

struct Stroke:Identifiable {
  var id=UUID()
  var tool:DrawingTool
  var frame:CGRect
  var ink=NSColor.systemRed
  var weight:CGFloat=4
  var path=[CGPoint]()
  var words=""
  var size:CGFloat=24
  var photo:NSImage?
  var attachment:CaptureSource?
  mutating func move(to rect:CGRect) {
    let old=frame
    if !path.isEmpty {
      path=path.map { p in
        CGPoint(x:rect.minX+(p.x-old.minX)*rect.width/max(0.001,old.width),
                y:rect.minY+(p.y-old.minY)*rect.height/max(0.001,old.height))
      }
    }
    frame=rect
    if tool == .text {fitText()}
  }
  var caption:Caption {Caption(words,width:frame.width,fontSize:size)}
  mutating func fitText() {frame.size.height=caption.height}
  func hit(_ p:CGPoint)->Bool {
    guard frame.insetBy(dx:-6,dy:-6).contains(p) else {return false}
    if path.count<2 {return true}
    for i in 1..<path.count {
      let a=path[i-1],b=path[i]
      let x=b.x-a.x,y=b.y-a.y
      let t=min(1,max(0,((p.x-a.x)*x+(p.y-a.y)*y)/max(0.01,x*x+y*y)))
      if hypot(p.x-a.x-t*x,p.y-a.y-t*y)<=max(8,weight) {return true}
    }
    return false
  }
}

final class Markup:ObservableObject {
  weak var capture:Capture?
  weak var canvas:DrawingView?
  var base:CGImage
  let card:CGRect
  @Published var tool=DrawingTool.pointer
  @Published var shapes=[Stroke]()
  @Published var selected:UUID?
  @Published var ink=NSColor.systemRed
  @Published var weight:CGFloat=4
  @Published var expanded=false
  @Published var closing=false
  @Published var editing:UUID?
  var undoStack=[[Stroke]](),redoStack=[[Stroke]]()
  var clipboard:Stroke?
  var canUndo:Bool {!undoStack.isEmpty}
  var canRedo:Bool {!redoStack.isEmpty}
  var active:Int? {shapes.firstIndex(where:{$0.id==selected})}
  var motion:Bool {!NSWorkspace.shared.accessibilityDisplayShouldReduceMotion}
  init(_ c:Capture,_ shot:CGImage) {
    capture=c
    base=shot
    card=Self.layout(size:c.viewport,image:CGSize(width:shot.width,height:shot.height))
  }
  static func layout(size:CGSize,image:CGSize)->CGRect {
    let fit=min(1,max(1,size.width-80)/image.width,max(1,size.height-80)/image.height)
    let w=max(296,(fit*image.width).rounded()),h=max(68,(fit*image.height).rounded())
    return CGRect(x:(size.width-w)/2,y:(size.height-h)/2,width:w,height:h)
  }
  func snapshot() {
    undoStack.append(shapes)
    if undoStack.count>80 {undoStack.removeFirst()}
    redoStack=[]
  }
  func undo(redo:Bool=false) {
    canvas?.endTyping()
    if redo,let group=redoStack.popLast() {undoStack.append(shapes);shapes=group}
    else if !redo,let group=undoStack.popLast() {redoStack.append(shapes);shapes=group}
    selected=nil
  }
  func pick(_ newTool:DrawingTool) {
    guard !closing else {return}
    canvas?.endTyping()
    selected=nil
    if newTool == .image {fromFile();return}
    tool=newTool
    if let canvas {canvas.window?.makeFirstResponder(canvas)}
  }
  func fromFile() {
    guard !fixture,let window=canvas?.window else {return}
    let panel=NSOpenPanel()
    panel.allowedContentTypes=[.image]
    panel.beginSheetModal(for:window) { [weak self] result in
      guard result == .OK,let chosen=panel.url,let image=NSImage(contentsOf:chosen) else {return}
      self?.insert(image)
    }
  }
  func insert(_ image:NSImage) {
    guard image.size.width>0,image.size.height>0 else {return}
    let k=min(1,0.75*card.width/image.size.width,0.75*card.height/image.size.height)
    let size=CGSize(width:image.size.width*k,height:image.size.height*k)
    let rect=CGRect(x:(card.width-size.width)/2,y:(card.height-size.height)/2,width:size.width,height:size.height)
    add(Stroke(tool:.image,frame:rect,photo:image))
  }
  func add(_ stroke:Stroke) {
    snapshot()
    shapes.append(stroke)
    tool = .pointer
    selected=stroke.id
  }
  func drop() {
    guard let idx=active else {return}
    snapshot()
    shapes.remove(at:idx)
    selected=nil
  }
  func duplicate(_ item:Stroke) {
    var next=item
    next.id=UUID()
    next.move(to:item.frame.offsetBy(dx:16,dy:16))
    add(next)
  }
  func style(_ color:NSColor) {
    ink=color
    guard let i=active else {return}
    snapshot()
    shapes[i].ink=color
  }
  func key(_ e:NSEvent)->Bool {
    guard !closing else {return true}
    let k=e.charactersIgnoringModifiers?.lowercased() ?? ""
    let command=e.modifierFlags.contains(.command)
    if editing != nil {
      if e.keyCode==53 || (command && [36,76].contains(e.keyCode)) {canvas?.endTyping();return true}
      return false
    }
    if command {
      switch k {
      case "z":undo(redo:e.modifierFlags.contains(.shift))
      case "c","x":
        if let i=active {
          clipboard=shapes[i]
          if k=="x" {drop()}
        }
      case "d":if let i=active {duplicate(shapes[i])}
      case "v":
        if let item=clipboard {duplicate(item)}
        else if let board=capture?.owner?.imageBoard,let photo=NSImage(pasteboard:board) {insert(photo)}
      case "\r":finish()
      default:return false
      }
      return true
    }
    if let tool=DrawingTool.allCases.first(where:{$0.letter==k}) {pick(tool);return true}
    switch e.keyCode {
    case 53:pick(.pointer)
    case 51,117:drop()
    case 123...126:
      if let i=active {
        snapshot()
        let d:CGFloat=e.modifierFlags.contains(.shift) ? 10:1
        let p=shapes[i].frame.offsetBy(dx:e.keyCode==123 ? -d:e.keyCode==124 ? d:0,
                                               dy:e.keyCode==126 ? -d:e.keyCode==125 ? d:0)
        shapes[i].move(to:p)
      }
    case 36,76:finish()
    default:break
    }
    return true
  }
  func finish() {
    guard !closing,let capture,capture.current else {return}
    canvas?.endTyping()
    selected=nil
    shapes.removeAll {$0.tool == .text && $0.words.isEmpty}
    guard let result=shapes.isEmpty ? base:flatten() else {capture.showToast("Couldn’t draw the edit.");return}
    closing=true
    withAnimation(motion ? .spring(response:0.25,dampingFraction:0.9):nil) {expanded=false}
    let close={ [weak self,weak capture] in
      guard let self,let capture,capture.current,capture.editing===self else {return}
      if result !== self.base {capture.saved=nil}
      capture.image=result
      capture.filter=""
      capture.highlight=nil
      capture.fieldToken=UUID()
      capture.editing=nil
    }
    if motion {DispatchQueue.main.asyncAfter(deadline:.now()+0.27,execute:close)} else {close()}
  }
}

extension Capture {
  func edit(_ shot:CGImage) {
    toast=""
    owner?.window?.makeFirstResponder(nil)
    editing=Markup(self,shot)
  }
}
