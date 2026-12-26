import AppKit

extension BoardCanvas {
  var single:BoardObject? {
    guard selected.count==1,let id=selected.first,let idx=shown.index(id) else {return nil}
    return shown.items[idx]
  }
  func handles(_ item:BoardObject)->[CGRect] {
    let box=camera.local(item.frame)
    var anchors=[CGPoint]()
    if item.kind == .arrow {anchors=item.points.map{camera.local($0)}}
    else {
      anchors=[CGPoint(x:box.minX,y:box.minY),CGPoint(x:box.midX,y:box.minY),CGPoint(x:box.maxX,y:box.minY),
        CGPoint(x:box.maxX,y:box.midY),CGPoint(x:box.maxX,y:box.maxY),CGPoint(x:box.midX,y:box.maxY),
        CGPoint(x:box.minX,y:box.maxY),CGPoint(x:box.minX,y:box.midY)]
    }
    return anchors.map{CGRect(x:$0.x-4,y:$0.y-4,width:8,height:8)}
  }
  var picker:CGRect? {
    guard !selected.isEmpty,drag==nil else {return nil}
    let picked=board.items.filter {selected.contains($0.id)}
    guard !picked.isEmpty,picked.allSatisfy(\.canColor),
          picked.allSatisfy({$0.kind == .text}) || picked.allSatisfy({$0.kind != .text}) else {return nil}
    let box=camera.local(board.bounds(selected))
    if !bounds.intersects(box.insetBy(dx:-2,dy:-2)) {return nil}
    let x=max(8,min(bounds.width-160,box.midX-76))
    let y=box.minY>=74 ? box.minY-68:box.maxY+12
    return CGRect(x:x,y:max(4,min(bounds.height-66,y)),width:152,height:56)
  }
  var dots:[(CGRect,BoardShade)] {
    guard let picker else {return []}
    var values=[(CGRect,BoardShade)]()
    for (row,colors) in BoardShade.rows.enumerated() {
      for (i,shade) in colors.enumerated() {
        let x=picker.minX+8+CGFloat(i*23)+CGFloat(row)*11.5
        values.append((CGRect(x:x,y:picker.minY+7+CGFloat(row)*23,width:20,height:20),shade))
      }
    }
    return values
  }
  var stepper:CGRect? {
    guard drag==nil,let single,single.kind == .text else {return nil}
    let box=camera.local(single.frame)
    let x=box.maxX+56<bounds.width ? box.maxX+14:box.minX-50
    return CGRect(x:max(4,x),y:max(4,min(bounds.maxY-85,box.midY-40)),width:36,height:80)
  }
  func pressTools(_ p:CGPoint)->Bool {
    if let picker,picker.contains(p) {
      if let (_,tone)=dots.first(where:{$0.0.insetBy(dx:-1,dy:-1).contains(p)}) {
        alter("Change Color") {$0.forSelection(selected) {if $0.canColor {$0.shade=tone}}}
      }
      return true
    }
    if let box=stepper,box.contains(p) {
      let y=p.y-box.minY
      alter("Change Text") {data in
        data.forSelection(selected) {
          if y<28 {$0.size=min(160,$0.size+2)}
          else if y<52 {$0.font=$0.font.next}
          else {$0.size=max(8,$0.size-2)}
          $0.fit()
        }
      }
      return true
    }
    return false
  }
  func drawSelection() {
    let accent=NSColor.controlAccentColor
    if let band {
      accent.withAlphaComponent(0.1).setFill()
      let box=camera.local(band)
      box.fill()
      accent.setStroke()
      box.frame()
    }
    for line in lines {
      let a=CGPoint(x:line.vertical ? line.value:line.from,y:line.vertical ? line.from:line.value)
      let b=CGPoint(x:line.vertical ? line.value:line.to,y:line.vertical ? line.to:line.value)
      NSColor.systemPink.setStroke()
      NSBezierPath.strokeLine(from:camera.local(a),to:camera.local(b))
    }
    guard !selected.isEmpty else {return}
    for item in shown.items where selected.contains(item.id) && item.id != typingKey {
      accent.setStroke()
      let r=camera.local(item.frame)
      if item.kind != .arrow {r.frame()}
      if selected.count==1 {
        for h in handles(item) {
          NSColor.white.setFill()
          let dot=NSBezierPath(roundedRect:h,xRadius:1.5,yRadius:1.5)
          dot.fill()
          dot.stroke()
        }
      }
    }
    if selected.count>1 {accent.setStroke();camera.local(shown.bounds(selected)).frame()}
    if let box=picker {
      pad(box)
      for (r,tone) in dots {
        let dot=NSBezierPath(ovalIn:r)
        tone.ink(chill:board.chill,dark:shades.dark).setFill()
        dot.fill()
        shades.text.withAlphaComponent(0.15).setStroke()
        dot.stroke()
        if single?.shade==tone {
          NSColor.controlAccentColor.setStroke()
          let ring=NSBezierPath(ovalIn:r.insetBy(dx:-1.5,dy:-1.5))
          ring.lineWidth=1.5
          ring.stroke()
        }
      }
    }
    if let r=stepper {
      pad(r)
      for (i,name) in ["+","Aa","−"].enumerated() {
        let font=NSFont.systemFont(ofSize:i==1 ? 15:16,weight:.semibold)
        let label=name as NSString
        let w=label.size(withAttributes:[.font:font]).width
        label.draw(at:CGPoint(x:r.midX-w/2,y:r.minY+7+CGFloat(i*24)),withAttributes:[.font:font,.foregroundColor:shades.text.withAlphaComponent(i==1 ? 0.85:0.35)])
      }
    }
  }
  func pad(_ rect:CGRect) {
    NSGraphicsContext.saveGraphicsState()
    defer {NSGraphicsContext.restoreGraphicsState()}
    let shadow=NSShadow()
    shadow.shadowOffset=CGSize(width:0,height:-2)
    shadow.shadowBlurRadius=8
    shadow.shadowColor=NSColor.black.withAlphaComponent(0.17)
    shadow.set()
    shades.popover.setFill()
    NSBezierPath(roundedRect:rect,xRadius:8,yRadius:8).fill()
  }
}
