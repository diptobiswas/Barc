import SwiftUI

struct FolderRow:Identifiable {
  var tabs:[Tab]
  var opens:Int
  var id:Int {tabs[0].id}
  var label:String {tabs.map(\.name).joined(separator:"   ")}
  var touched:Int {tabs.map(\.touched).max() ?? 0}
  func matches(_ words:[String]) -> Bool {
    let text=tabs.map{$0.name+" "+$0.url}.joined(separator:" ")
    return words.allSatisfy {text.localizedCaseInsensitiveContains($0)}
  }
}

final class FolderSearch:ObservableObject,Identifiable {
  let id:Int
  let anchor:CGRect
  let name:String
  let rows:[FolderRow]
  let add:Bool
  @Published var query="" {
    didSet {
      let terms=query.split(whereSeparator:\.isWhitespace).map(String.init)
      filtered=terms.isEmpty ? rows:rows.filter{$0.matches(terms)}
      index=0
    }
  }
  @Published var index=0
  @Published private(set) var filtered:[FolderRow]
  var count:Int {filtered.count+(add ? 1:0)}
  var height:CGFloat { min(320,53+45*CGFloat(max(1,rows.count+(add ? 1:0)))) }

  init(_ folder:TabFolder,model m:Store,anchor:CGRect) {
    id=folder.id
    self.anchor=anchor
    name=folder.name
    let workspace=m.state
    add=workspace.folderCards==true && folder.liveURL.isEmpty
    var used=Set<Int>(),result=[FolderRow]()
    for tab in workspace.contents(folder.id) where !used.contains(tab.id) {
      if let group=workspace.group(tab.id) {
        let cells=group.slots.compactMap{workspace.tab($0.tab)}
        if !cells.isEmpty {
          result.append(FolderRow(tabs:cells,opens:cells.contains{$0.id==group.focus} ? group.focus:tab.id))
          used.formUnion(cells.map(\.id))
        }
      } else {
        result.append(FolderRow(tabs:[tab],opens:tab.id))
        used.insert(tab.id)
      }
    }
    rows=result
    filtered=result
  }

  func step(_ up:Bool) {
    index=Int(barc_folder_step(UInt32(index),UInt32(count),up))
  }

  func select(_ m:Store,_ target:Int?=nil) {
    let row=target ?? index
    guard row>=0,row<count,m.folderSearch===self,m.state.folderList.contains(where:{$0.id==id}) else {return}
    m.endFolderSearch()
    if add && row==filtered.count {
      m.handle("command")
      m.newTabFolder=id
      return
    }
    let tab=filtered[row].opens
    if m.state.tab(tab) != nil { m.send("choose",tab) }
    if let view=m.page?.surface {m.window?.makeFirstResponder(view)}
  }
}

extension Store {
  func previewFolder(_ id:Int,frame:CGRect) {
    guard pane == .none,switcher.isEmpty,!state.welcome,folderFold.contains(id),
          state.flag("folderPreviews",true) else {return}
    if folderSearch?.id==id {folderFlight.cancel();return}
    endFavoriteCard()
    if folderSearch != nil {endFolderSearch()}
    folderFlight.schedule(0.38,id:id) { [weak self] in
      guard let self,!self.stopped,self.pane == .none,self.switcher.isEmpty,
            let folder=self.state.folderList.first(where:{$0.id==id}),self.folderFold.contains(id) else {return}
      let panel=FolderSearch(folder,model:self,anchor:frame)
      guard panel.count>0 else {return}
      withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil:.easeOut(duration:0.1)) {
        self.folderSearch=panel
      }
    }
  }
  func exitFolder(_ id:Int) {
    if folderFlight.pending==id && folderSearch==nil {folderFlight.cancel();return}
    guard folderSearch?.id==id else {return}
    folderFlight.schedule(0.1,id:id) { [weak self] in self?.endFolderSearch() }
  }
  func endFolderSearch() {
    folderFlight.cancel()
    if folderSearch != nil {
      withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil:.easeOut(duration:0.1)) {
        folderSearch=nil
      }
    }
  }

  // A hovered folder owns text and arrows until dismissed. Modifiers for
  // application or system commands continue through normal shortcut routing.
  func folderKey(_ event:NSEvent) -> Bool {
    guard let panel=folderSearch,event.type == .keyDown,
          event.modifierFlags.isDisjoint(with:[.command,.control]),
          window?.attachedSheet==nil else {return false}
    switch event.keyCode {
    case 53:endFolderSearch()
    case 36,76:panel.select(self)
    case 125,126:panel.step(event.keyCode==126)
    case 51:if !panel.query.isEmpty {panel.query.removeLast()}
    case 115:panel.index=0
    case 119:panel.index=max(0,panel.count-1)
    default:
      guard let text=event.characters,!text.isEmpty,text.unicodeScalars.allSatisfy({
        !CharacterSet.controlCharacters.contains($0) && !(0xf700...0xf8ff).contains($0.value)
      }) else {return false}
      panel.query+=text
    }
    return true
  }
}

struct FolderLayer:View {
  @ObservedObject var m:Store
  let side:CGFloat
  private var right:Bool {m.sideRight}
  var body:some View {
    GeometryReader { proxy in
      if let panel=m.folderSearch {
        let x=side+4+(m.state.sidebar ? 0:5)
        let y=max(7,min(panel.anchor.minY-4,proxy.size.height-7-panel.height))
        FolderPanel(m:m,panel:panel)
          .offset(x:right ? max(7,proxy.size.width-x-240):min(x,proxy.size.width-247),y:y)
          .transition(.scale(scale:0.8,anchor:right ? .topTrailing:.topLeading).combined(with:.opacity))
          .id(panel.id)
      }
    }
    .allowsHitTesting(m.folderSearch != nil)
    .onChange(of:m.state.current) {_,_ in m.endFolderSearch()}
    .onChange(of:m.state.sidebar) {_,_ in m.endFolderSearch()}
    .onChange(of:m.pane) {_,_ in m.endFolderSearch()}
  }
}

private struct FolderPanel:View {
  @ObservedObject var m:Store
  @ObservedObject var panel:FolderSearch
  @Environment(\.colorScheme) private var scheme

  var body:some View {
    VStack(alignment:.leading,spacing:0) {
      HStack(spacing:9) {
        Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
        TextField("Search "+panel.name,text:$panel.query).textFieldStyle(.plain)
          .onSubmit {panel.select(m)}
        if !panel.query.isEmpty {
          Button {panel.query=""} label: {
            Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)
          }.buttonStyle(.plain).accessibilityLabel("Clear Search")
        }
      }.font(.system(size:14,weight:.medium)).padding(.horizontal,14).frame(height:48)
      Divider().frame(height:1)
      ScrollViewReader { reader in
        ScrollView {
          LazyVStack(spacing:1) {
            ForEach(Array(panel.filtered.enumerated()),id:\.element.id) { index,row in
              target(index,row:row).id(row.id)
            }
            if panel.add {target(panel.filtered.count,row:nil).id(-1)}
            if panel.count==0 {
              Text("No matching tabs").font(.callout).foregroundStyle(.secondary).frame(height:44)
            }
          }.padding(4)
        }.onChange(of:panel.index) {_,position in
          reader.scrollTo(panel.filtered.indices.contains(position) ? panel.filtered[position].id:-1)
        }
        .onChange(of:panel.query) {_,_ in reader.scrollTo(panel.filtered.first?.id ?? -1)}
      }
    }
    .frame(width:240,height:panel.height)
    .background(scheme == .dark ? Color(white:0.16):.white)
    .clipShape(RoundedRectangle(cornerRadius:10))
    .overlay {RoundedRectangle(cornerRadius:10).strokeBorder(.primary.opacity(0.08))}
    .shadow(color:.black.opacity(0.24),radius:12,y:4)
    .contentShape(Rectangle())
    .onHover {inside in
      if inside {m.folderFlight.cancel()} else {m.exitFolder(panel.id)}
    }
  }

  private func target(_ index:Int,row:FolderRow?) -> some View {
    Button {panel.select(m,index)} label: {
      HStack(spacing:8) {
        if let row {
          HStack(spacing:4) {
            ForEach(row.tabs.prefix(4)) {tab in SiteIcon(favicon:tab.favicon,symbol:tab.symbol).frame(width:16)}
          }
          VStack(alignment:.leading,spacing:1) {
            Text(row.label).lineLimit(1).font(.system(size:13,weight:.medium))
            if row.touched>0 {
              Text(Self.age(row.touched)).font(.system(size:11)).foregroundStyle(.secondary).lineLimit(1)
            }
          }
        } else {
          Image(systemName:"plus").frame(width:16)
          Text("New Tab").font(.system(size:13,weight:.medium))
        }
        Spacer(minLength:0)
      }
      .padding(.horizontal,8).frame(height:44).contentShape(Rectangle())
      .background(.primary.opacity(index==panel.index ? 0.085:0),in:RoundedRectangle(cornerRadius:4))
    }.buttonStyle(.plain)
    .onHover {if $0 {panel.index=index}}
    .accessibilityAddTraits(index==panel.index ? [.isSelected]:[])
    .help(row?.tabs.map(\.url).joined(separator:"\n") ?? "New Tab in Folder")
  }
  private static func age(_ time:Int)->String {
    let date=Date(timeIntervalSince1970:Double(time))
    guard date.timeIntervalSinceNow < -60 else {return "Just now"}
    return RelativeDateTimeFormatter().localizedString(for:date,relativeTo:Date())
  }
}
