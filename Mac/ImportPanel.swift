import SwiftUI

struct ImportPanel: View {
  @ObservedObject var m: Store
  private var plan: ImportPlan { m.importing }
  private var selected: [Imported] { m.importList.filter(\.included) }
  private var linkCount:Int { selected.filter { $0.emptySpace != true }.count }
  private var count: Int { Set(selected.map(\.key)).count }
  private var folders: Int { Set(selected.filter { !$0.folders.isEmpty }.map { [$0.key] + $0.folders }).count }
  private func include(_ ids: [Int]) -> Binding<Bool> {
    Binding(get: { !ids.isEmpty && ids.allSatisfy { m.importList.indices.contains($0) && m.importList[$0].included } },
      set: { v in
        var rows = m.importList
        for i in ids where rows.indices.contains(i) { rows[i].included = v }
        m.importList = rows
      })
  }
  private func source(_ title: String, _ icon: String, _ description: String, _ directory: Bool) -> some View {
    Button { m.chooseImport(directory:directory) } label: {
      HStack(spacing:14) {
        Image(systemName:icon).font(.title2).frame(width:38,height:38)
          .background(.secondary.opacity(0.10),in:RoundedRectangle(cornerRadius:11))
        VStack(alignment:.leading,spacing:3) {
          Text(title).fontWeight(.medium)
          Text(description).foregroundStyle(.secondary).font(.callout)
        }
        Spacer()
        Image(systemName:"chevron.right").font(.footnote).foregroundStyle(.secondary)
      }.padding(.horizontal,12).padding(.vertical,7).contentShape(Rectangle())
    }.buttonStyle(.plain)
  }
  private var sources: some View {
    VStack(alignment:.leading,spacing:12) {
      Text("Choose where to start").font(.title.bold())
      Text("Select a test export. You’ll review the Spaces and links before Barc adds them.")
        .foregroundStyle(.secondary)
      ScrollView {
        VStack(alignment:.leading,spacing:3) {
          source("Arc","circle.dotted","Sidebar, Spaces, Favorites, Archive, history and settings",true)
          source("Dia","circle.lefthalf.filled","Exported tabs, bookmarks and Archive",true)
          source("Safari","safari","Bookmarks and history from an exported folder",true)
          source("Firefox","globe.americas","Bookmarks and history from an exported folder",true)
          Divider().padding(.horizontal,12)
          source("Bookmarks or sidebar file…","doc","HTML, Markdown, JSON, Safari plist or Firefox places",false)
        }.padding(6).background(.primary.opacity(0.04),in:RoundedRectangle(cornerRadius:15))
      }.scrollBounceBehavior(.basedOnSize)
      Text("Barc only reads the file or export folder you choose. Passwords and sign-in keys stay in the original browser.")
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
    }
  }
  private func tabRow(_ index: Int, indent: Int) -> some View {
    let item = m.importList[index]
    return HStack(spacing:8) {
      Toggle("",isOn:include([index])).labelsHidden().accessibilityLabel(item.title)
      SiteIcon(favicon:item.favicon,symbol:item.group.isEmpty ? "globe" : "rectangle.split.2x1")
        .frame(width:17)
      Text(item.title.isEmpty ? item.url : item.title).lineLimit(1)
      Spacer()
      if !item.group.isEmpty { Text("Split").font(.caption).foregroundStyle(.secondary) }
    }.padding(.leading,CGFloat(indent * 17)).frame(minHeight:30).help(item.url)
  }
  private func folderKey(_ path: [String]) -> String {
    ([plan.selected] + path).joined(separator:"\u{1f}")
  }
  private func folder(_ path: [String], indices: [Int]) -> some View {
    let key = folderKey(path), open = plan.expanded.contains(key)
    return HStack(spacing:8) {
      Toggle("",isOn:include(indices)).labelsHidden().accessibilityLabel(path.last ?? "Folder")
      Button {
        if !m.importing.expanded.insert(key).inserted { m.importing.expanded.remove(key) }
      } label: {
        HStack(spacing:7) {
          Image(systemName:open ? "folder" : "folder.fill").frame(width:17)
          Text(path.last ?? "").lineLimit(1)
          Spacer()
          Text("\(indices.count)").foregroundStyle(.secondary)
          Image(systemName:open ? "chevron.down" : "chevron.right").font(.caption)
        }.contentShape(Rectangle())
      }.buttonStyle(.plain)
    }.padding(.leading,CGFloat(max(0,path.count-1)*17)).frame(minHeight:30)
  }

  private func section(_ title: String, _ indices: [Int]) -> some View {
    VStack(alignment:.leading,spacing:1) {
      if !indices.isEmpty {
        HStack {
          Toggle(title,isOn:include(indices)).font(.subheadline.weight(.semibold))
          Spacer()
          Text("\(indices.count)").monospacedDigit()
        }.padding(.vertical,6).foregroundStyle(.secondary)
        ForEach(indices,id:\.self) { i in
          let path = m.importList[i].folders
          ForEach(0..<path.count,id:\.self) { level in
            let group = Array(path.prefix(level+1))
            let children = indices.filter { m.importList[$0].folders.starts(with:group) }
            if children.first == i && (level == 0 || plan.expanded.contains(folderKey(Array(group.dropLast())))) {
              folder(group,indices:children)
            }
          }
          if (1..<(path.count+1)).allSatisfy({ plan.expanded.contains(folderKey(Array(path.prefix($0)))) }) {
            tabRow(i,indent:path.count)
          }
        }
      }
    }
  }
  private var spaces: some View {
    let items = m.importList.indices.filter { m.importList[$0].key == plan.selected }
    let active = items.filter { m.importList[$0].archived == 0 }
    return VStack(alignment:.leading,spacing:9) {
      HStack {
        Text(plan.source + " · " + m.importName).lineLimit(1).foregroundStyle(.secondary)
        Spacer()
        Button("All") { m.selectImport(true) }
        Button("None") { m.selectImport(false) }
        Button("Pins Only") { m.selectImport(false,pinsOnly:true) }
      }
      HStack(spacing:15) {
        ScrollView {
          VStack(alignment:.leading,spacing:6) {
            ForEach(m.importSpaces) { row in
              let ids = m.importList.indices.filter { m.importList[$0].key == row.key }
              HStack(spacing:8) {
                Toggle("",isOn:include(ids)).labelsHidden().accessibilityLabel(row.space)
                Button { m.importing.selected = row.key } label: {
                  HStack {
                    if row.icon.isEmpty { Image(systemName:"circle.fill").font(.caption2) }
                    else { SpaceIcon(icon:row.icon) }
                    Text(row.space).lineLimit(1)
                    Spacer()
                    Text("\(ids.filter { m.importList[$0].included }.count)").foregroundStyle(.secondary)
                  }.contentShape(Rectangle())
                }.buttonStyle(.plain)
              }.padding(9).background(Color.accentColor.opacity(row.key==plan.selected ? 0.16:0),
                  in:RoundedRectangle(cornerRadius:9))
            }
            if (!plan.history.isEmpty && m.family.archive != nil) || plan.supportsSettings || !plan.details.picks.isEmpty {
              Divider().padding(.vertical,5)
              if !plan.history.isEmpty && m.family.archive != nil {
                Toggle("Browsing history",isOn:$m.importing.includeHistory)
              }
              if plan.supportsSettings { Toggle("Settings and link rules",isOn:$m.importing.includeSettings) }
              if !plan.details.picks.isEmpty { Toggle("Command Bar choices",isOn:$m.importing.includePicks) }
            }
          }.padding(8)
        }.frame(width:226)
        Divider()
        ScrollView {
          LazyVStack(alignment:.leading,spacing:8) {
            section("Favorites", active.filter { m.importList[$0].rank==2 })
            section("Pinned", active.filter { m.importList[$0].rank==1 })
            section("Today",active.filter { m.importList[$0].rank==0 })
            section("Archive",items.filter { m.importList[$0].archived>0 })
          }.padding(.horizontal,12).padding(.vertical,4)
        }.id(plan.selected).background(.primary.opacity(0.04),in:RoundedRectangle(cornerRadius:12))
      }
      if !plan.warning.isEmpty { Text(plan.warning).foregroundStyle(.secondary).font(.callout) }
      HStack {
        Button("Back") { m.cancelImport() }
        Spacer()
        Text("\(count) \(count == 1 ? "Space" : "Spaces") · \(linkCount) links").foregroundStyle(.secondary)
        Button("Review") { m.reviewImport() }.buttonStyle(.borderedProminent).disabled(selected.isEmpty)
      }
    }
  }
  private var review: some View {
    VStack(alignment:.leading,spacing:16) {
      Text("Review your import").font(.title.bold())
      Text("\(count) \(count == 1 ? "Space" : "Spaces"), \(folders) \(folders == 1 ? "folder" : "folders") and \(linkCount) links").font(.title3)
      ScrollView {
        ForEach(m.importSpaces.filter { row in selected.contains { $0.key == row.key } }) { row in
          let links = selected.filter { $0.key == row.key && $0.emptySpace != true }
          HStack {
            if !row.icon.isEmpty { SpaceIcon(icon:row.icon) }
            Text(row.space).fontWeight(.semibold)
            Spacer()
            Text("\(links.filter { $0.rank == 2 }.count) Favorites · \(links.filter { $0.rank == 1 }.count) pinned · \(links.filter { $0.rank==0 && $0.archived==0 }.count) Today · \(links.filter { $0.archived>0 }.count) archived")
              .foregroundStyle(.secondary)
          }.padding(12).background(.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:12))
        }
      }
      if plan.includeHistory { Label("Local browsing history",systemImage:"clock") }
      if plan.includeSettings { Label("Settings and \(plan.details.routes.count) link rules",systemImage:"arrow.triangle.branch") }
      if plan.includePicks { Label("Command Bar choices",systemImage:"magnifyingglass") }
      Text("Links stay unloaded until you choose them. You can undo the import from the File menu before making other changes.")
        .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
      HStack {
        Button("Back") { m.importing.step = .spaces }
        Spacer()
        Button("Import Selected") { m.commitImport() }.buttonStyle(.borderedProminent)
          .keyboardShortcut(.defaultAction).disabled(selected.isEmpty)
      }
    }
  }
  var body: some View {
    if m.importBusy || plan.step == .progress {
      VStack(spacing:18) {
        ProgressView()
        Text(plan.step == .progress ? "Importing your selection…" : "Reading the export…")
        Button("Cancel") { m.cancelImport() }
      }.frame(maxWidth:.infinity,maxHeight:.infinity)
    } else if plan.step == .source { sources }
    else if plan.step == .spaces { spaces }
    else { review }
  }
}
