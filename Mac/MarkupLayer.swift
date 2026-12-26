import SwiftUI

struct DrawingHost:NSViewRepresentable {
  @ObservedObject var model:Markup
  func makeNSView(context:Context)->DrawingView {
    let view=DrawingView()
    view.model=model
    model.canvas=view
    DispatchQueue.main.async {[weak view] in if let view {view.window?.makeFirstResponder(view)}}
    return view
  }
  func updateNSView(_ v:DrawingView,context:Context) {v.needsDisplay=true}
}

struct MarkupLayer:View {
  @ObservedObject var c:Capture
  @ObservedObject var model:Markup
  let from:CGRect
  @State private var hovered:DrawingTool?
  var body:some View {
    let card=model.card
    let up=model.expanded
    return ZStack(alignment:.topLeading) {
      Color.black.opacity(up ? 0.776:0.001)
        .contentShape(Rectangle()).onTapGesture {model.finish()}
      ZStack(alignment:.bottomLeading) {
        Image(decorative:model.base,scale:1).resizable().allowsHitTesting(false)
        DrawingHost(model:model)
        tools.padding(12).opacity(up ? 1:0)
      }
      .frame(width:card.width,height:card.height)
      .clipShape(RoundedRectangle(cornerRadius:10.5))
      .scaleEffect(x:up ? 1:from.width/card.width,y:up ? 1:from.height/card.height)
      .position(x:up ? card.midX:from.midX,y:up ? card.midY:from.midY)
    }
    .onAppear {
      withAnimation(model.motion ? .spring(response:0.25,dampingFraction:0.9):nil) {model.expanded=true}
    }
    .accessibilityElement(children:.contain).accessibilityLabel("Edit Capture")
    .accessibilityAction(named:"Done") {model.finish()}
  }
  private var tools:some View {
    HStack(spacing:2) {
      ForEach(DrawingTool.allCases) { tool in
        let active=tool==model.tool
        Button {model.pick(tool)} label:{
          Image(systemName:tool.symbol).font(.system(size:16,weight:.medium))
            .frame(width:36,height:36).contentShape(Rectangle())
            .overlay(alignment:.bottomTrailing) {
              if hovered != nil {
                Text(tool.letter.uppercased()).font(.system(size:10,weight:.bold))
                  .padding(.trailing,5.5).padding(.bottom,2)
              }
            }
            .background {
              RoundedRectangle(cornerRadius:7)
                .fill(active ? Color.accentColor.opacity(0.24):Color.primary.opacity(hovered==tool ? 0.08:0))
            }
        }.help("\(tool.rawValue.capitalized) (\(tool.letter.uppercased()))")
        .accessibilityLabel(tool.rawValue.capitalized)
        .onHover {inside in
          if inside {hovered=tool} else if hovered==tool {hovered=nil}
        }
      }
    }.buttonStyle(.plain).padding(4).glass(11,weight:0.92).shadow(color:.black.opacity(0.14),radius:5,y:2)
    .contextMenu {
      ForEach(Array([NSColor.systemRed,.systemOrange,.systemYellow,.systemGreen,.systemBlue,.systemPurple,.white,.black].enumerated()),id:\.offset) {i,col in
        Button(["Red","Orange","Yellow","Green","Blue","Purple","White","Black"][i]) {model.style(col)}
      }
      Divider()
      Button("Undo") {model.undo()}.disabled(!model.canUndo)
      Button("Redo") {model.undo(redo:true)}.disabled(!model.canRedo)
      Button("Done") {model.finish()}
    }
  }
}
