import Foundation
import SQLite3

/// Separate immutable catalogs keep imported history out of the workspace
/// transitions. A workspace names a catalog only after it is completely built.
struct HistorySource {
  enum Format { case urls, places, safari }
  let file: URL
  let profile: String
  let format: Format
  var query: String {
    switch format {
    case .urls:
      return "SELECT url, title, visit_count, typed_count, last_visit_time/1000000-11644473600 FROM urls WHERE hidden=0"
    case .places:
      return "SELECT url, title, visit_count, typed, last_visit_date/1000000 FROM moz_places WHERE hidden=0"
    case .safari:
      return """
        SELECT i.url, v.title, i.visit_count, 0, MAX(v.visit_time)+978307200
        FROM history_items AS i JOIN history_visits AS v ON v.history_item=i.id GROUP BY i.id
        """
    }
  }
}
struct HistoryHit {
  let url: String, title: String
  let count: Int, typed: Int, at: Int
}

private final class DB {
  enum Issue: Error { case open, statement, step, size }
  let db: OpaquePointer
  init(_ url: URL, writing: Bool = false) throws {
    var handle: OpaquePointer?
    let options = writing ? SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE :
      SQLITE_OPEN_READONLY | SQLITE_OPEN_URI
    // Foundation shortens /private/tmp to /tmp. SQLite correctly rejects
    // that symlink with NOFOLLOW, so use the physical parent and retain the
    // final component exactly as selected.
    guard let actual = realpath(url.deletingLastPathComponent().path, nil) else { throw Issue.open }
    defer { free(actual) }
    let path = URL(fileURLWithPath:String(cString:actual),isDirectory:true).appendingPathComponent(url.lastPathComponent)
    let name = writing ? path.path : path.absoluteString + "?mode=ro&immutable=1"
    guard sqlite3_open_v2(name, &handle, options | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_NOFOLLOW, nil)
      == SQLITE_OK, let handle else {
      sqlite3_close(handle)
      throw Issue.open
    }
    db = handle
    sqlite3_limit(db, SQLITE_LIMIT_LENGTH, 1_048_576)
    sqlite3_limit(db, SQLITE_LIMIT_ATTACHED, 0)
    try execute("PRAGMA trusted_schema=OFF")
    if !writing { try execute("PRAGMA query_only=ON") }
  }
  deinit { sqlite3_close_v2(db) }
  func execute(_ statement: String) throws {
    guard sqlite3_exec(db, statement, nil, nil, nil) == SQLITE_OK else { throw Issue.statement }
  }
  func prepare(_ sql: String) throws -> OpaquePointer {
    var query: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK, let query else {
      throw Issue.statement
    }
    return query
  }
  static func bind(_ s: String, _ stmt: OpaquePointer, _ slot: Int32) throws {
    guard !s.utf8.contains(0),
      sqlite3_bind_text(stmt, slot, s, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK
    else { throw Issue.size }
  }
  static func read(_ stmt: OpaquePointer, _ slot: Int32) -> String {
    guard let bytes = sqlite3_column_text(stmt, slot) else { return "" }
    return String(decoding: UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(stmt,slot))), as: UTF8.self)
  }
}

enum HistoryFiles {
  static func directory(_ workspace: URL) -> URL {
    workspace.deletingLastPathComponent().appendingPathComponent("History", isDirectory: true)
  }
  static func file(_ catalog: HistoryCatalog, workspace: URL) -> URL? {
    guard let id = UUID(uuidString: catalog.name) else { return nil }
    return directory(workspace).appendingPathComponent(id.uuidString + ".sqlite")
  }
  static func remove(_ items: [HistoryCatalog], _ workspace: URL?) {
    guard let workspace else { return }
    for record in items {
      if let path = file(record, workspace: workspace) { try? FileManager.default.removeItem(at: path) }
    }
  }
  static func build(_ sources: [HistorySource], workspace: URL) throws -> [HistoryCatalog] {
    var indices = [HistoryCatalog]()
    let fm = FileManager.default
    let folder = directory(workspace)
    try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions:0o700])
    guard (try folder.resourceValues(forKeys: [.isSymbolicLinkKey])).isSymbolicLink != true else { throw DB.Issue.open }
    do {
      for source in sources {
        var entry = HistoryCatalog(key: source.profile, name: UUID().uuidString, count: 0)
        guard let target = file(entry,workspace:workspace) else { throw DB.Issue.open }
        try Data().write(to: target, options: .withoutOverwriting)
        do {
          try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:target.path)
          entry.count = try fill(source, target:target)
          if entry.count == 0 { try fm.removeItem(at:target) }
          else { indices.append(entry) }
        } catch {
          try? fm.removeItem(at:target)
          throw error
        }
      }
      return indices
    } catch {
      remove(indices,workspace)
      throw error
    }
  }
  private static func fill(_ source: HistorySource, target: URL) throws -> Int {
    let input = try DB(source.file), output = try DB(target, writing:true)
    let query = try input.prepare(source.query)
    defer { sqlite3_finalize(query) }
    try output.execute("""
      PRAGMA journal_mode=MEMORY;
      BEGIN;
      CREATE TABLE pages(url TEXT PRIMARY KEY, title TEXT, visits INTEGER, typed INTEGER, stamp INTEGER, host TEXT COLLATE NOCASE) WITHOUT ROWID;
      """)
    let save = try output.prepare("INSERT OR REPLACE INTO pages VALUES(?,?,?,?,?,?)")
    defer { sqlite3_finalize(save) }
    let started = Date()
    var count = 0, processed = 0
    while true {
      let status = sqlite3_step(query)
      if status == SQLITE_DONE { break }
      guard status == SQLITE_ROW else { throw DB.Issue.step }
      processed += 1
      if processed % 4096 == 0 && (Date().timeIntervalSince(started) > 180 || Task.isCancelled) {
        throw DB.Issue.size
      }
      let url = DB.read(query,0)
      guard let host = ImportReader.web(url)?.host else { continue }
      let title = String(DB.read(query,1).prefix(2048))
      sqlite3_reset(save)
      try DB.bind(url,save,1)
      try DB.bind(title.isEmpty ? host : title,save,2)
      for slot in 2...4 {
        sqlite3_bind_int64(save, Int32(slot+1), max(0, sqlite3_column_int64(query, Int32(slot))))
      }
      try DB.bind(host.hasPrefix("www.") ? String(host.dropFirst(4)) : host,save,6)
      guard sqlite3_step(save) == SQLITE_DONE else { throw DB.Issue.step }
    }
    try output.execute("""
      CREATE INDEX byhost ON pages(host,typed DESC,visits DESC);
      CREATE INDEX bydate ON pages(stamp DESC);
      CREATE INDEX bytitle ON pages(title COLLATE NOCASE);
      COMMIT;
      """)
    let n = try output.prepare("SELECT COUNT(*) FROM pages")
    defer { sqlite3_finalize(n) }
    if sqlite3_step(n) == SQLITE_ROW { count = Int(sqlite3_column_int64(n,0)) }
    return count
  }
  static func search(_ catalogs: [HistoryCatalog], workspace: URL?, text: String,
                     limit: Int, autocomplete: Bool = false) -> [HistoryHit] {
    guard let workspace, limit > 0 else { return [] }
    let term = text.lowercased().trimmingCharacters(in:.whitespacesAndNewlines)
    let escaped = term.replacingOccurrences(of:"!", with:"!!").replacingOccurrences(of:"%",with:"!%")
      .replacingOccurrences(of:"_",with:"!_")
    let filter = autocomplete ? "(host LIKE ?1 ESCAPE '!' OR title LIKE ?1 ESCAPE '!')"
      : "(title LIKE ?1 ESCAPE '!' OR url LIKE ?1 ESCAPE '!')"
    let sort = autocomplete ? "typed DESC,visits DESC,stamp DESC" : "stamp DESC,visits DESC"
    let pattern = (autocomplete ? "" : "%") + escaped + "%"
    let sql = "SELECT url,title,visits,typed,stamp FROM pages" +
      (term.isEmpty ? "" : " WHERE " + filter) + " ORDER BY " + sort + " LIMIT ?2"
    var rows = [HistoryHit](), seen = Set<String>()
    for catalog in catalogs {
      guard let path = file(catalog,workspace:workspace), let db = try? DB(path),
        let stmt = try? db.prepare(sql) else { continue }
      defer { sqlite3_finalize(stmt); withExtendedLifetime(db) {} }
      if !term.isEmpty { try? DB.bind(pattern,stmt,1) }
      sqlite3_bind_int64(stmt,2,Int64(limit))
      while sqlite3_step(stmt) == SQLITE_ROW {
        let address = DB.read(stmt,0)
        guard ImportReader.web(address) != nil, seen.insert(address).inserted else { continue }
        rows.append(HistoryHit(url:address,title:DB.read(stmt,1),count:Int(sqlite3_column_int64(stmt,2)),
          typed:Int(sqlite3_column_int64(stmt,3)),at:Int(sqlite3_column_int64(stmt,4))))
      }
    }
    rows.sort { autocomplete ? ($0.typed,$0.count,$0.at) > ($1.typed,$1.count,$1.at) :
      ($0.at,$0.count) > ($1.at,$1.count) }
    return Array(rows.prefix(limit))
  }
}

extension Store {
  func catalogs(_ profile: Int) -> [HistoryCatalog] {
    (state.settings?.catalogs ?? []).filter { $0.profile == profile }
  }
  func importedHistory(_ q: String, limit: Int = 100, autocomplete: Bool = false) -> [HistoryHit] {
    let sources = catalogs(state.space.profile)
    if sources.isEmpty { return [] }
    return HistoryFiles.search(sources, workspace:family.archive,text:q,limit:limit,autocomplete:autocomplete)
  }
}

extension HistoryFiles {
  static func firefox(_ url: URL) -> [Imported] {
    guard let input = try? DB(url),
          let query = try? input.prepare("""
            SELECT b.id, b.parent, b.type, COALESCE(b.title,p.title,''), p.url
            FROM moz_bookmarks b LEFT JOIN moz_places p ON p.id=b.fk
            WHERE b.type IN (1,2) ORDER BY b.parent,b.position,b.id
            """) else { return [] }
    defer { sqlite3_finalize(query); withExtendedLifetime(input) {} }
    var groups = [Int:(Int,String)](), pages = [(Int,String,String)]()
    while sqlite3_step(query) == SQLITE_ROW {
      let id = Int(sqlite3_column_int64(query,0)), parent = Int(sqlite3_column_int64(query,1))
      let title = DB.read(query,3)
      if sqlite3_column_int(query,2) == 2 { groups[id] = (parent,title) }
      else if let url = ImportReader.web(DB.read(query,4)) {
        pages.append((parent,title,url.absoluteString))
      }
    }
    return pages.map { parent,name,url in
      var i = parent, path = [String](), seen = Set<Int>()
      while let g = groups[i], seen.count < 64 && seen.insert(i).inserted {
        if !g.1.isEmpty && g.0 != 0 { path.insert(g.1,at:0) }
        i = g.0
      }
      return Imported(space:"Firefox",folder:path.last ?? "",rank:1,title:name,url:url,folders:path)
    }
  }
}
