import AppKit
import CryptoKit

extension PageJourney {
  // Only the committed top-level entry and up to six visits to either side
  // go to disk. Blood validates the addresses again before replay.
  func persistent(at address:String)->Self? {
    guard (2...100).contains(entries.count),entries.count%2==0,index>=0,index<entries.count/2,
          entries[2*index]==address,left.isFinite,top.isFinite,abs(left)<1e9,abs(top)<1e9 else {return nil}
    let low=max(0,index-6),high=min(entries.count/2,index+7)
    var result=self
    result.index-=low
    result.entries=Array(entries[(low*2)..<(high*2)])
    if result.top<100 {result.top=0}
    for offset in stride(from:0,to:result.entries.count,by:2) {
      let raw=result.entries[offset]
      guard raw.utf8.count<=16384,!raw.contains("\\"),
            result.entries[offset+1].utf8.count<=3600,
            let parts=URLComponents(string:raw),parts.host?.isEmpty==false,
            parts.user==nil,parts.password==nil,parts.scheme=="https" || parts.scheme=="http" else {return nil}
    }
    return result
  }
}

struct SavedPosition:Codable {
  let space,tab:Int
  let sidebar:Bool
  let frame:CGRect
  init(_ m:Store) {
    space=m.state.current
    tab=m.state.space.active
    sidebar=m.state.sidebar
    frame=m.window?.frame ?? .zero
  }
  func valid(in state:Workspace)->Bool {
    guard let place=state.spaces.first(where:{$0.id==space}) else {return false}
    if tab==0 {return true}
    guard let item=state.tab(tab) else {return false}
    return item.space==space || item.rank==2 && state.profile(item)==place.profile
  }
  func place(_ w:NSWindow) {
    let size=frame.size
    guard [size.width,size.height,frame.origin.x,frame.origin.y].allSatisfy(\.isFinite),
          size.width>=w.minSize.width,size.height>=w.minSize.height,
          size.width<=16384,size.height<=16384,
          NSScreen.screens.contains(where:{$0.visibleFrame.intersection(frame).width>=180 &&
            $0.visibleFrame.intersection(frame).height>=80}) else {return}
    w.setFrame(frame,display:false)
  }
}

final class SessionHistory {
  struct Visit:Codable {let tab:Int,profile:Int,history:PageJourney}
  struct Saved:Codable {
    let schema:Int,workspace:Data,windows:[SavedPosition],visits:[Visit]
  }
  private let limit=16*1024*1024
  private(set) var positions=[SavedPosition]()
  private(set) var finished=false
  private func location(_ source:URL)->URL {source.deletingPathExtension().appendingPathExtension("resume")}
  private func mark(_ workspace:Data)->Data {Data(SHA256.hash(data:workspace))}

  // The file is expendable. A failed write or a backup of only the sidebar
  // cannot attach a different session to a new tab reusing the same number.
  func read(_ url:URL,workspace:Data,model:Workspace,cache:RestCache) {
    let file=location(url)
    guard let info=try? file.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey]),
          info.isRegularFile==true,info.isSymbolicLink==false,(info.fileSize ?? Int.max)<=limit,
          let raw=try? Data(contentsOf:file),let saved=try? JSONDecoder().decode(Saved.self,from:raw),
          saved.schema==1,saved.workspace==mark(workspace) else {return}
    let all=Dictionary(uniqueKeysWithValues:model.tabs.map{($0.id,$0)})
    for row in saved.visits {
      guard let tab=all[row.tab],tab.kind=="page",row.profile==model.profile(tab),
            let history=row.history.persistent(at:tab.url) else {continue}
      cache.put(history,tab:row.tab,profile:row.profile)
    }
    positions=saved.windows.prefix(128).filter{$0.valid(in:model)}
  }

  func save(_ url:URL,workspace:Data,source:Store,quitting:Bool)throws {
    guard !finished,!source.isPrivate,!source.isolatedList,!source.localFiles else {return}
    let family=source.family
    let list=family.regular.filter{!$0.stopped && $0.window != nil && $0 !== source}.sorted{$0.born<$1.born}
    let windows=([source].filter{!$0.stopped && $0.window != nil}+list).prefix(128).map(SavedPosition.init)
    let model=source.state
    var rows=[Visit]()
    let ordinary=model.tabs.filter{$0.archived==0 && $0.kind=="page"}.sorted{$0.touched>$1.touched}
    let archived=model.tabs.filter{$0.archived>0 && $0.kind=="page"}.sorted{
      ($0.archived,$0.closeOrder ?? 0)>($1.archived,$1.closeOrder ?? 0)
    }.prefix(25)
    var capacity=limit/2
    for t in ordinary+archived {
      let profile=model.profile(t)
      let record=source.pages[t.id]?.sessionJourney ?? source.rest.session(t,profile:profile)
      guard let safe=record?.persistent(at:t.url) else {continue}
      let cost=safe.entries.reduce(256){$0+$1.utf8.count}
      if cost>capacity {continue}
      capacity-=cost
      rows.append(Visit(tab:t.id,profile:profile,history:safe))
    }
    let file=location(url)
    let record=Saved(schema:1,workspace:mark(workspace),windows:windows,visits:rows)
    let data=try JSONEncoder().encode(record)
    guard data.count<=limit else {throw WindowLayout.Problem.unavailable}
    try data.write(to:file,options:.atomic)
    try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
    if quitting {finished=true}
  }
}

extension Desktop {
  func restoreWindows(_ m:Store) {
    let saved=m.family.sessionHistory.positions
    guard let main=m.window,let first=saved.first else {return}
    first.place(main)
    guard m.state.flag("restoreWindows",true) else {return}
    for row in saved.dropFirst() where row.valid(in:m.state) {
      let other=newWindow(from:m,targetSpace:row.space,selection:row.tab)
      if row.sidebar != other.state.sidebar {other.send("sidebar")}
      if let window=other.window {row.place(window)}
    }
    m.family.distribute(to:m)
    if !fixture && saved.count>1 {main.makeKeyAndOrderFront(nil)}
  }
  func saveAtQuit() {
    // Stop can be called in any order. Freeze everything before a window
    // detaches its pages and leaves the shared regular workspace.
    for m in models.values where !m.stopped {m.flushNotes()}
    for m in models.values where m.file != nil && !m.stopped {m.persist(quitting:true)}
  }
}
