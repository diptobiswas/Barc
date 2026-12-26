import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Keep system glass on a separate layer. A bright page underneath must not
// change the text style of a segmented picker or a toolbar's controls.
private struct GlassSurface: ViewModifier {
  let radius: CGFloat
  let weight: Double
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityReduceTransparency) private var opaque
  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: radius)
    let fill = scheme == .dark ? Color(barc: 0x252529) : Color(barc: 0xf6f6f8)
    content.background {
      ZStack {
        if !opaque {
          if #available(macOS 26, *) {
            Color.clear.glassEffect(.regular, in: shape)
          } else {
            shape.fill(.regularMaterial)
          }
        }
        shape.fill(fill.opacity(opaque ? 1 : weight))
        shape.strokeBorder(.primary.opacity(0.075),lineWidth:0.75)
      }.allowsHitTesting(false)
    }
  }
}

extension View {
  func glass(_ radius: CGFloat = 18, weight: Double = 0.78) -> some View {
    modifier(GlassSurface(radius:radius,weight:weight))
  }
  func button(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol).frame(width: 22, height: 26).contentShape(Rectangle())
    }.buttonStyle(.plain).help(title).accessibilityLabel(title)
  }
}
struct Tool: View {
  let title: String, icon: String, run: () -> Void
  init(_ title: String, _ icon: String, _ run: @escaping () -> Void) {
    self.title = title
    self.icon = icon
    self.run = run
  }
  var body: some View { EmptyView().button(title, icon, run) }
}

struct PageLayout {
  let fixed:Bool
  let inset:CGFloat
  let side:CGFloat
  let bar:CGFloat
  init(_ store:Store) {
    fixed=store.state.sidebar && !store.little
    inset = !fixed && store.state.flag("edgeToEdge") && !store.little ? 0:7
    side=fixed ? CGFloat(max(164,min(500,store.state.prefs.width)))+6:0
    bar=store.showsBar && !store.hidesToolbar ? (store.developerBar ? 44:38):0
  }
  func viewport(in size:CGSize)->CGSize {
    CGSize(width:size.width-side-(fixed ? inset:inset*2),height:size.height-bar-inset*2)
  }
}

struct Browser: View {
  @ObservedObject var model: Store
  @Environment(\.accessibilityReduceMotion) var reduced
  @Environment(\.colorScheme) var scheme
  private var fixed:Bool {s.sidebar && !model.little}
  private var inset:CGFloat {PageLayout(model).inset}
  @State private var width: CGFloat = 328
  @State private var baseWidth: CGFloat = 328
  private var s: Workspace { model.state }
  var light: Bool { model.palette.lightInk(scheme) }
  var surface: some View { SpaceBackdrop(paint:model.palette.paint(scheme),dark:model.palette.isDark(scheme)) }
  @ViewBuilder var body: some View {
    if model.card {
      ZStack(alignment: .top) {
        Color.black.opacity(0.82)
        CommandBar(m: model)
      }
      .environment(\.colorScheme, .dark).clipShape(RoundedRectangle(cornerRadius: 19))
      .frame(width: 490, height: 329).onExitCommand { model.window?.close() }
    } else { windowContent }
  }
  private var sidebar: some View {
    Sidebar(m:model).frame(width:width).environment(\.colorScheme,light ? .dark:.light)
  }
  private var divider: some View {
    Color.clear.frame(width:6).contentShape(Rectangle())
      .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
      .gesture(DragGesture().onChanged {
        let change = $0.translation.width * (model.sideRight ? -1:1)
        width = min(500,max(164,baseWidth + change))
      }.onEnded { _ in
        width = width.rounded()
        baseWidth = width
        model.send("width",0,"","",Int(width))
      })
  }
  var windowContent: some View {
    ZStack {
      surface.ignoresSafeArea()
      HStack(spacing:0) {
        if fixed && !model.sideRight { sidebar; divider }
        VStack(spacing:4) {
          if model.showsBar && !model.hidesToolbar && (s.activeGroup == nil || model.little) {
            Group {
              if model.developerBar {DeveloperBar(m:model)} else {PageToolbar(m:model)}
            }.environment(\.colorScheme,light ? .dark:.light)
              .opacity(model.pageBarOpacity(s.space.active))
          }
          if let group = s.activeGroup {
            SplitBoard(m:model,group:group) { id in pane(id) }
          } else {
            pane(s.space.active).modifier(PaneDrop(m:model,target:s.space.active))
          }
        }
        .overlay(alignment:.top) {
          if model.edges.toolbar && model.hidesToolbar {
            PageToolbar(m:model).padding(3).glass(12,weight:0.91).shadow(radius:10,y:3)
              .environment(\.colorScheme,light ? .dark:.light)
              .transition(.move(edge:.top).combined(with:.opacity))
          }
        }
        .modifier(PeekLayer(m:model,fixed:fixed,sidebarWidth:width+6,edge:inset))
        .padding(.leading,fixed && !model.sideRight ? 0:inset)
        .padding(.trailing,fixed && model.sideRight ? 0:inset)
        .padding(.vertical,inset)
        if fixed && model.sideRight { divider; sidebar }
      }
      .animation(reduced ? nil:.easeOut(duration:0.085),value:s.sidebar)
      .animation(reduced ? nil:.easeOut(duration:0.12),value:model.edges.toolbar)
      if !fixed && model.hovering && model.edges.sidebar {
        sidebar
          .background(surface.clipShape(RoundedRectangle(cornerRadius:12)))
          .shadow(color:.black.opacity(0.32),radius:18,y:4)
          .padding(5)
          .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:model.sideRight ? .trailing:.leading)
          .transition(.move(edge:model.sideRight ? .trailing:.leading).combined(with:.opacity))
      }
      if model.showsNewSplit {
        Button {model.beginSplit()} label: {
          Image(systemName:"rectangle.split.2x1").frame(width:30,height:30).contentShape(Circle())
        }.buttonStyle(.plain).glass(15,weight:0.93).help("New Split").accessibilityLabel("New Split")
          .padding(.trailing,3).frame(maxWidth:.infinity,alignment:.trailing)
      }
      FavoriteLayer(m:model)
      FolderLayer(m:model,side:width)
      if !model.switcher.isEmpty { Switcher(m: model) }
      if model.pane != .none && model.pane != .peek {
        Color.black.opacity(0.23).ignoresSafeArea().onTapGesture { model.dismiss() }
      }
      if s.welcome && model.pane == .none { Welcome(m: model) }
      switch model.pane {
      case .command, .edit:
        GeometryReader { proxy in
          let box=CommandLocation(model,proxy.size)
          CommandBar(m:model).frame(width:box.width)
            .environment(\.colorScheme,scheme)
            .shadow(color:.black.opacity(0.26),radius:26,y:6)
            .offset(x:box.x,y:box.y)
        }
      case .none: EmptyView()
      case .peek:
        if let preview=model.boardPeek {
          BoardPeek(m:model,session:preview).id(model.boardPeekID)
        }
      default: Panel(m: model).frame(maxWidth: 790, maxHeight: 620).padding(40).shadow(radius: 28)
      }
      if let offer=model.boardOffer {BoardConfirmation(m:model,offer:offer)}
      if let offer=model.boostOffer {BoostConfirmation(m:model,offer:offer)}
      if !model.notice.isEmpty {
        Button(model.notice) { model.notice = "" }.buttonStyle(.plain).padding(12).glass().padding(
          20
        ).frame(maxHeight: .infinity, alignment: .bottom)
      }
    }.coordinateSpace(name:"BarcViewport").ignoresSafeArea().frame(minWidth: model.little ? 400 : 740, minHeight: 440)
      .onChange(of:scheme) { _,_ in model.syncThemes() }
      .onChange(of: s.prefs.width, initial: true) { _, v in
        width = CGFloat(min(500, max(164, v)))
        baseWidth = width
      }
      .animation(reduced ? nil:.easeOut(duration:0.13),value:model.edges.sidebar)
      .onExitCommand {
        if model.state.welcome && model.pane == .none {
          model.send("start")
        } else {
          model.dismiss()
        }
      }
  }
  @ViewBuilder func pane(_ id: Int) -> some View {
    ZStack(alignment: .topTrailing) {
      if let t=s.tab(id),t.kind=="note" {
        NotePane(m:model,tab:t).id("note-\(t.id)-\(s.space.profile)-\(t.url)")
      } else if let t = s.tab(id), t.kind != "page" {
        Document(m: model, tab: t).id("easel-\(t.id)-\(t.url)-\(model.boardVersion)")
      } else if let p = model.pages[id] {
        if model.elsewhere.contains(id) {Elsewhere(page:p,store:model).id("still-\(id)")}
        else {Render(page: p, model: model).id(ObjectIdentifier(p))}
      } else {
        VStack {
          Spacer()
          Button {
            model.handle("command")
          } label: {
            HStack {
              Image(systemName: "magnifyingglass")
              Text("Search or Enter URL…")
              Spacer()
              Text("⌘ T").opacity(0.55)
            }
            .frame(maxWidth: 450).padding(17).glass()
          }.buttonStyle(.plain)
          Spacer()
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(.white.opacity(0.10))
      }

    }
    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 6).stroke(
        .white.opacity(s.space.other != 0 && id == s.space.active ? 0.8 : 0.14), lineWidth: 1))
  }
}
struct Render: View {
  @ObservedObject var page: Page
  @ObservedObject var model: Store
  var body: some View {
    ZStack(alignment: .top) {
      Color.white
      InspectionHost(tools:page.inspector,page:page,capture:model.capture)
      LinkCapsule(hover:page.hover,m:model,page:page)
      if let request = page.chooser { FilePrompt(page: page, model: model, request: request) }
      ReaderLayer(m:model,reading:page.reading)
      if page.loading && model.capture?.page !== page { ProgressView().progressViewStyle(.linear).tint(.blue) }
      if !page.failure.isEmpty {
        VStack(spacing: 14) {
          Image(systemName: "exclamationmark.triangle").font(.largeTitle)
          Text(page.failure)
          Button("Reload") { model.reload() }
        }.foregroundStyle(.primary).frame(maxWidth: .infinity, maxHeight: .infinity).background(
          .background)
      }
    }.clipShape(RoundedRectangle(cornerRadius: 6))
      .overlay {if let portrait=model.portrait,model.frontPage===page {PortraitLayer(portrait:portrait)}}
      .overlay(alignment:.topTrailing) {
        if model.frontPage===page { FindBar(page:page,state:page.findState).padding(10) }
      }
  }
}
struct Nav: View {
  @ObservedObject var m: Store
  var body: some View {
    HStack(spacing: 1) {
      Tool("Back", "arrow.left") { m.back() }
      Tool("Forward", "arrow.right") { m.frontPage?.history(1) }
      if let page = m.frontPage {
        Reload(m: m, page: page)
      } else {
        Tool("Reload", "arrow.clockwise") {}.disabled(true)
      }
    }
  }
}
struct Reload: View {
  let m: Store
  @ObservedObject var page: Page
  var body: some View {
    Tool(page.loading ? "Stop" : "Reload", page.loading ? "xmark" : "arrow.clockwise") {
      if page.loading { page.command("stop") } else { m.reload() }
    }.contextMenu {
      Button("Reload") {page.command("reload")}
      Button("Reload Without Cache") {page.command("reload",["x":1])}
      if let site=m.developerSite {
        Toggle("Always Reload Without Cache for This Site",isOn:m.flagBinding(site.cacheKey))
      }
    }
  }
}
struct Address: View {
  @ObservedObject var m: Store
  var centered = false
  var body: some View {
    HStack(spacing: 3) {
      Button {
        m.handle("edit")
      } label: {
        Text(m.frontPage?.openedFile?.lastPathComponent ?? m.peek.flatMap { URL(string:$0.url)?.host } ?? m.active?.host ?? "Search or Enter URL…").font(.system(size: 13, weight: .medium))
          .lineLimit(1).frame(maxWidth: .infinity, alignment:centered ? .center:.leading).contentShape(Rectangle())
      }.buttonStyle(.plain)
      if let page=m.frontPage {
        ReaderButton(m:m,reading:page.reading)
        PopupIndicator(m:m,page:page)
      }
      Tool("Copy URL", "link") { m.copyURL() }
      Menu {
        if let video = m.frontPage?.media.video {
          Button(video.floating ? "Exit Picture in Picture" : "Enter Picture in Picture") {
            if video.floating { FloatingPlayer.shared.dismiss(video) } else { FloatingPlayer.shared.present(video) }
          }
        }
        if let page=m.frontPage {PopupPermission(m:m,page:page)}
        Button(m.readerTitle) { m.handle("reader") }
        SiteBoosts(m:m)
        Button("Capture Page…") { m.save("shot") }
        Button("Save as PDF…") { m.save("pdf") }
        Button("View Source") { m.handle("source") }
        Button(m.developerBar ? "Turn Off Developer Mode":"Developer Mode") {m.toggleDeveloper()}
        Button("Developer Tools") {m.frontPage?.inspector.toggle()}
        Divider()
        Button("Zoom In") { m.zoom(10) }
        Button("Actual Size") { m.zoom(0) }
        Button("Zoom Out") { m.zoom(-10) }
      } label: {
        Image(systemName: "slider.horizontal.3")
      }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }.padding(.horizontal, 10).frame(height: 34).background(
      .black.opacity(centered ? 0:0.095), in: RoundedRectangle(cornerRadius: 9))
  }
}
struct Sidebar: View {
  @ObservedObject var m: Store
  var s: Workspace { m.state }
  var body: some View {
    VStack(spacing: 8) {
      HStack(spacing:1) {
        if !m.sideRight { Spacer().frame(width: s.prefs.width < 212 ? 52:67) }
        Tool(s.sidebar ? "Hide Sidebar" : "Pin Sidebar",m.sideRight ? "sidebar.right":"sidebar.left") { m.send("sidebar") }
        Spacer(minLength:0)
        if !m.showsBar && s.activeGroup == nil {
          Nav(m:m)
        }
      }.frame(height:32)
      if !m.showsBar || s.activeGroup != nil { Address(m:m) }
      let items = s.visible
      let favorites = items.filter { $0.rank == 2 }
      if !favorites.isEmpty { FavoriteGrid(m:m,favorites:favorites) }
      ScrollView {
        VStack(alignment: .leading, spacing: 1) {
          HStack {
            Text(
              m.isPrivate
                ? "Private · \(s.space.name)"
                : (m.localFiles ? "Local · \(s.space.name)" : s.space.name)
            ).font(.system(size: 13, weight: .semibold)).opacity(0.68)
            Spacer()
            Menu {
              Button("New Folder…") { m.makeFolder() }
              Button("Rename Space…") {
                if let v = m.prompt("Rename Space", s.space.name) { m.send("renameSpace", 0, v) }
              }
              Button("Edit Theme…") { m.pane = .spaces }
              Button("New Space…") { m.newSpace() }
              Button("New Profile…") { m.newSpace(true) }
            } label: {
              Image(systemName: "ellipsis")
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
          }.padding(.horizontal, 10).frame(height: 28)
          ForEach(s.children(0).filter{$0.today != true}) { f in FolderBranch(m: m, folder: f, depth: 0) }
          ForEach(items.filter { $0.rank == 1 && ($0.folderID ?? 0) == 0 && s.listed($0) }) { t in row(t) }
          Divider().padding(7)
          if s.flag("buttonTop",true) { newTab }
          ForEach(s.children(0).filter{$0.today==true}) { f in FolderBranch(m:m,folder:f,depth:0) }
          ForEach(items.filter { $0.rank == 0 && ($0.folderID ?? 0)==0 && s.listed($0) }) { t in row(t) }
          if !s.flag("buttonTop",true) { newTab }
        }
      }.scrollIndicators(.hidden)
      if !m.players.isEmpty { PlayerTray(m:m) }
      HStack(spacing: 3) {
        Tool("Library", "archivebox.fill") { m.pane = .library }
        Spacer()
        ScrollView(.horizontal) {
          HStack(spacing: 3) {
            ForEach(s.spaces) { space in
              Button {
                m.send("space", space.id)
              } label: {
                Group {
                  if let emoji = space.icon, !emoji.isEmpty { SpaceIcon(icon:emoji).font(.system(size: 14)) }
                  else { Circle().frame(width: 8, height: 8) }
                }.opacity(space.id == s.current ? 1 : 0.5).frame(width: 22, height: 24).contentShape(Rectangle())
              }.buttonStyle(.plain).help(space.name).accessibilityLabel(space.name)
                .onDrop(of: [.barcTab], isTargeted: nil) { providers in
                  m.receiveTab(providers) { id in m.send("move", id, "", "", space.id) }
                }
            }
          }
        }.scrollIndicators(.hidden).fixedSize(horizontal: s.spaces.count < 5, vertical: true)
        Spacer()
        Menu {
          Button("New Tab") { m.handle("command") }
          Button("New Folder…") { m.makeFolder() }
          Button("New Folder in Today…") {m.makeFolder(today:true)}
          Button("New Space…") { m.newSpace() }
          Button("New Profile…") { m.newSpace(true) }
          Button("New Note") { m.send("note") }
          Button("Notes") {m.openNotes()}
          Button("New Easel") { m.send("easel") }
          Button("New Split View") { m.handle("split") }
          Divider()
          Button("Settings…") { Desktop.shared.settings(m) }
        } label: {
          Image(systemName: "plus").frame(width: 22)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("New")
      }.padding(.horizontal, 4).frame(height: 30)
    }.buttonStyle(.plain).padding(.leading, 10).padding(.trailing, 4).padding(.vertical, 7).font(
      .system(size:s.textSize,weight:.regular))
  }
  private var newTab: some View {
          HStack {
            Button {
              m.handle("command")
            } label: {
              Label("New Tab", systemImage: "plus").frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
            if s.visible.contains(where: { $0.rank == 0 && $0.kind == "page" }) {
              Button("Clear") { m.send("clear") }.buttonStyle(.plain).font(.caption)
            }
          }
          .padding(.horizontal, 10).frame(height: 32).opacity(0.68)
  }
  @ViewBuilder func row(_ t: Tab) -> some View {
    if let g = s.group(t.id) { GroupLine(m: m, group: g) } else {
    TabRow(m: m, t: t, selected: t.id == s.space.active, paired: s.group(t.id) != nil && t.id != s.space.active)
      .contextMenu { TabMenu(m: m, t: t) }
      .onDrag { m.tabProvider(t.id) }
      .onDrop(of: [.barcTab], isTargeted: nil) { providers in
        m.receiveTab(providers) { id in m.send("before", id, "", "", t.id) }
      }
    }
  }
}
struct TabRow: View {
  let m: Store, t: Tab, selected: Bool, paired: Bool
  @State var over = false
  @Environment(\.colorScheme) var scheme
  var body: some View {
    HStack(spacing: 8) {
      Button {
        m.send("choose", t.id)
      } label: {
        HStack(spacing: 10) {
          SiteIcon(favicon:t.favicon,symbol:t.symbol).frame(width: 18).modifier(LastIcon(marked:m.highlighted(t.id)))
          Text(t.name).lineLimit(1)
          Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: m.state.rowHeight).contentShape(Rectangle())
      }.buttonStyle(.plain)
      if paired { Image(systemName: "rectangle.split.2x1") }
      if t.muted || m.pages[t.id]?.isPlaying == true {
        Tool(t.muted ? "Unmute Tab" : "Mute Tab", t.muted ? "speaker.slash.fill" : "speaker.wave.2.fill") {
          m.send("mute",t.id)
        }.font(.caption)
      }
      if over {
        Tool(t.kind == "page" && t.rank > 0 ? "Close and Keep Pinned" : "Archive", "xmark") {
          m.closeTab(t)
        }.font(.caption)
      }
    }.padding(.horizontal, 9)
      .background(
        .white.opacity(
          selected
            ? (scheme == .dark ? 0.23 : 0.78)
            : (over || paired ? 0.17 : 0)), in: RoundedRectangle(cornerRadius: 10)
      )
      .opacity(m.faded(t) ? 0.46:1).onHover { over = $0 }.help(t.url)
  }
}
struct TabMenu: View {
  let m: Store, t: Tab
  var body: some View {
    Button("Rename…") { if let v = m.prompt("Rename Tab", t.name) { m.send("rename", t.id, v) } }
    Button("Duplicate") { m.send("duplicate", t.id) }
    Button(t.rank == 1 ? "Unpin" : "Pin") { m.send("rank", t.id, "", "", t.rank == 1 ? 0 : 1) }
    Button(t.rank == 2 ? "Remove from Favorites" : "Add to Favorites") {
      m.send("rank", t.id, "", "", t.rank == 2 ? 0 : 2)
    }
    Menu("Move to Folder") {
      Button("New Folder…") { m.makeFolder(tab:t) }
      if (t.folderID ?? 0) != 0 { Button(t.rank==0 ? "Today":"Pinned") { m.send("fileTab", t.id) } }
      ForEach(m.state.folderList) { folder in
        Button(m.state.breadcrumbs(folder.id)) { m.send("fileTab", t.id, "", "", folder.id) }
      }
    }
    if m.isolatedList {
      Menu("Move to Space") {
        ForEach(m.family.desk?.state.spaces ?? []) { space in
          Button(space.name) { Desktop.shared.sendHome(m, space: space.id, tab: t.id) }
        }
      }
    } else if t.kind == "page" {
      Button("Move to Blank Window") { Desktop.shared.tearOff(t.id, from: m) }
    }
    if !m.isolatedList {
      Menu("Move to Space") {
        ForEach(m.state.spaces) { s in Button(s.name) { m.send("move", t.id, "", "", s.id) } }
      }
    }
    if t.kind=="easel" {
      Button("Share Easel…") {if let held=m.board(t) {m.offerBoardLink(held)}}
      Button("Export Easel…") {if let held=m.board(t) {m.exportBoard(held,format:"Export Easel…")}}
      Button("Peek") {m.handle("peek",t.url)}
    }
    if t.id != m.state.space.active { Button("Open in Split View") { m.send("pair", t.id) } }
    if t.kind == "page" {
      if t.rank > 0 {
        Button(t.rank==2 ? "Close Tab":"Close and Keep Pinned") { m.closeTab(t,fromMenu:true) }
        Button("Move Page to Today") {m.favoritePress(t.id,modifiers:.command)}
        if t.rank==2,let host=URL(string:t.url)?.host?.lowercased(),
           AttentionBadge.kind(t.url) != nil || (fixture && m.fixtureBadges[host] != nil) {
          let paused=m.state.flag("badge.off."+host)
          Button(paused ? "Show Unread Badge":"Hide Unread Badge") {
            m.send("flag",0,"badge.off."+host,"",paused ? 0:1)
          }
        }
      }
      Button(t.kept == true ? "Allow Tab to Sleep" : "Keep Tab Active") {
        m.send("keep",t.id,"","",t.kept == true ? 0:1)
      }
      Button("Unload Tab") { m.closeTab(t, unload: true) }.disabled(m.pages[t.id] == nil)
      Button(t.muted ? "Unmute" : "Mute") { m.send("mute", t.id) }
      if t.rank > 0 { Button("Return to Pinned URL") { m.send("navigate", t.id, t.home) } }
      Button("Open in Little Window") { Desktop.shared.newWindow(little: true, privateMode: m.isPrivate, url: t.url, localFiles: m.localFiles, from: m, targetSpace: t.space) }
      Button("Peek") { m.handle("peek", t.url) }
    }
    Divider()
    Button("Close Other Tabs") { m.send("others", t.id) }
    Button("Archive Tab") { m.send("close", t.id) }
  }
}
extension Store {
  func newSpace(_ profile: Bool = false) {
    if let name = prompt(profile ? "New Space with a separate profile" : "New Space") {
      send("newSpace", 0, name, "", profile ? 0 : state.space.profile)
      dismiss()
    }
  }
}
