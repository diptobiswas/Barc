import Foundation

struct NoteItem:Codable,Equatable,Identifiable {
  var id=UUID()
  var title=""
  var body=""
  var changed=Date()
  var revision=1
  var originFolder:String?
  var pictures:[String:Data]?
  static let prefix="pinote:///"
  static let library=prefix+"library"
  static func identifier(_ value:String)->UUID? {
    guard value.hasPrefix(prefix),value.utf8.count==46 else {return nil}
    return UUID(uuidString:String(value.dropFirst(prefix.count)))
  }
  var address:String {Self.prefix+id.uuidString.lowercased()}
  var name:String {
    let plain=title.trimmingCharacters(in:.whitespacesAndNewlines)
    return plain.isEmpty ? "Untitled Note":plain
  }
  var markdown:Data {Data(("# "+name+"\n\n"+body).utf8)}
  var filename:String {
    let blocked=CharacterSet.controlCharacters.union(CharacterSet(charactersIn:"/\\:"))
    let clean=name.components(separatedBy:blocked).joined(separator:"-").trimmingCharacters(in:CharacterSet(charactersIn:" ."))
    return String((clean.isEmpty ? "Note":clean).prefix(40))+".md"
  }
  static func imageName(_ name:String)->Bool {
    let forbidden=CharacterSet.controlCharacters.union(CharacterSet(charactersIn:"/\\:"))
    return !name.isEmpty && !name.hasPrefix(".") && name.utf8.count<=200 && name.rangeOfCharacter(from:forbidden)==nil &&
      ["png","jpg","jpeg","heic","webp","gif","tiff","tif"].contains((name as NSString).pathExtension.lowercased())
  }
  func matches(_ search:String)->Bool {
    let term=search.trimmingCharacters(in:.whitespacesAndNewlines)
    return term.isEmpty || name.localizedCaseInsensitiveContains(term) || body.localizedCaseInsensitiveContains(term)
      || originFolder?.localizedStandardContains(term)==true
  }
}

// Notes are data files. Windows share a repository per profile, while every
// editor keeps the revision it actually opened. A stale save cannot overwrite
// newer work even if two edits arrived within a single clock tick.
struct NoteStore {
  enum Problem:LocalizedError {
    case unavailable,location,format,encoding,length,conflict
    var errorDescription:String? {
      switch self {
      case .unavailable:return "This note is unavailable in this profile."
      case .location:return "Choose a local folder without symbolic links."
      case .encoding:return "Use UTF-8 text without null characters."
      case .length:return "Import a text file smaller than 8 MB."
      case .format:return "Choose a Markdown or plain text file."
      case .conflict:return "Another window edited this note."
      }
    }
  }
  struct Record {let item:NoteItem,recovered:Bool}
  struct Index {
    var items=[NoteItem]()
    var damaged=0,recovered=0
    func summary(_ count:Int,term:String)->String {
      var text=count==0 ? (term.isEmpty ? "Create or import a note.":"No results") : "\(count) "+(count==1 ? "note":"notes")
      if damaged>0 {text+=" · \(damaged) unreadable"}
      if recovered>0 {text+=" · \(recovered) recovered from backup"}
      return text
    }
  }
  let root:URL
  let profile:Int
  var folder:URL {root.appendingPathComponent("Notes",isDirectory:true).appendingPathComponent(profile==1 ? "Default":"\(profile)",isDirectory:true)}
  var fm:FileManager {.default}
  func location(_ id:UUID,backup:Bool=false)->URL {
    folder.appendingPathComponent(id.uuidString+(backup ? ".json.bak":".json"))
  }
  private func prepare() throws {
    guard profile>0,root.isFileURL else {throw Problem.location}
    for dir in [root,folder.deletingLastPathComponent(),folder] {
      guard (try? fm.destinationOfSymbolicLink(atPath:dir.path))==nil else {throw Problem.location}
      var isDir:ObjCBool=false
      if fm.fileExists(atPath:dir.path,isDirectory:&isDir) {
        if !isDir.boolValue {throw Problem.location}
      } else {
        try fm.createDirectory(at:dir,withIntermediateDirectories:dir==root,attributes:[.posixPermissions:0o700])
      }
    }
  }
  private func read(_ id:UUID,backup:Bool)->NoteItem? {
    let u=location(id,backup:backup)
    guard let attrs=try? u.resourceValues(forKeys:[.isSymbolicLinkKey,.isRegularFileKey]),
      attrs.isSymbolicLink==false,attrs.isRegularFile==true,let data=try? Data(contentsOf:u),
      let item=try? JSONDecoder().decode(NoteItem.self,from:data),item.id==id,
      item.revision>0,item.revision<Int.max,item.pictures?.keys.allSatisfy(NoteItem.imageName) != false else {return nil}
    return item
  }
  private func decode(_ id:UUID)throws->Record {
    if let item=read(id,backup:false) {return Record(item:item,recovered:false)}
    if let item=read(id,backup:true) {return Record(item:item,recovered:true)}
    throw Problem.unavailable
  }
  func load(_ id:UUID)throws->Record {try prepare();return try decode(id)}
  func index() throws->Index {
    try prepare()
    let names=try fm.contentsOfDirectory(atPath:folder.path)
    var result=Index(),ids=Set<UUID>()
    for name in names where name.hasSuffix(".json") || name.hasSuffix(".json.bak") {
      guard let id=UUID(uuidString:String(name.prefix(36))),ids.insert(id).inserted else {continue}
      if let row=try? decode(id) {
        result.items.append(row.item)
        if row.recovered {result.recovered+=1}
      } else {result.damaged+=1}
    }
    result.items.sort {$0.changed==$1.changed ? $0.id.uuidString<$1.id.uuidString:$0.changed>$1.changed}
    return result
  }
  private func write(_ item:NoteItem,backup:Bool=false)throws {
    guard item.pictures?.keys.allSatisfy(NoteItem.imageName) != false else {throw Problem.location}
    let file=location(item.id,backup:backup)
    guard (try? fm.destinationOfSymbolicLink(atPath:file.path))==nil else {throw Problem.location}
    let data=try JSONEncoder().encode(item)
    try data.write(to:file,options:.atomic)
    try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
  }
  func create(_ draft:NoteItem=NoteItem())throws->NoteItem {
    try prepare()
    var item=draft
    item.id=UUID()
    item.changed=Date()
    item.revision=1
    try write(item)
    return item
  }
  func save(_ original:NoteItem,title:String,body:String)throws->NoteItem {
    let current=try load(original.id)
    guard current.item==original else {throw Problem.conflict}
    if !current.recovered && title.utf8.elementsEqual(original.title.utf8) && body.utf8.elementsEqual(original.body.utf8) {return original}
    var amended=original
    amended.title=title
    amended.body=body
    amended.changed=Date()
    amended.revision+=1
    if !current.recovered {try write(original,backup:true)}
    try write(amended)
    return amended
  }
  func preview(_ file:URL)throws->NoteItem {
    let ext=file.pathExtension.lowercased()
    guard file.isFileURL,["md","markdown","txt"].contains(ext) else {throw Problem.format}
    let meta=try file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
    guard meta.isRegularFile==true,meta.isSymbolicLink==false else {throw Problem.format}
    guard let size=meta.fileSize,size<8*1024*1024 else {throw Problem.length}
    let data=try Data(contentsOf:file)
    guard data.count<8*1024*1024,var source=String(data:data,encoding:.utf8),!source.contains("\0") else {throw Problem.encoding}
    if source.first=="\u{feff}" {source.removeFirst()}
    var title=file.deletingPathExtension().lastPathComponent
    if ext != "txt",source.hasPrefix("# "),let split=source.firstIndex(where:\.isNewline) {
      title=String(source[..<split].dropFirst(2))
      source=String(source[split...].dropFirst())
      if source.first?.isNewline==true {source.removeFirst()}
    }
    return NoteItem(title:title,body:source)
  }
  func export(_ notes:[NoteItem],to dir:URL)throws->URL {
    guard dir.isFileURL,(try? fm.destinationOfSymbolicLink(atPath:dir.path))==nil else {throw Problem.location}
    let target=dir.appendingPathComponent("Barc Notes "+UUID().uuidString.prefix(8),isDirectory:true)
    try fm.createDirectory(at:target,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    do {
      for item in notes {
        let stem=String(item.filename.dropLast(3).unicodeScalars.prefix(32))+" • "+item.id.uuidString
        var out=target
        if let images=item.pictures,!images.isEmpty {
          out=target.appendingPathComponent(stem,isDirectory:true)
          try fm.createDirectory(at:out,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
          for (name,data) in images {
            guard NoteItem.imageName(name) else {throw Problem.location}
            try data.write(to:out.appendingPathComponent(name),options:.withoutOverwriting)
          }
        }
        try item.markdown.write(to:out.appendingPathComponent(stem+".md"),options:.withoutOverwriting)
      }
      return target
    } catch {
      try? fm.removeItem(at:target)
      throw error
    }
  }
}
