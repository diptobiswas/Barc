import AppKit
import CryptoKit
import ImageIO

enum ImportStep { case source, spaces, review, progress }
struct ImportPlan {
  var step: ImportStep = .source
  var details = Migration()
  var history = [HistorySource]()
  var includeHistory = false
  var includeSettings = false
  var includePicks = false
  var selected = ""
  var expanded = Set<String>()
  var source = ""
  var rows = [Imported]()
  var warning = ""
  var supportsSettings: Bool {
    details.width != 0 || details.routing || !details.flags.isEmpty || !details.sites.isEmpty
  }
  func migration(selected: Set<String>) -> Migration {
    var options = includeSettings ? details : Migration()
    options.labels = details.labels.filter { selected.contains($0.key) }
    options.picks = includePicks ? details.picks.filter { selected.contains($0.key) } : []
    options.sites = options.sites.filter { selected.contains($0.key) }
    return options
  }
}

extension Dictionary where Key == String, Value == Any {
  func mapAt(_ keys: String...) -> Object {
    keys.reduce(self) { dictionary, key in dictionary[key] as? Object ?? [:] }
  }
  func arrayAt(_ key: String) -> [Object] {
    (self[key] as? [Any])?.compactMap { $0 as? Object } ?? []
  }
  func textAt(_ key: String) -> String { self[key] as? String ?? "" }
  func boolAt(_ key: String) -> Bool? {
    guard let n = self[key] as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
    return n.boolValue
  }
  func arcDate(_ key: String) -> Int {
    guard let n = self[key] as? Double, n.isFinite, n >= -978307199, n < 9e10 else { return 1 }
    return Int(n + 978307200)
  }
}

struct ImportReader {
  let root: URL
  init(_ root: URL) { self.root = root.resolvingSymlinksInPath().standardizedFileURL }
  static func web(_ s: String) -> URL? {
    guard s.utf8.count <= 16_384, !s.unicodeScalars.contains(where: { $0.value < 32 }),
      let u = URL(string:s), let scheme = u.scheme?.lowercased(), ["http","https"].contains(scheme),
      !(u.host ?? "").isEmpty, u.password == nil, u.user == nil else { return nil }
    return u
  }
  // Only read individual, named, regular export files below the chosen root.
  // Do not follow a symlink supplied in place of a profile or browser export.
  func file(_ path: String, limit: Int = 16_000_000) -> URL? {
    let parts = path.split(separator:"/",omittingEmptySubsequences:false)
    guard !parts.contains("..") && !parts.contains(".") && !parts.contains("") else { return nil }
    var pointer = root
    for part in parts {
      pointer.appendPathComponent(String(part))
      guard let value = try? pointer.resourceValues(forKeys:[.isSymbolicLinkKey]),
        value.isSymbolicLink == false else { return nil }
    }
    guard let size = try? pointer.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey]),
      size.isRegularFile == true, let count = size.fileSize, count > 0, count <= limit else { return nil }
    return pointer
  }
  func bytes(_ path: String, limit: Int = 16_000_000) -> Data? {
    guard let url = file(path,limit:limit) else { return nil }
    let fd = open(url.path,O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
    guard fd >= 0 else { return nil }
    let handle = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
    defer { try? handle.close() }
    guard let data = try? handle.read(upToCount:limit + 1), data.count <= limit else { return nil }
    return data
  }
  func json(_ name: String) -> Object {
    guard let data = bytes(name) else { return [:] }
    return (try? JSONSerialization.jsonObject(with:data)) as? Object ?? [:]
  }
  func propertyList(_ name: String) -> Object {
    guard let data = bytes(name) else { return [:] }
    return (try? PropertyListSerialization.propertyList(from:data,format:nil)) as? Object ?? [:]
  }
  func arcIcon(_ id: String, archived: Bool) -> String {
    guard !id.isEmpty else { return "" }
    // Existing Arc cache filenames use an MD5 of the public item id.
    let name = Insecure.MD5.hash(data:Data(id.utf8)).map { String(format:"%02x",$0) }.joined()
    let directory = archived ? "ArchiveItemsFaviconCache" : "SidebarItemsFaviconCache"
    guard let icon = bytes(directory + "/" + name,limit:131072), icon.starts(with:[137,80,78,71,13,10,26,10]),
      let source = CGImageSourceCreateWithData(icon as CFData,nil),
      let p = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [String:Any],
      let w = p[kCGImagePropertyPixelWidth as String] as? Int, w <= 512,
      let h = p[kCGImagePropertyPixelHeight as String] as? Int, h <= 512,
      let thumb = CGImageSourceCreateThumbnailAtIndex(source,0,[
        kCGImageSourceCreateThumbnailFromImageAlways:true,
        kCGImageSourceThumbnailMaxPixelSize:32
      ] as CFDictionary)
    else { return "" }
    return NSBitmapImageRep(cgImage:thumb).representation(using:.png,properties:[:])?.base64EncodedString() ?? ""
  }
  func arc(_ data: Data) -> ImportPlan {
    var plan = ImportPlan(source:"Arc",rows:Imported.read(data))
    let space = Dictionary(plan.rows.map { ($0.key,$0) },uniquingKeysWith:{ a,_ in a })
    let profiles = Set(plan.rows.map(\.profile))
    for record in json("StorableArchiveItems.json").arrayAt("items") {
      let item = record.mapAt("sidebarItem"), tab = item.mapAt("data","tab")
      let key = record.mapAt("source","space").textAt("_0")
      guard let url = Self.web(tab.textAt("savedURL")), let dest = space[key] else { continue }
      let name = item.textAt("title")
      plan.rows.append(Imported(space:dest.space,folder:"",rank:0,
        title:name.isEmpty ? tab.textAt("savedTitle") : name,url:url.absoluteString,
        spaceKey:key,profile:dest.profile,icon:dest.icon,itemID:item.textAt("id"),
        archived:record.arcDate("archivedAt"),palette:dest.palette))
    }
    var iconBudget = 2_000_000
    for i in plan.rows.indices {
      if iconBudget <= 0 { break }
      let row = plan.rows[i]
      let icon = arcIcon(row.itemID,archived:row.archived > 0)
      plan.rows[i].favicon = icon
      iconBudget -= icon.utf8.count
    }
    let window = json("StorableWindows.json").mapAt("sidebarViewPreferences")
    if let width = window["sidebarWidth"] as? Double, width.isFinite && width > 0 {
      plan.details.width = Int(min(500,max(164,width.rounded())))
    }
    readRoutes(&plan)
    readArcPreferences(&plan)
    readArcPicks(&plan)
    let labels = json("User Data/Local State").mapAt("profile","info_cache")
    for profile in profiles.sorted() {
      let directory = profile.isEmpty ? "Default" : profile
      guard !directory.contains("/"), ![".",".."].contains(directory) else { continue }
      let label = labels.mapAt(directory).textAt("name")
      if !label.isEmpty { plan.details.labels.append(ProfileName(key:profile,name:label)) }
      if let database = file("User Data/\(directory)/History",limit:2_000_000_000) {
        plan.history.append(HistorySource(file:database,profile:profile,format:.urls))
      }
    }
    return plan
  }
  private func readRoutes(_ plan: inout ImportPlan) {
    let input = json("StorableLinkRouting.json")
    func route(_ d: Object) -> LinkRoute? {
      let small = d["littleArc"] != nil
      let target = d.mapAt(small ? "littleArc" : "space","_0")
      let space = target.mapAt("space").textAt("_0")
      guard !space.isEmpty || target["mostRecent"] != nil else { return nil }
      return LinkRoute(little:small,key:space)
    }
    guard let fallback = route(input.mapAt("defaultDestination")) else { return }
    plan.details.routing = true
    plan.details.fallback = fallback
    for rule in input.arrayAt("rules") {
      let parts = rule.arrayAt("sourceComponents")
      guard parts.count == 1, let part = parts.first,
        var item = route(rule.mapAt("destination")) else { continue }
      let condition = part.mapAt("componentType","urlMatch")
      let type = condition.mapAt("_0")
      if type["matches"] != nil { item.style = "equals" }
      else if type["contains"] == nil { continue }
      item.pattern = condition.textAt("_1")
      if !item.pattern.isEmpty { plan.details.routes.append(item) }
    }
  }
  private func readArcPreferences(_ plan: inout ImportPlan) {
    let p = propertyList("company.thebrowser.Browser.plist")
    for (name,key) in [("peek","modalEnabled"),("shiftPeek","shiftClickModalEntryPointEnabled"),
                       ("littleLinks","optionCommandClickLittleArcEntryPointEnabled"),
                       ("tidy","tidyTabsEnabled"),("renameDownloads","renameDownloadsEnabled"),
                       ("renamePins","renamePinnedTabsEnabled"),("previews","hoverCardsEnabled"),
                       ("ask","askOnPageEnabled"),("instantLinks","instantLinksEnabled"),
                       ("warnQuit","shouldWarnBeforeQuitting")] {
      var value = p.boolAt(key)
      if value == nil && name == "shiftPeek" {
        value = p.boolAt("disableShiftClickToOpenLinksInModal").map { !$0 }
      }
      if let value { plan.details.flags.append(Preference(name:name,value:value)) }
    }
    for (site,item) in p.mapAt("domainToProfilePreferences") {
      guard let key = item as? String, let host = LinkRoute.host(site) else { continue }
      plan.details.sites.append(SiteChoice(host:host,key:key=="Default" ? "" : key))
    }
  }
  private func readArcPicks(_ plan: inout ImportPlan) {
    let records = json("StorableCommandBarAdditionalRanking.json").arrayAt("dataByProfile")
    for i in stride(from:0,to:records.count-1,by:2) {
      let key = records[i].mapAt("custom","_0").textAt("directoryBasename")
      for (query,pick) in records[i+1].mapAt("queriesToSelectedArchetype") {
        guard let p = pick as? Object else { continue }
        let kind = p.mapAt("archetype"), details = kind.mapAt("associatedValues","associatedValue0")
        let tab = kind.textAt("type") == "tab"
        guard tab || ["chromiumHistory","chromiumNavigateWhatYouTyped"].contains(details.textAt("type")),
          let url = Self.web(details.textAt("url")), !query.isEmpty else { continue }
        plan.details.picks.append(Pick(query:query,url:url.absoluteString,title:details.textAt("title"),
          tab:tab,at:p.arcDate("selectedAt"),key:key))
      }
    }
    plan.details.picks.sort { $0.at < $1.at }
  }
}
