import AppKit

extension Checks {
  func boardCanvas(preview:Bool=false) async ->BoardCanvas {
    func find()->BoardCanvas? {
      m.boardCanvases.allObjects.first{$0.window===window && $0.peek==preview && !$0.detached &&
        (preview ? $0.session===m.boardPeek:$0.tabID==m.active?.id)}
    }
    await until("Native \(preview ? "Peek":"tab") Easel attached") {find() != nil}
    await wait(75)
    window.contentView?.layoutSubtreeIfNeeded()
    return find()!
  }
  func boardTitle(_ view:BoardCanvas,_ text:String) {
    check(window.makeFirstResponder(view.title),"The Easel title accepts input")
    guard let editor=view.title.currentEditor() as? NSTextView else {check(false,"Native title field editor");return}
    editor.selectAll(nil)
    editor.insertText(text,replacementRange:editor.selectedRange())
    view.placeTitle()
    check(editor.string==text && editor.alignment == .center,"Typed title centres while editing")
    view.finishTitle()
    check(view.board.title==text && !view.titleEditing,"Title committed on Return")
  }
  func exerciseEasel() async {
    let owner=m.state.space.profile
    let record=folder.appendingPathComponent("board-check.json")
    if CommandLine.arguments.contains("--easel-reopened") {
      let data=try! JSONDecoder().decode(Easel.self,from:Data(contentsOf:record))
      let tab=m.state.tabs.first{$0.kind=="easel" && $0.url==data.address}
      check(tab?.ownerProfile==owner && tab?.name==data.name && tab?.body=="","Workspace has the same reference after relaunch")
      m.send("choose",tab!.id)
      let view=await boardCanvas()
      check(view.board==data && !view.session.recovered,"Every saved object, style and coordinate survives another app process")
      check(view.toolbar.buttons.count==8 && view.title.stringValue==data.title,"Relaunched canvas displays the saved title and tools")
      capture("easel-restored")
      return
    }
    let pageID=m.active!.id
    let pb=NSPasteboard.withUniqueName()
    m.fixtureClipboard=pb
    defer {pb.releaseGlobally()}
    let desktop=Desktop.shared
    desktop.runAction("New Easel",in:m)
    check(m.active?.kind=="easel" && m.active?.ownerProfile==owner && m.active?.body=="","New Easel creates a profile-owned native tab")
    let view=await boardCanvas()
    let id=view.tabID,session=view.session
    let cases=try! JSONDecoder().decode([String:[String]].self,from:Data(contentsOf:folder.appendingPathComponent("pi-canvas.json")))
    var values=[String:[String]]()
    func color(_ ink:NSColor?,alpha:Bool=false)->String {
      guard let rgb=ink?.usingColorSpace(.sRGB) else {return "-"}
      let code=String(format:"#%02X%02X%02X",Int((rgb.redComponent*255).rounded()),Int((rgb.greenComponent*255).rounded()),Int((rgb.blueComponent*255).rounded()))
      return code+((alpha || rgb.alphaComponent<1) ? String(format:"@%.2f",rgb.alphaComponent):"")
    }
    check(view.board.address==m.active?.url && Easel.identifier(view.board.address)==view.board.id && m.pages[id]==nil,
          "Canvas has an uppercase easel URL and no web target")
    check(view.bounds.width>=400 && view.bounds.height>=300 && view.toolbar.frame.size==BoardToolbar.size,"Easel and 313 × 44 tool strip have room")
    check(view.toolbar.buttons.count==8 && view.toolbar.buttons[0].chosen && view.toolbar.buttons[1].title=="Image","Pointer starts active next to image insertion")
    check(view.title.alignment == .left && view.title.placeholderAttributedString?.string=="Untitled Easel" &&
          abs(view.bounds.midX-view.title.frame.midX)<1,"Untitled prompt centres with left caret")
    for label in cases["appearance"]! {
      let name:NSAppearance.Name=label=="dark" ? .darkAqua:.aqua
      let dark=name == .darkAqua
      window.appearance=NSAppearance(named:name)
      view.appearance=NSAppearance(named:name)
      await wait(40)
      let colors=view.shades
      check(colors.dark==dark && colors.paper.alphaComponent==(dark ? 0.5:1) && colors.text.alphaComponent==(dark ? 0.92:1),
            "Recompute canvas and title ink for \(name.rawValue)")
      check(view.toolbar.style.dark==dark && abs(view.toolbar.style.toolbar.alphaComponent-(dark ? 0.96:1))<0.001,
            "Toolbar material follows \(name.rawValue)")
      let row="easel look \(label): canvas=\(color(colors.paper)) title=\(color(view.title.textColor)) tools=\(color(view.toolbar.style.toolbar)) dark=\(colors.dark ? 1:0)"
      values["appearance",default:[]].append(row)
      capture(dark ? "easel-dark-empty":"easel-light-empty")
    }
    for (index,input) in cases["untitled"]!.enumerated() {
      let name:NSAppearance.Name=index<2 ? .darkAqua:.aqua
      view.appearance=NSAppearance(named:name)
      window.appearance=NSAppearance(named:name)
      await wait(36)
      window.makeFirstResponder(view.title)
      guard let editor=view.title.currentEditor() as? NSTextView else {check(false,"Focus the Easel title");return}
      editor.selectAll(nil)
      if input=="-" {editor.deleteBackward(nil)}
      else {editor.insertText(input,replacementRange:editor.selectedRange())}
      view.placeTitle()
      window.contentView?.layoutSubtreeIfNeeded()
      let text=editor.string
      let placeholder=view.title.placeholderAttributedString!
      let shown=text.isEmpty ? placeholder.string:text
      let ink=text.isEmpty ? placeholder.attribute(.foregroundColor,at:0,effectiveRange:nil) as? NSColor:view.title.textColor
      let caret=editor.firstRect(forCharacterRange:editor.selectedRange(),actualRange:nil)
      let x=view.convert(window.convertFromScreen(caret),from:nil).minX
      let start=view.bounds.midX-(shown as NSString).size(withAttributes:[.font:view.title.font!]).width/2
      let centered=abs(view.title.frame.midX-view.bounds.midX)<1
      let desc="easel title \(input): typed=\(text.isEmpty ? "-":text) words=\(color(ink,alpha:true)) caret=\(Int((x-start).rounded())) centred=\(centered ? 1:0) dark=\(view.shades.dark ? 1:0)"
      values["untitled",default:[]].append(desc)
      view.finishTitle()
    }
    boardTitle(view,"Trip")
    check(m.active?.name=="Trip" && abs(view.bounds.midX-view.title.frame.midX)<1,"Sidebar receives rename without shifting title")
    for (letter,start,end) in [("r",[52,170],[172,244]),("o",[226,163],[322,244]),
                               ("a",[342,210],[447,172]),("p",[458,235],[520,214])] {
      check(view.key(stroke(letter,0)) && view.tool.letter==letter,"Tool shortcut \(letter)")
      mouseIn(view,.leftMouseDown,Double(start[0]),Double(start[1]))
      if letter=="p" {mouseIn(view,.leftMouseDragged,486,168)}
      mouseIn(view,.leftMouseDragged,Double(end[0]),Double(end[1]))
      mouseIn(view,.leftMouseUp,Double(end[0]),Double(end[1]))
      check(view.tool == .pointer && view.selected.count==1,"One gesture adds one selected \(letter) object")
    }
    check(view.board.items.map(\.kind)==[.rectangle,.ellipse,.arrow,.freehand] && view.board.items.last?.points.count==3,"Four tools keep distinct geometry")
    check(view.key(stroke("z",6,.command)) && view.board.items.count==3 && m.active?.id==id,"Undo removes only the last drawing")
    check(view.key(stroke("z",6,[.command,.shift])) && view.board.items.count==4,"Redo restores the stroke")
    view.selected=[]
    capture("easel-light")
    view.appearance=NSAppearance(named:.darkAqua)
    window.appearance=NSAppearance(named:.darkAqua)
    await wait(45)
    capture("easel-dark")
    check(view.key(stroke("t",17)),"Select the text tool")
    mouseIn(view,.leftMouseDown,74,337)
    let words="Board — 東 ✈︎\nTwo lines"
    view.writing?.insertText(words,replacementRange:NSRange(location:0,length:0))
    view.focus()
    check(view.single?.text==words && view.board.items.count==5,"Commit multiline text through NSTextView")
    check(view.picker != nil && view.dots.map(\.1)==BoardShade.rows.flatMap{$0} && view.stepper != nil,"Text has eleven colours and font controls")
    for input in cases["text-colour"]! {
      let dot=view.dots.first{$0.1.rawValue==input}!.0
      let visible=view.picker != nil
      mouseIn(view,.leftMouseDown,dot.midX,dot.midY)
      let target=view.single!
      values["text-colour",default:[]].append("easel text color \(input): picker=\(visible ? 1:0) shade=\(target.shade?.rawValue ?? "-") ink=\(color(target.fill(view.shades,view.board.chill)))")
    }
    let spot=view.dots.first{$0.1 == .darkBlue}!.0
    mouseIn(view,.leftMouseDown,spot.midX,spot.midY)
    check(view.single?.shade == .darkBlue,"Text accepts a shade")
    for (offset,points,font) in [(12,20,BoardFont.standard),(40,20,.serif),(64,18,.serif)] {
      let pill=view.stepper!
      mouseIn(view,.leftMouseDown,pill.midX,pill.minY+Double(offset))
      check(view.single?.size==CGFloat(points) && view.single?.font==font && view.single?.shade == .darkBlue,"Text pill step \(offset)")
    }
    capture("easel-text")
    view.selectAll(nil)
    check(view.picker==nil && view.selected.count==5,"Mixed text and shape selection hides the picker")
    let all=view.board.items
    view.copy(nil)
    check(pb.string(forType:BoardPaste.clipping) != nil && pb.string(forType:.string)==nil,"Clipboard fragments expose only an opaque token")
    view.paste(nil)
    check(view.selected.count==5 && view.board.items.count==10 && view.board.items.last?.frame==all.last!.frame.offsetBy(dx:24,dy:24),"Group paste moves a copy by 24 points")
    view.cut(nil)
    check(view.board.items==all && view.selected.isEmpty,"Cut leaves originals intact")
    view.begin(CGPoint(x:30,y:145));view.pull(CGPoint(x:330,y:262));view.release(CGPoint(x:330,y:262))
    check(view.selected==Set(all.prefix(2).map(\.id)),"Drag selection intersects two shapes")
    let selections=view.selected
    let menu=view.menu(at:CGPoint(x:86,y:190))
    guard let arrange=menu.item(withTitle:"Arrange")?.submenu else {check(false,"Arrange submenu");return}
    check(arrange.item(withTitle:"Distribute Horizontally")?.isEnabled==false,"Distribution requires at least three objects")
    view.performCommand(menu.item(withTitle:"Outline")!)
    check(view.board.items.prefix(2).allSatisfy(\.outline),"Outline applies to both selected shapes")
    view.performCommand(menu.item(withTitle:"Filled")!)
    check(view.board.items.prefix(2).allSatisfy(\.outline),"Stale menu cannot overwrite newer state")
    let current=view.menu(at:CGPoint(x:86,y:190))
    view.performCommand(current.item(withTitle:"Arrange")!.submenu!.item(withTitle:"Align Top")!)
    check(view.board.items[0].frame.minY==view.board.items[1].frame.minY && view.selected==selections,"Align two selected shapes")
    view.selected=[all[0].id]
    let box=view.board.items[0].frame
    view.begin(CGPoint(x:box.maxX,y:box.maxY));view.release(CGPoint(x:box.maxX+24,y:box.maxY+30))
    check(view.board.items[0].frame.width==box.width+24 && view.board.items[0].frame.height==box.height+30,"Corner resize changes geometry")
    view.selected=[]
    let hand=CGPoint(x:31,y:57)
    func pinch(_ index:Int) {
      let steps=cases["pinch-centred"]![index].split(separator:",").compactMap{Double($0)}
      for step in steps {view.magnifyBy(step,at:hand)}
      let middle=view.camera.local(CGPoint(x:view.camera.home/2,y:0)).x
      let offset=abs(Int((middle-view.bounds.midX).rounded()))
      values["pinch-centred",default:[]].append(String(format:"easel pinch: zoom=%.2f off=%d",view.camera.zoom,offset))
    }
    pinch(0)
    pinch(1)
    func centred()->Bool {abs(view.camera.local(CGPoint(x:view.camera.home/2,y:0)).x-view.bounds.midX)<0.5}
    check(abs(view.camera.zoom-0.4896)<0.00001 && centred(),"Four off-centre pinches preserve the horizontal centre")
    desktop.runAction("Zoom Out",in:m)
    pinch(2)
    try! JSONEncoder().encode(values).write(to:folder.appendingPathComponent("canvas-results.json"))
    check((0.35...0.36).contains(view.camera.zoom) && centred(),"View Zoom Out and pinch compose")
    desktop.runAction("Actual Size",in:m)
    check(abs(view.camera.zoom-1)<0.0001 && centred(),"Actual Size resets the canvas")
    try! JSONEncoder().encode(view.board).write(to:record)
    m.send("choose",pageID)
    await until("Leaving Easel releases transient canvas state") {view.detached}
    m.submit(session.board.address)
    let again=await boardCanvas()
    check(again.session===session && again.board.items.count==5 && m.active?.id==id,"Opening its URL reuses the existing local tab")
    check((try? session.disk.read(again.board.id).0.board)==again.board,"Primary file is durable before app exit")
    m.persist()
  }
}
