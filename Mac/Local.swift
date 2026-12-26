import SwiftUI

struct Addon: Identifiable {
  let id: String, name: String, version: String
}
extension Store {
  func refreshAddons() {
    guard localFiles else { return }
    let profile = state.space.profile
    engine(profile).send("extensions") { [weak self] r in
      guard let self, self.state.space.profile == profile else { return }
      self.addons = (r["extensions"] as? [Object] ?? []).compactMap { item in
        guard let id = item["id"] as? String, let name = item["name"] as? String,
          let version = item["version"] as? String
        else { return nil }
        return Addon(id: id, name: name, version: version)
      }
    }
  }
  func loadAddon(_ dir: URL) {
    guard localFiles else { return }
    engine(state.space.profile).send("load", ["text": dir.resolvingSymlinksInPath().path]) {
      [weak self] r in
      if let error = r["error"] as? String { self?.notice = error }
      self?.refreshAddons()
    }
  }
  func unload(_ id: String) {
    guard localFiles else { return }
    engine(state.space.profile).send("remove", ["text": id]) { [weak self] _ in
      self?.refreshAddons()
    }
  }
}
struct LocalControls: View {
  @ObservedObject var m: Store
  func directory(_ message: String) -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.message = message
    return panel.runModal() == .OK ? panel.url : nil
  }
  var body: some View {
    Section("Local window") {
      Button("Choose Downloads Folder…") {
        if let dir = directory("Allow this window to save downloads here for this session.") {
          m.setDownloadFolder(dir)
        }
      }
      if let dir = m.downloadDir { Text(dir.path).lineLimit(1).truncationMode(.middle) }
      Button("Load Unpacked Extension…") {
        if let dir = directory(
          "Choose a trusted Manifest V3 folder. Its scripts can access matching pages in this profile until you close the window."
        ) {
          m.loadAddon(dir)
        }
      }
      ForEach(m.addons) { a in
        HStack {
          Text("\(a.name)  \(a.version)")
          Spacer()
          Button("Unload") { m.unload(a.id) }
        }
      }
    }
  }
}
