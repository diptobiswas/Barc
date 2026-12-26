import Foundation
import SwiftUI

struct LinkRoute: Codable, Equatable {
  var pattern = "", style = "contains"
  var little = false
  var space = 0
  var key = ""

  static func normalize(_ text: String) -> String {
    var result = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if let end = result.range(of: "://") { result = String(result[end.upperBound...]) }
    if result.hasPrefix("www.") { result.removeFirst(4) }
    return result
  }
  static func host(_ text: String) -> String? {
    let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let url = URL(string: value.contains("://") ? value : "https://" + value),
          let host = url.host?.lowercased(), !host.isEmpty else { return nil }
    return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
  }
  static func path(_ text: String) -> String {
    var path = normalize(text).prefix { $0 != "#" && $0 != "?" }
    while path.last == "/" { path.removeLast() }
    return String(path)
  }
  func matches(_ raw: String) -> Bool {
    guard !Self.normalize(pattern).isEmpty else { return false }
    switch style {
    case "contains": return Self.normalize(raw).contains(Self.normalize(pattern))
    case "equals": return !Self.path(pattern).isEmpty && Self.path(raw) == Self.path(pattern)
    case "host": return Self.host(pattern) != nil && Self.host(pattern) == Self.host(raw)
    default: return false
    }
  }
  func destination(_ s: Workspace) -> String {
    let title = s.spaces.first(where: { $0.id == space })?.name ?? "Most Recent Space"
    return little ? "Little Barc · " + title : title
  }
}

struct Preference: Codable { var name: String, value: Bool }
struct ProfileName: Codable { var id = 0, key = "", name: String }
struct SiteChoice: Codable { var host: String, key = "", profile = 0 }
struct Pick: Codable {
  let query: String, url: String, title: String
  var tab = false, at = 0, key = "", profile = 0
}
struct HistoryCatalog: Codable { var profile = 0, key = "", name: String, count: Int }
struct BrowserSettings: Codable {
  var width = 328
  var rowHeight: Int?, textSize: Int?, favoritesPerRow:Int?
  var sleepMinutes: Int?, keepSites: [String]?, lifetimes: [Lifetime]?
  var recents:Int?, suggestions:Int?
  var keyUndo:String?
  var portraitPosition:Int?,portraitBackground:String?,portraitWatermark:Bool?
  var readerFont:String?,readerSize:Int?,readerWidth:String?,readerTheme:String?
  var bindings:[KeyChoice]?,windowOrder:String?,memberName:String?,dockIcon:String?
  var memberSince:Int?, memberTint:Int?
  var routes: [LinkRoute] = []
  var fallback = LinkRoute()
  var flags: [Preference] = []
  var labels: [ProfileName] = []
  var sites: [SiteChoice] = []
  var picks: [Pick] = []
  var catalogs: [HistoryCatalog]?
}
struct Migration: Encodable {
  var width = 0, routing = false
  var routes: [LinkRoute] = []
  var fallback = LinkRoute()
  var flags: [Preference] = []
  var labels: [ProfileName] = []
  var sites: [SiteChoice] = []
  var picks: [Pick] = []
  var catalogs: [HistoryCatalog]?
}

extension Workspace {
  var prefs: BrowserSettings { settings ?? BrowserSettings() }
  func flag(_ name: String, _ initial: Bool = false) -> Bool {
    settings?.flags.first { $0.name == name }?.value ?? initial
  }
  func profileName(_ id: Int) -> String {
    if let name = settings?.labels.first(where: { $0.id == id })?.name { return name }
    return id == 1 ? "Default" : (spaces.first(where: { $0.profile == id })?.name ?? "Profile \(id)")
  }
  var profiles: [Int] {
    var seen = Set<Int>()
    return spaces.compactMap { seen.insert($0.profile).inserted ? $0.profile : nil }
  }
  func external(_ url: URL) -> LinkRoute {
    let matched = prefs.routes.first { $0.matches(url.absoluteString) }
    var route = matched ?? prefs.fallback
    if !spaces.contains(where: { $0.id == route.space }) {
      route.space = current
      if route.little, let h = LinkRoute.host(url.absoluteString),
         let p = prefs.sites.first(where: { $0.host == h })?.profile,
         let destination = spaces.first(where: { $0.profile == p }) {
        route.space = space.profile == p ? current : destination.id
      }
    }
    return route
  }
}

extension Store {
  func flagBinding(_ name: String, _ initial: Bool = false) -> Binding<Bool> {
    Binding(get: { self.state.flag(name, initial) }, set: { self.send("flag", 0, name, "", $0 ? 1 : 0) })
  }
  func saveRoute(_ r: LinkRoute, index: Int? = nil, fallback: Bool = false) {
    send(fallback ? "defaultRoute" : "route", (index ?? -1) + 1, r.pattern, r.style, r.space, peer: r.little ? 1 : 0)
  }
}

struct RouteDestination: View {
  let state: Workspace
  @Binding var item: LinkRoute
  var body: some View {
    Menu {
      ForEach([false, true], id: \.self) { little in
        Section(little ? "Little Barc" : "New Tab") {
          Button("Most Recent Space") { item.little = little; item.space = 0 }
          ForEach(state.spaces) { space in
            Button(space.name + " · " + state.profileName(space.profile)) {
              item.little = little
              item.space = space.id
            }
          }
        }
      }
    } label: {
      Text(item.destination(state)).lineLimit(1)
    }.frame(maxWidth: 195)
  }
}
struct LinkRules: View {
  @ObservedObject var m: Store
  @State private var edit = LinkRoute()
  @State private var index: Int? = nil
  @State private var testAddress = ""
  private var routes: [LinkRoute] { m.state.prefs.routes }
  private func title(_ rule: LinkRoute) -> String {
    rule.style == "host" ? "Host equals" : rule.style == "equals" ? "Is equal to" : "Contains"
  }
  var body: some View {
    Section("Links from other apps") {
      Toggle("Peek at links to other sites from pins", isOn: m.flagBinding("peek",true))
      Toggle("Also Peek from unpinned tabs", isOn:m.flagBinding("peekEveryTab")).disabled(!m.state.flag("peek",true))
      Toggle("Shift-click to Peek", isOn: m.flagBinding("shiftPeek",true))
      Toggle("Show a toolbar at the top edge of a Peek",isOn:m.flagBinding("peekToolbar"))
      Toggle("Command-click Expand to replace the source tab",isOn:m.flagBinding("peekReplace"))
      Toggle("Option-Command-click opens Little Barc", isOn: m.flagBinding("littleLinks",true))
      LittleEverywhere(m:m)
      LabeledContent("Default destination") {
        RouteDestination(state: m.state, item: Binding(get: { m.state.prefs.fallback },
          set: { m.saveRoute($0, fallback: true) }))
      }
      ForEach(Array(routes.enumerated()), id: \.offset) { i, rule in
        HStack {
          Button {
            edit = rule
            index = i
          } label: {
            VStack(alignment: .leading) {
              Text(title(rule) + " “" + rule.pattern + "”").lineLimit(1)
              Text(rule.destination(m.state)).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
          }.buttonStyle(.plain)
          Tool("Earlier", "chevron.up") { m.send("swapRoutes", i, "", "", i - 1); index = nil }.disabled(i == 0)
          Tool("Later", "chevron.down") { m.send("swapRoutes", i, "", "", i + 1); index = nil }.disabled(i + 1 == routes.count)
          Tool("Delete Rule", "minus.circle") { m.send("deleteRoute", i); index = nil }
        }
      }
      HStack {
        Picker("URL", selection: $edit.style) {
          Text("Contains").tag("contains")
          Text("Is equal to").tag("equals")
          Text("Host equals").tag("host")
        }.frame(maxWidth: 144)
        TextField("Address", text: $edit.pattern, prompt: Text("example.com")).labelsHidden()
        RouteDestination(state: m.state, item: $edit)
      }
      HStack {
        Text("The first matching rule wins.").foregroundStyle(.secondary)
        Spacer()
        if index != nil { Button("Cancel") { index = nil; edit = LinkRoute() } }
        Button(index == nil ? "Add Rule" : "Save Rule") {
          m.saveRoute(edit, index: index)
          index = nil
          edit = LinkRoute()
        }.disabled(edit.pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
      TextField("Test a link", text: $testAddress, prompt: Text("https://example.com"))
      if let url = URL(string: testAddress), url.host != nil {
        Text(m.state.external(url).destination(m.state)).foregroundStyle(.secondary)
      }
      ForEach(m.state.prefs.sites, id: \.host) { choice in
        LabeledContent(choice.host) {
          Text(m.state.profileName(choice.profile))
          Tool("Forget site choice", "xmark.circle") { m.send("siteProfile", 0, choice.host) }
        }
      }
    }
  }
}
