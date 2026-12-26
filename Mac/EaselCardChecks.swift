import AppKit

extension Checks {
  func exerciseBoardcards() async {
    await captureFixture("board-crop",title:"Board source")
    let source=m.state.current
    let pb=NSPasteboard.withUniqueName()
    defer {pb.releaseGlobally()}
    m.fixtureClipboard=pb
    let region=CGRect(x:40,y:40,width:320,height:200)
    let c=await selection(region)
    let viewport=c.viewport,box=c.lens
    check(c.zoom==1 && box==region,"Native region matches the CSS crop at actual size")
    c.choose("new")
    await until("Capture directly creates a new Easel") {self.m.active?.kind=="easel" && self.m.capture==nil}
    let view=await boardCanvas()
    guard let item=view.board.items.first else {check(false,"Capture persisted");return}
    check(item.kind == .capture && item.url==p.url && item.space==source && item.captureLayout?.area==region &&
          item.viewport==viewport && item.scroll == .zero,"Keep the source Space, CSS viewport, scroll and crop")
    let original=item.image!.image(m)!
    func green(_ image:CGImage)->Bool {
      let pixel=sample(image,x:image.width*3/4,y:image.height/2)
      return pixel.count==4 && abs(pixel[0]-19)<4 && abs(pixel[1]-180)<4 && abs(pixel[2]-100)<4
    }
    check(green(original),"Selected screenshot contains the local fixture colour")
    view.selected=[item.id]
    view.copy(nil)
    check(pb.data(forType:.png) != nil && pb.string(forType:.string)==nil,"Copy capture offers pixels and no page URL")
    view.selected=[]
    let play=CGPoint(x:item.playButton.midX,y:item.playButton.midY)
    mouseIn(view,.mouseMoved,play.x,play.y)
    capture("easel-frozen")
    view.begin(play)
    guard let first=view.question else {check(false,"First display requests consent");return}
    check(first.window===window && view.sessions.isEmpty && view.board.items[0].live != true,"First-use confirmation runs no page")
    capture("easel-question")
    first.decline();first.confirm()
    check(view.question==nil && view.sessions.isEmpty && m.family.knownLiveProfiles.isEmpty,"Declined permission stays declined")
    view.begin(play)
    view.question?.confirm()
    await until("Blood delivers the first live region") {
      view.playback?.page.lastFrame != nil && view.playback?.page.title=="Board source" && view.playback?.read==true
    }
    let live=view.playback!
    check(live.surface.window===window && live.page.engine===p.engine && view.sessions.count==1 &&
      view.board.items[0].live==true,"Embedded page uses its source profile and contains one active view")
    let actual=live.surface.bounds.size
    let css=await eval(live.page,"innerWidth+'x'+innerHeight")
    let size=await eval(p,"innerWidth+'x'+innerHeight")
    fputs("LAYOUT \(actual) \(viewport) CSS \(String(describing:css)) \(String(describing:size))\n",stderr)
    check(abs(actual.width-viewport.width)<0.01 && abs(actual.height-viewport.height)<0.01 && css as? String==size as? String && css != nil,
          "Embedded page keeps the same CSS viewport as the source")
    let mapped=live.surface.convert(CGPoint(x:80,y:80),to:view)
    let expected=CGPoint(x:item.frame.minX+item.frame.width/8,y:item.frame.minY+item.frame.height/5)
    check(abs(mapped.x-expected.x)<1 && abs(mapped.y-expected.y)<1,"Viewport offset and scaling invert back to the selected point")
    capture("easel-live")
    func hit(_ p:CGPoint)->NSView? {view.hitTest(view.convert(p,to:view.superview))}
    check(hit(mapped)===live.surface && hit(play)===view,"Card clips the live surface above its still/play controls")
    mouseIn(live.surface,.leftMouseDown,80,80)
    mouseIn(live.surface,.leftMouseUp,80,80)
    await wait(240)
    let button=await eval(live.page,"document.getElementsByTagName('button')[0].innerText")
    check(button as? String=="Yes","Real Blood input reached the button inside the live crop")
    view.begin(play)
    check(view.sessions.isEmpty && live.page.hasClosed && live.surface.window==nil && view.board.items[0].live != true &&
          view.board.items[0].image==item.image,"Show Screenshot releases Blood and retains the original pixels")
    view.begin(play)
    check(view.question==nil && view.sessions.count==1,"Approved source profile can replay without another prompt")
    view.replay(false)
    check(view.sessions.isEmpty,"Undo Show Live Website returns to the screenshot")
    view.replay(true)
    await until("Redo Show Live Website reactivates one target") {view.sessions.count==1 && view.playback?.page.lastFrame != nil}
    view.begin(play)
    let src=Data((m.dragKey.uuidString+"|"+String(p.tabID)).utf8)
    let point=CGPoint(x:380,y:120)
    check(!view.pasteTab(Data((UUID().uuidString+"|"+String(p.tabID)).utf8),point:point) &&
          !view.pasteTab(Data((m.dragKey.uuidString+"|"+String(view.tabID)).utf8),point:point),"Reject foreign and non-web tab drags")
    pb.clearContents()
    pb.setData(src,forType:BoardPaste.tab)
    check(view.paste(pb,point:point) && view.single?.kind == .link && view.single?.space==source &&
          view.single?.url==p.url,"Live tab drag records the source Space")
    let card=view.single!
    view.copy(nil)
    check(pb.string(forType:.URL)==card.url && pb.string(forType:.string)==card.url,"Copy link exposes both URL and plain text representations")
    view.toggleLive(card,refresh:true)
    await until("Refresh Preview stores a new PNG and closes the temporary target") {
      view.board.items.last?.image != nil && view.sessions.isEmpty
    }
    check(view.board.items.last?.text=="Board source" && view.board.items.last?.image?.image(m) != nil,"Preview is a real frame from the source page")
    view.toggleLive(item,refresh:true)
    await until("Refreshing a screenshot keeps its selected region") {
      view.board.items.first?.image != item.image && view.sessions.isEmpty
    }
    let cropped=view.board.items.first!.image!.image(m)!
    check(abs(cropped.width-320)<2 && abs(cropped.height-200)<2 && green(cropped),"Refreshed region matches the original CSS geometry and pixels")
    view.toggleLive(view.board.items[0])
    view.toggleLive(view.board.items[1])
    await until("Two cards run independent Blood targets simultaneously") {
      view.sessions.count==2 && view.sessions.values.allSatisfy{$0.page.lastFrame != nil}
    }
    let running=Array(view.sessions.values)
    view.alter("Remove source") {$0.items[1].space=Int.max}
    view.placeLive()
    check(view.sessions.count==1 && view.profileFor(view.board.items[1])==nil,"Lost source cannot silently use a different profile")
    view.visit(view.board.items[1])
    check(m.active?.id==view.tabID && view.info.stringValue.contains("unavailable"),"Unavailable source link stays on its Easel")
    m.send("choose",p.tabID)
    await until("Switching away releases every live target") {running.allSatisfy{$0.page.hasClosed} && view.sessions.isEmpty}
    let boardID=view.tabID
    m.send("choose",boardID)
    let returned=await boardCanvas()
    await until("Only an explicitly activated capture resumes") {returned.sessions.count==1}
    returned.toggleLive(returned.board.items[0])
    returned.selected=[]
    pb.clearContents()
    pb.setString("Paste as text",forType:.string)
    check(returned.paste(pb) && returned.single?.text=="Paste as text","Text paste creates editable text")
    pb.clearContents()
    pb.setString(p.url,forType:.string)
    check(returned.paste(pb) && returned.single?.kind == .link && returned.single?.space==nil,"Plain URL uses the current Space")
    let previous=m.state.tabs.count
    returned.visit(returned.single!)
    check(m.active?.url==p.url && m.state.tabs.count==previous+1,"Open Link opens its address as a separate web tab")
  }
}
