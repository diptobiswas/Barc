import SwiftUI

struct ClassicControls:View {
  @ObservedObject var m:Store
  func label(_ name:String)->String {Desktop.shared.keys[name]?.chords(m).first?.label ?? "Unassigned"}
  var body:some View {
    VStack(alignment:.leading,spacing:10) {
      Text("Classic sidebar controls").font(.headline)
      Toggle("Highlight the last visited tab’s icon",isOn:m.flagBinding("recentRing"))
      Text("Switch to a recent tab · "+label("recentTab")).foregroundStyle(.secondary).padding(.leading,18)
      Toggle("Show New Split on the right edge",isOn:m.flagBinding("edgeSplit"))
      Text("Add Split View · "+label("addSplitView")).foregroundStyle(.secondary).padding(.leading,18)
      Text("You can also choose New Split View from the sidebar’s + menu.").foregroundStyle(.secondary)
        .font(.caption).fixedSize(horizontal:false,vertical:true)
    }.toggleStyle(.checkbox).padding(18).frame(width:305)
  }
}
extension Store {
  func highlighted(_ id:Int)->Bool {
    state.flag("recentRing") && lastShown==id && state.space.active != id && state.space.active != 0
      && state.tab(id).map {$0.space==state.current || ($0.rank==2 && state.profile($0)==state.space.profile)}==true
  }
  var showsNewSplit:Bool {
    state.flag("edgeSplit") && !little && !state.welcome && pane == .none && active != nil &&
    switcher.isEmpty && state.canAddPane && window?.styleMask.contains(.fullScreen) != true
  }
}
struct LastIcon:ViewModifier {
  let marked:Bool
  @Environment(\.colorSchemeContrast) private var contrast
  func body(content:Content)->some View {
    content.overlay {
      if marked {
        RoundedRectangle(cornerRadius:7).strokeBorder(Color.primary.opacity(contrast == .increased ? 1:0.62),
          lineWidth:contrast == .increased ? 2.5:1.4).frame(width:23,height:23).allowsHitTesting(false)
      }
    }
  }
}

@MainActor final class EssentialPanel:NSPanel {
  weak var owner:Store?
  init(_ m:Store) {
    owner=m
    let size=CGSize(width:475,height:462)
    super.init(contentRect:CGRect(origin:.zero,size:size),styleMask:[.titled,.closable,.miniaturizable,.fullSizeContentView],
               backing:.buffered,defer:false)
    isReleasedWhenClosed=false
    titlebarAppearsTransparent=true
    titlebarSeparatorStyle = .none
    titleVisibility = .hidden
    title="Essential Keyboard Shortcuts"
    let host=NSHostingView(rootView:EssentialsView(m:m))
    host.sizingOptions=[]
    contentView=host
    if let area=(m.window?.screen ?? NSScreen.main)?.visibleFrame {
      setFrameOrigin(CGPoint(x:area.maxX-size.width-10,y:area.maxY-size.height-10))
    }
  }
  override func close() {
    super.close()
    if Desktop.shared.tips===self {Desktop.shared.tips=nil}
    contentView=nil
  }
}
private struct EssentialsView:View {
  @ObservedObject var m:Store
  static let tips=[
    ("newTab","Open a New Tab","Search or enter an address in the command bar."),
    ("recentTab","Switch to a Recent Tab","Hold to cycle through your most recent tabs."),
    ("copyURL","Copy Page URL","Copy the address of the current tab."),
    ("addSplitView","Add Split View","View multiple pages side by side."),
    ("newLittleWindow","Open Little Window","Use a compact window for a quick search.")]
  var body:some View {
    VStack(spacing:0) {
      HStack {
        Text("Essential Keyboard Shortcuts").font(.system(size:20.5,weight:.heavy)).kerning(-0.3)
        Spacer()
        Button("View All") {Desktop.shared.tips?.close();Desktop.shared.settings(m,page:.shortcuts)}
      }.frame(height:28).padding(.top,37.5).padding(.bottom,3)
      ForEach(Self.tips,id:\.0) { id,title,detail in
        if id != "newTab" {Divider().opacity(0.5)}
        HStack(spacing:10) {
          VStack(alignment:.leading,spacing:2.5) {
            Text(title).font(.system(size:15))
            Text(detail).font(.system(size:12)).foregroundStyle(.secondary)
          }
          Spacer(minLength:3)
          if let chord=Desktop.shared.keys[id]?.chords(m).first {
            HStack(spacing:4) {
              ForEach(Array(chord.caps.enumerated()),id:\.offset) {_,key in
                Text(key).font(.system(size:16,weight:.semibold)).frame(minWidth:27,minHeight:27)
                  .background(.white.opacity(0.16),in:RoundedRectangle(cornerRadius:5))
              }
            }
          } else {Text("Unassigned").foregroundStyle(.secondary)}
        }.frame(maxHeight:.infinity)
      }
    }.padding(.horizontal,24).padding(.bottom,15).frame(width:475,height:462)
      .background(Color(red:0.067,green:0.086,blue:0.15)).foregroundStyle(.white).environment(\.colorScheme,.dark)
      .ignoresSafeArea()
  }
}
extension Desktop {
  func essentials(_ m:Store) {
    if let tips,tips.owner !== m {tips.close()}
    let panel=tips ?? EssentialPanel(m)
    tips=panel
    if fixture {panel.contentView?.layoutSubtreeIfNeeded()} else {panel.makeKeyAndOrderFront(nil)}
  }
}
