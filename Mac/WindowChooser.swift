import SwiftUI
import AppKit

enum WindowKind:String,CaseIterable,Identifiable {
  case shared="1",blank="2",incognito="3",little="4"
  var id:String {rawValue}
  var detail:(String,String,String) {
    switch self {
    case .shared:return ("sidebar.left","New Window","Share your existing Spaces and sidebar.")
    case .blank:return ("macwindow","Blank Window","Start with an independent sidebar.")
    case .incognito:return ("eyeglasses","Incognito Window","Browse in a private session.")
    case .little:return ("rectangle.inset.filled","Little Window","Open a compact window for one page.")
    }
  }
}
@MainActor final class WindowOptions:NSPanel,ObservableObject {
  weak var owner:Store?
  @Published var choices:[WindowKind]
  @Published var index=0
  init(model:Store) {
    owner=model
    let saved=(model.state.prefs.windowOrder ?? "1234").compactMap {WindowKind(rawValue:String($0))}
    choices=saved.count==4 && Set(saved).count==4 ? saved:WindowKind.allCases
    super.init(contentRect:NSRect(x:0,y:0,width:496,height:416),styleMask:[.titled,.closable],
      backing:.buffered,defer:false)
    title="New Window"
    isReleasedWhenClosed=false
    hidesOnDeactivate=false
    isFloatingPanel=true
    contentView=NSHostingView(rootView:WindowChoiceList(panel:self,model:model))
    center()
  }
  func move(_ kind:WindowKind,by delta:Int) {
    guard let i=choices.firstIndex(of:kind),choices.indices.contains(i+delta),let owner else {return}
    let current=choices[index]
    choices.swapAt(i,i+delta)
    index=choices.firstIndex(of:current) ?? 0
    owner.send("windowOrder",0,choices.map(\.rawValue).joined())
  }
  func select(_ kind:WindowKind) {
    guard let from=owner else {close();return}
    close()
    Desktop.shared.open(kind,from:from)
  }
  func handle(_ event:NSEvent)->Bool {
    guard event.type == .keyDown,event.modifierFlags.intersection(Chord.mask).isEmpty else {return false}
    switch event.keyCode {
    case 53:close()
    case 36,76:select(choices[index])
    case 125:index=(index+1)%choices.count
    case 126:index=(index+choices.count-1)%choices.count
    default:
      guard let n=Int(event.charactersIgnoringModifiers ?? ""), (1...4).contains(n) else {return false}
      select(choices[n-1])
    }
    return true
  }
  override func sendEvent(_ event:NSEvent) { if !handle(event) {super.sendEvent(event)} }
  override func close() {
    super.close()
    if Desktop.shared.chooser===self {Desktop.shared.chooser=nil}
    contentView=nil
  }
}
private struct WindowChoiceList:View {
  @ObservedObject var panel:WindowOptions
  @ObservedObject var model:Store
  private func moveButton(_ kind:WindowKind,_ step:Int)->some View {
    Button { panel.move(kind,by:step) } label: {
      Image(systemName:step>0 ? "chevron.down":"chevron.up").frame(width:16,height:22)
    }.buttonStyle(.borderless).disabled(kind==(step>0 ? panel.choices.last:panel.choices.first))
      .accessibilityLabel((step>0 ? "Move down ":"Move up ")+kind.detail.1)
  }
  var body:some View {
    VStack(alignment:.leading,spacing:12) {
      Text("Choose a window").font(.title2.bold())
      Text("Press a number or use ↑ and ↓, then Return. Use the arrows beside each window to change the order.")
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
      VStack(spacing:4) {
        ForEach(Array(panel.choices.enumerated()),id:\.element.id) { i,item in
          HStack(spacing:6) {
            Button {panel.select(item)} label: {
              HStack(spacing:12) {
                Image(systemName:item.detail.0).frame(width:26).font(.title2)
                VStack(alignment:.leading,spacing:2) {
                  Text(item.detail.1).fontWeight(.semibold)
                  Text(item.detail.2).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Text(String(i+1)).monospacedDigit().foregroundStyle(.secondary)
              }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(panel.index==i ? "Selected":"")
            moveButton(item,-1)
            moveButton(item,1)
          }.padding(.horizontal,12).frame(height:55)
            .background(Color.accentColor.opacity(panel.index==i ? 0.15:0),in:RoundedRectangle(cornerRadius:9))
            .overlay(RoundedRectangle(cornerRadius:9).stroke(Color.accentColor.opacity(panel.index==i ? 1:0)))
        }
      }
      Divider()
      HStack {
        Toggle("Always show this chooser for New Window",isOn:model.flagBinding("windowChooser"))
        Spacer()
        Button("Cancel") {panel.close()}
      }
    }.padding(24).frame(maxWidth:.infinity,maxHeight:.infinity)
      .background(Color(nsColor:.windowBackgroundColor))
  }
}
extension Desktop {
  func chooseWindow(_ source:Store) {
    if let chooser {
      if !fixture {chooser.makeKeyAndOrderFront(nil)}
      return
    }
    let panel=WindowOptions(model:source)
    chooser=panel
    if fixture {panel.contentView?.layoutSubtreeIfNeeded()} else {panel.makeKeyAndOrderFront(nil)}
  }
  func open(_ kind:WindowKind,from source:Store?) {
    let privateSource=source?.isPrivate==true
    let local=source?.localFiles==true
    let model:Store
    switch kind {
    case .shared:model=newWindow(from:source)
    case .blank:model=newWindow(privateMode:privateSource,localFiles:local,from:source,blank:true)
    case .incognito:
      model=newWindow(privateMode:true,from:source)
      if let source {model.state.settings?.bindings=source.state.prefs.bindings}
    case .little:model=newWindow(little:true,privateMode:privateSource,localFiles:local,from:source)
    }
    if !model.card && model.active==nil {
      if model.state.welcome {model.send("start")}
      if model.pane != .command {model.handle("command")}
    }
    keys.refresh(model)
  }
}
