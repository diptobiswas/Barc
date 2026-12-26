import Foundation

extension ImportReader {
  static func entityText(_ source: String) -> String {
    let regex = try! NSRegularExpression(pattern: #"&(#x[0-9a-fA-F]{1,6}|#[0-9]{1,7}|amp|lt|gt|quot|apos|nbsp);"#)
    let text = NSMutableString(string:source)
    let named = ["amp":"&","lt":"<","gt":">","quot":"\"","apos":"'","nbsp":" "]
    for m in regex.matches(in:source,range:NSRange(location:0,length:text.length)).reversed() {
      let key = text.substring(with:m.range(at:1))
      if let value = named[key] { text.replaceCharacters(in:m.range,with:value) }
      else if let code = UInt32(key.dropFirst(key.hasPrefix("#x") ? 2 : 1),radix:key.hasPrefix("#x") ? 16 : 10),
              let scalar = UnicodeScalar(code), code > 31 {
        text.replaceCharacters(in:m.range,with:String(scalar))
      }
    }
    return text as String
  }
  static func bookmarks(_ data: Data) -> [Imported] {
    let raw = String(decoding:data,as:UTF8.self)
    let ns = raw as NSString
    let regex = try! NSRegularExpression(pattern:
      #"(?is)<h3\b([^>]*)>(.*?)</h3\s*>|<dl\b[^>]*>|</dl\s*>|<a\b[^>]*?\bhref\s*=\s*["'](https?://[^"']+)["'][^>]*>(.*?)</a\s*>"#)
    var stack = [String](), waiting = "", rows = [Imported]()
    func strip(_ s:String) -> String {
      entityText(s.replacingOccurrences(of:#"<[^>]+>"#,with:"",options:.regularExpression))
        .trimmingCharacters(in:.whitespacesAndNewlines)
    }
    for hit in regex.matches(in:raw,range:NSRange(location:0,length:ns.length)) {
      if hit.range(at:1).location != NSNotFound {
        let attrs = ns.substring(with:hit.range(at:1)).lowercased()
        waiting = attrs.contains("personal_toolbar_folder") && attrs.contains("true") ? "" :
          strip(ns.substring(with:hit.range(at:2)))
      } else if hit.range(at:3).location != NSNotFound {
        guard let u = web(entityText(ns.substring(with:hit.range(at:3)))) else { continue }
        let name = strip(ns.substring(with:hit.range(at:4)))
        let path = stack.filter { !$0.isEmpty }
        rows.append(Imported(space:"Imported",folder:path.last ?? "",rank:1,
          title:name.isEmpty ? (u.host ?? "") : name,url:u.absoluteString,folders:path))
      } else if ns.substring(with:hit.range).hasPrefix("</") { _ = stack.popLast() }
      else if stack.count < 64 { stack.append(waiting); waiting = "" }
    }
    if !rows.isEmpty { return rows }

    let pattern = try! NSRegularExpression(pattern:#"\[([^\]\n]+)\]\((https?://[^)\s]+)\)"#)
    var path = [(Int,String)](), space = "Imported"
    for part in raw.split(whereSeparator:\.isNewline) {
      let line = part.trimmingCharacters(in:.whitespaces)
      let depth = line.prefix { $0 == "#" }.count
      if depth > 0 && depth <= 6 && line.dropFirst(depth).first == " " {
        let title = String(line.dropFirst(depth+1)).trimmingCharacters(in:.whitespaces)
        if depth == 1 { space = title.isEmpty ? "Imported" : title; path = [] }
        else {
          path.removeAll { $0.0 >= depth }
          if !title.isEmpty { path.append((depth,title)) }
        }
      }
      if line.hasPrefix("- "),let url=web(String(line.dropFirst(2)).trimmingCharacters(in:.whitespaces)) {
        let trail=path.map(\.1)
        let favorite=trail==["Favorites"]
        rows.append(Imported(space:space,folder:favorite ? "":trail.last ?? "",rank:favorite ? 2:1,
          title:url.host ?? "",url:url.absoluteString,folders:favorite ? []:trail))
        continue
      }
      let text = line as NSString
      for m in pattern.matches(in:line,range:NSRange(location:0,length:text.length)) {
        guard let u = web(text.substring(with:m.range(at:2))) else { continue }
        rows.append(Imported(space:space,folder:path.last?.1 ?? "",rank:1,
          title:text.substring(with:m.range(at:1)),url:u.absoluteString,folders:path.map(\.1)))
      }
    }
    return rows
  }

  static func tree(_ root: Object, space: String, profile: String = "") -> [Imported] {
    var result = [Imported]()
    func walk(_ parent: Object, path: [String]) {
      if path.count >= 64 { return }
      let children = parent.arrayAt("children") + parent.arrayAt("Children")
      for child in children {
        var name = child.textAt("name")
        if name.isEmpty { name = child.textAt("Title") }
        if name.isEmpty { name = child.mapAt("URIDictionary").textAt("title") }
        let raw = child.textAt("url").isEmpty ? child.textAt("URLString") : child.textAt("url")
        if let url = web(raw) {
          result.append(Imported(space:space,folder:path.last ?? "",rank:1,title:name,
            url:url.absoluteString,profile:profile,folders:path))
        } else {
          let label = ["BookmarksBar","BookmarksMenu"].contains(name) ? "" : name
          walk(child,path:label.isEmpty ? path : path+[label])
        }
      }
    }
    if !root.mapAt("roots").isEmpty {
      for (id,value) in root.mapAt("roots").sorted(by:{ $0.key < $1.key }) {
        guard let item = value as? Object else { continue }
        let name = item.textAt("name")
        walk(item,path:id=="bookmark_bar" || name.isEmpty ? [] : [name])
      }
    } else { walk(root,path:[]) }
    return result
  }

  func dia(_ source: Object, companions: Bool = true) -> ImportPlan {
    var result = ImportPlan(source:"Dia")
    let name = "Dia"
    for container in source.arrayAt("containers") {
      let kind = container.mapAt("id","container")
      let favorite = kind["favorites"] != nil
      let rank = favorite ? 2 : (kind["window"] == nil ? 1 : 0)
      for tab in container.arrayAt("tabs") {
        let items = tab.arrayAt("contents").compactMap { part -> Imported? in
          let details = part.mapAt("variant","webContent","_0")
          guard let url = Self.web(details.textAt("url")) else { return nil }
          return Imported(space:name,folder:"",rank:rank,title:details.textAt("title"),url:url.absoluteString)
        }
        let group = items.count > 1 ? UUID().uuidString : ""
        result.rows += items.map { item in var v = item; v.group = group; return v }
      }
    }
    guard companions else { return result }
    for c in json("StorableAutoArchive.json").arrayAt("containers") {
      for a in c.arrayAt("archivedTabs") {
        let t = a.mapAt("tab")
        guard let u = Self.web(t.textAt("url")) else { continue }
        result.rows.append(Imported(space:name,folder:"",rank:0,title:t.textAt("title"),
          url:u.absoluteString,archived:a.arcDate("archivedAt")))
      }
    }
    let location = "User Data/Profile 1/"
    result.rows += Self.tree(json(location+"Bookmarks"),space:name)
    if let database = file(location+"History",limit:2_000_000_000) {
      result.history = [HistorySource(file:database,profile:"",format:.urls)]
    }
    if file(location+"tabs.db",limit:2_000_000_000) != nil {
      result.warning = "Only exported tabs, bookmarks and archives are available. Encrypted data stays with Dia."
    }
    return result
  }
  static func read(_ url: URL) -> ImportPlan {
    let isDir = (try? url.resourceValues(forKeys:[.isDirectoryKey]))?.isDirectory == true
    let source = ImportReader(isDir ? url : url.deletingLastPathComponent())
    if isDir {
      if let data = source.bytes("StorableSidebar.json") { return source.arc(data) }
      let dia = source.json("StorableProfileContainers.json")
      if !dia.isEmpty { return source.dia(dia) }
      var result = ImportPlan(source:"Bookmarks")
      if let p = source.file("places.sqlite",limit:2_000_000_000) {
        result.source = "Firefox"
        result.rows = HistoryFiles.firefox(p)
        result.history = [HistorySource(file:p,profile:"",format:.places)]
      } else if source.file("Bookmarks.plist") != nil {
        result.source = "Safari"
        result.rows = tree(source.propertyList("Bookmarks.plist"),space:"Safari")
        if let p = source.file("History.db",limit:2_000_000_000) {
          result.history = [HistorySource(file:p,profile:"",format:.safari)]
        }
      } else {
        result.rows = tree(source.json("Bookmarks"),space:"Imported")
        if let p = source.file("History",limit:2_000_000_000) {
          result.history = [HistorySource(file:p,profile:"",format:.urls)]
        }
      }
      return result
    }
    guard let data = source.bytes(url.lastPathComponent) else { return ImportPlan() }
    if url.pathExtension.lowercased() == "plist" {
      return ImportPlan(source:"Safari",rows:tree(source.propertyList(url.lastPathComponent),space:"Safari"))
    }
    if url.lastPathComponent == "places.sqlite" {
      return ImportPlan(source:"Firefox",rows:HistoryFiles.firefox(url))
    }
    if let object = try? JSONSerialization.jsonObject(with:data) as? Object {
      if object["roots"] != nil { return ImportPlan(source:"Bookmarks",rows:tree(object,space:"Imported")) }
      if object["containers"] != nil { return source.dia(object, companions:false) }
      if object["sidebar"] != nil { return ImportPlan(source:"Arc",rows:Imported.read(data)) }
      return ImportPlan()
    }
    return ImportPlan(source:url.lastPathComponent,rows:bookmarks(data))
  }
}
