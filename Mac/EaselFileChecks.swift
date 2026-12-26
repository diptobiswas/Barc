import AppKit
import UniformTypeIdentifiers

extension Checks {
  func exerciseBoardfiles() async {
    let pb=NSPasteboard.withUniqueName()
    defer {pb.releaseGlobally()}
    m.fixtureClipboard=pb
    let disk=m.easelDisk,collection=m.family.boards
    let foreign=try! String(contentsOf:folder.appendingPathComponent("pi-input.txt"),encoding:.utf8)
    let reference=try! JSONDecoder().decode(BoardArchive.self,from:BoardArchive.read(folder.appendingPathComponent("pi-archive.json")))
    let first=try! reference.easels[0].prepare(profile:disk.profile)
    check(first.board.id != reference.easels[0].easel.id && first.board.items.map(\.kind)==[.text,.link,.ellipse],
          "Import Pi v1 backup as a fresh document in z order")
    check(first.board.items.first?.text=="Café" && first.board.items.first?.font == .serif &&
      first.board.items.first?.shade == .purple && first.board.items.first?.fixed==true && first.board.chill,
      "Pi backup retains Unicode, fixed width, palette and font")
    let count=m.state.tabs.count
    m.submit(foreign)
    guard let offer=m.boardOffer,let draft=offer.incoming else {check(false,"Decode real Pi share link");return}
    check(draft.board.items.map(\.frame)==first.board.items.map(\.frame) && draft.board.items.map(\.kind)==[.text,.link,.ellipse] &&
          draft.board.titleStyle == .wide && draft.board.chill,"Pi-written raw link parses before confirmation")
    check((try! disk.keys()).isEmpty && m.state.tabs.count==count && m.active?.id==p.tabID,"Unconfirmed link creates no file or tab")
    await wait(100)
    capture("easel-incoming")
    m.answerBoard(offer,accept:false)
    m.answerBoard(offer,accept:true)
    check((try! disk.keys()).isEmpty && m.boardOffer==nil,"Cancelled offer cannot be replayed")
    let body=foreign.dropFirst(BoardShare.prefix.count)
    for prefix in ["cra-easel:","cra-easel://","barc-easel:"] {
      check(BoardShare.decode(prefix+body,profile:disk.profile)?.board.items.count==3,"Read \(prefix) share addresses")
    }
    let routed=Desktop.shared.routeExternal(URL(string:"barc-easel:"+body)!)
    check(routed===m && m.boardOffer?.incoming?.board.items.count==3 && (try! disk.keys()).isEmpty,
          "External Barc Easel URL requires review before installation")
    m.dismiss()
    let scenario=try! JSONDecoder().decode([String].self,from:Data(contentsOf:folder.appendingPathComponent("pi-share.json")))
    _=Desktop.shared.routeExternal(URL(string:scenario[0])!)
    guard let referenceOffer=m.boardOffer,let imported=referenceOffer.incoming else {check(false,"Read Pi's share fixture");return}
    check(imported.board.items.count==5 && imported.board.title=="Scenario Board" && imported.assets.count==2 &&
      imported.board.items.allSatisfy{!$0.url.contains("javascript:")},"Pi share scenario keeps five valid objects and discards the unsafe URL")
    m.dismiss()
    _=Desktop.shared.routeExternal(URL(string:scenario[1])!)
    check(m.boardOffer==nil && (try! disk.keys()).isEmpty,"Incomplete Pi fixture never prompts or writes")
    m.notice=""
    _=await eval(p,"""
      const anchor=document.createElement('a');
      anchor.href=\(string(scenario[0]));anchor.textContent='Add board';
      anchor.style.cssText='position:fixed;left:8px;top:10px;display:block;width:210px;height:50px;z-index:99999;background:#ffc';
      document.body.appendChild(anchor);
      anchor.dispatchEvent(new MouseEvent('click',{bubbles:true,cancelable:true}));
      """)
    await wait(120)
    check(m.boardOffer==nil && m.state.tabs.count==count,"Script-generated click cannot present an Easel")
    click(p,45,31)
    await until("A real page click requests review of five objects") {self.m.boardOffer?.incoming?.board.items.count==5}
    check(m.page===p && m.state.tabs.count==count,"Review does not navigate to the sharing host")
    m.answerBoard(m.boardOffer!,accept:true)
    let importedView=await boardCanvas()
    m.offerBoardLink(importedView.session)
    let reissued=m.boardOffer
    check(reissued?.reduced==false && reissued?.link?.hasPrefix(BoardShare.prefix)==true &&
          BoardShare.decode(reissued!.link!,profile:disk.profile)?.board.items.count==5,"Re-share all five Pi objects with full pictures")
    m.dismiss()
    m.send("choose",p.tabID)
    m.removeBoard(importedView.session)
    for bad in ["cra-easel:broken",BoardShare.prefix+String(repeating:"A",count:400001),"barc-easel:////"] {
      m.submit(bad)
      check(m.boardOffer==nil && m.state.tabs.count==count && !m.notice.isEmpty,"Malformed links stay out of the web engine")
      m.notice=""
    }
    m.submit(foreign)
    m.answerBoard(m.boardOffer!,accept:true)
    let canvas=await boardCanvas()
    let session=canvas.session
    check(session.board.id != draft.board.id && session.board.items.count==3 && canvas.playback==nil && m.pages[canvas.tabID]==nil,
        "Confirm imports a fresh board with static cards")
    guard let bitmap=BoardPrint.raster(Easel(title:"Fixture"),in:m,limit:256),
          let bytes=NSBitmapImageRep(cgImage:bitmap).representation(using:.png,properties:[:]) else {check(false,"Create fixture");return}
    check(canvas.pasteImage(bytes,at:CGPoint(x:120,y:402)),"Accept a valid PNG")
    await until("Local PNG write finished") {canvas.board.items.count==4}
    let file=canvas.board.items[3].image!
    let content=try! BoardArchive.read(file.location(m)!)
    canvas.alter("Add Reference Objects") {data in
      data.items[3].alt="Image description <a href=x> & <script>"
      data.thumbnail=data.items[3].id
      data.items[1].text="<i>Label</i>"
      data.items[1].space=m.state.current
      data.items.append(BoardObject(kind:.capture,frame:CGRect(x:460,y:402,width:260,height:142),text:"Page",
        image:file,url:"https://example.test/?secret",space:m.state.current,area:CGRect(x:30,y:40,width:118,height:99),
        scroll:CGPoint(x:4,y:230),viewport:CGSize(width:1140,height:680)))
      data.items.append(BoardObject(kind:.arrow,frame:CGRect(x:70,y:304,width:67,height:38),
        points:[CGPoint(x:70,y:342),CGPoint(x:137,y:304)]))
      data.items.append(BoardObject(kind:.freehand,frame:CGRect(x:328,y:60,width:18,height:54),
        points:[CGPoint(x:328,y:60),CGPoint(x:346,y:88),CGPoint(x:328,y:114)]))
      data.items.append(BoardObject(kind:.rectangle,frame:CGRect(x:254,y:580,width:240,height:124),shade:.lightBlue,outline:true))
    }
    let data=canvas.board
    check(data.items.count==8 && data.valid(profile:disk.profile),"Fixture covers all eight Pi object kinds")
    let thumbnail=await m.family.boardThumbnails.draw(session,in:m)
    check(thumbnail?.width==bitmap.width,"Custom thumbnail uses the selected picture")
    let prior=try! disk.keys()
    m.offerBoardLink(session)
    guard let outgoing=m.boardOffer,let shared=outgoing.link else {check(false,"Create share link");return}
    check(pb.string(forType:.string)==nil && shared.utf8.count<=400000,"No clipboard write until explicit confirmation")
    m.answerBoard(outgoing,accept:true)
    check(pb.string(forType:.string)==shared && (try! disk.keys())==prior,"Copy link uses the chosen pasteboard only")
    try! shared.write(to:folder.appendingPathComponent("barc-output.txt"),atomically:true,encoding:.utf8)
    let portable=BoardShare.decode(shared,profile:disk.profile)!
    check(portable.assets.count==1 && portable.board.items.count==8 && portable.board.items.allSatisfy{$0.space==nil},
          "Link stores each picture once and omits local Space IDs")
    check(portable.board.items[4].scroll==nil && portable.board.items[4].area==nil,"Shared capture loses private live viewport metadata")
    let backup=try! BoardPrint.content(data,in:m,type:.json)
    try! backup.write(to:folder.appendingPathComponent("barc-output.json"))
    let copy=try! JSONDecoder().decode(BoardArchive.self,from:backup)
    let page=copy.easels[0]
    check(page.pictures.count==1 && page.pictures[file.name]==content,"Original image bytes are preserved")
    let decoded=try! page.prepare(profile:disk.profile)
    check(decoded.board.id != data.id && decoded.board.items.map(\.id)==data.items.map(\.id) && decoded.board.items.map(\.frame)==data.items.map(\.frame),
          "Restore regenerates only document identity and image paths")
    check(decoded.board.items[3].image != file && decoded.board.items[4].image==decoded.board.items[3].image &&
          decoded.board.items[4].area==data.items[4].area && decoded.board.items[4].scroll==data.items[4].scroll,
          "Frozen capture and shared image keep geometry without reusing a path")
    check(decoded.board.items[1].space==nil && decoded.board.items[1].needsSource==true,"Local source requirement survives without the private Space ID")
    let loaded=try! decoded.save(in:m)
    check(loaded.board.items[3].image?.image(m)?.width==bitmap.width && (try! disk.read(loaded.board.id)).0.board==decoded.board,
          "Restored document and picture re-open from their new files")
    var broken=page
    broken.pictures.removeAll()
    check((try? broken.prepare(profile:disk.profile))==nil,"Missing pictures cannot leave an incomplete restore")
    broken=page
    broken.pictures[file.name]=Data("not a picture".utf8)
    check((try? broken.prepare(profile:disk.profile))==nil,"Reject invalid raster bytes")
    broken=page
    broken.easel.items?[0].frame.width = -1
    check((try? broken.prepare(profile:disk.profile))==nil,"Reject negative sizes before writing")
    broken=page
    broken.easel.items?[0].kind = .image(file:"../outside")
    broken.pictures["../outside"]=content
    check((try? broken.prepare(profile:disk.profile))==nil,"Archive filenames cannot traverse directories")
    let png=try! BoardPrint.content(data,in:m,type:.png)
    let pdf=try! BoardPrint.content(data,in:m,type:.pdf)
    let dimensions=NSBitmapImageRep(data:png)
    check((dimensions?.pixelsWide ?? 0)>700 && (dimensions?.pixelsHigh ?? 0)>650 && NSImage(data:pdf) != nil,
          "Static rendering exports a full PNG and readable PDF")
    try! png.write(to:folder.appendingPathComponent("easel-printed.png"))
    var second=data
    second.id=UUID()
    second.items[3].image=CaptureFile(name:CaptureFile.name(),profile:disk.profile,shelf:.easel)
    let report=try! BoardPrint.offline([data,second],in:m,folder:folder,editable:true)
    func read(_ name:String)->String {try! String(contentsOf:report.url.appendingPathComponent(name),encoding:.utf8)}
    let index=read("index.html"),html=read("easel-1.html")
    check(index.contains("easel-1.html") && index.contains("easel-2.html") && report.warnings==1 &&
          index.contains("Editable backup omitted") && !FileManager.default.fileExists(atPath:report.url.appendingPathComponent("easel-2.json").path),
          "Offline index disambiguates titles and warns about missing pictures")
    check(!html.contains("<script>") && !html.contains("https://") && html.contains("&lt;i&gt;") && html.contains("Image description &lt;a"),
          "Offline labels and alt text are escaped without leaking source addresses")
    let view=try! BoardPrint.offline([data],in:m,folder:folder,editable:false)
    check((try! FileManager.default.contentsOfDirectory(atPath:view.url.path)).sorted()==["easel-1.html","easel-1.png","index.html"],
          "View-only export leaves out editable archives")
    let extra=try! collection.create(Easel(title:"Revision 1"),on:disk)
    var changed=extra.board
    changed.title="Revision 2"
    check(extra.apply(changed,named:"Rename",selection:[],in:m),"Second revision saves")
    let old=extra.record
    let foreignSession=try! BoardCollection().open(changed.id,on:disk)
    changed.title="Revision 3"
    check(foreignSession.apply(changed,named:"Rename",selection:[],in:m),"Independent writer advances the file")
    changed.title="Stale title"
    check(!extra.apply(changed,named:"Rename",selection:[],in:m) && extra.record==old,"Stale writers leave newer files intact")
    try! Data("truncated".utf8).write(to:disk.file(changed.id))
    let recovered=try! BoardCollection().open(changed.id,on:disk)
    check(recovered.recovered && recovered.board.title=="Revision 2","Recover previous revision when primary is damaged")
    changed.title="Fixed"
    check(recovered.apply(changed,named:"Repair",selection:[],in:m) && (try! disk.read(changed.id)).0.board.title=="Fixed",
          "Saving a recovered file repairs primary without losing the last good backup")
    try! Data("truncated".utf8).write(to:disk.file(changed.id))
    try! Data("truncated".utf8).write(to:disk.file(changed.id,true))
    check((try! BoardCollection().list(disk)).damaged==1 && (try? BoardCollection().open(changed.id,on:disk))==nil,
          "Unreadable document and backup do not turn into an empty Easel")
    let blank=Store(privateMode:true,persist:false)
    let temp=try! blank.family.boards.create(Easel(title:"Transient"),on:blank.easelDisk)
    check(temp.disk.temporary && (try! blank.family.boards.list(blank.easelDisk)).sessions.count==1 &&
          !FileManager.default.fileExists(atPath:temp.disk.file(temp.board.id).path),"Private Easels use a memory-only collection")
    blank.stop()
  }
}
