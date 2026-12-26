import SwiftUI

struct Rule: Codable {
  let profile: Int, kind: String, name: String, target: String
}
extension Store {
  func patterns(_ profile: Int) -> [String] {
    state.rules.filter { $0.kind == "block" && $0.profile == profile }.map(\.target)
  }
}

struct Rules: View {
  @ObservedObject var m: Store
  @State private var name = ""
  @State private var address = ""
  @State private var pattern = ""
  var valid: Bool {
    guard let u = URL(string: address), u.host != nil, ["http", "https"].contains(u.scheme),
      u.user == nil, u.password == nil
    else { return false }
    return !name.isEmpty && !name.contains(where: { $0.isWhitespace })
  }
  func list(_ kind: String) -> some View {
    ForEach(
      m.state.rules.filter { $0.profile == m.state.space.profile && $0.kind == kind }, id: \.name
    ) { rule in
      HStack {
        if kind != "block" { Text(rule.name).bold() }
        Text(rule.target).lineLimit(1).foregroundStyle(.secondary)
        Spacer()
        Button("Remove") { m.send(kind, 0, rule.name) }
      }
    }
  }
  var body: some View {
    Section("Quick Actions in this profile") {
      TextField("Alias", text: $name)
      TextField("Destination", text: $address, prompt: Text("https://example.com"))
      Button("Save Quick Action") {
        m.send("alias", 0, name, address)
        name = ""
        address = ""
      }.disabled(!valid)
      list("alias")
    }
    Section("Blocked requests in this profile") {
      TextField("URL pattern", text: $pattern, prompt: Text("*://example.com/ads/*"))
      Button("Block Matching Requests") {
        m.send("block", 0, pattern, pattern)
        pattern = ""
      }.disabled(pattern.isEmpty || pattern.contains(where: { $0.isWhitespace }))
      list("block")
    }
  }
}

struct FileRequest: Equatable {
  let id = UUID()
  let node: Int
  let many: Bool
  let address: String
}
struct FilePrompt: View {
  @ObservedObject var page: Page
  let model: Store
  let request: FileRequest
  var body: some View {
    HStack {
      Group {
        Text("Allow \(URL(string: request.address)?.host ?? "this page") to read a file?")
        Button("Choose…") {
          let panel = NSOpenPanel()
          panel.allowsMultipleSelection = request.many
          panel.canChooseDirectories = false
          panel.message = "Only choose test files. This page can send their contents elsewhere."
          if panel.runModal() == .OK {
            page.provide(request, urls: panel.urls) { r in
              if let error = r["error"] as? String { model.notice = error }
            }
          } else if page.chooser == request {
            page.chooser = nil
          }
        }
      }
      Button("Dismiss") { page.chooser = nil }
    }.padding(10).background(.background, in: RoundedRectangle(cornerRadius: 14)).glass(14).padding(
      15)
  }
}
