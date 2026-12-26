import SwiftUI

struct CaptureMenu:View {
  @ObservedObject var c:Capture
  let groups:[[CaptureAction]],size:CGSize
  @Environment(\.colorScheme) private var scheme
  var dark:Bool {scheme == .dark}
  var ink:Color {dark ? .white:.black}
  var body:some View {
    VStack(spacing:0) {
      HStack(spacing:0) {
        SendField(c:c,value:c.filter).id(c.fieldToken).frame(height:19).padding(.leading,8)
        Button {c.choose("share")} label:{
          Image(systemName:"square.and.arrow.up").frame(width:32,height:30).contentShape(Rectangle())
        }.help("Share…").accessibilityLabel("Share…")
      }
      .frame(height:30).background(ink.opacity(0.07),in:RoundedRectangle(cornerRadius:7))
      .padding(.horizontal,10).padding(.top,12).padding(.bottom,7.5)
      if Capture.menuHeight(groups)>size.height {
        ScrollView {rows}
      } else {rows}
      Spacer(minLength:0)
    }.frame(width:size.width,height:size.height)
      .buttonStyle(.plain)
      .foregroundStyle(ink.opacity(dark ? 0.90:1))
      .background(dark ? Color(.sRGB,red:0.071,green:0.059,blue:0.18):.white,in:RoundedRectangle(cornerRadius:10))
      .shadow(color:.black.opacity(0.28),radius:12,y:4)
  }
  var rows:some View {
    let selected=c.selected
    return VStack(spacing:0) {
      ForEach(Array(groups.enumerated()),id:\.offset) { idx,group in
        if idx != 0 {ink.opacity(0.07).frame(height:1).padding(.vertical,4)}
        ForEach(group) { action in
          let active=selected==action.id
          Button {c.choose(action.id)} label:{
            HStack(spacing:6) {
              Image(systemName:action.icon).foregroundStyle(active ? .white.opacity(0.95):ink.opacity(0.30))
                .font(.system(size:16,weight:.medium)).frame(width:20,height:20)
              Text(action.title).foregroundStyle(active ? .white.opacity(0.95):ink.opacity(dark ? 0.90:1))
                .font(.system(size:14,weight:.medium)).lineLimit(1)
              Spacer(minLength:0)
            }.padding(.horizontal,15).frame(height:40).contentShape(Rectangle())
              .background {
                if active {RoundedRectangle(cornerRadius:6).fill(Color(.sRGB,red:0.161,green:0.18,blue:0.757))
                  .padding(.horizontal,5).padding(.vertical,2)}
              }
          }.onHover {inside in
            if inside {c.highlight=action.id} else if c.highlight==action.id {c.highlight=nil}
          }
        }
      }
    }
  }
}
