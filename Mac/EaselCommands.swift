import AppKit

extension BoardCanvas {
  @objc func undo(_ sender:Any?) {replay(false)}
  @objc func redo(_ sender:Any?) {replay(true)}
  @objc func copy(_ sender:Any?) {copyObjects()}
  @objc func cut(_ sender:Any?) {copyObjects(cut:true)}
  @objc func paste(_ sender:Any?) {if let pb=m?.imageBoard {paste(pb)}}
  @objc func delete(_ sender:Any?) {deleteSelection()}
  func key(_ e:NSEvent)->Bool {
    if question != nil {
      if e.keyCode==53 {cancelLivePrompt()}
      return true
    }
    let f=e.modifierFlags.intersection([.command,.control,.option,.shift])
    let text=e.charactersIgnoringModifiers?.lowercased() ?? ""
    if f == .command || f == [.command,.shift] {
      switch text {
      case "z":replay(f.contains(.shift))
      case "c":copy(nil)
      case "x":cut(nil)
      case "v":paste(nil)
      case "a":selectAll(nil)
      case "d":duplicate()
      case "]":alter("Bring to Front") {$0.layer(selected,top:true)}
      case "[":alter("Send to Back") {$0.layer(selected,top:false)}
      default:return false
      }
      return true
    }
    guard f.isEmpty || f == .shift else {return false}
    if let t=DrawingTool.allCases.first(where:{$0.letter==text}) {pick(t);return true}
    let amount:CGFloat=f == .shift ? 10:1
    switch e.keyCode {
    case 53:
      if playback != nil {stopLive()}
      else if drag != nil {abortDrag()}
      else if tool != .pointer {pick(.pointer)}
      else if !selected.isEmpty {selected=[]}
      else if peek {m?.closeBoardPeek()}
      else {return false}
    case 51,117:deleteSelection()
    case 36,76:
      if let item=single,item.kind == .text {startText(item.frame.origin,object:item)}
      else if let item=single,item.isCard {visit(item)}
      else {return false}
    case 123...126:
      let dx=e.keyCode==123 ? -amount:e.keyCode==124 ? amount:0
      let dy=e.keyCode==126 ? -amount:e.keyCode==125 ? amount:0
      let shift=CGPoint(x:dx,y:dy)
      if selected.isEmpty {camera.pan(shift,in:bounds.size,content:board.bounds());cameraChanged()}
      else {alter("Nudge") {_=$0.move(selected,by:shift,snap:false)}}
    default:return false
    }
    return true
  }
  func menu(at local:CGPoint)->NSMenu {
    focus()
    let p=camera.world(local)
    if let i=board.hit(p,slop:6/camera.zoom) {if !selected.contains(i.id) {selected=[i.id]}}
    else {selected=[]}
    let menu=NSMenu()
    menu.autoenablesItems=false
    func action(_ title:String,_ enabled:Bool=true,checked:Bool=false,to parent:NSMenu?=nil) {
      let item=NSMenuItem(title:title,action:#selector(performCommand(_:)),keyEquivalent:"")
      item.target=self
      item.isEnabled=enabled
      item.state=checked ? .on:.off
      item.representedObject=BoardMenuContext(tabID:tabID,board:board.id,revision:session.record.revision,selection:selected,position:p)
      (parent ?? menu).addItem(item)
    }
    func group(_ title:String)->NSMenu {
      let sub=NSMenu(title:title)
      sub.autoenablesItems=false
      let item=NSMenuItem(title:title,action:nil,keyEquivalent:"")
      item.submenu=sub
      menu.addItem(item)
      return sub
    }
    if let item=single,item.isCard,!item.url.isEmpty {
      action("Open Link")
      action("Copy Link")
      action("Refresh Preview")
      if item.kind == .capture {
        action(sessions[item.id] != nil ? "Show Screenshot":"Show Live Website",item.captureLayout != nil)
      } else {action(sessions[item.id] != nil ? "Pause":"Play")}
      let spaces=group("Open in Space")
      action("Current Space",checked:item.space==nil,to:spaces)
      for s in m?.state.spaces ?? [] {
        action(s.name,checked:item.space==s.id,to:spaces)
        spaces.items.last?.tag=s.id
      }
      menu.addItem(.separator())
    }
    if let item=single,item.image != nil {
      action(item.alt.isEmpty ? "Add Alt Text…":"Edit Alt Text…")
      action("Copy Image")
      action(board.thumbnail==item.id ? "Remove Easel Thumbnail":"Set as Easel Thumbnail")
    }
    if !selected.isEmpty {
      let shapes=board.items.filter{selected.contains($0.id) && $0.isShape}
      if !shapes.isEmpty {
        action("Filled",checked:shapes.allSatisfy{!$0.outline})
        action("Outline",checked:shapes.allSatisfy{$0.outline})
      }
      if selected.count>1 {
        let align=group("Arrange")
        for a in BoardArrangement.allCases {action(a.rawValue,selected.count>=a.count,to:align)}
      }
      action("Bring to Front")
      action("Send to Back")
      menu.addItem(.separator())
      action("Cut")
      action("Copy")
      action("Duplicate")
      action("Delete")
    } else {
      action("Undo",!session.previous.isEmpty)
      action("Redo",!session.next.isEmpty)
      action("Select All",!board.items.isEmpty)
      action("Add Image…")
      action("Use Alignment Guides",checked:board.guides)
      let colors=group("Color Palette")
      action("Vibrant",checked:!board.chill,to:colors)
      action("Chill",checked:board.chill,to:colors)
      let style=group("Title")
      for font in BoardFont.allCases {action(font.rawValue.capitalized,checked:font==board.titleStyle,to:style)}
      action("Larger",to:style)
      action("Smaller",to:style)
      menu.addItem(.separator())
      action("Share Easel…")
      action("Export Easel…")
      action("Export as PNG…")
      action("Export as PDF…")
      action("View Easels…")
    }
    action("Paste")
    return menu
  }
  @objc func performCommand(_ sender:NSMenuItem) {
    guard let m,let args=sender.representedObject as? BoardMenuContext,args.tabID==tabID,args.board==board.id,
          args.revision==session.record.revision,!session.deleted,m.easelDisk==session.disk else {return}
    selected=args.selection
    let title=sender.title
    if sender.menu?.title=="Open in Space",let item=single {
      let target=sender.tag>0 ? sender.tag:nil
      guard target==nil || m.state.spaces.contains(where:{$0.id==target}) else {return}
      alter("Change Source Space") {data in data.forSelection(selected) {$0.space=target;$0.needsSource=nil}}
      if let i=board.index(item.id) {visit(board.items[i])}
      return
    }
    if let arrangement=BoardArrangement(rawValue:title) {alter(title) {$0.arrange(selected,arrangement)};return}
    if let face=BoardFont(rawValue:title.lowercased()) {alter("Title Style") {$0.titleStyle=face};return}
    switch title {
    case "Filled","Outline":alter(title) {$0.forSelection(selected) {if $0.isShape {$0.outline=title=="Outline"}}}
    case "Bring to Front","Send to Back":alter(title) {$0.layer(selected,top:title=="Bring to Front")}
    case "Larger","Smaller":alter(title) {$0.titleSize=max(14,min(96,$0.titleSize+(title=="Larger" ? 2:-2)))}
    case "Chill","Vibrant":alter("Color Palette") {$0.chill=title=="Chill"}
    case "Use Alignment Guides":alter(title) {$0.guides.toggle()}
    case "Play","Pause","Show Live Website","Show Screenshot","Refresh Preview":if let single {toggleLive(single,refresh:title=="Refresh Preview")}
    case "Open Link":if let single {visit(single)}
    case "Copy Link":if let url=single?.url,let pb=m.imageBoard {SharedLink.write(url,to:pb)}
    case "Add Alt Text…","Edit Alt Text…":
      if !fixture,let single,let alt=m.prompt("Alt Text",single.alt) {alter("Update Alt Text") {$0.forSelection(selected) {$0.alt=alt}}}
    case "Copy Image":if let image=single?.image?.image(m),let board=m.imageBoard {_=Capture.copy(image,to:board)}
    case "Set as Easel Thumbnail","Remove Easel Thumbnail":
      alter(title) {$0.thumbnail=title.hasPrefix("Remove") ? nil:single?.id}
    case "Add Image…":chooseImage()
    case "Undo":replay(false)
    case "Redo":replay(true)
    case "Copy":copy(nil)
    case "Cut":cut(nil)
    case "Duplicate":duplicate()
    case "Paste":if let pb=m.imageBoard {paste(pb,point:args.position)}
    case "Select All":selectAll(nil)
    case "Delete":deleteSelection()
    case "View Easels…":Desktop.shared.runAction(title,in:m)
    case "Share Easel…":m.offerBoardLink(session)
    case "Export Easel…","Export as PNG…","Export as PDF…":m.exportBoard(session,format:title)
    default:break
    }
  }
}

private struct BoardMenuContext {
  let tabID:Int,board:UUID,revision:Int,selection:Set<UUID>,position:CGPoint
}
