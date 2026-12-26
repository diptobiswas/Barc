import SwiftUI

struct DeveloperSite {
  let host:String
  let automatic:Bool
  var enabledKey:String {"developer."+host}
  var cacheKey:String {"skipCache."+host}
  init?(_ address:String?) {
    guard let address,let url=URL(string:address),["https","http"].contains(url.scheme?.lowercased()),
      let host=LinkRoute.host(address),!host.isEmpty else {return nil}
    self.host=host
    automatic=Array(host.utf8).withUnsafeBufferPointer {barc_local_developer($0.baseAddress,$0.count)}
  }
}
extension Store {
  var developerSite:DeveloperSite? {DeveloperSite(frontPage?.url ?? active?.url)}
  func developer(_ url:String?)->Bool {
    guard let site=DeveloperSite(url) else {return false}
    return state.flag(site.enabledKey,site.automatic)
  }
  var developerBar:Bool {developer(page?.url ?? active?.url) && !little}
  var showsBar:Bool {usesToolbar || developerBar}
  var ignoresCache:Bool {developerSite.map {state.flag($0.cacheKey)} ?? false}
  func toggleDeveloper() {
    guard let site=developerSite else {return}
    send("flag",0,site.enabledKey,"",state.flag(site.enabledKey,site.automatic) ? 0:1)
  }
}
struct DeveloperBar:View {
  @ObservedObject var m:Store
  @Environment(\.colorScheme) var scheme
  private var url:String {m.page?.url ?? m.active?.url ?? ""}
  var body:some View {
    HStack(spacing:5) {
      if !m.state.sidebar || m.sideRight {Spacer().frame(width:72)}
      if !m.state.sidebar {Tool("Show Sidebar",m.sideRight ? "sidebar.right":"sidebar.left") {m.send("sidebar")}}
      Nav(m:m)
      Button {m.handle("edit")} label:{
        HStack(spacing:7) {
          Image(systemName:"hammer.fill").font(.system(size:12))
          Text(url).lineLimit(1).truncationMode(.middle).font(.system(size:12.5,weight:.medium,design:.monospaced))
            .frame(maxWidth:.infinity,alignment:.leading)
        }.padding(.horizontal,8).frame(height:29)
          .background(.primary.opacity(0.06),in:RoundedRectangle(cornerRadius:7)).contentShape(Rectangle())
      }.accessibilityLabel("Edit Address").accessibilityValue(url).buttonStyle(.plain)
      if let zoom=m.page?.zoom,zoom != 100 {
        Button("\(zoom)%") {m.zoom(0)}.font(.caption.monospacedDigit()).controlSize(.small).help("Actual Size")
      }
      if let page=m.page {
        ReaderButton(m:m,reading:page.reading)
        PopupIndicator(m:m,page:page)
      }
      Tool("Copy URL","link") {m.copyURL()}
      Tool("Capture Page","camera") {m.save("shot")}
      ViewThatFits(in:.horizontal) {
        HStack(spacing:4) {
          Divider().frame(height:16)
          Tool("Inspect Element","scope") {m.page?.inspector.show(.elements,pick:true)}
          Tool("JavaScript Console","terminal") {m.page?.inspector.show(.console)}
          Tool("Network Panel","network") {m.page?.inspector.show(.network)}
          Tool("Developer Tools","hammer") {m.page?.inspector.toggle()}
        }.fixedSize()
        EmptyView()
      }
      Menu {
        if let page=m.page {PopupPermission(m:m,page:page)}
        Button("Developer Tools") {m.page?.inspector.toggle()}
        Button("Inspect Element") {m.page?.inspector.show(.elements,pick:true)}
        Button("JavaScript Console") {m.page?.inspector.show(.console)}
        Button("Network Panel") {m.page?.inspector.show(.network)}
        Button("View Source") {m.handle("source")}
        Divider()
        Button("Capture Full Page") {m.save("whole")}
        Button("Capture in Portrait Mode") {m.openPortrait()}
        Button(m.readerTitle) {m.handle("reader")}
        SiteBoosts(m:m)
        Button("Add Split View") {m.beginSplit()}
        Divider()
        Button("Turn Off Developer Mode for This Site") {m.toggleDeveloper()}
      } label:{Image(systemName:"ellipsis.circle")}.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }.padding(.horizontal,7).frame(height:40)
      .background {
        Canvas { context,size in
          var path=Path()
          for x in stride(from:CGFloat.zero,through:size.width+size.height,by:8) {
            path.move(to:CGPoint(x:x,y:0))
            path.addLine(to:CGPoint(x:x-size.height,y:size.height))
          }
          context.stroke(path,with:.color(.primary.opacity(0.045)),lineWidth:3)
        }.background(.white.opacity(scheme == .dark ? 0.08:0.22))
          .clipShape(RoundedRectangle(cornerRadius:9))
      }
  }
}
