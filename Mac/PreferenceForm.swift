import SwiftUI
import AppKit

extension SettingsNavigation {
  func returnToBrowser(_ action:()->Void) {
    window?.close()
    if !fixture {model.window?.makeKeyAndOrderFront(nil)}
    action()
  }
}

struct DefaultBrowser:View {
  @State private var status=""
  @State private var changing=false
  @State private var isDefault=false
  @State private var confirm=false
  private func refresh() {
    guard !fixture else {return}
    isDefault=["http","https"].allSatisfy { scheme in
      guard let url=URL(string:scheme+"://example.com/") else {return false}
      return NSWorkspace.shared.urlForApplication(toOpen:url)?.standardizedFileURL==Bundle.main.bundleURL.standardizedFileURL
    }
  }
  @MainActor private func assign() async {
    guard !fixture else {return}
    changing=true
    defer {changing=false;refresh()}
    do {
      for scheme in ["https","http"] {
        try await NSWorkspace.shared.setDefaultApplication(at:Bundle.main.bundleURL,toOpenURLsWithScheme:scheme)
      }
      status=""
    } catch {status=error.localizedDescription}
  }
  var body:some View {
    HStack(spacing:12) {
      Image(nsImage:DockArt.icon("Original")).resizable().frame(width:33,height:33)
      VStack(alignment:.leading) {
        Text(isDefault ? "Barc is your default browser":"Make Barc your default browser").font(.headline)
        if !status.isEmpty {Text(status).font(.caption).foregroundStyle(.secondary)}
      }
      Spacer()
      if !isDefault {
        Button(changing ? "Confirm in the Dialog…":"Make Default") {confirm=true}.disabled(changing)
          .alert("Change the default browser on this Mac?",isPresented:$confirm) {
            Button("Cancel",role:.cancel) {}
            Button("Continue") {Task {await assign()}}
          } message: {
            Text("Other apps will open web links in this experimental build. Blood Browser is still in development. Use test pages only.")
          }
      }
    }.padding(10).background(Color.primary.opacity(0.06),in:RoundedRectangle(cornerRadius:10))
      .onAppear {refresh()}.onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) {_ in refresh()}
  }
}

private struct ProfileEntry:View {
  @ObservedObject var m:Store
  let id:Int
  @State private var editing=false
  @State private var draft=""
  var body:some View {
    HStack {
      Image(systemName:id==m.state.space.profile ? "person.crop.circle.fill.badge.checkmark":"person.crop.circle")
        .font(.title2).foregroundStyle(.secondary)
      VStack(alignment:.leading,spacing:3) {
        Text(m.state.profileName(id)).fontWeight(.medium)
        Text(m.state.spaces.filter {$0.profile==id}.map(\.name).joined(separator:", ")).foregroundStyle(.secondary)
      }
      Spacer()
      Button("Rename…") {draft=m.state.profileName(id);editing=true}
        .popover(isPresented:$editing) {
          VStack(alignment:.leading,spacing:12) {
            TextField("Profile name",text:$draft).textFieldStyle(.roundedBorder)
            HStack {
              Spacer()
              Button("Cancel") {editing=false}.keyboardShortcut(.cancelAction)
              Button("Done") {m.send("profileName",id,draft);editing=false}
                .disabled(draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || draft.count>80)
                .keyboardShortcut(.defaultAction)
            }
          }.padding().frame(width:260)
        }
    }
  }
}

struct PreferenceForm:View {
  @ObservedObject var nav:SettingsNavigation
  @ObservedObject var m:Store
  @State private var domain=""
  @State private var siteProfile=0
  @State private var clearing=""
  @State private var status=""
  private var current:String {m.state.profileName(m.state.space.profile)}
  private var engineVersion:String { "Blood Browser 0.1.1" }
  private var appVersion:String {
    let info=Bundle.main.infoDictionary
    return (info?["CFBundleShortVersionString"] as? String ?? "") + " (" + (info?["CFBundleVersion"] as? String ?? "") + ")"
  }
  private var general:some View {
    Group {
      DefaultBrowser()
      Section("Search") {
        Picker("Search engine",selection:Binding(get:{m.state.search},set:{m.send("search",0,$0)})) {
          ForEach(["Google","DuckDuckGo","Bing","Ecosia"],id:\.self) {Text($0)}
        }
        Button("Manage site search…") {nav.show(.commandBar)}
      }
      Section("Downloads") {
        LabeledContent("Save downloads to") {
          Button(m.destination.lastPathComponent+"…") {
            if let folder=LocalControls(m:m).directory("Choose a download folder.") {m.setDownloadFolder(folder)}
          }.help(m.destination.path)
        }
      }
      Section("Windows") {
        Toggle("Restore windows from the last session",isOn:m.flagBinding("restoreWindows",true))
        Toggle("Reset pinned tabs when Barc opens",isOn:m.flagBinding("resetPinsAtLaunch"))
        Toggle("Use the classic New Window chooser",isOn:m.flagBinding("windowChooser"))
        Button("Change Window Order…") {Desktop.shared.chooseWindow(m)}
        Button("Edit Spaces & Themes…") {nav.returnToBrowser {m.pane = .spaces}}
        Button("Import from Another Browser…") {nav.returnToBrowser {m.startImport()}}
          .disabled(m.isPrivate || m.isolatedList)
      }
    }
  }
  private var profiles:some View {
    Group {
      Section("Profiles") {
        ForEach(m.state.profiles,id:\.self) {ProfileEntry(m:m,id:$0)}
        HStack {
          Button("New Profile…") {nav.returnToBrowser {m.newSpace(true)}}
          Button("Assign a profile to a Space…") {nav.returnToBrowser {m.pane = .spaces}}
        }
      }
      Section(current) {
        ArchiveSetting(m:m)
        Button("Choose profiles for websites…") {nav.show(.containers)}
      }
    }
  }
  private var containers:some View {
    Section("Open sites with a profile") {
      Text("These preferences apply when a link from another app opens in Little Barc.")
        .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
      ForEach(m.state.prefs.sites,id:\.host) { rule in
        LabeledContent(rule.host) {
          Text(m.state.profileName(rule.profile))
          Tool("Forget site choice","xmark.circle") {m.send("siteProfile",0,rule.host)}
        }
      }
      HStack {
        TextField("Website",text:$domain,prompt:Text("example.com"))
        Picker("Profile",selection:$siteProfile) {
          Text(current).tag(0)
          ForEach(m.state.profiles.filter {$0 != m.state.space.profile},id:\.self) {id in Text(m.state.profileName(id)).tag(id)}
        }.labelsHidden().frame(width:140)
        Button("Add") {
          if let host=LinkRoute.host(domain) {
            m.send("siteProfile",0,host,"",siteProfile==0 ? m.state.space.profile:siteProfile)
            domain=""
          }
        }.disabled(LinkRoute.host(domain)==nil)
      }
      Button("Manage link destinations…") {nav.show(.views)}
    }
  }
  @ViewBuilder private var tabs:some View {
    switch nav.page {
    case .addressBar,.sidebar,.pages,.newTabs:
      ShelfSettings(m:m,page:nav.page)
      if nav.page == .sidebar {FavoriteSettings(m:m)}
      if nav.page == .sidebar || nav.page == .newTabs {
        Section("Folders") {
          Toggle("Preview closed folders on hover",isOn:m.flagBinding("folderPreviews",true))
          Toggle("Open folders on cards",isOn:Binding(get:{m.state.folderCards == true},set:{m.send("folderCards",0,"","",$0 ? 1:0)}))
          Toggle("Show loaded tabs in closed folders",isOn:Binding(get:{m.state.showLoaded == true},set:{m.send("showLoaded",0,"","",$0 ? 1:0)}))
        }
      }
      if nav.page == .pages {SplitSettings(m:m)}
    case .previews:
      Section("Media") {
        Toggle("Sidebar player",isOn:m.flagBinding("player",true))
        Toggle("Player with artwork",isOn:m.flagBinding("artPlayer"))
        Toggle("Automatic Picture in Picture",isOn:m.flagBinding("autoPiP",true))
        Toggle("Also when you switch to another Space",isOn:m.flagBinding("spacePiP"))
          .disabled(!m.state.flag("autoPiP",true))
      }
    case .commandBar:CommandOptions(m:m)
    case .views:LinkRules(m:m)
    case .behavior:MemorySettings(m:m)
    default:EmptyView()
    }
  }
  private var privacy:some View {
    Group {
      Section(current) {
        Text(m.family.archive==nil ? "Website data stays in memory for this session." :
          "Barc saves tabs and history locally. Website data uses a separate encrypted store for each profile.")
          .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        Toggle("Allow websites to get your theme data",isOn:m.flagBinding("themeData",true))
          .disabled(m.isPrivate)
        HStack {
          Button("Clear History…") {clearing="history"}
          Button("Clear Cookies…") {clearing="cookies"}
        }.alert("Clear \(clearing) for \(current)?",isPresented:Binding(get:{!clearing.isEmpty},set:{if !$0 {clearing=""}})) {
          Button("Cancel",role:.cancel) {}
          Button("Clear",role:.destructive) {clear(clearing)}
        }
        if !status.isEmpty {Text(status).foregroundStyle(.secondary)}
      }
      Rules(m:m)
    }
  }
  func clear(_ type:String) {
    if type=="history" {
      status=m.send("clearHistory") ? "History cleared.":"Couldn’t clear history."
    } else if type=="cookies" {
      let engine=m.engine(m.state.space.profile)
      engine.send("cookies") {response in
        if let issue=response["error"] as? String {status=issue}
        else {engine.sites?.changed();status="Cookies cleared."}
      }
    }
  }
  private var reports:some View {
    TimelineView(.periodic(from:.now,by:1)) { _ in
      let live=Array(m.pages.values)
      let bytes=live.reduce(0) {$0+$1.frames.bytes}
      Section("This window · live") {
        LabeledContent("Tabs in memory",value:String(live.count))
        LabeledContent("Active profiles",value:String(m.family.engines.count))
        LabeledContent("Full frames",value:String(live.reduce(0) {$0+$1.frames.full}))
        LabeledContent("Partial frames",value:String(live.reduce(0) {$0+$1.frames.patches}))
        LabeledContent("Frame data",value:ByteCountFormatter.string(fromByteCount:Int64(bytes),countStyle:.binary))
        LabeledContent("Rejected frames",value:String(live.reduce(0) {$0+$1.frames.errors}))
        Text("Counts restart when pages unload. These measurements stay on this Mac.").foregroundStyle(.secondary)
      }
    }
  }
  @ViewBuilder private var system:some View {
    switch nav.page {
    case .about:
      Section {
        VStack(spacing:6) {
          Image(nsImage:DockArt.icon(m.state.prefs.dockIcon ?? "Original")).resizable().frame(width:124,height:124)
          Text("Barc").font(.title.bold())
          Text("Version \(appVersion)").foregroundStyle(.secondary)
          Text(engineVersion)
        }.frame(maxWidth:.infinity).padding()
        Text("Experimental build. Use test pages only.").foregroundStyle(.secondary)
        Button("Open License Folder") {
          if !fixture,let folder=Bundle.main.resourceURL?.appendingPathComponent("Licenses") {NSWorkspace.shared.open(folder)}
        }
      }
    case .reports:reports
    case .privacy:privacy
    case .extensions:
      Section("Boosts") {
        Toggle("Enable Boosts",isOn:m.flagBinding("boostsEnabled",true))
      }
      if m.localFiles {LocalControls(m:m).onAppear {m.refreshAddons()}}
      else {
        Section("Developer extensions") {
          Text("Load a trusted Manifest V3 folder in a Local Window. Its scripts can read matching pages until you close that window.")
            .fixedSize(horizontal:false,vertical:true)
          Button("New Local Window…") {nav.returnToBrowser {Desktop.shared.runAction("New Local Window…",in:m)}}
        }
      }
    case .environment:
      Section("Environment") {
        LabeledContent("macOS",value:ProcessInfo.processInfo.operatingSystemVersionString)
        LabeledContent("Barc",value:appVersion)
        LabeledContent("Engine",value:engineVersion)
        LabeledContent("Window",value:m.localFiles ? "Local":(m.isPrivate ? "Private":"Regular"))
        LabeledContent("Profile",value:current)
        Button("Rendering Report…") {nav.show(.reports)}
        Button("Extensions…") {nav.show(.extensions)}
        Button("Privacy…") {nav.show(.privacy)}
      }
      Section("Layout") {
        Picker("Settings",selection:Binding(get:{nav.compact},set:{nav.resize($0)})) {
          Text("Classic").tag(true)
          Text("Expanded").tag(false)
        }.pickerStyle(.segmented)
      }
    default:EmptyView()
    }
  }
  private var maxOptions:some View {
    Section("Ask Barc") {
      Text("Type “Ask Barc” and a question in the command bar to review a draft. Private windows block questions.")
        .fixedSize(horizontal:false,vertical:true)
      Toggle("Ask on Page",isOn:m.flagBinding("askOnPage"))
      Toggle("Include the page title in the preview",isOn:m.flagBinding("draftTitle"))
      Toggle("Include the page origin in the preview",isOn:m.flagBinding("draftOrigin"))
      Button("Ask Barc…") {nav.returnToBrowser {Desktop.shared.review(m)}}
        .disabled(!m.allowsQuestion)
      Text("Use Apple Intelligence on this Mac or review a single API request to OpenAI, Claude or Gemini.").foregroundStyle(.secondary)
    }
  }
  var body:some View {
    if nav.page == .sync {MemberArea(nav:nav,m:m)}
    else if nav.page == .appIcon {DockPicker(m:m)}
    else {
      Form {
        switch nav.page {
        case .general:general
        case .profiles:profiles
        case .containers:containers
        case .max,.agents:maxOptions
        case .about,.environment,.reports,.privacy,.extensions:system
        default:tabs
        }
      }.formStyle(.grouped).scrollContentBackground(.hidden).padding(.horizontal,44)
    }
  }
}
