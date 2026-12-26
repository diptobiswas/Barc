import AppKit

extension Checks {
  func exerciseNotepanes() async {
    let desktop=Desktop.shared,store=m.noteStore
    let page=m.state.space.active,home=m.state.current
    _=await eval(p,"document.querySelector('input').value='aside'")
    window.appearance=NSAppearance(named:.darkAqua)
    desktop.runAction("New Note in Split View",in:m)
    let id=m.state.space.active
    let editor=await noteEditor()
    let address=editor.item.address
    check(m.state.shown==[page,id] && m.page==nil && m.state.activeGroup?.vertical==false &&
          m.pages[page]===p && p.surface?.window===window,"New Note in Split View keeps the live page attached")
    check(editor.tools.count==7 && editor.tools.allSatisfy{editor.bounds.contains($0.frame)} &&
          editor.page.frame.maxY<editor.bounds.height,"Narrow editor keeps the toolbar and footer visible")
    editor.source.insertText("side by side",replacementRange:NSRange(location:0,length:0))
    check(editor.dirty,"Editor tracks native responder input")
    editor.flush()
    let saved=editor.item
    check(saved.body=="side by side" && m.active?.body=="","Workspace stores a reference instead of duplicating private text")
    await wait(150)
    capture("note-dark")
    m.send("choose",page)
    let kept=await eval(p,"document.querySelector('input').value")
    check(m.page===p && kept as? String=="aside","Changing pane focus preserves live form data")
    m.send("choose",id)
    let current=await noteEditor()
    let latest=try! store.save(saved,title:"Newer",body:"Other window")
    current.source.insertText("Mine",replacementRange:NSRange(location:0,length:12))
    current.flush()
    current.flush()
    let files=try! store.index()
    check(current.source.string==latest.body && current.title.stringValue==latest.title && !current.dirty &&
          files.items.count==2 && files.items.contains{$0.body=="Mine" && $0.title.hasSuffix("(recovered)")} &&
          (try! store.load(saved.id)).item==latest,"Overlapping edits keep a single recovery copy without overwriting the newer document")
    await until("Conflict reconciles the visible title") {self.m.active?.title=="Newer"}
    let sibling=desktop.newWindow(from:m)
    sibling.send("choose",id)
    await until("A second real window attaches its own editor") {
      sibling.noteEditors.allObjects.contains {$0.window===sibling.window && $0.tabID==id}
    }
    guard let writer=sibling.noteEditors.allObjects.first(where:{$0.tabID==id && $0.window===sibling.window}) else {return}
    check(writer !== current && writer.item==current.item && writer.source.string=="Other window",
          "The two editors start from the same revision and use separate text systems")
    writer.source.insertText("From a second window",replacementRange:NSRange(location:0,length:writer.source.string.utf16.count))
    writer.flush()
    await until("Clean editors refresh after a separate write") {current.source.string=="From a second window"}
    sibling.window?.close()
    check(m.family.regular.count==1 && m.active?.id==id,"Closing the second window keeps the original selection")
    desktop.runAction("New Note in Split View",in:m)
    desktop.runAction("New Note in Split View",in:m)
    let limit=try! store.index().items.count
    check(m.state.shown.count==4 && !m.state.canAddPane,"A four-pane group can contain three independent native editors")
    desktop.runAction("New Note in Split View",in:m)
    check(m.state.shown.count==4 && m.notice=="Cannot Add New Pane" && (try! store.index()).items.count==limit,
          "Rejected split creates no orphan file")
    m.send("newFolder",0,"Private drafts","pinned")
    let drafts=m.state.serial
    m.send("fileTab",id,"","",drafts)
    check(m.state.tab(id)?.folderID==drafts,"Store a local document in a pinned folder")
    for format in SidebarExport.allCases {
      let text=format.text(m.state)
      check(!text.contains("pinote:") && !text.contains("Newer") && !text.contains("second window"),
            "Sidebar exports omit local addresses, titles and note text for "+format.rawValue)
    }
    m.send("newSpace",0,"Other profile")
    let work=m.state.current
    check(m.noteStore.profile != store.profile && (try! m.noteStore.index()).items.isEmpty,"New profile starts with an empty Notes library")
    let tabs=m.state.tabs.count
    m.openNote(latest)
    check(m.state.tabs.count==tabs && !m.send("move",id,"","",work),"A note cannot be attached to a different profile")
    check(!m.send("moveFolder",drafts,"","",work) && m.state.tab(id)?.space==home &&
          m.state.folders?.first(where:{$0.id==drafts})?.space==home,"An entire folder move respects the local profile owner")
    m.submit(address)
    m.submit("PiNote://bad-host/file")
    check(m.state.tabs.count==tabs && m.page==nil,"A wrong-profile or malformed Notes address cannot become an external search")
    m.send("space",home)
    m.submit(address)
    check(m.active?.id==id && m.page==nil && m.state.tabs.count==tabs,"Entering the original address selects its native tab")
    m.send("fileTab",id)
    m.send("rank",id,"","",0)
    m.send("close",id)
    check(m.state.tab(id)==nil && (try! store.load(saved.id)).item.body=="From a second window","Closing a note does not delete its document")
    m.send("reopen")
    check(m.active?.url==address && m.noteValue(m.active)?.body=="From a second window","Reopen restores the same local address")
    let hidden=Store(privateMode:true,fixturePath:folder.appendingPathComponent("secret.json"))
    check(!hidden.send("note") && !hidden.send("note",0,address) && hidden.noteValue(m.active)==nil &&
          (try! store.index()).items.count==limit,"Private windows cannot read, create or open persisted notes")
    hidden.stop()
    exerciseInlineMigration()
  }
  func exerciseInlineMigration() {
    let path=folder.appendingPathComponent("legacy.json")
    let seed=Store(fixturePath:path)
    seed.send("start")
    seed.send("note")
    let tab=seed.state.space.active
    var old=try! JSONSerialization.jsonObject(with:JSONEncoder().encode(seed.state)) as! [String:Any]
    seed.stop()
    var rows=old["tabs"] as! [[String:Any]]
    let text="Legacy 🌐\n\n- examples\n"
    rows[0]["url"]=""
    rows[0]["home"]=""
    rows[0]["title"]="Old title"
    rows[0]["body"]=text
    rows[0].removeValue(forKey:"ownerProfile")
    old["tabs"]=rows
    try! JSONSerialization.data(withJSONObject:old).write(to:path,options:.atomic)
    let upgraded=Store(fixturePath:path)
    let note=upgraded.noteValue(upgraded.state.tab(tab))
    check(note?.title=="Old title" && note?.body==text && upgraded.state.tab(tab)?.body=="",
          "Legacy inline notes become durable documents with the same tab ID")
    upgraded.persist()
    upgraded.stop()
    let reopened=Store(fixturePath:path)
    check(note != nil && reopened.noteValue(reopened.state.tab(tab))==note,"Reopening the upgraded workspace does not create another note")
    reopened.stop()
  }
}
