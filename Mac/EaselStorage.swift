import Foundation

struct BoardRecord:Codable,Equatable {
  var board:Easel
  var revision=1
  var changed=Date()
}

struct BoardDisk:Equatable {
  let root:URL
  let profile:Int
  let temporary:Bool
  private var fm:FileManager {.default}
  var folder:URL {root.appendingPathComponent("Easels",isDirectory:true).appendingPathComponent(profile==1 ? "Default":String(profile),isDirectory:true)}
  enum Problem:LocalizedError {
    case broken,stale,unsupported,missing
    var errorDescription:String? {
      switch self {
      case .broken:return "The Easel file and its backup could not be read."
      case .stale:return "The file changed. Reopen this Easel before editing again."
      case .unsupported:return "This Easel contains unavailable or invalid objects."
      case .missing:return "The Easel is missing from this profile."
      }
    }
  }
  func file(_ key:UUID,_ backup:Bool=false)->URL {
    folder.appendingPathComponent(key.uuidString+(backup ? ".json.bak":".json"))
  }
  func safe(_ url:URL)throws {
    if !url.isFileURL || (try? fm.destinationOfSymbolicLink(atPath:url.path)) != nil {throw Problem.broken}
  }
  func start()throws {
    guard profile>0,!temporary else {throw Problem.unsupported}
    for dir in [root,folder.deletingLastPathComponent(),folder] {
      try safe(dir)
      if !fm.fileExists(atPath:dir.path) {
        try fm.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
      }
    }
  }
  private func record(_ key:UUID,_ previous:Bool)throws->BoardRecord {
    let path=file(key,previous)
    try safe(path)
    let attrs=try path.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
    guard attrs.isRegularFile==true,let bytes=attrs.fileSize,bytes<=64*1024*1024 else {throw Problem.unsupported}
    let item=try JSONDecoder().decode(BoardRecord.self,from:Data(contentsOf:path))
    guard item.board.id==key,item.revision>0,item.revision<Int.max,item.board.valid(profile:profile) else {throw Problem.broken}
    return item
  }
  func read(_ key:UUID)throws->(BoardRecord,Bool) {
    try start()
    if let r=try? record(key,false) {return (r,false)}
    if let r=try? record(key,true) {return (r,true)}
    if !fm.fileExists(atPath:file(key).path) && !fm.fileExists(atPath:file(key,true).path) {throw Problem.missing}
    throw Problem.broken
  }
  func keys()throws->Set<UUID> {
    if temporary {return []}
    try start()
    var ids=Set<UUID>()
    for name in try fm.contentsOfDirectory(atPath:folder.path) {
      guard name.hasSuffix(".json") || name.hasSuffix(".json.bak"),let id=UUID(uuidString:String(name.prefix(36))) else {continue}
      ids.insert(id)
    }
    return ids
  }
  private func write(_ row:BoardRecord,_ backup:Bool=false)throws {
    let path=file(row.board.id,backup)
    try safe(path)
    let bytes=try JSONEncoder().encode(row)
    if bytes.count>64*1024*1024 {throw Problem.unsupported}
    try bytes.write(to:path,options:.atomic)
    try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:path.path)
  }
  func commit(_ row:BoardRecord,replacing prior:BoardRecord?)throws {
    guard row.board.valid(profile:profile) else {throw Problem.unsupported}
    if temporary {return}
    try start()
    if let prior {
      let (current,recovered)=try read(prior.board.id)
      guard current==prior,prior.board.id==row.board.id else {throw Problem.stale}
      if !recovered {try write(prior,true)}
    } else {
      let key=row.board.id
      guard !fm.fileExists(atPath:file(key).path),!fm.fileExists(atPath:file(key,true).path) else {throw Problem.stale}
    }
    try write(row)
  }
  // A library deletion only moves the document and its backup out of the
  // index. Image resources may have been pasted into another board.
  func retire(_ row:BoardRecord)throws {
    if temporary {return}
    let id=row.board.id
    guard (try read(id)).0==row else {throw Problem.stale}
    let dir=folder.appendingPathComponent(".Removed-"+UUID().uuidString,isDirectory:true)
    try fm.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    var moved=[(URL,URL)]()
    do {
      for path in [file(id,true),file(id)] where fm.fileExists(atPath:path.path) {
        try safe(path)
        let target=dir.appendingPathComponent(path.lastPathComponent)
        try fm.moveItem(at:path,to:target)
        moved.append((path,target))
      }
    } catch {
      for (a,b) in moved.reversed() {try? fm.moveItem(at:b,to:a)}
      throw error
    }
  }
}

final class BoardSession {
  static let updated=Notification.Name("Barc.BoardChanged")
  struct Step {
    let name:String,data:Easel,selection:Set<UUID>
  }
  let disk:BoardDisk
  var record:BoardRecord
  var recovered:Bool
  var deleted=false
  var previous=[Step](),next=[Step]()
  var board:Easel {record.board}
  var view=BoardViewpoint()
  init(_ file:BoardDisk,_ data:BoardRecord,_ recovery:Bool=false) {
    disk=file
    record=data
    recovered=recovery
  }
  @discardableResult func apply(_ data:Easel,named name:String,selection:Set<UUID>,in m:Store)->Bool {
    if board==data && !recovered {return true}
    let step=Step(name:name,data:board,selection:selection)
    guard persist(data,in:m) else {return false}
    previous.append(step)
    if previous.count>100 {previous.removeFirst(previous.count-100)}
    next.removeAll()
    return true
  }
  func replay(_ forward:Bool,selection:Set<UUID>,in m:Store)->Set<UUID>? {
    guard let step=forward ? next.last:previous.last else {return nil}
    let held=Step(name:step.name,data:board,selection:selection)
    guard persist(step.data,in:m) else {return nil}
    if forward {next.removeLast();previous.append(held)}
    else {previous.removeLast();next.append(held)}
    return step.selection
  }
  private func persist(_ data:Easel,in m:Store)->Bool {
    guard !deleted,data.id==board.id,m.state.space.profile==disk.profile else {return false}
    let updated=BoardRecord(board:data,revision:record.revision+1)
    do {try disk.commit(updated,replacing:record)}
    catch {m.notice=error.localizedDescription;return false}
    let rename=board.name != data.name
    record=updated
    recovered=false
    if rename {m.send("linkEasel",0,data.address,data.name,disk.profile)}
    NotificationCenter.default.post(name:Self.updated,object:self)
    return true
  }
}

final class BoardCollection {
  struct Key:Hashable {
    let profile:Int,id:UUID
  }
  var sessions=[Key:BoardSession]()
  var removed=[Int:Easel]()
  func create(_ board:Easel,on disk:BoardDisk)throws->BoardSession {
    let key=Key(profile:disk.profile,id:board.id)
    guard sessions[key]==nil else {throw BoardDisk.Problem.stale}
    let record=BoardRecord(board:board)
    try disk.commit(record,replacing:nil)
    let session=BoardSession(disk,record)
    sessions[key]=session
    return session
  }
  func open(_ id:UUID,on disk:BoardDisk)throws->BoardSession {
    let key=Key(profile:disk.profile,id:id)
    if let held=sessions[key],held.disk==disk,!held.deleted {return held}
    let (saved,recovered)=try disk.read(id)
    let session=BoardSession(disk,saved,recovered)
    sessions[key]=session
    return session
  }
  func list(_ disk:BoardDisk)throws->(sessions:[BoardSession],damaged:Int) {
    let all=try disk.keys().union(sessions.values.filter{$0.disk==disk && !$0.deleted}.map{$0.board.id})
    let rows=all.compactMap{try? open($0,on:disk)}.sorted{$0.record.changed>$1.record.changed}
    return (rows,all.count-rows.count)
  }
  func discard(_ session:BoardSession)throws {
    try session.disk.retire(session.record)
    removed[session.disk.profile]=session.board
    session.deleted=true
    sessions.removeValue(forKey:Key(profile:session.disk.profile,id:session.board.id))
    NotificationCenter.default.post(name:BoardSession.updated,object:session)
  }
}
