import AppKit

extension Checks {
  func exerciseBoardlibrary() async {
    let desk=Desktop.shared,home=m.state.current,profile=m.state.space.profile
    window.appearance=NSAppearance(named:.darkAqua)
    let opened=route(stroke("e",14,[.control,.shift]),through:p)
    check(opened,"Recognize Control Shift E on a web page")
    await until("Control Shift E opens the native canvas after browser shortcut arbitration") {self.m.active?.kind=="easel"}
    let canvas=await boardCanvas()
    boardTitle(canvas,"Trip")
    canvas.alter("Sketch") {$0.items=[BoardObject(kind:.rectangle,frame:CGRect(x:72,y:160,width:100,height:120)),
        BoardObject(kind:.text,frame:CGRect(x:90,y:310,width:180,height:34),text:"Café in Lisbon")]}
    let held=canvas.session,id=canvas.tabID,board=held.board
    check(board.matches("cafe") && board.matches("LISBON") && !board.matches("z"),"Search matches diacritics and text inside a document")
    desk.runAction("View Easels…",in:m)
    await until("Library search takes keyboard focus") {
      self.viewIn(BoardFilter.self)?.currentEditor() != nil && self.viewIn(BoardFilter.self)?.matches.count==1
    }
    let search=viewIn(BoardFilter.self)!
    let editor=search.currentEditor() as! NSTextView
    check(window.firstResponder===editor && search.matches.first===held,"Native Library shows Trip in dark mode")
    let cache=m.family.boardThumbnails
    await until("Library thumbnail drawn off the main thread") {cache.rendered>0 && cache.onMain==0}
    let before=cache.rendered
    let cached=await cache.draw(held,in:m)
    check(cached != nil && cache.rendered==before,"Unchanged board uses the cached revision")
    capture("easel-library")
    editor.insertText("z",replacementRange:editor.selectedRange())
    await until("Typing z eliminates the Trip tile") {search.matches.isEmpty}
    await wait(100)
    capture("easel-no-matches")
    editor.deleteBackward(nil)
    editor.insertText("r",replacementRange:editor.selectedRange())
    await until("Delete and r find the Trip tile again") {search.matches.first===held}
    await wait(90)
    editor.keyDown(with:stroke("\r",36))
    await until("Return opens the filtered result as a Peek") {self.m.pane == .peek && self.m.boardPeek===held}
    let preview=await boardCanvas(preview:true)
    check(preview.session===held && preview !== canvas && m.active?.id==id,"Peek has its own view onto the same document")
    capture("easel-peek")
    let initial=canvas.camera.zoom
    desk.runAction("Zoom Out",in:m)
    check(preview.camera.zoom<1 && canvas.camera.zoom==initial,"Zoom only the topmost board")
    boardTitle(preview,"Trip 2")
    check(canvas.title.stringValue=="Trip 2" && m.active?.name=="Trip 2","Peek and underlying tab update together")
    desk.runAction("Close Tab",in:m)
    check(m.boardPeek==nil && m.active?.id==id && preview.detached,"Closing Peek keeps its original tab")
    m.peekBoard(held)
    _=await boardCanvas(preview:true)
    desk.runAction("Open in Space",in:m)
    check(m.pane == .none && m.boardPeek==nil && m.active?.id==id && m.state.tabs.filter{$0.kind=="easel"}.count==1,
        "Expanding Peek reuses an existing local tab")
    let duplicate=m.duplicateBoard(held)!
    check(duplicate.board.id != held.board.id && duplicate.board.name=="Trip 2 Copy" &&
      duplicate.board.items.map(\.frame)==held.board.items.map(\.frame),"Duplicate preserves geometry with a fresh document ID")
    var changed=duplicate.board
    changed.move([changed.items[0].id],by:CGPoint(x:90,y:120),snap:false)
    check(duplicate.apply(changed,named:"Move",selection:[],in:m) && held.board.items[0].frame.minX==72 &&
      (try! duplicate.disk.read(changed.id)).0.board.items[0].frame.minX==162,"Moving the copy never changes the source")
    let sibling=desk.newWindow(from:m)
    sibling.send("choose",id)
    await until("Sibling window attaches a second board canvas") {
      sibling.boardCanvases.allObjects.contains{$0.session===held && $0.window===sibling.window}
    }
    let other=sibling.boardCanvases.allObjects.first{$0.session===held && $0.window===sibling.window}!
    let edit=held.board.items[1]
    canvas.startText(edit.frame.origin,object:edit)
    canvas.writing?.string="First window"
    other.startText(edit.frame.origin,object:edit)
    other.writing?.string="Second window"
    other.finishTyping()
    canvas.finishTyping()
    let words=held.board.items.map(\.text)
    check(words.contains("First window") && words.contains("Second window") &&
          held.board.items.count==3 && other.session===held,"Overlapping text edits preserve both versions across windows")
    m.send("newSpace",0,"Other profile")
    let foreign=m.state.current
    check(m.easelDisk.profile != profile && (try! m.family.boards.list(m.easelDisk)).sessions.isEmpty,
          "A new profile starts with an empty Easel library")
    let count=m.state.tabs.count
    m.submit(held.board.address)
    m.submit("Easel://bad-host/file")
    check(m.state.tabs.count==count && m.page==nil && m.boardPeek==nil,"Wrong-profile and malformed addresses cannot become web searches")
    check(!m.send("move",id,"","",foreign) && m.state.tab(id)?.space==home,"A saved Easel stays with its profile")
    m.peekBoard(held)
    check(m.boardPeek==nil && m.duplicateBoard(held)==nil,"Cross-profile previews and duplication are refused")
    m.send("space",home)
    m.send("choose",id)
    m.send("folder",id,"Planning")
    let father=m.state.tab(id)!.folderID!
    m.send("duplicateFolder",father)
    check(m.state.tabs.filter{$0.url==held.board.address}.count==2,"Folder copies retain the native file reference")
    for format in SidebarExport.allCases {
      let text=format.text(m.state)
      check(!text.contains("easel:") && !text.contains("First window") && !text.contains("Trip 2"),
            "Document data and local addresses are absent from "+format.rawValue)
    }
    m.peekBoard(held)
    _=await boardCanvas(preview:true)
    sibling.peekBoard(held)
    m.removeBoard(held)
    await until("Deleting an Easel closes all tab aliases, windows and Peeks") {
      [self.m,sibling].allSatisfy{$0.boardPeek==nil && !$0.state.tabs.contains(where:{$0.url==held.board.address})}
    }
    check((try! m.family.boards.list(m.easelDisk)).sessions.map{$0.board.id}==[duplicate.board.id] &&
          !FileManager.default.fileExists(atPath:held.disk.file(board.id).path),"Only the selected document leaves the library")
    guard let restored=m.undoBoardRemoval() else {check(false,"Undo board deletion");return}
    check(restored.board==held.board && !restored.deleted && m.undoBoardRemoval()==nil,"Undo restores exactly one local copy")
    sibling.window?.close()
    m.openEasel(restored)
    let current=await boardCanvas()
    let tab=m.active!
    let payload=try! BoardPrint.content(restored.board,in:m,type:.json)
    let archive=try! JSONDecoder().decode(BoardArchive.self,from:payload).easels.first!
    let repair=try! archive.prepare(profile:profile,retainID:true)
    check((try? repair.save(in:m,reconnect:tab))==nil,"Reconnect never overwrites a readable document")
    m.send("choose",p.tabID)
    await until("Cleanly unmount before simulating a missing file") {current.detached}
    let missing=restored.disk.file(restored.board.id)
    try! FileManager.default.moveItem(at:missing,to:folder.appendingPathComponent("saved-original.json"))
    m.family.boards.sessions.removeValue(forKey:.init(profile:profile,id:restored.board.id))
    m.send("choose",tab.id)
    await until("Missing file shows Restore instead of an empty canvas") {self.viewIn(BoardMissing.self) != nil}
    capture("easel-missing")
    let wrong=BoardImport(board:duplicate.board,assets:[:])
    check((try? wrong.save(in:m,reconnect:tab))==nil,"A backup with another ID cannot reconnect this tab")
    m.boardOffer=BoardOffer(incoming:repair,reconnect:tab,disk:m.easelDisk)
    m.answerBoard(m.boardOffer!,accept:true)
    let repaired=await boardCanvas()
    check(repaired.tabID==tab.id && repaired.board.id==restored.board.id && repaired.board.items.map(\.text)==words,
          "Recovery reconnects the original tab after validating its ID")
    exerciseEaselMigration()
  }

  func exerciseEaselMigration() {
    let path=folder.appendingPathComponent("legacy-easel.json")
    let seed=Store(fixturePath:path)
    seed.send("start")
    seed.send("easel")
    let id=seed.state.space.active
    var root=try! JSONSerialization.jsonObject(with:JSONEncoder().encode(seed.state)) as! [String:Any]
    seed.stop()
    var rows=root["tabs"] as! [[String:Any]]
    let card=Card(x:30,y:130,text:"Old board 🌏")
    rows[0]["body"]=String(decoding:try! JSONEncoder().encode([card]),as:UTF8.self)
    rows[0]["url"]=""
    rows[0]["home"]=""
    rows[0]["title"]="Prior work"
    rows[0].removeValue(forKey:"ownerProfile")
    root["tabs"]=rows
    try! JSONSerialization.data(withJSONObject:root).write(to:path,options:.atomic)
    let upgraded=Store(fixturePath:path)
    let data=upgraded.board(upgraded.state.tab(id))?.board
    check(data?.items.first?.text==card.text && data?.items.first?.id==card.id && data?.name=="Prior work" &&
          upgraded.state.tab(id)?.body=="","Earlier inline cards migrate after a durable readback")
    upgraded.persist();upgraded.stop()
    let reopened=Store(fixturePath:path)
    check(reopened.board(reopened.state.tab(id))?.board==data,"Migration does not repeat on next launch")
    reopened.stop()
    rows[0]["body"]="[broken"
    root["tabs"]=rows
    try! JSONSerialization.data(withJSONObject:root).write(to:path,options:.atomic)
    let damaged=Store(fixturePath:path)
    check(damaged.state.tab(id)?.body=="[broken" && damaged.state.tab(id)?.url=="","Damaged legacy data is kept verbatim")
    damaged.stop()
  }
}
