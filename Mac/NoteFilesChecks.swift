import AppKit

extension Checks {
  func exerciseNotefiles() async {
    for tool in NoteTool.allCases {
      let (insertion,selected)=tool.formatted("")
      check((insertion as NSString).substring(with:selected)==(tool == .link ? "https://example.com":"Text"),
            "Empty selection inserts an editable placeholder for "+tool.title)
    }
    let lines=Array(repeating:"single",count:200).joined(separator:"\n")
    check(NoteTool.numbers.formatted(lines).0.hasSuffix("200. single"),"Large numbered lists grow the native output buffer")
    let root=folder.appendingPathComponent("File scenarios")
    let store=NoteStore(root:root,profile:1)
    try! FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
    func file(_ name:String,_ bytes:Data)->URL {
      let file=root.appendingPathComponent(name)
      try! bytes.write(to:file)
      return file
    }
    let md=file("Imported.md",Data("\u{feff}# История\n\n- Café\n**bold**\n".utf8))
    let txt=file("Local.txt",Data("# Keep heading\n\nשלום".utf8))
    let bad=file("Malformed.md",Data([255,0,80]))
    let binary=file("Notes.txt",Data([72,0,80]))
    let huge=file("Limit.markdown",Data(repeating:65,count:8*1024*1024))
    let other=file("Executable.html",Data("<script></script>".utf8))
    let link=root.appendingPathComponent("Link.md")
    try! FileManager.default.createSymbolicLink(at:link,withDestinationURL:md)
    let batch=NoteImport([md,txt,bad,binary,huge,other,link],store:store)
    check(batch.drafts.count==2 && batch.failures.count==5,"Import skips oversized, unsupported, symbolic and malformed input")
    check(!FileManager.default.fileExists(atPath:store.folder.path),"Preview creates no note directory or file")
    check(batch.drafts[0].title=="История" && batch.drafts[0].body=="- Café\n**bold**\n" &&
          batch.drafts[1].title=="Local" && batch.drafts[1].body=="# Keep heading\n\nשלום",
          "Markdown BOM, heading and plain title behave independently")
    check(batch.summary.contains("Skipped") && batch.summary.contains("Café"),"Confirmation includes sample text and skipped files")
    check(batch.apply(store)=="Imported 2. Skipped 5. Save failures 0.","Confirmed import creates exactly the readable notes")
    let start=try! store.index()
    check(start.items.count==2 && start.damaged==0 && start.recovered==0,"Physical catalog after import")
    let initial=start.items[0]
    let second=try! store.save(initial,title:"Legacy",body:"Revision two")
    check(second.revision==2 && (try! store.load(initial.id)).item==second,"Revision advances on change")
    let unchanged=try! store.save(second,title:"Legacy",body:"Revision two")
    check(unchanged==second,"Saving unchanged content leaves the revision intact")
    check((try? store.save(initial,title:"Stale",body:"Late"))==nil &&
          (try! store.load(initial.id)).item==second,"Stale save cannot replace the newer file")
    let orig=store.location(initial.id),backup=store.location(initial.id,backup:true)
    check((try! FileManager.default.attributesOfItem(atPath:orig.path)[.posixPermissions] as? Int)==0o600,
          "Only the owner can read the note file")
    let bytes=try! Data(contentsOf:backup)
    let original=try! JSONDecoder().decode(NoteItem.self,from:bytes)
    check(original==initial,"Previous revision is a complete independent backup")
    try! Data("partial".utf8).write(to:orig,options:.atomic)
    let recovered=try! store.load(initial.id)
    check(recovered.recovered && recovered.item==initial && (try! store.index()).recovered==1,"Unreadable primary falls back to its intact prior revision")
    _=try! store.save(initial,title:initial.title,body:initial.body)
    check(!(try! store.load(initial.id)).recovered && (try! Data(contentsOf:backup))==bytes,
          "Recovery saves the primary without rotating damaged bytes into its backup")
    let mismatch=store.location(UUID())
    try! Data(contentsOf:orig).write(to:mismatch)
    check((try! store.index()).damaged==1,"Mismatched document identifiers count as unreadable")
    let work=NoteStore(root:root,profile:7)
    check((try! work.index()).items.isEmpty && (try? work.load(initial.id))==nil,"No fallback to another profile when a note is missing")
    let symlink=NoteStore(root:root,profile:8)
    try! FileManager.default.createSymbolicLink(at:symlink.folder,withDestinationURL:store.folder)
    check((try? symlink.index())==nil,"A profile link cannot redirect the Notes directory")
    let image=NSBitmapImageRep(cgImage:p.lastFrame!).representation(using:.png,properties:[:])!
    let pictures=["ref.png":image,"二.png":image,"photo-3.png":image]
    let body="![a](ref.png)\n![b](二.png)\n![c](photo-3.png)"
    let draft=NoteItem(title:"Same / name: . ",body:body,originFolder:"Examples",pictures:pictures)
    let a=try! store.create(draft)
    let b=try! store.create(draft)
    let out=try! store.export([a,b],to:root)
    let contents=try! FileManager.default.contentsOfDirectory(at:out,includingPropertiesForKeys:nil)
    check(a.id != b.id && contents.count==2 && a.matches("examples"),"Same titles and named origins survive export")
    for (i,folder) in contents.enumerated() {
      let files=try! FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)
      let source=files.first(where:{$0.pathExtension=="md"})!
      check((try! Data(contentsOf:source))==a.markdown && files.count==4,"Resource-aware Markdown export \(i)")
      for name in pictures.keys {
        check((try! Data(contentsOf:folder.appendingPathComponent(name)))==image,"Intact picture \(i) \(name)")
      }
    }
    check((try? store.create(NoteItem(pictures:["../outside.png":image])))==nil,"Attachment paths must be plain image filenames")
    let rendered=NoteMarkdown.render("# Heading\n[web](https://example.net) [disk](file:///tmp/demo) ![x](https://fixture.invalid/x.png)")
    var links=[String](),attachments=0
    rendered.enumerateAttributes(in:NSRange(location:0,length:rendered.length)) { attrs,_,_ in
      if let link=attrs[.link],let address=NoteMarkdown.link(link) {links.append(address.absoluteString)}
      if attrs[.attachment] != nil {attachments+=1}
    }
    check(links==["https://example.net"] && attachments==0,"Preview contains only an approved web link and no image attachments")
    let mixed=NSAttributedString(string:"Link",attributes:[.font:NSFont.boldSystemFont(ofSize:14),.link:"https://sample.invalid"])
    check(NoteMarkdown.source(mixed)=="[**Link**](https://sample.invalid)","Rich links retain their labels and emphasis")
    check(NoteMarkdown.source(NSAttributedString(string:"A\u{fffc}B"))=="A[Attachment omitted]B","Unsupported attachments have a visible omission marker")
    let board=NSPasteboard.withUniqueName()
    defer {board.releaseGlobally()}
    m.fixtureClipboard=board
    m.send("note")
    let editor=await noteEditor()
    board.clearContents()
    board.setString("Plain",forType:.string)
    board.setString("<b>Other</b>",forType:.html)
    editor.source.paste(nil)
    check(editor.source.string=="Plain" && editor.status.stringValue.contains("HTML styling"),"HTML paste explicitly reports loss of styling")
    board.clearContents()
    board.setString(md.absoluteString,forType:.fileURL)
    editor.source.paste(nil)
    check(editor.source.string=="Plain" && editor.status.stringValue.contains("unsupported"),"File paste cannot silently insert a path")
  }
}
