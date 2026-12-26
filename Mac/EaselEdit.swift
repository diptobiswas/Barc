import Foundation

struct BoardGuide {
  let vertical:Bool,value:CGFloat,from:CGFloat,to:CGFloat
}

enum BoardArrangement:String,CaseIterable {
  case left="Align Left",middleX="Align Centers Horizontally",right="Align Right"
  case top="Align Top",middleY="Align Centers Vertically",bottom="Align Bottom"
  case across="Distribute Horizontally",down="Distribute Vertically"
  var count:Int {self == .across || self == .down ? 3:2}
}

extension Easel {
  func intersecting(_ box:CGRect)->Set<UUID> {
    Set(items.compactMap { i in
      i.frame.minX<=box.maxX && i.frame.maxX>=box.minX && i.frame.minY<=box.maxY && i.frame.maxY>=box.minY ? i.id:nil
    })
  }
  mutating func forSelection(_ ids:Set<UUID>,_ edit:(inout BoardObject)->Void) {
    for i in items.indices where ids.contains(items[i].id) {edit(&items[i])}
  }
  mutating func layer(_ ids:Set<UUID>,top:Bool) {
    let held=items.filter {ids.contains($0.id)}
    let rest=items.filter {!ids.contains($0.id)}
    items=top ? rest+held:held+rest
  }
  @discardableResult mutating func addCopies(_ selected:[BoardObject],delta:CGPoint)->Set<UUID> {
    var next=Set<UUID>()
    for var item in selected {
      item.id=UUID()
      item.live=nil
      item.shift(delta.x,delta.y)
      next.insert(item.id)
      items.append(item)
    }
    return next
  }
  @discardableResult mutating func move(_ ids:Set<UUID>,by delta:CGPoint,snap:Bool)->[BoardGuide] {
    let group=bounds(ids)
    if group.isNull {return []}
    var x=delta.x,y=delta.y,lines=[BoardGuide]()
    if snap && guides {
      let rest=items.filter{!ids.contains($0.id)}.map(\.frame)
      for vertical in [true,false] {
        let start=vertical ? group.minX+x:group.minY+y
        let size=vertical ? group.width:group.height
        let others=rest.flatMap{vertical ? [Double($0.minX),Double($0.width)]:[Double($0.minY),Double($0.height)]}
        var answer=[0.0,0.0]
        guard barc_easel_snap(start,size,others,others.count,&answer,2) else {continue}
        if vertical {x+=answer[0]} else {y+=answer[0]}
        let value=CGFloat(answer[1])
        var box=group.offsetBy(dx:x,dy:y)
        for other in rest {
          let edges=vertical ? [other.minX,other.midX,other.maxX]:[other.minY,other.midY,other.maxY]
          if edges.contains(where:{abs($0-value)<0.5}) {box=box.union(other)}
        }
        lines.append(BoardGuide(vertical:vertical,value:value,from:vertical ? box.minY:box.minX,to:vertical ? box.maxY:box.maxX))
      }
    }
    x=min(max(0,1e6-group.maxX),max(x,min(0,-group.minX)))
    y=min(max(0,1e6-group.maxY),max(y,min(0,-group.minY)))
    forSelection(ids) {$0.shift(x,y)}
    return lines
  }
  mutating func arrange(_ ids:Set<UUID>,_ operation:BoardArrangement) {
    let active=items.indices.filter{ids.contains(items[$0].id)}
    guard active.count>=operation.count else {return}
    let extent=bounds(ids)
    if operation.count==3 {
      let across=operation == .across
      let sorted=active.sorted {
        let a=items[$0].frame,b=items[$1].frame
        return across ? a.minX<b.minX:a.minY<b.minY
      }
      let input=sorted.flatMap { ix -> [Double] in
        let f=items[ix].frame
        return across ? [f.minX,f.width]:[f.minY,f.height]
      }
      var output=[Double](repeating:0,count:sorted.count)
      guard barc_easel_spacing(input,input.count,&output,sorted.count) else {return}
      for (j,i) in sorted.enumerated() {
        let r=items[i].frame
        items[i].shift(across ? output[j]-r.minX:0,across ? 0:output[j]-r.minY)
      }
      return
    }
    forSelection(ids) { item in
      let r=item.frame
      switch operation {
      case .left:item.shift(extent.minX-r.minX,0)
      case .middleX:item.shift(extent.midX-r.midX,0)
      case .right:item.shift(extent.maxX-r.maxX,0)
      case .top:item.shift(0,extent.minY-r.minY)
      case .middleY:item.shift(0,extent.midY-r.midY)
      case .bottom:item.shift(0,extent.maxY-r.maxY)
      default:break
      }
    }
  }
}

struct BoardViewpoint:Equatable {
  var zoom:CGFloat=1
  var origin=CGPoint.zero
  var home:CGFloat=0
  func world(_ p:CGPoint)->CGPoint {CGPoint(x:origin.x+p.x/zoom,y:origin.y+p.y/zoom)}
  func local(_ p:CGPoint)->CGPoint {CGPoint(x:(p.x-origin.x)*zoom,y:(p.y-origin.y)*zoom)}
  func local(_ r:CGRect)->CGRect {CGRect(origin:local(r.origin),size:CGSize(width:r.width*zoom,height:r.height*zoom))}
  mutating func magnify(_ delta:CGFloat,at location:CGPoint,in size:CGSize) {
    let pointer=world(location)
    let oldWidth=size.width/zoom
    zoom=barc_easel_zoom(zoom,delta)
    let left=pointer.x-location.x/zoom
    origin.x=barc_easel_pan(origin.x,oldWidth,left,size.width/zoom,home,pointer.x)
    origin.y=max(0,pointer.y-location.y/zoom)
  }
  mutating func resize(_ before:CGSize,_ now:CGSize) {
    guard now.width>0,now.height>0 else {return}
    if home==0 {home=now.width;return}
    if before.width<=0 {return}
    let previous=before.width/zoom
    if zoom==1 && origin.x==0 {home=now.width;return}
    let left=origin.x+(previous-now.width/zoom)/2
    origin.x=barc_easel_pan(origin.x,previous,left,now.width/zoom,home,home/2)
  }
  mutating func pan(_ shift:CGPoint,in size:CGSize,content:CGRect) {
    let x=max(0,(size.width/zoom-home)/2)
    origin.x=min(1e6,max(min(-x,content.isNull ? 0:content.minX),origin.x+shift.x/zoom))
    origin.y=min(1e6,max(min(0,content.isNull ? 0:content.minY),origin.y+shift.y/zoom))
  }
}
