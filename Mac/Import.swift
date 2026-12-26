import SwiftUI

struct Imported: Codable, Identifiable {
  let space: String, folder: String, rank: Int, title: String, url: String
  var spaceKey = "", profile = "", group = "", favicon = ""
  var key: String { spaceKey.isEmpty ? space : spaceKey }
  var vertical = false, focus = false
  var folders: [String] = [], weight = 1000, icon = "", itemID = "", archived = 0
  var palette: SpacePalette?
  var emptySpace: Bool? = nil
  var id = UUID()
  var included = true
  enum CodingKeys: String, CodingKey {
    case space, folder, rank, title, url, favicon, spaceKey, profile, group, vertical, focus, folders, weight, icon, itemID, archived, palette, emptySpace
  }
  static func read(_ source: Data) -> [Imported] {
    guard !source.isEmpty, source.count < 16_000_000 else { return [] }
    if source.first == 123
      || String(decoding: source.prefix(32), as: UTF8.self).trimmingCharacters(
        in: .whitespacesAndNewlines
      ).hasPrefix("{")
    {
      var result = Data(count: 32 * 1024 * 1024)
      let n = source.withUnsafeBytes { (a: UnsafeRawBufferPointer) in
        result.withUnsafeMutableBytes { (b: UnsafeMutableRawBufferPointer) in
          barc_import(
            a.bindMemory(to: UInt8.self).baseAddress, a.count,
            b.bindMemory(to: UInt8.self).baseAddress, b.count)
        }
      }
      if n > 0, n <= result.count,
        let list = try? JSONDecoder().decode([Imported].self, from: result.prefix(Int(n)))
      {
        return SpacePalette.decorate(list,from:source)
      }
      return []
    }
    return ImportReader.bookmarks(source)
  }
}
extension Store {
  var importSpaces: [Imported] {
    var seen = Set<String>()
    return importList.filter { seen.insert($0.key).inserted }
  }
  func startImport() {
    guard !isolatedList, !isPrivate else {
      notice = "Import from a regular window."
      return
    }
    importing = ImportPlan()
    importList = []
    importName = ""
    pane = .importing
  }
  func chooseImport(preview: Bool = true, directory: Bool = false) {
    let picker = NSOpenPanel()
    picker.canChooseDirectories = directory
    picker.canChooseFiles = !directory
    picker.allowsMultipleSelection = false
    picker.message = directory ?
      "Choose one exported profile folder. Barc looks for its sidebar, bookmarks, history and settings. Passwords stay out." :
      "Choose a sidebar JSON, Markdown, bookmarks HTML, plist or exported SQLite file."
    guard picker.runModal() == .OK, let url = picker.url else { return }
    let ticket = UUID()
    importTicket = ticket
    importBusy = true
    DispatchQueue.global(qos:.userInitiated).async { [weak self] in
      let plan = ImportReader.read(url)
      DispatchQueue.main.async {
        guard let self, self.importTicket == ticket else { return }
        self.importBusy = false
        self.preparePreview(plan, name:url.lastPathComponent, preview:preview)
      }
    }
  }
  func preparePreview(_ plan: ImportPlan, name: String, preview: Bool = true) {
    let rows = plan.rows.filter { ImportReader.web($0.url) != nil }
    guard let first = rows.first else {
      notice = "No supported web links in this export."
      return
    }
    var incoming = plan
    incoming.rows = []
    incoming.step = .spaces
    incoming.selected = first.key
    importing = incoming
    importName = name
    importList = rows
    if preview { pane = .importing }
  }
  func selectImport(_ all: Bool, pinsOnly: Bool = false) {
    let first = importSpaces.first?.key
    var list = importList
    for i in list.indices {
      let item = list[i]
      list[i].included = pinsOnly ? (item.key == first && item.rank > 0 && item.archived == 0) : all
    }
    importList = list
    importing.includeHistory = !pinsOnly && all && !importing.history.isEmpty && family.archive != nil
    importing.includeSettings = !pinsOnly && all && importing.supportsSettings
    importing.includePicks = !pinsOnly && all && !importing.details.picks.isEmpty
  }
  @discardableResult func reviewImport() -> Bool {
    guard !importBusy, importList.contains(where:\.included), importing.step == .spaces else { return false }
    importing.step = .review
    return true
  }
  func cancelImport() {
    importTicket = UUID()
    importList.removeAll()
    importing = ImportPlan()
    importBusy = false
  }
  func commitImport() {
    let rows = importList.filter(\.included)
    guard !importBusy, !rows.isEmpty else { return }
    let profiles = Set(rows.map(\.profile))
    let changes = importing.migration(selected:profiles)
    let sources = importing.history.filter { profiles.contains($0.profile) }
    guard importing.includeHistory, let file = family.archive, !sources.isEmpty else {
      applyImport(rows:rows, changes:changes)
      return
    }
    let ticket = UUID()
    let original = state.space.profile
    importTicket = ticket
    importBusy = true
    importing.step = .progress
    DispatchQueue.global(qos:.userInitiated).async { [weak self] in
      let files = try? HistoryFiles.build(sources,workspace:file)
      DispatchQueue.main.async {
        guard let self, self.importTicket == ticket, self.family.archive == file,
          self.state.space.profile == original, self.family.members.contains(self)
        else {
          HistoryFiles.remove(files ?? [],file)
          if let self, self.importTicket == ticket { self.cancelImport() }
          return
        }
        self.importBusy = false
        guard let files else {
          self.importing.step = .spaces
          self.notice = "Couldn't read that history. Nothing was imported."
          return
        }
        var options = changes
        options.catalogs = files
        self.applyImport(rows:rows,changes:options)
      }
    }
  }
}

struct SiteIcon: View {
  let favicon: String?
  var symbol = "globe"
  var size: CGFloat = 16
  var body: some View {
    if let favicon, !favicon.isEmpty, favicon.count < 16384, let data = Data(base64Encoded:favicon),
       data.starts(with:[137,80,78,71]), let image = NSImage(data:data) {
      Image(nsImage:image).resizable().interpolation(.high).frame(width:size,height:size)
    } else { Image(systemName:symbol) }
  }
}
struct SpaceIcon: View {
  var icon: String
  var body: some View {
    if icon == "shapes" { Image(systemName:"square.on.circle.fill") }
    else if NSImage(systemSymbolName:icon,accessibilityDescription:nil) != nil { Image(systemName:icon) }
    else { Text(String(icon.prefix(1))) }
  }
}
