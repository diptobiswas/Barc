import AppKit
import SwiftUI

struct WindowEdges {
  var sidebar = false
  var toolbar = false
  var pendingSidebar: DispatchWorkItem?
  var pendingToolbar: DispatchWorkItem?
  var left = false
  var position = CGPoint.zero
}

extension Store {
  var sideRight: Bool { state.flag("sideRight") && !little }
  var usesToolbar: Bool { little || state.flag("toolbar") }
  var hidesToolbar: Bool { !little && usesToolbar && state.flag("hideToolbar") }
  var hovering: Bool { capture==nil && portrait==nil && (pane == .none || pane == .peek) && !state.welcome && !card && !little }
  func hideEdges() {
    endFavoriteCard(animate:false)
    endFolderSearch()
    edges.pendingSidebar?.cancel()
    edges.pendingToolbar?.cancel()
    edges.pendingSidebar = nil
    edges.pendingToolbar = nil
    if edges.sidebar || edges.toolbar {
      edges.sidebar = false
      edges.toolbar = false
      objectWillChange.send()
    }
    updateWindowButtons()
  }
  func updateWindowButtons() {
    let onLeft = !sideRight && (state.sidebar || edges.sidebar)
    let visible = little || state.welcome || onLeft || (showsBar && !hidesToolbar) || edges.toolbar
    for kind in [NSWindow.ButtonType.closeButton,.miniaturizeButton,.zoomButton] {
      window?.standardWindowButton(kind)?.isHidden = !visible || card
    }
  }
  // The edge is a tracking zone, never a transparent layer over links.
  func trackEdge(_ point:CGPoint,in size:CGSize) {
    guard hovering else { hideEdges();return }
    edges.position=point
    let edge = sideRight ? size.width-point.x : point.x
    let top = size.height-point.y
    let reach = state.flag("edgeToEdge") ? 5.0 : 10.0
    let canReveal = !state.sidebar && !state.flag("blockEdge") && !edges.toolbar
    let nextSide = canReveal && (edge >= -4 && edge <= reach && top >= -4 && top <= size.height)
    if !nextSide {
      edges.pendingSidebar?.cancel()
      edges.pendingSidebar=nil
      if edges.sidebar && (!canReveal || edge < -76 || edge > Double(state.prefs.width)+76 ||
          top < -76 || top > size.height+76) {
        edges.sidebar=false
        updateWindowButtons()
        objectWillChange.send()
      }
    } else if !edges.sidebar && edges.pendingSidebar == nil {
      let job = DispatchWorkItem { [weak self] in
        guard let self, self.hovering, !self.state.sidebar else { return }
        self.edges.pendingSidebar=nil
        self.edges.sidebar=true
        self.updateWindowButtons()
        self.objectWillChange.send()
      }
      edges.pendingSidebar=job
      DispatchQueue.main.asyncAfter(deadline:.now() + (state.flag("instantEdge") ? 0:0.1),execute:job)
    }
    let sideWidth = state.sidebar ? Double(state.prefs.width) : 0
    let nearTop = hidesToolbar && edge > max(reach,sideWidth) && !edges.sidebar && (-4...13).contains(top)
    if !nearTop {
      edges.pendingToolbar?.cancel()
      edges.pendingToolbar=nil
      if edges.toolbar && (!hidesToolbar || top < -24 || top > 68 || edge < sideWidth-20) {
        edges.toolbar=false
        updateWindowButtons()
        objectWillChange.send()
      }
    } else if !edges.toolbar && edges.pendingToolbar==nil {
      let job = DispatchWorkItem { [weak self] in
        guard let self, self.hovering, self.hidesToolbar else { return }
        self.edges.pendingToolbar=nil
        self.edges.toolbar=true
        self.updateWindowButtons()
        self.objectWillChange.send()
      }
      edges.pendingToolbar=job
      DispatchQueue.main.asyncAfter(deadline:.now() + (state.flag("instantToolbar") ? 0:0.1),execute:job)
    }
  }
  func switchSpace(_ delta:Int) {
    let spaces = state.spaces
    if spaces.count>1, let i=spaces.firstIndex(where:{$0.id==state.current}) {
      send("space",spaces[(i+delta+spaces.count)%spaces.count].id)
    }
  }
}

struct ShelfSettings: View {
  @ObservedObject var m:Store
  let page:PreferencePage
  var s:Workspace { m.state }
  var body: some View {
    Section(page.rawValue) {
      if page == .addressBar {
      Picker("Address Bar",selection:m.flagBinding("toolbar")) {
        Text("Sidebar").tag(false)
        Text("Toolbar").tag(true)
      }.pickerStyle(.segmented)
      Toggle("Show Reader button",isOn:m.flagBinding("showReaderButton"))
      if m.usesToolbar {
        Toggle("Hide the toolbar until the pointer reaches the top of the page",isOn:m.flagBinding("hideToolbar"))
        if m.hidesToolbar {
          Toggle("Show the toolbar without waiting",isOn:m.flagBinding("instantToolbar"))
        }
      }
      } else if page == .sidebar {
      Picker("Sidebar",selection:m.flagBinding("sideRight")) {
        Text("Left").tag(false)
        Text("Right").tag(true)
      }.pickerStyle(.segmented)
      Toggle("Show the floating sidebar without waiting",isOn:m.flagBinding("instantEdge"))
      Toggle("Keep the sidebar hidden at the edge",isOn:m.flagBinding("blockEdge"))
      LabeledContent("Tab height") {
        Slider(value:Binding(get:{Double(s.rowHeight)},set:{m.send("tabSize",0,"","",Int($0))}),
          in:28...44,step:1).frame(width:165).accessibilityLabel("Tab height")
        Text("\(Int(s.rowHeight))").monospacedDigit()
      }
      LabeledContent("Text size") {
        Slider(value:Binding(get:{Double(s.textSize)},set:{m.send("tabSize",peer:Int($0))}),
          in:11...16,step:1).frame(width:165).accessibilityLabel("Tab text size")
        Text("\(Int(s.textSize))").monospacedDigit()
      }
      Button("Reset Tab Size") { m.send("tabSize",0,"","",40,peer:14) }
      } else if page == .newTabs {
        Toggle("Open new tabs at the top",isOn:m.flagBinding("newTabsTop",true))
        Toggle("Put the New Tab button at the top",isOn:m.flagBinding("buttonTop",true))
      } else if page == .pages {
        Toggle("Make pages edge to edge with the sidebar hidden",isOn:m.flagBinding("edgeToEdge"))
      }
    }
  }
}

struct PageToolbar: View {
  @ObservedObject var m:Store
  var body: some View {
    HStack(spacing:6) {
      if !m.state.sidebar || m.little || m.sideRight { Spacer().frame(width:72) }
      if !m.little {
        Tool(m.state.sidebar ? "Hide Sidebar":"Show Sidebar",m.sideRight ? "sidebar.right":"sidebar.left") {
          m.send("sidebar")
        }
      }
      Nav(m:m)
      Spacer(minLength:0)
      Address(m:m,centered:true).frame(maxWidth:455)
      Spacer(minLength:0)
      if m.little { OpenInSpace(m:m) }
      else {
        Tool("New Tab","plus") { m.handle("command") }
        Tool("Add Split View","rectangle.split.2x1") { m.beginSplit() }
      }
    }.padding(.horizontal,8).frame(height:36)
  }
}
