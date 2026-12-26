import SwiftUI

struct BoostCode:View {
  @ObservedObject var s:BoostSession
  var body:some View {
    VStack(spacing:0) {
      Picker("",selection:$s.js) {
        Text("CSS").tag(false)
        Text("JS").tag(true)
      }.pickerStyle(.segmented).labelsHidden().frame(width:100)
        .frame(maxWidth:.infinity,minHeight:40,maxHeight:40)
        .background(Color(barc:0xf5f5f7).gesture(DragGesture(minimumDistance:2,coordinateSpace:.global)
          .onChanged {s.panel?.drag($0)}.onEnded {_ in s.panel?.drag(nil)}))
        .overlay(alignment:.leading) {
          Button {s.setCode(false)} label:{
            Label("Back",systemImage:"arrow.left").font(.system(size:12,weight:.semibold))
          }.buttonStyle(.plain).padding(.horizontal,15)
        }
      Divider()
      BoostText(s:s,js:s.js).id(s.js)
      Divider()
      HStack(spacing:8) {
        if s.js {
          if s.item.authorized {
            Button("Disable Script") {s.change {$0.authorized=false}}
            Button("Refresh this Page") {s.page?.command("reload")}
          } else {
            Button("Enable on \(s.item.host)") {s.change {$0.authorized=true}}
              .disabled(s.item.js.isEmpty).lineLimit(1)
              .help("Run on this site and its subdomains. Only enable code you trust.")
          }
        } else {
          Button {s.togglePicker()} label:{
            Label(s.picking ? "Cancel":"Pick Color",systemImage:"eyedropper")
          }.help("Insert a color from the displayed page")
        }
        Spacer()
        Button("Developer Tools") {s.page?.inspector.toggle()}
      }.controlSize(.small).padding(12)
        .background(Color(barc:0xf5f5f7))
    }.frame(width:480,height:588)
      .onChange(of:s.js) {_,_ in s.endTools()}
      .onDisappear {s.endTools()}
  }
}

private struct BoostText:NSViewRepresentable {
  @ObservedObject var s:BoostSession
  let js:Bool
  class Coordinator:NSObject,NSTextViewDelegate {
    let session:BoostSession
    let js:Bool
    var changing=false
    init(_ s:BoostSession, _ js:Bool) {session=s;self.js=js}
    func textDidChange(_ notification:Notification) {
      guard !changing,let view=notification.object as? NSTextView else {return}
      let value=view.string
      session.change(field:js ? "js":"css") {b in
        if js {b.js=value} else {b.css=value}
      }
    }
  }
  func makeCoordinator()->Coordinator {Coordinator(s,js)}
  func makeNSView(context:Context)->NSScrollView {
    let scroller=NSTextView.scrollableTextView()
    let view=scroller.documentView as! NSTextView
    scroller.drawsBackground=false
    view.drawsBackground=false
    view.isRichText=false
    view.importsGraphics=false
    view.allowsUndo=true
    view.isAutomaticQuoteSubstitutionEnabled=false
    view.isAutomaticDashSubstitutionEnabled=false
    view.isAutomaticTextReplacementEnabled=false
    view.isAutomaticSpellingCorrectionEnabled=false
    view.isAutomaticLinkDetectionEnabled=false
    view.isContinuousSpellCheckingEnabled=false
    view.font=NSFont.monospacedSystemFont(ofSize:13,weight:.regular)
    view.textColor=NSColor(calibratedWhite:0.14,alpha:1)
    view.insertionPointColor = .black
    view.textContainerInset=NSSize(width:14,height:14)
    view.string=js ? s.item.js:s.item.css
    view.setAccessibilityLabel(js ? "Boost JavaScript":"Boost CSS")
    view.delegate=context.coordinator
    s.codeView=view
    DispatchQueue.main.async { [weak view,weak s] in
      guard let s,let view,s.code,s.codeView===view,let win=view.window else {return}
      if !fixture {win.makeKey()}
      win.makeFirstResponder(view)
    }
    return scroller
  }
  func updateNSView(_ ns:NSScrollView,context:Context) {
    guard let v=ns.documentView as? NSTextView else {return}
    let value=js ? s.item.js:s.item.css
    if v.string != value && !v.hasMarkedText() {
      let selection=v.selectedRange()
      context.coordinator.changing=true
      v.string=value
      v.setSelectedRange(NSRange(location:min(selection.location,value.utf16.count),length:0))
      context.coordinator.changing=false
    }
  }
}
