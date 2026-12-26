import SwiftUI
import UniformTypeIdentifiers

struct SplitSlot: Codable, Identifiable {
  let tab: Int
  let lane: Int
  let length: Int
  let depth: Int
  var id: Int { tab }
}
struct SplitGroup: Codable {
  let space: Int
  let slots: [SplitSlot]
  let focus: Int
  let vertical: Bool

  func layout(grid: Bool) -> [[SplitSlot]] {
    if grid && slots.count == 4 && Set(slots.map(\.lane)).count == 4 {
      return [[slots[0], slots[2]], [slots[1], slots[3]]]
    }
    return slots.reduce(into: [[SplitSlot]]()) { result, slot in
      if result.last?.last?.lane == slot.lane { result[result.count - 1].append(slot) }
      else { result.append([slot]) }
    }
  }
}

struct SplitPlan {
  struct Item: Identifiable {
    let id: Int
    let frame: CGRect
  }
  struct Handle: Identifiable {
    let frame: CGRect
    let left, right: Int
    let vertical: Bool
    let stack, grid: Bool
    let first, second: CGFloat
    var id: String { "\(stack)-\(left)-\(right)" }
    func ratio(_ delta: CGFloat) -> Int {
      let sum = max(1, first + second)
      let minimum = min(220, sum / 2)
      let value = max(minimum, min(sum - minimum, first + delta))
      if abs(value - sum / 2) < 12 { return 5000 }
      return Int((10000 * value / sum).rounded())
    }
  }
  var panes = [Item]()
  var dividers = [Handle]()
  static let gap: CGFloat = 10
  static func lengths(_ weights: [Int], _ span: CGFloat) -> [CGFloat] {
    guard !weights.isEmpty else { return [] }
    let n = weights.count
    var left = max(0, span - gap * CGFloat(n - 1))
    let minimum = min(220, left / CGFloat(n))
    var indices = Set(weights.indices)
    var sizes = [CGFloat](repeating: 0, count: n)
    // Fix the constrained panes first. Redistribute the remaining space.
    while !indices.isEmpty {
      let sum = indices.reduce(0.0) { $0 + CGFloat(weights[$1]) }
      let unit = left / (sum == 0 ? CGFloat(indices.count) : sum)
      let small = indices.filter { (sum == 0 ? 1 : CGFloat(weights[$0])) * unit < minimum }
      if small.isEmpty {
        for i in indices { sizes[i] = (sum == 0 ? 1 : CGFloat(weights[i])) * unit }
        break
      }
      for i in small {
        sizes[i] = minimum
        left -= minimum
        indices.remove(i)
      }
    }
    var previous: CGFloat = 0
    var value: CGFloat = 0
    for i in sizes.indices {
      value += sizes[i]
      let edge = (2 * value).rounded() / 2
      sizes[i] = max(0, edge - previous)
      previous = edge
    }
    return sizes
  }

  init(_ group: SplitGroup, grid enabled: Bool, _ size: CGSize) {
    let lanes = group.layout(grid: enabled)
    let grid = enabled && group.slots.count == 4 && Set(group.slots.map(\.lane)).count == 4
    let flip = group.vertical
    let width = flip ? size.height : size.width
    let height = flip ? size.width : size.height
    let widths = Self.lengths(lanes.map { $0[0].length }, width)
    func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
      flip ? CGRect(x: y, y: x, width: h, height: w) : CGRect(x: x, y: y, width: w, height: h)
    }
    var x: CGFloat = 0
    for (i, lane) in lanes.enumerated() {
      let heights = Self.lengths(lane.map(\.depth), height)
      var y: CGFloat = 0
      for (j, slot) in lane.enumerated() {
        panes.append(Item(id: slot.tab, frame: rect(x, y, widths[i], heights[j])))
        y += heights[j]
        if j + 1 < lane.count {
          dividers.append(Handle(frame: rect(x, y, widths[i], Self.gap), left: slot.tab,
            right: lane[j + 1].tab, vertical: !flip, stack: true, grid: grid,
            first: heights[j], second: heights[j + 1]))
          y += Self.gap
        }
      }
      x += widths[i]
      if i + 1 < lanes.count {
        dividers.append(Handle(frame: rect(x, 0, Self.gap, height), left: lane[0].tab,
          right: lanes[i + 1][0].tab, vertical: flip, stack: false, grid: grid,
          first: widths[i], second: widths[i + 1]))
        x += Self.gap
      }
    }
  }
}

struct SplitBoard<Content: View>: View {
  @ObservedObject var m: Store
  let group: SplitGroup
  @ViewBuilder let page: (Int) -> Content
  var body: some View {
    GeometryReader { geometry in
      let plan = SplitPlan(group, grid: m.state.splitGrid == true, geometry.size)
      ZStack(alignment: .topLeading) {
        ForEach(plan.panes) { pane in
          VStack(spacing: 0) {
            if let tab = m.state.tab(pane.id) {
              PaneBar(m: m, tab: tab, group: group).opacity(m.pageBarOpacity(pane.id))
            }
            page(pane.id)
          }
          .frame(width: pane.frame.width, height: pane.frame.height)
          .background(.white.opacity(m.elsewhere.contains(pane.id) ? 0:0.78), in: RoundedRectangle(cornerRadius: 7))
          .clipShape(RoundedRectangle(cornerRadius: 7))
          .overlay(RoundedRectangle(cornerRadius: 7).stroke(
            .white.opacity(pane.id == group.focus ? 0.97 : 0.16), lineWidth: pane.id == group.focus ? 2 : 1))
          .modifier(PaneDrop(m: m, target: pane.id))
          .offset(x: pane.frame.minX, y: pane.frame.minY)
        }
        ForEach(plan.dividers) { bar in
          ResizeBar(m: m, bar: bar)
            .frame(width: bar.frame.width, height: bar.frame.height)
            .offset(x: bar.frame.minX, y: bar.frame.minY)
        }
      }
    }
  }
}

private struct ResizeBar: View {
  @ObservedObject var m: Store
  let bar: SplitPlan.Handle
  @State private var start: SplitPlan.Handle?
  @State private var hover = false
  @State private var snapped = false
  func adjust(_ value: Int) {
    let op = bar.grid ? (bar.stack ? "gridDepth" : "gridLength") : (bar.stack ? "paneDepth" : "paneLength")
    m.send(op, bar.left, "", "", value, peer: bar.right)
  }
  var body: some View {
    ZStack {
      Color.clear
      Capsule().fill(.black.opacity(hover ? 0.44 : 0.2))
        .frame(width: bar.vertical ? 24 : 2, height: bar.vertical ? 2 : 24)
    }
    .contentShape(Rectangle().inset(by: -3))
    .onHover { entered in
      guard entered != hover else { return }
      hover = entered
      if entered { (bar.vertical ? NSCursor.resizeUpDown : NSCursor.resizeLeftRight).push() }
      else { NSCursor.pop() }
    }
    .onDisappear { if hover { NSCursor.pop(); hover = false } }
    .onTapGesture(count: 2) { adjust(5000) }
    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
      .onChanged { v in
        if start == nil { start = bar }
        let value = (start ?? bar).ratio(bar.vertical ? v.translation.height : v.translation.width)
        if value == 5000 && !snapped && !fixture {
          NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        snapped = value == 5000
        adjust(value)
      }
      .onEnded { _ in start = nil; snapped = false })
    .accessibilityElement()
    .accessibilityLabel("Resize split panes")
    .accessibilityAdjustableAction { direction in adjust(bar.ratio(direction == .increment ? 30 : -30)) }
  }
}

struct PaneBar: View {
  @ObservedObject var m: Store
  let tab: Tab
  let group: SplitGroup
  func focus() {
    if tab.id != m.state.space.active { m.send("choose", tab.id) }
  }
  var body: some View {
    HStack(spacing: 5) {
      Tool("Close this Split Pane", "xmark") { m.closeTab(tab) }
      if tab.kind == "page" && group.slots.count < 5 {
        Tool("Reload", "arrow.clockwise") { focus(); m.reload() }
      }
      Button {
        focus()
        if tab.kind == "page" { m.handle("edit") }
      } label: {
        Label(tab.host, systemImage: tab.symbol)
          .lineLimit(1).frame(maxWidth: .infinity).contentShape(Rectangle())
      }.buttonStyle(.plain)
      .onDrag { m.tabProvider(tab.id) }
      Menu {
        Button("Add Right Split") { focus(); m.beginSplit("right") }
        Button("Add Bottom Split") { focus(); m.beginSplit("below") }
        Button("Expand Current Split") { focus(); m.send("expand", tab.id) }
        Button("Equalize Panes") { m.send("balance") }
        Button("Separate Tab from Split") { focus(); m.send("detach", tab.id) }
        if group.slots.count == 2 {
          Button("Swap Panes") { m.send("swap", tab.id) }
        } else {
          Menu("Swap With") {
            ForEach(group.slots.filter { $0.tab != tab.id }) { s in
              Button(m.state.tab(s.tab)?.name ?? "") { m.send("swap", tab.id, "", "", s.tab) }
            }
          }
        }
        Button("Flip Split View Orientation") { m.send("flip") }
        if tab.kind == "page" {
          Divider()
          Button("Copy Link") { focus(); m.copyURL() }
        }
        Divider()
        Button("Close this Split Pane") { m.closeTab(tab) }
      } label: {
        Image(systemName: "rectangle.split.2x1").frame(width: 22)
      }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Split View Options")
    }
    .foregroundStyle(.black.opacity(tab.id == group.focus ? 0.86 : 0.56))
    .padding(.horizontal, 6).frame(height: 32).contentShape(Rectangle())
    .onTapGesture { focus() }
    .onDrag { m.tabProvider(tab.id) }
  }
}
struct SplitSettings: View {
  @ObservedObject var m: Store
  func choice(_ label: String, _ key: String, _ current: Bool) -> some View {
    Toggle(label, isOn: Binding(get: { current }, set: { m.send(key, 0, "", "", $0 ? 1 : 0) }))
  }
  var body: some View {
    Section("Split View") {
      choice("More than four panes in a split", "morePanes", m.state.morePanes == true)
      choice("Show four panes as a grid", "splitGrid", m.state.splitGrid == true)
      choice("Stack panes in a split", "splitStacks", m.state.splitStacks != false)
    }
  }
}

extension UTType {
  static let barcTab = UTType(exportedAs: "com.dipto.studio.barc.tab")
}
extension Store {
  func tabProvider(_ id: Int) -> NSItemProvider {
    let provider = NSItemProvider()
    let data = Data("\(dragKey.uuidString)|\(id)".utf8)
    provider.registerDataRepresentation(forTypeIdentifier: UTType.barcTab.identifier, visibility: .ownProcess) { done in
      done(data, nil)
      return nil
    }
    return provider
  }
  @discardableResult func receiveTab(_ items: [NSItemProvider], then: @escaping (Int) -> Void) -> Bool {
    guard let item = items.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.barcTab.identifier) })
    else { return false }
    item.loadDataRepresentation(forTypeIdentifier: UTType.barcTab.identifier) { [weak self] data, _ in
      guard let data, data.count <= 80 else { return }
      let fields = String(decoding: data, as: UTF8.self).split(separator: "|")
      DispatchQueue.main.async {
        guard let self, fields.count == 2, fields[0] == self.dragKey.uuidString,
          let id = Int(fields[1]), self.state.visible.contains(where: { $0.id == id }) else { return }
        then(id)
      }
    }
    return true
  }
}

struct PaneDrop: ViewModifier {
  let m: Store
  let target: Int
  @State private var preview: String?
  @Environment(\.accessibilityReduceMotion) private var reduced
  func body(content: Content) -> some View {
    content.overlay {
      GeometryReader { geo in
        if let side = preview {
          let w = geo.size.width, h = geo.size.height
          let edge = side == "left" || side == "right"
          let end = side == "above" || side == "below"
          Text(["left": "Add Left Split", "right": "Add Right Split",
                "above": "Add Top Split", "below": "Add Bottom Split"][side] ?? "Swap or Replace")
            .font(.headline).padding(8).glass(9)
            .frame(width: edge ? w * 0.5 : w, height: end ? h * 0.5 : h)
            .background(.blue.opacity(0.16), in: RoundedRectangle(cornerRadius: 7))
            .offset(x: side == "right" ? w * 0.5 : 0, y: side == "below" ? h * 0.5 : 0)
        }
      }.allowsHitTesting(false)
    }
    .background(GeometryReader { geo in
      Color.clear.preference(key: PaneSize.self, value: geo.size)
    })
    .onPreferenceChange(PaneSize.self) { size = $0 }
    .onDrop(of: [.barcTab], delegate: TabDrop(m: m, target: target, size: size, preview: $preview))
    .animation(reduced ? nil : .easeOut(duration: 0.2), value: preview)
  }
  @State private var size = CGSize.zero
  struct PaneSize: PreferenceKey {
    static let defaultValue = CGSize.zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
  }
}
private struct TabDrop: DropDelegate {
  let m: Store
  let target: Int
  let size: CGSize
  @Binding var preview: String?
  func side(_ p: CGPoint) -> String {
    let x = p.x / max(1, size.width), y = p.y / max(1, size.height)
    if min(y, 1-y) < min(x, 1-x) && (y < 0.25 || y > 0.75) { return y < 0.5 ? "above" : "below" }
    if x < 0.25 || x > 0.75 { return x < 0.5 ? "left" : "right" }
    return "center"
  }
  func dropUpdated(info: DropInfo) -> DropProposal? {
    let next = side(info.location)
    if preview != next { preview = next }
    return DropProposal(operation: .move)
  }
  func dropExited(info: DropInfo) { preview = nil }
  func performDrop(info: DropInfo) -> Bool {
    let edge = side(info.location)
    preview = nil
    return m.receiveTab(info.itemProviders(for: [.barcTab])) { id in
      guard id != target, m.state.shown.contains(target) else { return }
      if target == 0 { m.send("choose", id) }
      else { m.send("placePane", id, edge, "", target) }
    }
  }
}
