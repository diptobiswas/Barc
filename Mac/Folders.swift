import SwiftUI

extension Workspace {
  var folderList: [TabFolder] { (folders ?? []).filter { $0.space == current } }
  func children(_ parent: Int) -> [TabFolder] { folderList.filter { $0.parent == parent } }
  func ancestors(_ id: Int) -> [TabFolder] {
    var path = [TabFolder](), parent = id
    var seen = Set<Int>()
    let lookup = Dictionary((folders ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    while parent != 0, path.count < 64, seen.insert(parent).inserted, let item = lookup[parent] {
      path.append(item)
      parent = item.parent
    }
    return path.reversed()
  }
  func breadcrumbs(_ id: Int) -> String { ancestors(id).map(\.name).joined(separator: " › ") }
  func contents(_ id: Int) -> [Tab] {
    let branches=Dictionary(grouping:folderList,by:\.parent)
    var tree=Set([id])
    var pending=[id]
    while let next=pending.popLast() {
      for f in branches[next] ?? [] where tree.insert(f.id).inserted {pending.append(f.id)}
    }
    return visible.filter {$0.rank != 2 && tree.contains($0.folderID ?? 0)}
  }
  func listed(_ tab: Tab) -> Bool {
    guard let g = group(tab.id) else { return true }
    return g.slots.first(where: { self.tab($0.tab)?.rank != 2 })?.tab == tab.id
  }
}
extension Store {
  func makeFolder(_ parent: Int = 0, tab: Tab? = nil,today:Bool=false) {
    guard let name = prompt("New Folder", "New Folder"), !name.trimmingCharacters(in: .whitespaces).isEmpty
    else { return }
    send("newFolder",parent,name,today ? "today":"pinned")
    folderFold.remove(parent)
    if let tab { send("fileTab", tab.id, "", "", state.serial) }
  }
  func toggleFolder(_ id: Int) {
    endFolderSearch()
    if !folderFold.insert(id).inserted { folderFold.remove(id) }
  }
  func closeFolder(_ id: Int) {
    let contents = state.contents(id)
    for t in contents where t.kind == "page" && pages[t.id] != nil { closeTab(t,unload:t.rank==0) }
    folderFold.insert(id)
  }
}
struct FolderMenu: View {
  @ObservedObject var m: Store
  let folder: TabFolder
  var body: some View {
    Button("New Folder…") { m.makeFolder(folder.id) }
    Button("Rename…") {
      if let name = m.prompt("Rename Folder", folder.name) { m.send("folderName", folder.id, name) }
    }
    Menu("Change Icon") {
      ForEach(["", "tray.fill", "book.closed.fill", "doc.fill", "pencil.tip",
        "hammer.fill", "heart.fill", "bag.fill", "airplane", "camera", "music.note",
        "laptopcomputer", "paperplane.fill", "star.fill", "briefcase.fill", "globe"], id: \.self) { icon in
        Button {
          m.send("folderSymbol", folder.id, icon)
        } label: { Label(icon.isEmpty ? "Folder" : icon.replacingOccurrences(of: ".fill", with: "").capitalized,
                         systemImage: icon.isEmpty ? "folder.fill" : icon) }
      }
    }
    Button("Duplicate") { m.send("duplicateFolder", folder.id) }
    Menu("Move to") {
      if folder.parent != 0 || folder.today==true {
        Button("Pinned") { m.send("nestFolder",folder.id,"","pinned") }
      }
      if folder.parent != 0 || folder.today != true {
        Button("Today") { m.send("nestFolder",folder.id,"","today") }
      }
      ForEach(m.state.folderList.filter { f in
        !m.state.ancestors(f.id).contains { $0.id == folder.id } && f.id != folder.parent
      }) { f in
        Button(m.state.breadcrumbs(f.id)) { m.send("nestFolder", folder.id, "", "", f.id) }
      }
      Divider()
      ForEach(m.state.spaces.filter { $0.id != m.state.current }) { space in
        Button(space.name) { m.send("moveFolder", folder.id, "", "", space.id) }
      }
      Button("New Space…") {
        let previous = m.state.current
        m.newSpace()
        if previous != m.state.current { m.send("moveFolder", folder.id, "", "", m.state.current) }
      }
    }
    Divider()
    Button("Close This Folder") { m.closeFolder(folder.id) }
    Button("Remove Folder and Keep Tabs") { m.send("unfolder", folder.id) }
  }
}

struct FolderBranch: View {
  @ObservedObject var m: Store
  let folder: TabFolder
  let depth: Int
  @Environment(\.accessibilityReduceMotion) var reduced
  @State private var over = false
  @State private var drop = false
  @State private var anchor=CGRect.zero
  @State private var editing = false
  @State private var draft = ""
  @FocusState private var focused: Bool
  private var folded: Bool { m.folderFold.contains(folder.id) }
  private var card: Bool { m.state.folderCards == true && !folded }
  private var icon: String {
    if !folder.symbol.isEmpty { return folder.symbol }
    return folded ? "folder.fill" : "folder"
  }
  var body: some View {
    let contents = m.state.contents(folder.id)
    let kept = contents.filter {
      m.state.shown.contains($0.id) || (m.state.showLoaded == true && m.pages[$0.id] != nil)
    }
    VStack(alignment: .leading, spacing: 1) {
      HStack(spacing: 9) {
        Button { m.toggleFolder(folder.id) } label: {
          Image(systemName: icon).contentTransition(.symbolEffect(.replace))
            .frame(width: 17, height: 30)
        }.buttonStyle(.plain).accessibilityLabel(folded ? "Open Folder" : "Close Folder")
        if editing {
          TextField("Folder", text: $draft).textFieldStyle(.plain).focused($focused)
            .onSubmit {
              m.send("folderName", folder.id, draft)
              editing = false
            }.onExitCommand { editing = false }
            .onChange(of: focused) { if !focused { editing = false } }
        } else {
          Text(folder.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
              if NSApp.currentEvent?.clickCount == 2 {
                m.toggleFolder(folder.id)
                draft = folder.name
                editing = true
                DispatchQueue.main.async { focused = true }
              } else { m.toggleFolder(folder.id) }
            }
        }
        if over && folded && !kept.isEmpty {
          Tool("Close This Folder", "minus") { m.closeFolder(folder.id) }
        } else if folded {
          Text("\(contents.count)").font(.caption.monospacedDigit()).opacity(0.65)
        }
      }
      .padding(.horizontal, 10).frame(height: 35)
      .background(.primary.opacity(drop ? 0.18 : (over ? 0.045 : 0)), in: RoundedRectangle(cornerRadius: 7))
      .contentShape(Rectangle())
      .onHover { inside in
        over=inside
        if inside && folded && !drop && !editing {m.previewFolder(folder.id,frame:anchor)}
        else {m.exitFolder(folder.id)}
      }
      .contextMenu { FolderMenu(m: m, folder: folder) }
      .onDrop(of: [.barcTab], isTargeted: $drop) { providers in
        m.endFolderSearch()
        return m.receiveTab(providers) { id in m.send("fileTab", id, "", "", folder.id) }
      }
      .onGeometryChange(for:CGRect.self) {$0.frame(in:.named("BarcViewport"))} action: {anchor=$0}
      .onChange(of:drop) { _,active in if active {m.endFolderSearch()} }
      .onChange(of:editing) { _,active in if active {m.endFolderSearch()} }
      .onDisappear {m.exitFolder(folder.id)}
      if folded {
        ForEach(kept.filter(m.state.listed)) { t in Sidebar(m: m).row(t).padding(.leading, 16) }
      } else if depth < 63 {
        ForEach(m.state.children(folder.id)) { child in
          AnyView(FolderBranch(m: m, folder: child, depth: depth + 1)).padding(.leading, 16)
        }
        ForEach(contents.filter { $0.folderID == folder.id && m.state.listed($0) }) { t in
          Sidebar(m: m).row(t).padding(.leading, 16)
        }
      }
    }
    .padding(card ? 4 : 0)
    .background(.white.opacity(card ? 0.15 : 0), in: RoundedRectangle(cornerRadius: 11))
    .animation(Self.motion(folded:folded,reduced:reduced), value: folded)
  }
  static func motion(folded:Bool,reduced:Bool)->Animation? {
    let ms=barc_folder_duration(folded,reduced)
    if ms==0 {return nil}
    let duration=Double(ms)/1000
    return folded ? .timingCurve(0.25,0.1,0.25,1,duration:duration):.timingCurve(0,0,0.58,1,duration:duration)
  }
}

struct GroupLine: View {
  @ObservedObject var m: Store
  let group: SplitGroup
  var body: some View {
    let active = group.slots.contains { $0.tab == m.state.space.active }
    HStack(spacing: 0) {
      ForEach(group.slots) { slot in
        if slot.id != group.slots.first?.id {
          Rectangle().fill(.primary.opacity(0.22)).frame(width: 1, height: 16)
        }
        if let tab = m.state.tab(slot.tab) {
          Button { m.send("choose", tab.id) } label: {
            HStack(spacing: 5) {
              SiteIcon(favicon:tab.favicon,symbol:tab.symbol).frame(width: 16, height: 16)
              if group.slots.count <= 3 || slot.tab == group.focus {
                Text(tab.name).lineLimit(1).truncationMode(.tail)
              }
            }.padding(.horizontal, 5).frame(maxWidth: .infinity, minHeight: 32)
              .contentShape(Rectangle())
              .background(.white.opacity(active && slot.tab == group.focus ? 0.34 : 0), in: RoundedRectangle(cornerRadius: 6))
          }.buttonStyle(.plain)
            .accessibilityLabel(tab.name).help(tab.name)
            .onDrag { m.tabProvider(tab.id) }
            .contextMenu {
              Button("Separate Tab from Split") { m.send("choose", tab.id); m.send("detach", tab.id) }
              Divider()
              TabMenu(m: m, t: tab)
            }
        }
      }
    }.padding(.horizontal, 4).frame(height: 40)
      .background(.white.opacity(active ? 0.46 : 0.12), in: RoundedRectangle(cornerRadius: 9))
  }
}
