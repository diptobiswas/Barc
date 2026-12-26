import Foundation
import CryptoKit

// Pi Workspace 1. Never follow a URL supplied by the file. The only possible
// outcomes are local IDs found in the current sidebar or a disabled row.
struct WindowLayout:Encodable {
  struct Record:Codable {
    var kind="regular"
    var spaceID:UUID?,spaceTitle:String?,profile:String?,tabID:UUID?,tabMatch:String?
  }
  let piWorkspaceFormat=1
  var windows:[Record]
  enum Problem:LocalizedError {
    case invalid,changed,empty,unavailable
    var errorDescription:String? {
      switch self {
      case .invalid:return "Choose a Pi or Barc workspace JSON file up to 1 MB with 1–128 windows."
      case .changed:return "The workspace or a matching tab changed. Preview it again before restoring."
      case .empty:return "There are no regular windows to save."
      case .unavailable:return "Open the original sidebar in a regular window to restore a layout."
      }
    }
  }
  static let maximum=1_048_576
  static func read(_ file:URL)throws->Data {
    let info=try file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
    guard file.isFileURL,info.isRegularFile==true,info.isSymbolicLink==false,
          (info.fileSize ?? Int.max)<=maximum else {throw Problem.invalid}
    let handle=try FileHandle(forReadingFrom:file)
    defer {try? handle.close()}
    return try handle.read(upToCount:maximum+1) ?? Data()
  }
  static func decode(_ data:Data)throws->Self {
    guard data.count<=maximum,
          let raw=try? JSONSerialization.jsonObject(with:data) as? Object,
          Set(raw.keys)==["piWorkspaceFormat","windows"],
          let version=raw["piWorkspaceFormat"] as? NSNumber,CFGetTypeID(version) != CFBooleanGetTypeID(),
          version.stringValue=="1",let rows=raw["windows"] as? [Object],(1...128).contains(rows.count)
    else {throw Problem.invalid}
    let keys:Set<String>=["kind","spaceID","spaceTitle","profile","tabID","tabMatch"]
    let records=rows.map { item -> Record in
      let kind=item["kind"] as? String ?? ""
      if ["incognito","private","blank"].contains(kind) {return Record(kind:kind)}
      guard kind=="regular",Set(item.keys).isSubset(of:keys),
            let bytes=try? JSONSerialization.data(withJSONObject:item),
            let record=try? JSONDecoder().decode(Record.self,from:bytes),
            (record.spaceTitle?.count ?? 0)<=1024,(record.profile?.count ?? 0)<=512,
            record.tabMatch.map({$0.utf8.count==64 && $0.allSatisfy(\.isHexDigit)}) != false
      else {return Record(kind:"unsupported")}
      return record
    }
    return WindowLayout(windows:records)
  }
  func encode()throws->Data {
    guard !windows.isEmpty else {throw Problem.empty}
    let writer=JSONEncoder()
    writer.outputFormatting=[.prettyPrinted,.sortedKeys]
    let bytes=try writer.encode(self)
    let checked=try Self.decode(bytes)
    guard checked.windows.allSatisfy({$0.kind=="regular"}) else {throw Problem.invalid}
    return bytes
  }
  static func code(_ tab:Tab)->String? {
    let url=tab.rank>0 && !tab.home.isEmpty ? tab.home:tab.url
    guard tab.kind=="page",!url.contains("\\"),let parts=URLComponents(string:url),
          let scheme=parts.scheme?.lowercased(),scheme=="https" || scheme=="http",
          parts.host?.isEmpty==false,parts.user==nil,parts.password==nil else {return nil}
    return SHA256.hash(data:Data(url.utf8)).map{String(format:"%02x",$0)}.joined()
  }
}

extension WindowLayout {
  struct Choice:Equatable {
    let status:String
    var space=0,tab=0
    let label:String
    var expected:RecordIdentity?
    var eligible:Bool {status=="ready" || status=="confirm"}
    var selected:Bool {status=="ready"}
  }
  struct RecordIdentity:Equatable {
    let space:String,tab:String,code:String,profile:String
  }
  private struct Input:Encodable {
    struct Line:Encodable {let kind,space,title,profile,tab,code:String}
    struct Page:Encodable {let tab,code:String}
    struct Place:Encodable {let space,title,profile:String;let pages:[Page]}
    let rows:[Line],places:[Place]
    struct Pick:Decodable {let status:String,place:Int,page:Int}
    func match()throws->[Pick] {
      let input=try JSONEncoder().encode(self)
      guard input.count<32*1024*1024 else {throw Problem.unavailable}
      var reply=Data(count:65536)
      let size=input.withUnsafeBytes { (inbuf:UnsafeRawBufferPointer) in
        reply.withUnsafeMutableBytes { (out:UnsafeMutableRawBufferPointer) in
          barc_window_plan(inbuf.bindMemory(to:UInt8.self).baseAddress,inbuf.count,
                           out.bindMemory(to:UInt8.self).baseAddress,out.count)
        }
      }
      guard size>0,size<=reply.count,
            let result=try? JSONDecoder().decode([Pick].self,from:reply.prefix(Int(size))),result.count==rows.count
      else {throw Problem.invalid}
      return result
    }
  }
  static func eligible(_ m:Store)->Bool {!m.isolatedList && !m.stopped && !m.isPrivate && !m.localFiles}
  static func profile(_ space:Space,in m:Store)->String? {space.profile==1 ? nil:m.state.profileName(space.profile)}
  static func record(_ m:Store)->Record? {
    guard eligible(m) else {return nil}
    let space=m.state.space
    let current=m.scriptTabs(in:space.id).first{$0.id==space.active}
    return Record(spaceID:UUID(uuidString:m.scriptNames.name("space-\(space.id)",in:m)),spaceTitle:space.name,
                  profile:profile(space,in:m),tabID:current.flatMap{UUID(uuidString:m.scriptNames.name("tab-\($0.id)",in:m))},
                  tabMatch:current.flatMap(code))
  }
  @MainActor static func capture(_ desktop:Desktop)->Self {
    Self(windows:desktop.scriptModels.compactMap(record))
  }
}

extension WindowLayout {
  func preview(_ m:Store)throws->[Choice] {
    guard Self.eligible(m) else {throw Problem.unavailable}
    let rows=windows.map{record in
      Input.Line(kind:record.kind,space:record.spaceID?.uuidString ?? "",title:record.spaceTitle ?? "",
                 profile:record.profile ?? "",tab:record.tabID?.uuidString ?? "",code:record.tabMatch ?? "")
    }
    let spaces=m.state.spaces
    let pages=spaces.map{m.scriptTabs(in:$0.id)}
    let places=spaces.enumerated().map{offset,space in
      let choices=pages[offset].map{
        Input.Page(tab:m.scriptNames.name("tab-\($0.id)",in:m),code:Self.code($0) ?? "")
      }
      return Input.Place(space:m.scriptNames.name("space-\(space.id)",in:m),title:space.name,
                         profile:Self.profile(space,in:m) ?? "",pages:choices)
    }
    let picks=try Input(rows:rows,places:places).match()
    return try picks.enumerated().map { index,pick in
      let label=rows[index].title.isEmpty ? "Unnamed Space":rows[index].title
      let why=["excludedPrivate":"Private window excluded","excludedBlank":"Blank Window excluded",
               "missingSpace":"\(label) · Space or profile unavailable","ambiguousSpace":"\(label) · Multiple Spaces match",
               "unsupported":"Unsupported window record"]
      if let reason=why[pick.status] {return Choice(status:pick.status,label:reason)}
      let p=pick.place-1,t=pick.page-1
      guard places.indices.contains(p) else {throw Problem.invalid}
      let key=places[p]
      let prefix=key.title+" · "+(key.profile.isEmpty ? "Default":key.profile)
      if pick.status=="missingTab" {return Choice(status:pick.status,label:prefix+" · Tab unavailable")}
      if pick.status=="ambiguousTab" {return Choice(status:pick.status,label:prefix+" · Multiple tabs match")}
      guard pick.status=="ready" || pick.status=="confirm",
            t == -1 || pages[p].indices.contains(t) else {throw Problem.invalid}
      let tab=t<0 ? nil:pages[p][t]
      let name=tab.map{$0.name.isEmpty ? "Untitled tab":$0.name} ?? "No selected tab"
      let identity=RecordIdentity(space:key.space,tab:t<0 ? "":key.pages[t].tab,
                                  code:t<0 ? "":key.pages[t].code,profile:key.profile)
      return Choice(status:pick.status,space:spaces[p].id,tab:tab?.id ?? 0,
                    label:prefix+" · "+name+(pick.status=="confirm" ? " · Confirm match":""),
                    expected:identity)
    }
  }
}

@MainActor struct ReviewedLayout {
  let data:Data
  let file:WindowLayout
  let choices:[WindowLayout.Choice]
  init(_ bytes:Data,in source:Store)throws {
    data=bytes
    file=try WindowLayout.decode(data)
    choices=try file.preview(source)
  }
  func open(selected:Set<Int>,verify bytes:Data,in source:Store)throws->[Store] {
    guard bytes==data,try file.preview(source)==choices else {throw WindowLayout.Problem.changed}
    var result=[Store]()
    for index in choices.indices where selected.contains(index) {
      let choice=choices[index]
      guard choice.eligible,source.state.spaces.contains(where:{$0.id==choice.space}),
            choice.tab==0 || source.scriptTabs(in:choice.space).contains(where:{$0.id==choice.tab}) else {continue}
      let model=Desktop.shared.newWindow(from:source,targetSpace:choice.space,selection:choice.tab)
      if model.state.current==choice.space && model.state.space.active==choice.tab {result.append(model)}
    }
    return result
  }
}

extension Workspace {
  mutating func selectLayout(space:Int,tab:Int) {
    guard let index=spaces.firstIndex(where:{$0.id==space}) else {return}
    if tab>0 {
      guard let hit=self.tab(tab),hit.space==space || hit.rank==2 && profile(hit)==spaces[index].profile else {return}
    }
    var selection=self
    selection.current=space
    selection.spaces[index].active=tab
    self=keepSelection(selection)
  }
}
