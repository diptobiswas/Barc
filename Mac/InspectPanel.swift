import AppKit
import SwiftUI

struct InspectionHost:View {
  @ObservedObject var tools:WebInspection
  let page:Page
  var capture:Capture?
  @State private var initial:CGFloat?
  var body:some View {
    GeometryReader { proxy in
      let size=proxy.size
      let dock=tools.dock
      let live=tools.open && dock != .separate
      let down=dock == .below
      let h=live && down ? min(max(147,tools.height),max(60,size.height-64)):0
      let w=live && !down ? min(max(234,tools.width),max(60,size.width-84)):0
      ZStack(alignment:.topLeading) {
        BoostSurface(page:page,picker:page.picker)
          .overlay(alignment:.topLeading) {outline}
          .overlay {if let capture,capture.page===page {CaptureLayer(c:capture).id(capture.identity)}}
          .frame(width:max(1,size.width-w),height:max(1,size.height-h))
          .offset(x:dock == .leading ? w:0)
        if live {
          InspectPanel(tools:tools)
            .frame(width:down ? size.width:w,height:down ? h:size.height)
            .clipped()
            .offset(x:dock == .trailing ? size.width-w:0,y:down ? size.height-h:0)
          grip(dock,cap:down ? size.height:size.width)
            .frame(width:down ? size.width:7,height:down ? 7:size.height)
            .offset(x:down ? 0:(dock == .leading ? w:size.width-w)-3.5,y:down ? size.height-h-3.5:0)
        }
      }
    }
  }
  @ViewBuilder var outline:some View {
    if let rect=tools.hover {
      ZStack(alignment:.topLeading) {
        Color.clear
        Rectangle().fill(.blue.opacity(0.18)).border(.blue,width:1)
          .frame(width:max(0,rect.width),height:max(0,rect.height))
          .offset(x:rect.minX,y:rect.minY)
        Text(tools.label).lineLimit(1).font(.system(size:11,weight:.semibold,design:.monospaced))
          .padding(.horizontal,6).padding(.vertical,4).background(.blue,in:RoundedRectangle(cornerRadius:5))
          .foregroundStyle(.white).offset(x:max(0,rect.minX),y:max(0,rect.minY-23))
      }.clipped().allowsHitTesting(false)
    }
  }
  private func grip(_ edge:DockEdge,cap:CGFloat)->some View {
    let down=edge == .below
    return Color.clear.contentShape(Rectangle()).overlay {
      Rectangle().fill(.secondary.opacity(0.32))
        .frame(width:down ? nil:1,height:down ? 1:nil).allowsHitTesting(false)
    }
    .onHover { inside in
      if inside {(down ? NSCursor.resizeUpDown:NSCursor.resizeLeftRight).push()} else {NSCursor.pop()}
    }
    .gesture(DragGesture(minimumDistance:1,coordinateSpace:.global)
      .onChanged { gesture in
        if initial==nil {initial=down ? tools.height:tools.width}
        let delta=down ? -gesture.translation.height:gesture.translation.width*(edge == .leading ? 1:-1)
        let value=min(cap-75,max(down ? 147:234,(initial ?? 0)+delta))
        if down {tools.height=value} else {tools.width=value}
      }
      .onEnded {_ in initial=nil})
  }
}

struct InspectPanel:View {
  @ObservedObject var tools:WebInspection
  @FocusState private var consoleFocus:Bool
  @State private var request:String?
  @State private var sourceQuery=""
  @Environment(\.colorScheme) var scheme
  private var mono:Font {.system(size:11.5,design:.monospaced)}
  var body:some View {
    VStack(spacing:0) {
      HStack(spacing:4) {
        Tool("Inspect Element","scope") {
          if tools.picking {tools.stopPicker()} else {tools.show(.elements,pick:true)}
        }.foregroundStyle(tools.picking ? Color.accentColor:Color.primary)
        ViewThatFits(in:.horizontal) {
          HStack(spacing:4) {
            ForEach(InspectTab.allCases,id:\.self) {tab in
              Button {
                tools.select(tab)
              } label:{
                Text(tab.rawValue).font(.system(size:12,weight:.medium))
                  .padding(.vertical,4).padding(.horizontal,8).contentShape(Rectangle())
                  .background(tools.tab==tab ? Color.accentColor.opacity(0.18):.clear,in:RoundedRectangle(cornerRadius:6))
              }.buttonStyle(.plain).fixedSize()
            }
          }.fixedSize()
          Picker("Developer Tools",selection:Binding(get:{tools.tab},set:tools.select)) {
            ForEach(InspectTab.allCases,id:\.self) { Text($0.rawValue).tag($0) }
          }.pickerStyle(.menu).labelsHidden().frame(maxWidth:145)
        }
        Spacer(minLength:0)
        Menu {
          ForEach(DockEdge.allCases,id:\.self) {side in
            Button {tools.move(side)} label:{Label(side.rawValue,systemImage:side.icon)}
          }
          Divider()
          Toggle("Preserve Log",isOn:$tools.preserve)
        } label:{Image(systemName:tools.dock.icon)}.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        Tool("Close Developer Tools","xmark") {tools.close();tools.chooseFocus()}
      }.frame(height:34).padding(.horizontal,7).background(.bar)
      Divider()
      Group {
        switch tools.tab {
        case .elements:elements
        case .console:console
        case .network:network
        case .sources:sources
        }
      }.font(mono).frame(maxWidth:.infinity,maxHeight:.infinity)
    }.background(Color(nsColor:.textBackgroundColor))
    .onChange(of:tools.tab,initial:true) {_,tab in consoleFocus=tab == .console}
  }
  private var elements:some View {
    VStack(spacing:0) {
      HStack(spacing:5) {
        Tool("Refresh DOM","arrow.clockwise") {tools.request("tree")}
        TextField("CSS selector",text:$tools.selector).textFieldStyle(.plain)
          .onSubmit {tools.request("search",key:tools.selector)}
        if let tree=tools.document {Text("\(tree.rows.count) / \(tree.count)").foregroundStyle(.secondary)}
      }.frame(height:29).padding(.horizontal,8)
      Divider()
      if !tools.issue.isEmpty {Text(tools.issue).foregroundStyle(.orange).padding(4)}
      if let tree=tools.document {
        GeometryReader { proxy in
          let layout=proxy.size.width<454 ? AnyLayout(VStackLayout(spacing:0)):AnyLayout(HStackLayout(spacing:0))
          layout {
            nodeList(tree)
            Divider()
            properties(tree)
          }
        }
      } else {Spacer()}
    }
  }
  private func nodeList(_ tree:Inspection)->some View {
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment:.leading,spacing:0) {
          ForEach(tree.rows) {node in
            Button {tools.request("select",x:node.id)} label:{
              Text("<"+node.tag+">").lineLimit(1).foregroundStyle(scheme == .dark ? Color.cyan:Color.indigo)
                .padding(.leading,CGFloat(min(node.depth,12))*11+6).frame(maxWidth:.infinity,minHeight:20,alignment:.leading)
                .background(node.id==tree.selected.id ? Color.accentColor.opacity(0.22):Color.clear).contentShape(Rectangle())
            }.buttonStyle(.plain).id(node.id)
          }
        }.padding(.vertical,4)
      }.onChange(of:tree.selected.id,initial:true) {_,id in proxy.scrollTo(id,anchor:.center)}
    }
  }
  private func properties(_ tree:Inspection)->some View {
    let node=tree.selected
    return ScrollView {
      VStack(alignment:.leading,spacing:6) {
        Text(node.tag).fontWeight(.semibold).textSelection(.enabled)
        if !node.attributes.isEmpty {Text(node.attributes.joined(separator:" ")).textSelection(.enabled).foregroundStyle(.secondary)}
        if !node.text.isEmpty {Text(node.text).lineLimit(4).textSelection(.enabled)}
        HStack {
          TextField("Inline CSS",text:$tools.style)
            .onSubmit {tools.request("style",key:tools.style,x:node.id)}
          Tool("Apply Inline CSS","checkmark") {tools.request("style",key:tools.style,x:node.id)}
          Tool("Undo Style","arrow.uturn.backward") {tools.request("undo")}.disabled(tree.undo<1)
        }
        Divider()
        ForEach(node.styles.indices,id:\.self) {i in
          let style=node.styles[i]
          if style.count==2 {
            HStack(alignment:.top) {
              Text(style[0]).foregroundStyle(.secondary)
              Spacer()
              Text(style[1]).textSelection(.enabled)
            }
          }
        }
      }.frame(maxWidth:.infinity,alignment:.leading).padding(8)
    }
  }
  private var console:some View {
    VStack(spacing:0) {
      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(alignment:.leading,spacing:5) {
            ForEach(tools.console) {line in
              HStack(alignment:.top,spacing:6) {
                Text(symbol(line.kind)).foregroundStyle(.secondary).frame(width:16)
                Text(line.text).foregroundStyle(tint(line.kind)).textSelection(.enabled)
              }.frame(maxWidth:.infinity,alignment:.leading).id(line.id)
            }
          }.padding(8)
        }.onChange(of:tools.console.last?.id) {_,id in if let id {proxy.scrollTo(id,anchor:.bottom)}}
      }
      Divider()
      HStack {
        Text("›").font(.title3).foregroundStyle(.tint)
        TextField("Run JavaScript on this page",text:$tools.prompt).focused($consoleFocus).textFieldStyle(.plain)
          .onSubmit {tools.execute()}
        Tool("Run","return") {tools.execute()}.disabled(tools.prompt.isEmpty)
        Tool("Clear Console","nosign") {tools.console=[]}
      }.padding(.horizontal,8).frame(height:32)
    }
  }
  private func symbol(_ kind:String)->String {
    switch kind {case "input":return "›";case "result":return "‹";case "error":return "!";default:return "·"}
  }
  private func tint(_ kind:String)->Color {
    switch kind {case "error":return .red;case "warning":return .orange;case "result":return .accentColor;default:return .primary}
  }
  private var network:some View {
    VStack(spacing:0) {
      HStack(spacing:6) {
        Tool("Clear Requests","nosign") {tools.requests=[]}
        TextField("Filter URLs",text:$tools.filter).textFieldStyle(.plain)
        Text("\(tools.requests.count)").foregroundStyle(.secondary)
        Tool("Reload","arrow.clockwise") {tools.page?.command("reload")}
      }.frame(height:31).padding(.horizontal,8)
      Divider()
      if tools.requests.isEmpty {
        Spacer()
        Text("Reload or interact with this page to see requests.").multilineTextAlignment(.center)
          .foregroundStyle(.secondary).padding(12)
        Spacer()
      } else {
        ScrollView {
          LazyVStack(spacing:1) {
            ForEach(tools.requests.filter {tools.filter.isEmpty || $0.url.localizedCaseInsensitiveContains(tools.filter)}) {row in
              Button {request=row.id} label:{
                HStack {
                  Text(row.method).frame(width:44,alignment:.leading)
                  Text(row.error.isEmpty ? row.status.map(String.init) ?? "…":"×")
                    .foregroundStyle((row.status ?? 0)>=400 || !row.error.isEmpty ? Color.red:Color.secondary)
                  Text(row.url).lineLimit(1).truncationMode(.middle).frame(maxWidth:.infinity,alignment:.leading)
                  Text(row.elapsed).foregroundStyle(.secondary)
                }.padding(.horizontal,9).frame(height:22).contentShape(Rectangle())
                  .background(row.id==request ? Color.accentColor.opacity(0.22):Color.clear)
              }.buttonStyle(.plain)
            }
          }.padding(.vertical,3)
        }
        if let row=tools.requests.first(where:{$0.id==request}) {
          Divider()
          Text([row.url,row.mime,row.kind,row.error,"\(row.bytes) bytes"].filter{!$0.isEmpty}.joined(separator:"   "))
            .lineLimit(3).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(7)
        }
      }
    }
  }
  private var sources:some View {
    VStack(spacing:0) {
      HStack {
        Tool("Refresh Source","arrow.clockwise") {tools.select(.sources)}
        TextField("Filter lines in current HTML",text:$sourceQuery).textFieldStyle(.plain)
      }.padding(.horizontal,8).frame(height:31)
      Divider()
      ScrollView([.vertical,.horizontal]) {
        let lines=tools.source.components(separatedBy:"\n")
        LazyVStack(alignment:.leading,spacing:2) {
          ForEach(lines.indices,id:\.self) {i in
            if sourceQuery.isEmpty || lines[i].localizedCaseInsensitiveContains(sourceQuery) {
              HStack(alignment:.top) {
                Text(String(i+1)).frame(width:45,alignment:.trailing).foregroundStyle(.secondary)
                Text(String(lines[i].prefix(8192))).textSelection(.enabled)
              }
            }
          }
        }.padding(8)
      }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
    }
  }
}
