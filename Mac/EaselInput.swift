import AppKit

struct BoardDrag {
  enum Mode {case move(UUID),resize(UUID,Int),add(DrawingTool),select}
  let start:CGPoint
  let mode:Mode
  let revision:Int
  let before:Easel
  let selection:Set<UUID>
  let extend:Bool
  var path=[CGPoint]()
  var newID=UUID()
}

extension BoardCanvas {
  func commit(_ data:Easel,_ name:String,was:Set<UUID>?=nil) {
    guard let m else {return}
    if !session.apply(data,named:name,selection:was ?? selected,in:m) {
      selected.formIntersection(board.items.map(\.id))
      info.stringValue=m.notice
    }
    needsDisplay=true
  }
  func alter(_ action:String,_ block:(inout Easel)->Void) {
    var data=board
    let old=selected
    block(&data)
    commit(data,action,was:old)
  }
  func abortDrag() {
    if let drag {selected=drag.selection}
    drag=nil
    draft=nil
    band=nil
    lines.removeAll()
    needsDisplay=true
  }
  func begin(_ local:CGPoint,flags:NSEvent.ModifierFlags=[],clicks:Int=1) {
    guard question==nil else {return}
    focus()
    abortDrag()
    if pressTools(local) {return}
    let point=camera.world(local)
    let extend=flags.contains(.shift) || flags.contains(.command)
    let was=selected
    let mode:BoardDrag.Mode
    if tool == .text {startText(point);tool = .pointer;return}
    if tool != .pointer {mode = .add(tool);selected=[]}
    else if let item=single,let index=handles(item).firstIndex(where:{$0.insetBy(dx:-4,dy:-4).contains(local)}) {
      mode = .resize(item.id,index)
    } else if let item=board.hit(point,slop:6/camera.zoom) {
      if item.isCard && !extend && !item.url.isEmpty {
        if item.openButton.contains(point) {visit(item);return}
        if item.playButton.contains(point) && (item.kind == .link || item.captureLayout != nil) {toggleLive(item);return}
      }
      if item.kind == .text && clicks>=2 {startText(point,object:item);return}
      if extend {
        if selected.contains(item.id) {selected.remove(item.id);return}
        selected.insert(item.id)
      } else if !selected.contains(item.id) {selected=[item.id]}
      mode = .move(item.id)
    } else {
      mode = .select
      if !extend {selected=[]}
    }
    drag=BoardDrag(start:point,mode:mode,revision:session.record.revision,before:board,selection:was,extend:extend,path:[point])
  }
  func pull(_ local:CGPoint,flags:NSEvent.ModifierFlags=[]) {
    guard var gesture=drag else {return}
    if gesture.revision != session.record.revision {abortDrag();return}
    let p=camera.world(local),a=gesture.start
    let dx=p.x-a.x,dy=p.y-a.y
    var data=gesture.before
    let box=CGRect(x:min(a.x,p.x),y:min(a.y,p.y),width:abs(dx),height:abs(dy))
    switch gesture.mode {
    case .move:
      lines=data.move(selected,by:CGPoint(x:dx,y:dy),snap:!flags.contains(.option))
    case .select:
      band=box
      let hit=data.intersecting(box)
      selected=gesture.extend ? gesture.selection.symmetricDifference(hit):hit
    case .resize(let id,let at):
      guard let i=data.index(id) else {return}
      var item=data.items[i]
      if item.kind == .arrow {
        item.points[at]=p
        item.frame=Self.extent(item.points)
      } else {
        let old=item.frame
        let left=[0,6,7].contains(at),top=[0,1,2].contains(at)
        var r=old
        if at != 1 && at != 5 {
          let w=max(12,r.width+(left ? -dx:dx))
          if left {r.origin.x=r.maxX-w}
          r.size.width=w
        }
        if at != 3 && at != 7 {
          let h=max(12,r.height+(top ? -dy:dy))
          if top {r.origin.y=r.maxY-h}
          r.size.height=h
        }
        if flags.contains(.shift) || item.kind == .image || item.kind == .capture {
          let ratio=old.width/max(0.1,old.height)
          if at==1 || at==5 {r.size.width=r.height*ratio}
          else {r.size.height=r.width/max(0.1,ratio)}
          if top {r.origin.y=old.maxY-r.height}
          if left {r.origin.x=old.maxX-r.width}
        }
        if item.kind == .text && at%2==0 {
          item.size=max(8,min(160,item.size*r.width/max(1,old.width)))
        }
        item.resize(r)
      }
      data.items[i]=item
    case .add(let drawing):
      var frame=box
      if flags.contains(.shift),drawing == .ellipse || drawing == .rectangle {
        let side=max(abs(dx),abs(dy))
        frame=CGRect(x:dx<0 ? a.x-side:a.x,y:dy<0 ? a.y-side:a.y,width:side,height:side)
      }
      var item=BoardObject(id:gesture.newID,kind:.rectangle,frame:frame)
      switch drawing {
      case .arrow:item.kind = .arrow;item.points=[a,p]
      case .ellipse:item.kind = .ellipse
      case .pen:
        if gesture.path.count<100000,gesture.path.last != p {gesture.path.append(p)}
        item.kind = .freehand
        item.points=gesture.path
        item.frame=Self.extent(item.points)
      case .rectangle:break
      default:return
      }
      drag=gesture
      data.items.append(item)
      selected=[item.id]
    }
    draft=data
    needsDisplay=true
  }
  static func extent(_ points:[CGPoint])->CGRect {
    points.reduce(CGRect.null){$0.union(CGRect(origin:$1,size:.zero))}
  }
  func release(_ local:CGPoint,flags:NSEvent.ModifierFlags=[]) {
    guard let g=drag else {return}
    let point=camera.world(local)
    let moved=hypot(point.x-g.start.x,point.y-g.start.y)*camera.zoom>=2
    if moved || draft != nil {pull(local,flags:flags)}
    let changed=draft
    drag=nil
    draft=nil
    band=nil
    lines.removeAll()
    needsDisplay=true
    guard g.revision==session.record.revision else {return}
    switch g.mode {
    case .select:break
    case .move(let id):
      if moved,let changed {commit(changed,"Move",was:g.selection)}
      else if !g.extend,let i=board.index(id),board.items[i].kind == .link {visit(board.items[i])}
    case .resize:
      if let changed {commit(changed,"Resize",was:g.selection)}
    case .add(let kind):
      if let changed,moved {commit(changed,"Draw "+kind.rawValue,was:g.selection)}
      else {selected=g.selection}
      tool = .pointer
      window?.invalidateCursorRects(for:self)
    }
  }
  func duplicate() {
    if selected.isEmpty {return}
    let items=board.items.filter{selected.contains($0.id)}
    alter("Duplicate") {selected=$0.addCopies(items,delta:CGPoint(x:24,y:24))}
  }
  func deleteSelection() {
    guard !selected.isEmpty else {return}
    alter("Delete") {data in data.items.removeAll{selected.contains($0.id)};selected=[]}
  }
  func replay(_ forward:Bool) {
    abortDrag()
    finishTyping()
    if let m,let pick=session.replay(forward,selection:selected,in:m) {selected=pick}
  }
}
