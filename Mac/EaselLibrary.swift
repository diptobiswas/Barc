import SwiftUI

extension Store {
  func peekBoard(_ held:BoardSession) {
    guard !held.deleted,held.disk==easelDisk else {return}
    if pane != .none {dismiss()}
    if peek != nil {closePeek()}
    if boardPeek != nil {closeBoardPeek()}
    boardPeek=held
    pane = .peek
  }
  func closeBoardPeek() {
    guard boardPeek != nil else {return}
    MainActor.assumeIsolated {
      for canvas in boardCanvases.allObjects where canvas.peek && !canvas.detached {canvas.detach()}
    }
    boardPeek=nil
    if pane == .peek {pane = .none}
    if let surface=frontPage?.surface {window?.makeFirstResponder(surface)}
  }
  @discardableResult func duplicateBoard(_ session:BoardSession)->BoardSession? {
    guard !session.deleted,session.disk==easelDisk else {return nil}
    var data=session.board
    data.id=UUID()
    data.title=data.name+" Copy"
    do {return try family.boards.create(data,on:easelDisk)}
    catch {notice=error.localizedDescription;return nil}
  }
  func removeBoard(_ session:BoardSession) {
    guard !session.deleted,session.disk==easelDisk else {return}
    do {try family.boards.discard(session)}
    catch {notice=error.localizedDescription;return}
    let all=family.members.allObjects
    for member in all where member.boardPeek===session {member.closeBoardPeek()}
    for member in [family.writer ?? self]+all.filter(\.isolatedList) {
      if member.state.tabs.contains(where:{$0.kind=="easel" && $0.url==session.board.address && $0.ownerProfile==session.disk.profile}) {
        member.send("deleteEasel",0,session.board.address,"",session.disk.profile)
      }
    }
  }
  @discardableResult func undoBoardRemoval()->BoardSession? {
    let owner=easelDisk.profile
    guard let data=family.boards.removed[owner] else {return nil}
    do {
      let held=try family.boards.create(data,on:easelDisk)
      family.boards.removed[owner]=nil
      return held
    } catch {notice=error.localizedDescription;return nil}
  }
}

struct BoardPeekHost:NSViewRepresentable {
  let m:Store,session:BoardSession
  func makeNSView(context:Context)->BoardCanvas {
    let view=BoardCanvas(m,session,id:0,preview:true)
    m.boardCanvases.add(view)
    return view
  }
  func updateNSView(_ view:BoardCanvas,context:Context) {view.refreshVisibility()}
  static func dismantleNSView(_ view:BoardCanvas,coordinator:()) {view.detach()}
}

struct BoardPeek:View {
  let m:Store,session:BoardSession
  var body:some View {
    ZStack {
      Color.black.opacity(0.37).ignoresSafeArea().onTapGesture {m.closeBoardPeek()}
      BoardPeekHost(m:m,session:session)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius:15))
        .overlay(alignment:.topTrailing) {
          HStack(spacing:4) {
            Tool("Open in Space","arrow.up.left.and.arrow.down.right") {m.openEasel(session)}
            Tool("Close","xmark") {m.closeBoardPeek()}
          }.padding(5).glass().padding(10)
        }.shadow(color:.black.opacity(0.24),radius:32,y:12)
        .padding(.horizontal,50).padding(.vertical,36)
    }
  }
}

struct BoardLibrary:View {
  @ObservedObject var m:Store
  @State var entries=[BoardSession]()
  @State var term=""
  @State var message=""
  @State var removing:BoardSession?
  func reload() {
    do {
      let found=try m.family.boards.list(m.easelDisk)
      entries=found.sessions
      message=found.damaged>0 ? "\(found.damaged) unreadable Easel files. Originals retained.":""
    } catch {message=error.localizedDescription}
  }
  var visible:[BoardSession] {entries.filter{$0.board.matches(term)}}
  var body:some View {
    VStack(alignment:.leading,spacing:12) {
      HStack {
        BoardSearch(term:$term,entries:entries) {first in m.peekBoard(first)}.frame(height:26)
        Tool("New Easel","plus") {m.dismiss();m.send("easel")}
        Menu {
          Button("Restore Easel…") {m.restoreBoardFile(nil)}
          Divider()
          Button("Export All Easels…") {m.exportBoards(entries,editable:false)}.disabled(entries.isEmpty)
          Button("Export with Editable Backups…") {m.exportBoards(entries,editable:true)}.disabled(entries.isEmpty)
        } label:{Image(systemName:"ellipsis.circle")}.menuStyle(.borderlessButton).fixedSize()
      }
      if !message.isEmpty {Text(message).foregroundStyle(.secondary)}
      if visible.isEmpty {
        ContentUnavailableView(term.isEmpty ? "No Easels":"No Results",systemImage:"easel")
      } else {
        ScrollView {
          LazyVGrid(columns:[GridItem(.adaptive(minimum:165,maximum:260),spacing:17)],spacing:20) {
            ForEach(visible,id:\.board.id) {session in
              BoardTile(m:m,session:session,revision:session.record.revision)
                .contextMenu {
                  Button("Open in Peek") {m.peekBoard(session)}
                  Button("Open in Space") {m.openEasel(session)}
                  Button("Duplicate") {m.duplicateBoard(session);reload()}
                  Divider()
                  Button("Share Easel…") {m.offerBoardLink(session)}
                  Button("Export Easel…") {m.exportBoard(session,format:"Export Easel…")}
                  Button("Export for Offline Viewing…") {m.exportBoards([session],editable:false)}
                  Button("Delete…",role:.destructive) {removing=session}
                }
            }
          }.padding(12)
        }
      }
      if let data=m.family.boards.removed[m.state.space.profile] {
        HStack {
          Text("Deleted \(data.name)").lineLimit(1).foregroundStyle(.secondary)
          Button("Undo") {m.undoBoardRemoval();reload()}
        }
      }
    }
    .onAppear {reload()}
    .onReceive(NotificationCenter.default.publisher(for:BoardSession.updated)) { _ in reload() }
    .alert("Are you sure you want to delete this Easel?",isPresented:Binding(get:{removing != nil},set:{if !$0 {removing=nil}})) {
      Button("Delete",role:.destructive) {if let removing {m.removeBoard(removing);reload()}}
      Button("Cancel",role:.cancel) {}
    }
  }
}

struct BoardTile:View {
  let m:Store,session:BoardSession,revision:Int
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @State private var hover=false
  @State private var picture:CGImage?
  var body:some View {
    Button {m.peekBoard(session)} label:{
      VStack(alignment:.leading,spacing:9) {
        ZStack {
          RoundedRectangle(cornerRadius:8).fill(.white)
          if let picture {Image(decorative:picture,scale:2).resizable().scaledToFit()}
        }.frame(height:118).clipShape(RoundedRectangle(cornerRadius:8))
        Text(session.board.name).font(.system(size:13,weight:.medium)).lineLimit(1)
      }.padding(9)
        .background(.primary.opacity(hover ? 0.08:0.04),in:RoundedRectangle(cornerRadius:13))
        .contentShape(Rectangle())
        .scaleEffect(hover && !reduceMotion ? 1.06:1)
        .animation(reduceMotion ? nil:.easeInOut(duration:0.10),value:hover)
    }.buttonStyle(.plain).onHover {hover=$0}
      .accessibilityLabel(session.board.name)
      .task(id:revision) {picture=await m.family.boardThumbnails.draw(session,in:m)}
  }
}

struct BoardSearch:NSViewRepresentable {
  @Binding var term:String
  let entries:[BoardSession]
  let open:(BoardSession)->Void
  func makeNSView(context:Context)->BoardFilter {
    let field=BoardFilter(frame:.zero)
    field.placeholderString="Search Easels"
    field.setAccessibilityLabel("Search Easels")
    field.delegate=field
    field.setContentHuggingPriority(.defaultLow,for:.horizontal)
    return field
  }
  func updateNSView(_ field:BoardFilter,context:Context) {
    if field.stringValue != term {field.stringValue=term}
    field.entries=entries
    field.changed={term=$0}
    field.open=open
  }
}

final class BoardFilter:NSSearchField,NSSearchFieldDelegate {
  var entries=[BoardSession]()
  var changed:((String)->Void)?
  var open:((BoardSession)->Void)?
  var matches:[BoardSession] {entries.filter{$0.board.matches(stringValue) && !$0.deleted}}
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if let owner=window {
      DispatchQueue.main.async { [weak self,weak owner] in
        guard let self,let owner,owner===self.window else {return}
        owner.makeFirstResponder(self)
      }
    }
  }
  func controlTextDidChange(_ obj:Notification) {changed?(stringValue)}
  func control(_ control:NSControl,textView:NSTextView,doCommandBy command:Selector)->Bool {
    if command == #selector(NSResponder.insertNewline(_:)) {
      if let first=matches.first {open?(first)}
      return true
    }
    return false
  }
}
