import SwiftUI
import AppKit

enum PreferencePage:String,CaseIterable,Identifiable {
  case sync="Account",general="General",profiles="Profiles",addressBar="Address bar",sidebar="Sidebar",
    pages="Pages",appIcon="App icon",commandBar="Command bar",previews="Previews",behavior="Behavior",
    newTabs="New tabs",views="Views",containers="Containers",max="Max",agents="Agents",shortcuts="Shortcuts",
    about="About",environment="Environment",reports="Reports",privacy="Privacy",extensions="Extensions"
  var id:Self {self}
  var hints:String {
    switch self {
    case .sync:return "member profile name backup sync"
    case .general:return "search engine downloads folder import window"
    case .profiles:return "archive inactive after edit spaces labels"
    case .addressBar:return "toolbar appearance address bar hide"
    case .sidebar:return "sidebar side position height size left right themes floating"
    case .pages:return "edge to edge split view layout grid panes"
    case .appIcon:return "app icon Dock"
    case .commandBar:return "suggestions recent search command actions keywords"
    case .previews:return "media video player artwork picture in picture"
    case .behavior:return "sleep memory pressure active sites"
    case .newTabs:return "top button tabs folder cards"
    case .views:return "links routing third party little peek air traffic control"
    case .containers:return "website profiles open rules new profile"
    case .max:return "ask page ai question"
    case .agents:return "assistant extensions scripting automation"
    case .shortcuts:return "keybindings keyboard conflicts command chooser shortcuts"
    case .about:return "version engine license"
    case .environment:return "system developer local storage"
    case .reports:return "rendering memory processes tabs performance"
    case .privacy:return "clear history cookies data tracker blocks"
    case .extensions:return "extensions add-ons manifests"
    }
  }
}

struct PreferenceSection:Identifiable {
  let title:String,symbol:String,pages:[PreferencePage]
  var id:String {title}
  init(_ title:String,_ symbol:String,_ pages:PreferencePage...) {
    self.title=title
    self.symbol=symbol
    self.pages=pages
  }
  static let account=Self("Barc","person.crop.square.filled.and.at.rectangle",.sync)
  static let shortcuts=Self("Shortcuts","keyboard",.shortcuts)
  static let classic=[account,
    Self("General","switch.2",.general,.previews,.addressBar,.sidebar,.pages,.commandBar),
    Self("Profiles","person",.profiles,.containers),Self("Max","sparkles",.max,.agents),
    Self("Links","link",.views,.behavior,.newTabs),shortcuts,Self("Icon","app",.appIcon),
    Self("Advanced","slider.horizontal.3",.environment,.about,.privacy,.extensions,.reports)]
  static let expanded=[account,Self("General","switch.2",.general),Self("Profiles","person",.profiles),
    Self("Design","paintpalette",.addressBar,.sidebar,.pages,.appIcon,.commandBar),
    Self("Tabs & Links","link",.previews,.behavior,.newTabs,.views,.containers),
    Self("AI","sparkles",.max,.agents),shortcuts,Self("System","gearshape",.about,.environment,.reports),
    Self("Privacy","hand.raised",.privacy),Self("Extensions","puzzlepiece.extension",.extensions)]
}

@MainActor final class SettingsNavigation:ObservableObject {
  @Published var page:PreferencePage
  @Published var compact:Bool
  @Published var searching=false
  @Published var query=""
  @Published var selectedKey:String?
  @Published var recording:String?
  @Published var caps:[String]?
  @Published var invalidKey=false
  @Published var problem=""
  @Published var showingPins=false
  @Published var capsWidth:CGFloat=0
  @Published var keyPaneWidth:CGFloat=0
  var drawn=[String:String]()
  @Published var appearances=0
  @Published var showShortcuts=false
  @Published var importKeys=false
  weak var window:PreferencesWindow?
  let model:Store
  var keys:KeyBook {Desktop.shared.keys}
  init(_ m:Store,initial:PreferencePage) {
    model=m
    compact = !m.state.flag("expandedSettings")
    page=initial
  }
  var sections:[PreferenceSection] {compact ? PreferenceSection.classic:PreferenceSection.expanded}
  var index:Int {sections.firstIndex {$0.pages.contains(page)} ?? 0}
  var section:PreferenceSection {sections[index]}
  var title:String {
    if searching {return "Search Settings"}
    let name=label(section)
    return section.pages.first==page ? name:name+" · "+page.rawValue
  }
  func label(_ s:PreferenceSection)->String {
    guard s.id==PreferenceSection.account.id else {return s.title}
    return model.state.prefs.memberName?.split(whereSeparator:\.isWhitespace).first.map(String.init) ?? "Barc"
  }
  func resize(_ useCompact:Bool) {
    guard compact != useCompact else {return}
    compact=useCompact
    model.send("flag",0,"expandedSettings","",useCompact ? 0:1)
    window?.configure()
  }
  func show(_ target:PreferencePage) {
    cancelRecord()
    searching=false
    query=""
    page=target
    window?.title=title
  }
  func move(_ delta:Int) {
    show(sections[(index+delta+sections.count)%sections.count].pages[0])
  }
  var searchResults:[PreferencePage] {
    let words=query.lowercased().split(whereSeparator:\.isWhitespace)
    return sections.flatMap { section in
      section.pages.filter { item in
        let text=(section.title+" "+item.rawValue+" "+item.hints).lowercased()
        return words.allSatisfy {text.contains($0)}
      }
    }
  }
  func search() {
    cancelRecord()
    query=""
    searching=true
    window?.title=title
  }
  var chosen:KeyItem? {selectedKey.flatMap {keys.lookup($0,model)}}
  var keycaps:[String] {caps ?? (chosen==nil ? ["⌘","☺"]:chosen?.chords(model).first?.caps ?? ["",""])}
  func beginRecord(_ id:String) {
    guard let item=keys.lookup(id,model),item.available else {return}
    showingPins=item.pin != nil
    problem=""
    if item.noteCommand && !model.state.flag("noteKeys") {return}
    selectedKey=id
    recording=id
    caps=nil
    invalidKey=false
    window?.makeFirstResponder(nil)
  }
  func cancelRecord() {recording=nil;caps=nil;invalidKey=false;problem=""}
  func handle(_ event:NSEvent)->Bool {
    if let recording, let item=keys.lookup(recording,model) {
      if event.type == .flagsChanged {
        let new=Chord.caps(event.modifierFlags)
        if !new.isEmpty || caps != nil { caps=new }
        return true
      }
      guard event.type == .keyDown else {return false}
      let chord=Chord(event:event,record:true)
      switch chord.valid(code:event.keyCode) {
      case 1:cancelRecord()
      case 2:keys.change(item,in:model,keys:[]);cancelRecord()
      case 3:
        if let issue=keys.issue(item,key:chord,in:model) {problem=issue;return true}
        keys.change(item,in:model,keys:[chord])
        cancelRecord()
      default:invalidKey=true
      }
      return true
    }
    guard event.type == .keyDown else {return false}
    let flags=event.modifierFlags.intersection(Chord.mask)
    if flags==[.command] && event.charactersIgnoringModifiers?.lowercased()=="f" {search();return true}
    if flags==[.command] && event.charactersIgnoringModifiers?.lowercased()=="w" {window?.close();return true}
    if event.keyCode==53 && flags.isEmpty {
      if searching {show(page)} else {window?.close()}
      return true
    }
    if flags==[.control] || flags==[.control,.shift],event.keyCode==48 {
      move(flags.contains(.shift) ? -1:1)
      return true
    }
    return false
  }
}

final class PreferencesWindow:NSWindow,NSWindowDelegate {
  let nav:SettingsNavigation
  var expandedHeight:CGFloat=650
  private var lockedWidth:NSLayoutConstraint!
  private var lockedHeight:NSLayoutConstraint!
  init(_ m:Store,initial:PreferencePage) {
    nav=SettingsNavigation(m,initial:initial)
    super.init(contentRect:NSRect(x:0,y:0,width:684,height:650),
      styleMask:[.titled,.closable,.fullSizeContentView],backing:.buffered,defer:false)
    nav.window=self
    isReleasedWhenClosed=false
    isMovableByWindowBackground=true
    titlebarAppearsTransparent=true
    titlebarSeparatorStyle = .none
    titleVisibility = .hidden
    tabbingMode = .disallowed
    collectionBehavior=[.fullScreenAuxiliary,.fullScreenDisallowsTiling,.moveToActiveSpace]
    let host=NSHostingView(rootView:PreferencesRoot(m:m,nav:nav))
    host.sizingOptions=[]
    contentView=host
    lockedWidth=host.widthAnchor.constraint(equalToConstant:nav.compact ? 684:864)
    lockedHeight=host.heightAnchor.constraint(equalToConstant:650)
    NSLayoutConstraint.activate([lockedWidth,host.heightAnchor.constraint(greaterThanOrEqualToConstant:650)])
    delegate=self
    configure()
    center()
  }
  func windowWillResize(_ sender:NSWindow,to requested:NSSize)->NSSize {
    NSSize(width:nav.compact ? 684:864,height:nav.compact ? 650:max(650,requested.height))
  }
  func configure() {
    let top=frame.maxY,mid=frame.midX
    if styleMask.contains(.resizable) {expandedHeight=max(650,frame.height)}
    let width:CGFloat=nav.compact ? 684:864
    let height:CGFloat=nav.compact ? 650:expandedHeight
    if !nav.compact {styleMask.insert(.resizable)}
    lockedWidth.constant=width
    lockedHeight.isActive=nav.compact
    if nav.compact {styleMask.remove(.resizable)}
    standardWindowButton(.zoomButton)?.isEnabled=false
    recalculateKeyViewLoop()
    title=nav.title
    let target=CGRect(x:mid-width/2,y:top-height,width:width,height:height)
    setFrame(constrainFrameRect(target,to:screen),display:true)
  }
  override func close() {
    nav.cancelRecord()
    super.close()
    if Desktop.shared.preferences===self { Desktop.shared.preferences=nil }
    contentView=nil
  }
}

extension Desktop {
  @discardableResult func settings(_ model:Store,page:PreferencePage?=nil)->PreferencesWindow {
    let host=model.isolatedList ? model.family.desk ?? model:model
    if let old=preferences,old.nav.model !== host {old.close()}
    let result=preferences ?? PreferencesWindow(host,initial:page ?? .sync)
    preferences=result
    if let page {result.nav.show(page)}
    if fixture {result.contentView?.layoutSubtreeIfNeeded()} else {result.makeKeyAndOrderFront(nil)}
    return result
  }
}

private struct PreferencesRoot:View {
  @ObservedObject var m:Store
  @ObservedObject var nav:SettingsNavigation
  @Environment(\.colorScheme) var scheme
  @Environment(\.colorSchemeContrast) var contrast
  @FocusState var focus:String?
  private var paper:Color {
    if !nav.compact {return Color(nsColor:.windowBackgroundColor)}
    return scheme == .light ? .white:Color(.displayP3,red:31/255,green:30/255,blue:53/255)
  }
  private func tab(_ section:PreferenceSection)->some View {
    let active=section.id==nav.section.id
    let label=nav.label(section)
    let w:CGFloat=nav.compact ? (section.title=="Shortcuts" ? 63:(section.title=="Advanced" ? 64:55)):80
    return Button {
      nav.show(section.pages[0])
      focus=section.id
    } label: {
      VStack(spacing:2) {
        Image(systemName:section.symbol).font(.system(size:18,weight:.medium)).frame(height:24)
        Text(label).font(.system(size:12)).lineLimit(1).minimumScaleFactor(0.82).padding(.horizontal,2)
      }.frame(width:w,height:47)
        .foregroundStyle(active ? Color.accentColor:(contrast == .increased ? Color.primary:Color.secondary))
        .background {
          if active {
            let shape=RoundedRectangle(cornerRadius:7,style:.continuous)
            shape.fill(scheme == .dark ? Color(.displayP3,red:38/255,green:37/255,blue:65/255):.white)
              .overlay(shape.strokeBorder(contrast == .increased ? Color.primary:.white.opacity(0.12),
                lineWidth:contrast == .increased ? 2:1))
              .shadow(color:.black.opacity(scheme == .light ? 0.12:0),radius:6,y:2)
          }
        }.contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityLabel(label).accessibilityAddTraits(active ? .isSelected:[])
      .focusable().focused($focus,equals:section.id).onMoveCommand { direction in
        guard focus==section.id,direction == .left || direction == .right else {return}
        nav.move(direction == .left ? -1:1)
        focus=nav.section.id
      }
  }
  private var tabs:some View {
    HStack(spacing:1) {
      ForEach(nav.sections) {tab($0)}
    }.frame(maxWidth:.infinity).overlay(alignment:.trailing) {
      if nav.compact && nav.section.pages.count>1 {
        Menu {
          ForEach(nav.section.pages) { page in
            Button {nav.show(page)} label: {
              if page==nav.page {Label(page.rawValue,systemImage:"checkmark")}
              else {Text(page.rawValue)}
            }
          }
        } label: { Label("Pages",systemImage:"ellipsis.circle") }
          .menuStyle(.borderlessButton).fixedSize().padding(.trailing,16)
          .accessibilityLabel("More pages in "+nav.section.title)
      }
    }
  }
  private var toolbar:some View {
    VStack(spacing:0) {
      ZStack {
        Text(nav.title).font(.system(size:13,weight:.bold)).foregroundStyle(.secondary)
          .lineLimit(1).padding(.horizontal,125)
        HStack(spacing:10) {
          Spacer()
          if !nav.searching {
            Menu {
              Button {nav.resize(true)} label: {
                Label("Arc-style · 8 sections",systemImage:nav.compact ? "checkmark":"rectangle.compress.vertical")
              }
              Button {nav.resize(false)} label: {
                Label("Expanded · 10 sections",systemImage:nav.compact ? "rectangle.expand.vertical":"checkmark")
              }
            } label: {Label("Layout",systemImage:"rectangle.split.3x1")}
              .menuStyle(.borderlessButton).fixedSize().help("Choose the layout of Settings")
          }
          Button {if nav.searching {nav.show(nav.page)} else {nav.search()}} label: {
            Image(systemName:nav.searching ? "xmark.circle.fill":"magnifyingglass")
              .frame(width:26,height:26).contentShape(Rectangle())
          }.buttonStyle(.plain).help(nav.searching ? "Close search":"Search Settings")
        }.padding(.trailing,12)
      }.frame(height:28)
      if nav.searching {
        TextField("Search Settings",text:$nav.query).textFieldStyle(.roundedBorder)
          .frame(width:360,height:30).focused($focus,equals:"search")
          .onAppear {focus="search"}.onSubmit {if let first=nav.searchResults.first {nav.show(first)}}
          .frame(height:55)
      } else {tabs.frame(height:55)}
    }.padding(.bottom,4).background(Color.primary.opacity(0.045))
  }
  private var pages:some View {
    VStack(spacing:2) {
      ForEach(nav.section.pages) { item in
        Button { nav.show(item) } label: {
          HStack {
            Text(item.rawValue)
            Spacer()
            Image(systemName:"chevron.right").imageScale(.small).foregroundStyle(.secondary)
          }.padding(.horizontal,10).frame(height:32)
            .background(Color.primary.opacity(nav.page==item ? 0.09:0),in:RoundedRectangle(cornerRadius:7))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(nav.page==item ? .isSelected:[])
      }
      Spacer()
    }.padding(.horizontal,10).padding(.top,16).frame(width:179)
  }
  private var results:some View {
    ScrollView {
      LazyVStack(spacing:4) {
        if nav.searchResults.isEmpty {Text("No settings found").foregroundStyle(.secondary).padding(32)}
        ForEach(nav.searchResults) { page in
          Button {nav.show(page)} label: {
            HStack {
              let section=nav.sections.first(where:{$0.pages.contains(page)})
              Label(page.rawValue,systemImage:section?.symbol ?? "gear").fontWeight(.medium)
              Spacer()
              Text(section?.title ?? "").foregroundStyle(.secondary)
              Image(systemName:"chevron.right").foregroundStyle(.secondary)
            }.padding(.horizontal,12).frame(height:38)
              .background(.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:8))
          }.buttonStyle(.plain)
        }
      }.padding(20).frame(maxWidth:596)
    }
  }
  var body:some View {
    VStack(spacing:0) {
      toolbar
      Divider().frame(height:1)
      if nav.searching {results}
      else {
        HStack(spacing:0) {
          if !nav.compact && nav.section.pages.count>1 {pages;Divider().frame(width:1)}
          Group {
            if nav.page == .shortcuts {ShortcutPane(nav:nav,m:m)}
            else {PreferenceForm(nav:nav,m:m)}
          }.id(nav.page).frame(width:684).frame(maxWidth:.infinity,maxHeight:.infinity)
        }
      }
    }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
      .background(paper).ignoresSafeArea()
  }
}
