import SwiftUI

/// A whole cycle lasts 18.08 seconds. Sleep between cues so a static scene
/// never consumes an animation timer, and keep pause independent of focus.
struct WelcomeCue: Equatable {
  let scene: Int, palette: Int, milliseconds: Int
  init(_ scene: Int, _ palette: Int, _ ms: Int) {
    self.scene = scene
    self.palette = palette
    self.milliseconds = ms
  }
  static let tour = [WelcomeCue(0,0,2200),WelcomeCue(1,1,1900)] +
    (2...8).map { WelcomeCue(1,$0,340) } + [WelcomeCue(1,1,1550),WelcomeCue(2,1,6370),
                                             WelcomeCue(0,0,1880),WelcomeCue(3,9,1800)]
}

struct Welcome: View {
  @ObservedObject var m: Store
  var still: Int? = nil
  var observe: ((Int) -> Void)? = nil
  @Environment(\.accessibilityReduceMotion) private var minimal
  @State private var index = 0
  @State private var paused = false
  @State private var arrived = false
  private var motion: Bool { !minimal && !paused && still == nil }
  private var cue: WelcomeCue { WelcomeCue.tour[still ?? index] }
  var body: some View {
    GeometryReader { g in
      let width = g.size.width / 2, h = g.size.height
      HStack(spacing:0) {
        Group {
          if h < 645 || width < 425 {
            ScrollView { WelcomeActions(m:m,height:max(570,h)) }.scrollBounceBehavior(.basedOnSize)
          } else { WelcomeActions(m:m,height:h) }
        }
        .frame(width:width,height:h).background(Color(nsColor:.textBackgroundColor))
        LinearGradient(colors:[Color(barc:0x2124bd),Color(barc:0x4a5cff),Color(barc:0x5c69ff)],
                       startPoint:.topLeading,endPoint:.bottomTrailing)
          .frame(width:width,height:h)
          .overlay(alignment:.leading) {
            TravelBrowser(cue:cue)
              .shadow(color:.black.opacity(0.30),radius:32,y:17)
              .scaleEffect(h/800,anchor:.leading)
              .offset(x:width*0.15 + (arrived || minimal || still != nil ? 0 : 44))
              .opacity(arrived || minimal || still != nil ? 1:0)
              .accessibilityHidden(true)
          }.clipped()
          .overlay(alignment:.leading) {
            Canvas { ctx, size in
              for y in stride(from:-4.0,through:size.height,by:16) {
                let dot = CGRect(x:-4,y:y,width:8,height:9)
                ctx.fill(Path(ellipseIn:dot),with:.color(Color(nsColor:.textBackgroundColor)))
              }
            }.frame(width:5).allowsHitTesting(false)
          }
          .overlay(alignment:.bottomTrailing) {
            if !minimal {
              Button { paused.toggle() } label: {
                Image(systemName: paused ? "play.fill" : "pause.fill").foregroundStyle(.white)
                  .frame(width:28,height:28).background(.black.opacity(0.35),in:Circle())
              }.buttonStyle(.plain).padding(18)
                .accessibilityLabel(paused ? "Play welcome animation" : "Pause welcome animation")
            }
          }
      }
    }.ignoresSafeArea()
    .onAppear {
      withAnimation(minimal ? nil : .spring(response:0.52,dampingFraction:0.88)) { arrived = true }
    }
    .task(id:motion) {
      if minimal { index = 0 }
      guard motion else { return }
      while !Task.isCancelled {
        observe?(index)
        do { try await Task.sleep(for:.milliseconds(WelcomeCue.tour[index].milliseconds)) }
        catch { return }
        let next = (index+1) % WelcomeCue.tour.count
        withAnimation(.easeInOut(duration: WelcomeCue.tour[next].milliseconds < 500 ? 0.32 : 0.40)) {
          index = next
        }
      }
    }
  }
}

private struct WelcomeActions: View {
  @ObservedObject var m: Store
  let height: CGFloat
  var body: some View {
    VStack(spacing:0) {
      Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:64,height:64)
        .frame(height:52).accessibilityHidden(true)
      Text("Welcome to Barc").font(.system(size:33,weight:.heavy,design:.rounded)).padding(.top,9)
        .minimumScaleFactor(0.82).lineLimit(1)
      Text("Bring your tabs, Spaces and Favorites with you.\nChoose what to keep before anything is added.")
        .font(.system(size:15)).lineSpacing(5).fixedSize(horizontal:false,vertical:true)
        .padding(.top,14).padding(.bottom,28)
      Button { m.startImport() } label: {
        Label("Import from Another Browser…",systemImage:"square.and.arrow.down")
          .font(.system(size:14,weight:.medium)).padding(.horizontal,6).frame(height:31)
      }.controlSize(.large).disabled(m.importBusy)
        .keyboardShortcut(m.importList.isEmpty ? .defaultAction : KeyboardShortcut("i",modifiers:[.command,.shift]))
      Text("Arc, Dia, Safari, Firefox and more").font(.callout).foregroundStyle(.secondary).padding(.top,9)
      HStack {
        Rectangle().fill(.quaternary).frame(height:1)
        Text("Or restore a sidebar").font(.callout.weight(.medium)).fixedSize()
        Rectangle().fill(.quaternary).frame(height:1)
      }.frame(maxWidth:350).padding(.top,height*0.06).padding(.bottom,16)
      HStack(spacing:10) {
        Menu {
          Button("Choose Sidebar File…") { m.chooseImport(preview:false) }
          Button("Choose Export Folder…") { m.chooseImport(preview:false,directory:true) }
        } label: {
          Text(m.importList.isEmpty ? "Sidebar file" : m.importName).truncationMode(.middle).lineLimit(1)
        }.frame(width:167)
        Button("Choose File…") { m.chooseImport(preview:false) }
      }.controlSize(.large).disabled(m.importBusy)
      if !m.importList.isEmpty {
        Button("Preview Spaces") { m.pane = .importing }
          .controlSize(.large).keyboardShortcut(.defaultAction).padding(.top,12)
      }
      Group {
        if m.importBusy { ProgressView().controlSize(.small) }
        else { Text("Supports sidebar JSON, Arc Markdown and bookmarks HTML.") }
      }.font(.callout).foregroundStyle(.secondary).frame(maxWidth:390,minHeight:34)
      Spacer(minLength:8)
      Text("Experimental build · Use test data only").font(.caption).foregroundStyle(.secondary)
        .padding(.bottom,12)
      Button("Start Empty") { m.cancelImport(); m.send("start") }
        .keyboardShortcut(.cancelAction).buttonStyle(.link).font(.system(size:14))
    }.padding(.horizontal,24).padding(.top,height*0.12).padding(.bottom,height*0.08)
      .multilineTextAlignment(.center).frame(maxWidth:.infinity).frame(height:height)
  }
}

private struct TravelBrowser: View {
  let cue: WelcomeCue
  static let tints: [(UInt32,UInt32)] = [
    (0xf4bf43,0xf56c76),(0xfd99a1,0xb460a1),(0x9be9de,0x72e3a9),(0xfcbb9f,0xd18986),
    (0xd7f79c,0xe4d95d),(0x9ff4bc,0xa0e883),(0x9adbfa,0x4ed8c9),(0xc1aafd,0x749fdd),
    (0xeb98c5,0xa271b9),(0xcfceff,0xafaee9)
  ]
  var body: some View {
    let color = Self.tints[cue.palette]
    let wide = cue.scene == 2
    HStack(spacing:0) {
      TravelSidebar(scene:cue.scene).frame(width:208)
        .frame(width:wide ? 0 : 208,alignment:.trailing).clipped()
      TravelPage(scene:cue.scene)
      TravelPage(scene:cue.scene,delta:-120)
        .frame(width:wide ? 208 : 0,alignment:.leading).clipped()
    }.padding(.vertical,8).padding(.trailing,8).frame(width:726,height:636)
      .background(LinearGradient(colors:[Color(barc:color.0),Color(barc:color.1)],
                                 startPoint:.topLeading,endPoint:.bottom),in:RoundedRectangle(cornerRadius:13))
      .environment(\.colorScheme,.light).foregroundStyle(Color(barc:0x1f2133))
  }
}

private struct TravelSidebar: View {
  let scene: Int
  private var journal: Bool { scene == 1 || scene == 2 }
  private var rows: [(String,String,Int)] {
    [("folder.fill",journal ? "Inspiration" : "Read Later",0),
     ("folder.fill",journal ? "Moodboards" : "Shopping",0),
     ("folder","Trip Planning",0),("location.circle.fill","Itinerary",14),("folder.fill","Travel Docs",14),
     ("plus","New Tab",0),("mountain.2.fill","Trail Guide",0),("newspaper","Field Notes",0),
     ("camera.fill","Photo Journal",0)]
  }
  var body: some View {
    let selected = journal ? 8 : (scene == 3 ? 7 : 6)
    VStack(alignment:.leading,spacing:5) {
      HStack(spacing:8) {
        ForEach([Color.red,.yellow,.green],id:\.self) { Circle().fill($0).frame(width:12,height:12) }
        Image(systemName:"sidebar.left").padding(.leading,6)
        Spacer()
        Image(systemName:"arrow.left")
        Image(systemName:"arrow.right")
        Image(systemName:"arrow.clockwise")
      }.padding(.horizontal,10).frame(height:36)
      HStack {
        Text(journal ? "journal.page" : (scene == 3 ? "field.notes" : "trail.guide"))
          .font(.system(size:13,weight:.medium))
        Spacer()
        Image(systemName:"link")
        Image(systemName:"slider.horizontal.3")
      }.padding(.horizontal,10).frame(height:34)
        .background(.black.opacity(0.07),in:RoundedRectangle(cornerRadius:12))
      HStack(spacing:6) {
        ForEach(["envelope.fill","calendar","map.fill","play.rectangle.fill"],id:\.self) { icon in
          Image(systemName:icon).symbolRenderingMode(.multicolor).font(.system(size:18))
            .frame(maxWidth:.infinity,minHeight:43)
            .background(.black.opacity(0.06),in:RoundedRectangle(cornerRadius:12))
        }
      }.padding(.vertical,8)
      Text(journal ? "Studio" : (scene == 3 ? "Work" : "Home"))
        .font(.system(size:12,weight:.semibold)).padding(.horizontal,10).opacity(0.65)
      ForEach(rows.indices,id:\.self) { i in
        if i == 5 { Divider().padding(8) }
        let item = rows[i]
        HStack(spacing:9) {
          Image(systemName:item.0).frame(width:19)
          Text(item.1).font(.system(size:14,weight:.medium))
          Spacer()
        }.padding(.horizontal,9).frame(height:36).padding(.leading,CGFloat(item.2))
          .opacity(i == 5 ? 0.65 : 1.0)
          .background(.white.opacity(selected == i ? 0.89 : 0),
                      in:RoundedRectangle(cornerRadius:12,style:.continuous))
      }
      Spacer()
      HStack {
        Image(systemName:"archivebox.fill")
        Spacer()
        Circle().frame(width:8,height:8)
        Circle().opacity(0.4).frame(width:8,height:8).padding(.leading,10)
        Spacer()
        Image(systemName:"plus")
      }.padding(9)
    }.frame(width:188).padding(.horizontal,10).padding(.vertical,8).frame(height:636)
  }
}
