import AppKit

private struct FolderCase:Decodable {
  struct Child:Decodable {let title:String,url:String}
  struct Group:Decodable {let title:String,area:String,children:[Child]}
  struct Key:Decodable {let text:String,code:UInt16,flags:UInt}
  struct Settings:Decodable {let tabHeight:Int?,tabTextSize:Int?}
  let panels:[Group],today:[Child],keys:[Key],settings:Settings
}

extension Checks {
  func exerciseFolders() async {
    let data=try! Data(contentsOf:folder.appendingPathComponent("folder-input.json"))
    let cases=try! JSONDecoder().decode([String:FolderCase].self,from:data)
    let test=cases["pi-folder-filter"]!
    let loose=test.today.first!
    m.send("tabSize",0,"","",test.settings.tabHeight!,peer:test.settings.tabTextSize!)
    m.send("open",0,loose.url)
    let looseTab=m.active!.id
    await until("Pi’s loose Today tab is active") {self.m.page?.loading==false && self.m.page?.lastFrame != nil}
    func install(_ item:FolderCase.Group)->Int {
      m.send("newFolder",0,item.title,item.area)
      let id=m.state.serial
      for child in item.children {
        m.send("background",0,child.url,child.title)
        m.send("fileTab",m.state.serial,"","",id)
      }
      m.folderFold.insert(id)
      return id
    }
    let ids=test.panels.map(install)
    let project=ids[0],reading=ids[1]
    check(m.state.children(0).map{$0.today==true}==[false,true] &&
          m.state.contents(project).allSatisfy{$0.rank==1} && m.state.contents(reading).allSatisfy{$0.rank==0},
          "Project is pinned and Reading stays in Today")
    check(m.state.contents(project).allSatisfy{m.pages[$0.id]==nil},"Closed folder contents start unloaded")
    let rect=CGRect(x:8,y:128,width:310,height:32)
    m.previewFolder(project,frame:rect)
    await wait(85)
    m.exitFolder(project)
    await wait(400)
    check(m.folderSearch==nil,"Moving off the closed folder during the hover delay cancels it")
    m.previewFolder(project,frame:rect)
    await until("Folder preview opens after the delay") {self.m.folderSearch?.id==project}
    guard let search=m.folderSearch else {return}
    let before=search.filtered.map(\.label)
    check(search.height==143 && search.index==0,"Two rows measure 143 points with the first selected")
    func key(_ symbol:String,_ code:UInt16,_ flags:UInt=0) {
      let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:NSEvent.ModifierFlags(rawValue:flags),
        timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,
        characters:symbol,charactersIgnoringModifiers:symbol,isARepeat:false,keyCode:code)!
      window.sendEvent(event)
    }
    key("\u{f700}",126)
    check(search.index==1,"Up from the start selects the final row")
    key("\u{f701}",125)
    check(search.index==0,"Down wraps forward")
    search.query="mock Fixture"
    check(search.filtered.map(\.label)==["Fixture mock"],"Words match in either order")
    search.query=""
    for k in test.keys.dropLast() {key(k.text,k.code,k.flags)}
    let after=search.filtered.map(\.label)
    let same=m.active?.id==looseTab
    check(after==["Fixture mock"] && same && search.height==143,"Typing the exact filter preserves the live page and preview height")
    await wait(200)
    capture("folder-search")
    let last=test.keys.last!
    key(last.text,last.code,last.flags)
    await until("Return opens the filtered tab") {
      self.m.page?.loading==false && self.m.page?.lastFrame != nil && self.m.active?.url.hasSuffix("?n=mock")==true
    }
    check(m.folderSearch==nil && m.folderFold.contains(project) && m.active?.folderID==project,
          "The panel closes while the chosen child stays visible beneath a closed header")
    let target=await eval(m.page!,"'folder-target='+location.search") as? String ?? ""
    let response:Object=["before":before,"filtered":after,"index":search.index,"target":target,"same":same,
                         "folder":m.active?.folder ?? "","closed":m.folderSearch==nil]
    try! JSONSerialization.data(withJSONObject:response).write(to:folder.appendingPathComponent("folder-result.json"))
    await wait(180)
    capture("folder-target")
    m.previewFolder(reading,frame:rect)
    await until("An adjacent Today group can take over the preview") {self.m.folderSearch?.id==reading}
    key("\u{1b}",53)
    check(m.folderSearch==nil && m.active?.folderID==project,"Escape dismisses without navigating")
    m.send("folderCards",0,"","",1)
    m.previewFolder(reading,frame:rect)
    await until("Card mode adds a New Tab row") {self.m.folderSearch?.count==3}
    key("\u{f700}",126)
    key("\r",36)
    check(m.pane == .command && m.newTabFolder==reading,"The last row opens a Command Bar scoped to Reading")
    let added=loose.url.replacingOccurrences(of:"n=loose",with:"n=added")
    m.submit(added)
    await until("A new live tab opens in the requested Today folder") {
      self.m.page?.loading==false && self.m.active?.url==added && self.m.active?.folderID==reading && self.m.active?.rank==0
    }
    m.send("folderCards",0,"","",0)
    for count in [4,11] {
      let input=cases["pi-folder-\(count)"]!
      for set in input.panels {
        let id=install(set)
        check(m.state.contents(id).count==set.children.count,"Imported \(set.children.count) folder items from Pi’s \(count)-row scenario")
        m.toggleFolder(id)
        check(!m.folderFold.contains(id) && barc_folder_duration(false,false)==200,"Opening \(set.title) uses 200 ms")
        await wait(230)
        m.toggleFolder(id)
        check(m.folderFold.contains(id) && barc_folder_duration(true,false)==250,"Closing \(set.title) uses 250 ms")
        await wait(270)
        let search=FolderSearch(m.state.folderList.first{$0.id==id}!,model:m,anchor:rect)
        check(search.height==min(320,53+CGFloat(45*set.children.count)),"The \(set.title) card uses 45-point rows and caps at 320 points")
      }
    }
    check(FolderBranch.motion(folded:false,reduced:true)==nil && FolderBranch.motion(folded:true,reduced:true)==nil,
          "Both row and icon transitions respect Reduce Motion")
  }
}
