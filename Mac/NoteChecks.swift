import AppKit

extension Checks {
  func viewIn<T:NSView>(_ type:T.Type,_ root:NSView?=nil)->T? {
    guard let here=root ?? window.contentView else {return nil}
    if let v=here as? T {return v}
    for child in here.subviews {if let found=viewIn(type,child) {return found}}
    return nil
  }
  func noteEditor() async ->NoteEditor {
    await until("Editor is attached to the selected tab") {
      self.m.noteEditors.allObjects.contains {$0.tabID==self.m.active?.id && $0.window===self.window}
    }
    let editor=m.noteEditors.allObjects.first {$0.tabID==m.active?.id && $0.window===window}!
    await wait(55)
    window.contentView?.layoutSubtreeIfNeeded()
    return editor
  }
  func exerciseNotes() async {
    let samples=try! JSONDecoder().decode([String].self,from:Data(contentsOf:folder.appendingPathComponent("note-input.json")))
    let board=NSPasteboard.withUniqueName()
    defer {board.releaseGlobally()}
    m.fixtureClipboard=board
    let reopened=CommandLine.arguments.contains("--notes-reopened")
    let store=m.noteStore
    for (i,title) in samples.enumerated() {
      let address="https://fixture.invalid/docs?part=\(i)&keep=yes#source"
      let plain="\n\n- \(title)\n- [\(title)](\(address))\n\n1. \(title)\n2. ✓"
      // The native RTF writer composes combining marks. Plain paste retains
      // the supplied scalar sequence, including the decomposed accent.
      let boldText=title.precomposedStringWithCanonicalMapping
      let rich="**"+boldText+"**"
      let all=rich+plain
      if reopened {
        let tab=m.state.tabs.first {t in
          t.kind=="note" && m.noteValue(t)?.body.contains(address)==true
        }
        check(tab != nil,"Saved local URL returned after a separate process start \(i)")
        m.send("choose",tab!.id)
        let editor=await noteEditor()
        check(editor.source.string.utf8.elementsEqual(all.utf8),"Restored exact UTF-8 text \(i)")
        editor.toggle()
        let rendered=editor.preview.attributedString()
        check(editor.previewing && rendered.string.contains("•  "+title) && rendered.string.contains("1. "+title),
              "Note preview renders a bullet and numbered text \(i)")
        let r=(rendered.string as NSString).range(of:title,options:.backwards)
        var destinations=[URL]()
        rendered.enumerateAttribute(.link,in:NSRange(location:0,length:rendered.length)) { value,_,_ in
          if let value,let target=NoteMarkdown.link(value) {destinations.append(target)}
        }
        check(destinations.map(\.absoluteString)==[address] && r.location != NSNotFound,"Only the expected preview link is active \(i)")
        let id=m.state.space.active
        _=editor.textView(editor.preview,clickedOnLink:"file:///tmp/unrelated",at:0)
        check(m.state.space.active==id,"Preview cannot visit a local file \(i)")
        // Route a selection through the production delegate to the isolated server.
        let target=testURL("page.html?note=\(i)")
        _=editor.textView(editor.preview,clickedOnLink:target,at:0)
        await until("Following a preview link opens a live tab without replacing the note \(i)") {
          self.m.active?.url==target && self.m.page?.title=="Window fixture"
        }
        check(m.noteValue(tab)?.body==all,"Following the link leaves the file unchanged \(i)")
        continue
      }
      Desktop.shared.runAction("New Note",in:m)
      let tab=m.active!
      check(tab.name=="Untitled Note" && tab.kind=="note" && NoteItem.identifier(tab.url) != nil && m.page==nil,
            "New Note is a local pinote URL without a web target \(i)")
      let editor=await noteEditor(),view=editor.source
      check(view.frame.width>100 && view.frame.height>100 && view.isEditable && view.allowsUndo &&
            view.accessibilityLabel()=="Markdown note","Accessible Markdown editor with native undo \(i)")
      editor.title.stringValue="Same title"
      editor.changed()
      let attr=NSAttributedString(string:title,attributes:[.font:NSFont.boldSystemFont(ofSize:14)])
      let data=attr.rtf(from:NSRange(location:0,length:attr.length),documentAttributes:[:])!
      board.clearContents()
      board.setData(data,forType:.rtf)
      board.setString("wrong plain fallback",forType:.string)
      view.paste(nil)
      check(view.string==rich && editor.status.stringValue.contains("attachments are omitted"),"RTF emphasis precedes plain fallback \(i)")
      view.breakUndoCoalescing()
      await wait(90)
      board.clearContents()
      board.setString(plain,forType:.string)
      view.setSelectedRange(NSRange(location:view.string.utf16.count,length:0))
      view.paste(nil)
      check(view.string.utf8.elementsEqual(all.utf8),"Combining marks, emoji and bidirectional characters preserved \(i)")
      view.breakUndoCoalescing()
      await wait(65)
      editor.undo()
      check(view.string==rich,"Undo just the plain paste \(i)")
      editor.redo()
      check(view.string==all,"Redo restores the second paste \(i)")
      editor.undo()
      editor.redo()
      await until("350 ms saver writes the note and its tab title \(i)") {
        !editor.dirty && self.m.active?.title=="Same title" && self.m.noteValue(self.m.active)?.body==all
      }
      check(m.active?.body=="" && (try! store.load(editor.item.id)).item.body==all,"Sidebar row holds the address without a body \(i)")
      capture("note-source-\(i)")
      editor.toggle()
      await wait(80)
      capture("note-preview-\(i)")
      editor.toggle()
      for tool in NoteTool.allCases {
        view.setSelectedRange(NSRange(location:2,length:boldText.utf16.count))
        let expected=["# "+title,"**"+title+"**","*"+title+"*","\u{60}"+title+"\u{60}","- "+title,"1. "+title,"["+title+"](https://example.com)"][tool.rawValue]
        editor.format(editor.tools[tool.rawValue])
        check(view.string=="**"+expected+"**"+plain,"\(tool.title) applies across UTF-16 selection \(i)")
        if tool == .link {
          check((view.string as NSString).substring(with:view.selectedRange())=="https://example.com","Link tool selects just its URL \(i)")
        }
        view.breakUndoCoalescing()
        await wait(25)
        editor.undo()
        check(view.string==all,"Undo \(tool.title) \(i)")
        editor.redo()
        editor.flush()
        check(m.noteValue(tab)?.body==view.string && view.string != all,"Persist \(tool.title) after redo \(i)")
        await wait(25)
        editor.undo()
        check(view.string==all,"Restore the source after redo \(tool.title) \(i)")
        view.breakUndoCoalescing()
        editor.flush()
        check(m.noteValue(tab)?.body==all,"Restore original after \(tool.title) \(i)")
      }
    }
    let local=try! store.index()
    check(local.items.count==2 && local.items.allSatisfy{$0.title=="Same title"},"Two files with identical titles coexist")
    Desktop.shared.runAction("Notes",in:m)
    await until("Window menu opens native Notes library") {self.viewIn(NoteLibrary.self) != nil}
    let list=viewIn(NoteLibrary.self)!
    let id=m.state.space.active
    check(list.location.stringValue=="Default  ·  On this Mac" && list.field.accessibilityLabel()=="Search Notes in Default",
          "Library identifies the current profile and local storage")
    Desktop.shared.runAction("Notes",in:m)
    check(m.active?.url==NoteItem.library && m.state.space.active==id &&
          m.state.tabs.filter{$0.url==NoteItem.library}.count==1 && m.page==nil,"One library tab per Space")
    list.field.stringValue=samples[1]
    list.filter()
    check(list.rows.count==1 && list.rows[0].body.contains("שלום"),"Library finds bidirectional text in the body")
    list.field.stringValue="absent"
    list.filter()
    check(list.rows.isEmpty && !list.open.isEnabled && list.status.stringValue=="No results","Empty search cannot open a stale selection")
    list.field.stringValue=""
    list.filter()
    capture("note-library")
    let count=m.state.tabs.count
    list.openSelected()
    check(m.state.tabs.count==count && m.active?.url != NoteItem.library && m.active?.kind=="note","Open reuses an existing document in this Space")
    m.persist()
  }
}
