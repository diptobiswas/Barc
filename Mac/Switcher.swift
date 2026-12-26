import SwiftUI

extension Store {
  func closeTab(_ t: Tab, unload: Bool = false,fromMenu:Bool=false) {
    guard t.kind == "page", t.rank > 0 || unload else {
      send("close", t.id)
      return
    }
    let next = recent.first { id in id != t.id && state.visible.contains { $0.id == id } } ?? 0
    send(unload ? "unload" : "shelve", t.id, "", fromMenu ? "menu":"", next)
  }
  func cycle(_ delta: Int) {
    if switcher.isEmpty {
      if pane != .peek { dismiss() }
      let profile = state.space.profile
      let first = recent.compactMap { state.tab($0) }.filter { state.profile($0) == profile }
      let rest = state.visible.filter { !recent.contains($0.id) && !deselected.contains($0.id) }
        .sorted { $0.touched > $1.touched }
      let ids = (first + rest).map(\.id)
      guard ids.count > 1 else { return }
      selection = ids.firstIndex(of: state.space.active) ?? 0
      switcher = ids
    }
    selection = (selection + switcher.count + delta) % switcher.count
  }
  func finishCycle(_ index: Int? = nil) {
    let i = index ?? selection
    guard switcher.indices.contains(i) else { return }
    let id = switcher[i]
    switcher = []
    // A favorite can appear in every Space with this profile. Go back
    // to the one where the user viewed it rather than staying here.
    if let dest = lastSpace[id], dest != state.current, let t = state.tab(id),
      state.spaces.contains(where: { $0.id == dest && $0.profile == state.profile(t) })
    {
      send("stageSpace", dest)
    }
    send("choose", id)
    if pane != .peek { dismiss() }
  }
}
struct Switcher: View {
  @ObservedObject var m: Store
  var body: some View {
    let start = max(0, min(m.selection - 1, m.switcher.count - 4))
    HStack(spacing: 10) {
      ForEach(start..<min(start + 4, m.switcher.count), id: \.self) { i in
        if let t = m.state.tab(m.switcher[i]) {
          Button {
            m.finishCycle(i)
          } label: {
            VStack(alignment: .leading, spacing: 10) {
              ZStack {
                RoundedRectangle(cornerRadius: 9).fill(.secondary.opacity(0.12))
                if let frame = m.pages[t.id]?.lastFrame {
                  Image(decorative: frame, scale: 2).resizable().scaledToFill()
                } else {
                  Image(systemName: t.symbol).font(.largeTitle)
                }
              }.frame(width: 142, height: 96).clipShape(RoundedRectangle(cornerRadius: 9))
              Label(t.name, systemImage: t.symbol).lineLimit(1).frame(
                width: 142, alignment: .leading)
            }.padding(8).background(
              .primary.opacity(m.selection == i ? 0.22 : 0), in: RoundedRectangle(cornerRadius: 13))
          }.buttonStyle(.plain)
        }
      }
    }.padding(12).foregroundStyle(.white).background(
      Color(white: 0.11).opacity(0.94), in: RoundedRectangle(cornerRadius: 22)
    ).glass(22).environment(\.colorScheme, .dark).shadow(radius: 20)
  }
}
