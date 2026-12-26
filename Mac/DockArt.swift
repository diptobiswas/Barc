import SwiftUI
import CoreImage

/// Variants use the same locally rendered tab roll. The bundle on disk
/// stays signed when a user picks a new Dock icon.
@MainActor enum DockArt {
  static let options=["Original","Citrus","Violet","Lagoon","Slate","Rose"]
  private static let turns=[0.0,2.68,-0.54,1.04,0.0,-1.65]
  private static let context=CIContext(options:[.cacheIntermediates:false])
  private static var cache=[String:NSImage]()
  static func icon(_ name:String)->NSImage {
    if let image=cache[name] {return image}
    guard let url=Bundle.main.url(forResource:"Barc",withExtension:"icns"),
          let image=NSImage(contentsOf:url) else {return NSApp.applicationIconImage}
    cache["Original"]=image
    guard let i=options.firstIndex(of:name),i>0 else {return image}
    var bounds=CGRect(x:0,y:0,width:512,height:512)
    guard let source=image.cgImage(forProposedRect:&bounds,context:nil,hints:nil) else {return image}
    let base=CIImage(cgImage:source)
    let shifted=base.applyingFilter("CIHueAdjust",parameters:[kCIInputAngleKey:turns[i]])
      .applyingFilter("CIColorControls",parameters:[kCIInputSaturationKey:i==4 ? 0.08:0.92])
    guard let cg=context.createCGImage(shifted,from:base.extent) else {return image}
    let result=NSImage(cgImage:cg,size:bounds.size)
    cache[name]=result
    return result
  }
  static func apply(_ name:String?) {
    if !fixture {NSApp.applicationIconImage=icon(name ?? "Original")}
  }
}
struct DockPicker:View {
  @ObservedObject var m:Store
  var body:some View {
    VStack(spacing:20) {
      Image(nsImage:DockArt.icon(m.state.prefs.dockIcon ?? "Original"))
        .resizable().interpolation(.high).frame(width:186,height:186)
      Text("Choose a Dock icon").font(.title2.bold())
      HStack(spacing:8) {
        ForEach(DockArt.options,id:\.self) { name in
          let on=(m.state.prefs.dockIcon ?? "Original")==name
          Button {
            if m.send("dockIcon",0,name) {DockArt.apply(m.state.prefs.dockIcon)}
          } label: {
            VStack(spacing:2) {
              Image(nsImage:DockArt.icon(name)).resizable().frame(width:80,height:80)
              Text(name).font(.callout)
            }.padding(4).padding(.bottom,5)
              .background(Color.accentColor.opacity(on ? 0.15:0),in:RoundedRectangle(cornerRadius:12))
          }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected:[])
        }
      }.disabled(m.isPrivate || m.localFiles)
      Text("Your choice appears while Barc is running.").foregroundStyle(.secondary)
    }.frame(maxWidth:.infinity,maxHeight:.infinity)
  }
}
