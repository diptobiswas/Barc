import SwiftUI

struct ReaderButton:View {
  @ObservedObject var m:Store
  @ObservedObject var reading:Reading
  var body:some View {
    if m.state.flag("showReaderButton") && (reading.offered || reading.document != nil) {
      Tool(m.readerTitle,reading.document != nil ? "doc.richtext.fill":"doc.richtext") {m.toggleReader()}
    }
  }
}

struct ReaderLayer:View {
  @ObservedObject var m:Store
  @ObservedObject var reading:Reading
  @Environment(\.colorScheme) private var scheme
  @State private var popover=false
  var body:some View {
    if let p=reading.document {
      ZStack(alignment:.topTrailing) {
        Rectangle().fill(.background)
        PageSurface(page:p).id(ObjectIdentifier(p))
        HStack(spacing:4) {
          Button {popover.toggle()} label:{
            Image(systemName:"textformat.size").frame(width:28,height:28).contentShape(Circle())
          }.help("Reader Settings").accessibilityLabel("Reader Settings").popover(isPresented:$popover,arrowEdge:.bottom) {
            ReaderControls(m:m)
          }
          Button {reading.stop(focus:true);m.objectWillChange.send()} label:{
            Image(systemName:"xmark").frame(width:28,height:28).contentShape(Circle())
          }.help("Hide Reader (⌥⌘R)").accessibilityLabel("Hide Reader")
        }.buttonStyle(.plain).font(.system(size:13,weight:.medium)).glass(14,weight:0.9)
          .padding(12)
      }.overlay {if let c=m.capture,c.page===p {CaptureLayer(c:c).id(c.identity)}}
        .accessibilityElement(children:.contain).accessibilityLabel("Reader")
        .onChange(of:ReadingStyle(m.state.prefs),initial:true) {_,s in reading.restyle(s,dark:scheme == .dark)}
        .onChange(of:scheme) {_,s in reading.restyle(ReadingStyle(m.state.prefs),dark:s == .dark)}
        .onAppear {
          DispatchQueue.main.async {
            if let view=p.surface,m.frontPage===reading.source {m.window?.makeFirstResponder(view)}
          }
        }
    }
  }
}

struct ReaderControls:View {
  @ObservedObject var m:Store
  private var style:ReadingStyle { ReadingStyle(m.state.prefs) }
  private func selection(_ key:String,_ value:String)->Binding<String> {
    .init(get:{value},set:{m.send("readerSetting",0,key,$0)})
  }
  private func changeSize(_ step:Int)->some View {
    Button {m.send("readerSetting",0,"size","",style.adjacent(step))} label:{
      Image(systemName:step<0 ? "textformat.size.smaller":"textformat.size.larger").frame(width:34)
    }.disabled(style.adjacent(step)==style.size).accessibilityLabel(step<0 ? "Smaller Text":"Larger Text")
  }
  private func swatch(_ name:String)->some View {
    let selected=style.theme==name
    return Button {m.send("readerSetting",0,"theme",name)} label:{
      VStack(spacing:5) {
        ZStack {
          if name=="automatic" {
            HStack(spacing:0) {Color.white;Color(white:0.13)}.clipShape(Circle())
          } else {
            Circle().fill(name=="light" ? .white:name=="sepia" ? Color(red:0.96,green:0.92,blue:0.85):Color(white:0.11))
          }
          Circle().stroke(.secondary.opacity(0.3))
          if selected {Circle().stroke(Color.accentColor,lineWidth:2).padding(-3)}
        }.frame(width:22,height:22)
        Text(name.capitalized).lineLimit(1).font(.system(size:12)).fixedSize()
      }.frame(maxWidth:.infinity).contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected:[])
  }
  var body:some View {
    VStack(spacing:16) {
      Picker("Font",selection:selection("font",style.font)) {
        Text("Serif").tag("serif")
        Text("Sans Serif").tag("sans")
      }
      HStack(spacing:8) {
        changeSize(-1)
        Text("\(style.size) pt").font(.system(size:12).monospacedDigit()).frame(width:44).foregroundStyle(.secondary)
        changeSize(1)
      }
      Picker("Width",selection:selection("width",style.width)) {
        Text("Narrow").tag("narrow")
        Text("Medium").tag("medium")
        Text("Wide").tag("wide")
      }
      HStack(spacing:0) {
        ForEach(["automatic","light","sepia","dark"],id:\.self) {name in swatch(name)}
      }.padding(.top,2)
    }.labelsHidden().pickerStyle(.segmented).frame(width:300).padding(18)
  }
}

extension Desktop:NSMenuItemValidation {
  func validateMenuItem(_ menuItem:NSMenuItem)->Bool {
    if menuItem.title==Self.scriptPreference {
      menuItem.state=current?.state.flag("scriptJavaScript")==true ? .on:.off
      return current != nil
    }
    if menuItem.identifier?.rawValue=="Barc.keys.readerMode" {
      menuItem.title=current?.readerTitle ?? "Show Reader"
      return current?.frontPage != nil
    }
    return true
  }
}
