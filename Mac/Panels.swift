import SwiftUI

struct CommandBar: View {
  @ObservedObject var m: Store
  @State var selection = 0
  @State private var first=0
  @State private var step=0
  @Environment(\.colorScheme) private var scheme
  struct Match: Decodable, Identifiable {
    var id: Int
    var title: String
    var url: String
    var kind: String
    var score: Int
    var key: String { "\(kind):\(id):\(url)" }
  }
  var results: [Match] {
    let q = m.query.trimmingCharacters(in: .whitespacesAndNewlines)
    if let entry=m.asked(m.query) {
      let enabled=m.allowsQuestion
      return [Match(id:0,title:entry.name+(enabled ? "…":" requires a regular browser window"),
                    url:enabled ? entry.question:"This question will stay here.",kind:"question",score:1000)]
    }
    if m.scope==":" {return actions(q,scope:true)}
    let action = Step(
      op: m.splitNext ? "split" : "search", id: 0, text: m.query, arg: m.scope, value: 0, now: 0,
      state: m.state)
    let input = (try? JSONEncoder().encode(action)) ?? Data()
    var out = Data(count: 65536)
    let n = input.withUnsafeBytes { (a: UnsafeRawBufferPointer) in
      out.withUnsafeMutableBytes { (b: UnsafeMutableRawBufferPointer) in
        barc_suggest(
          a.bindMemory(to: UInt8.self).baseAddress, a.count,
          b.bindMemory(to: UInt8.self).baseAddress, b.count)
      }
    }
    var rows =
      (try? JSONDecoder().decode([Match].self, from: out.prefix(min(Int(n), out.count)))) ?? []
    if !m.scope.isEmpty {return rows}
    if !q.isEmpty {
      if !m.splitNext {
        let history = m.importedHistory(q,limit:m.state.prefs.suggestions ?? 15,autocomplete:true)
        for hit in history {
          let score = hit.typed > 0 ? 63 + min(20,hit.typed) : 27
          if let i = rows.firstIndex(where:{ $0.url == hit.url }) {
            if hit.typed > 0 { rows[i].score = max(rows[i].score, score) }
          } else {
            rows.append(Match(id:0,title:hit.title,url:hit.url,kind:"history",score:score))
          }
        }
        rows.sort { $0.score > $1.score }
      }
      let first = m.pane != .edit && (rows.first?.score ?? 0) >= 50
      rows.insert(Match(id: 0, title: q, url: q, kind: "search", score: 0), at: first ? 1 : 0)
    }
    if m.pane == .command && !m.splitNext && q.count >= 2 {
      for label in actions(q,scope:false).prefix(3).reversed().map(\.title) {
        let pos = label.caseInsensitiveCompare(q) == .orderedSame ? 0 : 1
        rows.insert(
          Match(id: 0, title: label, url: label, kind: "action", score: 0), at: min(pos, rows.count)
        )
      }
    }
    return Array(rows.prefix(max(0,q.isEmpty ? (m.state.prefs.recents ?? 5):(m.state.prefs.suggestions ?? 15))))
  }
  func pick(_ r: Match) {
    if m.reviewQuestion(m.query) || r.kind=="question" {return}
    if !m.query.isEmpty, !m.splitNext, ["choose","history","restore"].contains(r.kind),
      !r.url.isEmpty { m.send("remember", r.id, m.query, r.url) }
    if r.kind == "action" {
      m.dismiss()
      Desktop.shared.act(NSMenuItem(title: r.title, action: nil, keyEquivalent: ""))
    } else if r.id == 0 {
      m.submit(r.url)
    } else {
      if r.kind == "pair" { m.send("pair", r.id, m.placement, "focus") } else { m.send(r.kind, r.id) }
      m.dismiss()
    }
  }
  @MainActor private func actions(_ q:String,scope:Bool)->[Match] {
    let commands=NSApp.mainMenu?.items.flatMap { $0.submenu?.items ?? [] } ?? []
    let excluded=Set(["New Tab","Edit Address","Close Tab","Close Window","Quit Barc","New Local Window…"])
    var used=Set<String>()
    return commands.compactMap { item in
      let label=item.title
      guard item.target === Desktop.shared,item.action == #selector(Desktop.act(_:)),
            scope ? !["New Tab","Edit Address"].contains(label) : !excluded.contains(label),
            !label.hasPrefix("Select Tab "), used.insert(label).inserted,
            q.isEmpty || label.localizedCaseInsensitiveContains(q) else {return nil}
      let score=label.caseInsensitiveCompare(q) == .orderedSame ? 100:(label.lowercased().hasPrefix(q.lowercased()) ? 50:10)
      return Match(id:0,title:label,url:label,kind:"action",score:score)
    }.sorted { $0.score>$1.score }
  }
  private func symbol(_ item:Match?)->String {
    guard let item else { return "magnifyingglass" }
    if let tab=m.state.tab(item.id) {return tab.symbol}
    switch item.kind {
    case "search","site":return "magnifyingglass"
    case "question":return m.allowsQuestion ? "sparkles":"lock"
    case "action":return "command"
    case "alias":return "bolt.fill"
    default:return "clock"
    }
  }
  private func select(_ delta:Int,count:Int) {
    guard count>0 else {return}
    selection=(selection+count+delta)%count
    let destination=Int(barc_command_first(UInt64(selection),UInt64(count),UInt64(first)))
    if destination != first {first=destination;step+=1}
  }
  private func pickRow(_ rows:[Match]) {
    if rows.isEmpty {
      if m.scope.isEmpty {m.submit(m.query)}
    } else {pick(rows[min(selection,rows.count-1)])}
  }
  @ViewBuilder private func row(_ item:Match,index:Int) -> some View {
    let active=index==selection
    let tint=m.palette.paint(scheme).colors.first ?? 0x737aea
    Button {pick(item)} label: {
      HStack(spacing:10) {
        Image(systemName:symbol(item)).frame(width:24,height:24)
        HStack(spacing:5) {
          Text(item.title).layoutPriority(1)
          if !item.url.isEmpty && item.title != item.url {
            Text("— "+item.url.replacingOccurrences(of:"https://",with:""))
              .foregroundStyle(.primary.opacity(active ? 0.72:0.55))
          }
        }.lineLimit(1).truncationMode(.tail)
        Spacer(minLength:12)
        if item.id>0 {
          Text(item.kind=="restore" ? "Restore Tab" : (m.splitNext ? "Add to Split":"Switch to Tab"))
            .foregroundStyle(.primary.opacity(active ? 0.88:0.56))
        } else if item.kind=="alias" { Text("Quick Action").foregroundStyle(.secondary) }
        if active {
          Image(systemName:"arrow.right").frame(width:24,height:24).background(.primary.opacity(0.13),
            in:RoundedRectangle(cornerRadius:6))
        }
      }.font(.system(size:13, weight:.medium))
        .padding(.horizontal,12).frame(height:46).contentShape(Rectangle())
        .background {
          if active {
            RoundedRectangle(cornerRadius:8).fill(Color(barc:tint).opacity(0.56))
              .overlay(RoundedRectangle(cornerRadius:8).fill(Color.accentColor.opacity(scheme == .dark ? 0.44:0.16)))
          }
        }
    }.buttonStyle(.plain)
      .onContinuousHover { phase in
        if case .active = phase, selection != index {selection=index}
      }
      .accessibilityAddTraits(active ? .isSelected:[])
  }
  var body: some View {
    let rows=results
    VStack(spacing:0) {
      HStack(spacing:14) {
        Image(systemName:m.scope.isEmpty ? symbol(rows.first) : "magnifyingglass")
          .font(.system(size:18,weight:.medium)).frame(width:24)
        if !m.scope.isEmpty {
          Text(m.scopeName).font(.system(size:13,weight:.semibold)).lineLimit(1)
            .padding(.horizontal,10).frame(height:28)
            .background(Color.accentColor.opacity(0.18),in:Capsule())
        }
        CommandInput(m:m,move:{select($0,count:rows.count)},submit:{pickRow(rows)})
          .frame(height:25)
        if let hint=m.scopeHint {
          Text("Search \(hint)  ⇥").foregroundStyle(.secondary).lineLimit(1)
        }
        if m.little {
          Tool("Close","xmark") {m.dismiss()}
        } else if m.query.isEmpty {
          Tool("Command Bar Settings","info.circle.fill") {m.dismiss();Desktop.shared.settings(m,page:.commandBar)}
        }
      }.padding(.horizontal,22).frame(height:64)
      if !rows.isEmpty {
        Divider().frame(height:1)
        ScrollViewReader { proxy in
          ScrollView(.vertical) {
            VStack(spacing:4) {
              ForEach(Array(rows.enumerated()),id:\.offset) { i,entry in
                row(entry,index:i).id(i)
              }
            }.padding(.horizontal,10)
          }.scrollIndicators(.hidden)
            .frame(height:CGFloat(50*min(5,rows.count)-4))
            .onScrollGeometryChange(for:Int.self) { geometry in
              Int(max(0,geometry.contentOffset.y).rounded()/50)
            } action: { _,start in first=start }
            .onChange(of:step) {proxy.scrollTo(first,anchor:.top)}
            .onChange(of:m.query) {
              selection=0;first=0;proxy.scrollTo(0,anchor:.top)
            }
        }.padding(.top,7).padding(.bottom,10)
      }
    }.glass(12,weight:scheme == .dark ? 0.84:0.92)
      .onChange(of:m.scope) {selection=0;first=0}
      .onChange(of:rows.count) {_,n in if selection>=n {selection=0;first=0}}
  }
}
struct Panel: View {
  @ObservedObject var m: Store
  @State var filter = ""
  var title: String {
    switch m.pane {
    case .library: return "Library"
    case .source: return "Page Source"
    case .spaces: return "Spaces"
    case .importing: return "Preview Import"
    default: return ""
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Text(title).font(.title2.bold()).lineLimit(1)
        Spacer()
        Tool("Close", "xmark") { m.dismiss() }
      }
      switch m.pane {
      case .spaces: SpacesEditor(m:m)
      case .library: Library(m: m)
      case .importing: ImportPanel(m:m)
      default:
        ScrollView {
          Text(m.content).textSelection(.enabled).font(.system(.body, design: .monospaced)).lineSpacing(6).frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .glass(weight:0.965)
  }
}
struct Library: View {
  @ObservedObject var m: Store
  @State var q = ""
  func matches(_ text: String) -> Bool { q.isEmpty || text.localizedCaseInsensitiveContains(q) }
  var body: some View {
    Picker("", selection: $m.library) {
      ForEach(
        ["Archive", "History", "Notes", "Easels", "Media", "Downloads", "Boosts"], id: \.self
      ) { Text($0) }
    }.pickerStyle(.segmented)
    if m.library=="Notes" {
      if m.isPrivate || m.localFiles {Text("Open Notes in a regular window.")}
      else {LibraryNotes(m:m).id(m.state.space.profile)}
    } else if m.library=="Easels" {
      BoardLibrary(m:m).id(m.state.space.profile)
    } else {libraryRows}
  }
  @ViewBuilder var libraryRows:some View {
    TextField("Search \(m.library)", text: $q).textFieldStyle(.roundedBorder)
    List {
      if m.library == "Downloads" {
        ForEach(Array(m.transfers.values)) { task in
          HStack {
            Text(task.name).lineLimit(1)
            Text(task.source).foregroundStyle(.secondary)
            ProgressView(value: task.fraction)
            Tool("Cancel Download", "xmark.circle") { m.cancelTransfer(task.id) }
          }
        }
      }
      if m.library == "History" {
        ForEach(
          m.state.visits.reversed().filter {
            $0.profile == m.state.space.profile && matches($0.title + $0.url)
          }, id: \.url
        ) { v in
          Button {
            m.send("open", 0, v.url)
            m.dismiss()
          } label: {
            Label(v.title, systemImage: "clock")
            Text(v.url).foregroundStyle(.secondary)
          }
        }
        ForEach(m.importedHistory(q, limit:500).filter { hit in
          !m.state.visits.contains { $0.url == hit.url && $0.profile == m.state.space.profile }
        },id:\.url) { hit in
          Button { m.send("open",0,hit.url); m.dismiss() } label: {
            Label(hit.title,systemImage:"clock")
            Text(hit.url).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            Text("\(hit.count) visits").foregroundStyle(.secondary)
          }
        }
      } else if m.library == "Boosts" {
        ForEach(m.state.boosts.filter { $0.profile == m.state.space.profile && matches($0.host+" "+$0.name) }) { b in
          BoostRow(m:m,b:b)
        }
      } else if m.library == "Media" || m.library == "Captures" {
        MediaLibrary(gallery:m.family.gallery,m:m,query:q)
      } else if m.library == "Downloads" {
        ForEach(
          m.downloads.filter { matches($0) }, id: \.self
        ) { path in
          Button(URL(fileURLWithPath: path).lastPathComponent) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
          }
        }
      } else {
        ForEach(
          m.state.tabs.filter { t in
            m.state.profile(t) == m.state.space.profile && matches(t.name + t.url)
              && (m.library == "Archive"
                ? t.archived > 0
                : t.archived == 0 && t.kind == "easel")
          }.sorted { ($0.archived, $0.closeOrder ?? 0) > ($1.archived, $1.closeOrder ?? 0) }
        ) { t in
          Button {
            m.send(t.archived > 0 ? "restore" : "choose", t.id)
            m.dismiss()
          } label: {
            Label { Text(t.name) } icon: { SiteIcon(favicon:t.favicon,symbol:t.symbol) }
            Spacer()
            Text(t.host).foregroundStyle(.secondary)
          }
        }
      }
    }.buttonStyle(.plain)
  }
}
