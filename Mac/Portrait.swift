import AppKit
import SwiftUI
import ImageIO

final class Portrait:ObservableObject {
  weak var m:Store?
  weak var page:Page?
  let frame:CGImage,revision:UUID
  @Published var website:PortraitTint?
  @Published var wallpaper:CGImage?
  @Published var background:String
  @Published var position:Double
  @Published var watermark:Bool
  @Published var progress=false
  @Published var warning:String?
  init?(_ store:Store) {
    guard let page=store.capturePage,let image=page.lastFrame else {return nil}
    let settings=store.state.prefs
    self.page=page
    m=store
    frame=image
    revision=page.documentRevision
    background=settings.portraitBackground ?? "website"
    position=max(0,min(1,Double(settings.portraitPosition ?? 5000)/10000))
    watermark=settings.portraitWatermark ?? true
  }
  func prepare() {
    page?.eval(#"""
    (()=>{
      const meta=Array.from(document.querySelectorAll('meta[name="theme-color" i]')).find(m=>!m.media || matchMedia(m.media).matches);
      const top=document.elementFromPoint(Math.max(0,innerWidth/2),2);
      return [meta?.content,top && getComputedStyle(top).backgroundColor,document.body && getComputedStyle(document.body).backgroundColor,
              getComputedStyle(document.documentElement).backgroundColor].filter(x=>x && x.length<128)
    })()
    """#) { [weak self] output in
      guard let self,self.current,let choices=output as? [String] else {return}
      self.website=choices.compactMap(PortraitTint.init(css:)).first
    }
    if background=="wallpaper" {loadWallpaper()}
  }
  var current:Bool {m?.portrait===self && page != nil && m?.capturePage===page && page?.documentRevision==revision}
  var color:PortraitTint {background=="color" ? PortraitTint.at(position):website ?? PortraitTint.at(position)}
  var art:PortraitArt {
    PortraitArt(frame:frame,color:color,watermark:watermark,wallpaper:background=="wallpaper" ? wallpaper:nil)
  }
  func loadWallpaper() {
    guard !fixture,wallpaper==nil else {return}
    guard let screen=m?.window?.screen,let file=NSWorkspace.shared.desktopImageURL(for:screen),file.isFileURL else {
      warning="Desktop wallpaper unavailable."
      return
    }
    DispatchQueue.global(qos:.userInitiated).async { [weak self] in
      let source=CGImageSourceCreateWithURL(file as CFURL,nil)
      let cg=source.flatMap {CGImageSourceCreateThumbnailAtIndex($0,0,[
        kCGImageSourceThumbnailMaxPixelSize:5088,kCGImageSourceCreateThumbnailFromImageAlways:true,
        kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary)}
      DispatchQueue.main.async {
        guard let self,self.current else {return}
        self.wallpaper=cg
        if cg==nil && self.background=="wallpaper" {self.warning="Desktop wallpaper unavailable."}
      }
    }
  }
  func apply(_ choice:String,at value:Double?=nil,save:Bool=true) {
    guard !progress,current else {return}
    warning=nil
    if choice=="watermark" {watermark.toggle()}
    else {
      guard ["website","color","wallpaper"].contains(choice) else {return}
      background=choice
      if let value,value.isFinite {position=min(1,max(0,value))}
      if choice=="wallpaper" {loadWallpaper()}
    }
    if save {persist()}
  }
  func persist() {
    guard current,let m else {return}
    let old=m.state.prefs,p=Int((position*10000).rounded())
    if old.portraitPosition==p && old.portraitBackground==background && old.portraitWatermark==watermark {return}
    m.send("portrait",0,background,"",p,peer:watermark ? 1:0)
  }
  func close() {
    if m?.portrait===self {m?.portrait=nil}
  }
  func copy() {
    guard current,!progress,let board=m?.imageBoard else {return}
    if background=="wallpaper" && wallpaper==nil {warning="Desktop wallpaper unavailable.";return}
    persist()
    let composition=art
    progress=true
    DispatchQueue.global(qos:.userInitiated).async { [weak self] in
      let png=autoreleasepool {composition.png()}
      DispatchQueue.main.async {
        guard let self,self.current else {return}
        self.progress=false
        guard let png else {self.warning="Couldn’t render the portrait.";return}
        board.clearContents()
        guard board.setData(png,forType:.png) else {self.warning="Couldn’t copy the portrait.";return}
        self.m?.notice="Screenshot Copied to Clipboard"
        self.close()
      }
    }
  }
}

extension Store {
  func openPortrait() {
    if let portrait {portrait.close();return}
    capture?.stop()
    guard let sheet=Portrait(self) else {notice="Wait for the first page image.";return}
    hideEdges()
    portrait=sheet
    sheet.prepare()
  }
}

struct PortraitLayer:View {
  @ObservedObject var portrait:Portrait
  var body:some View {
    ZStack(alignment:.leading) {
      Color.clear.contentShape(Rectangle()).onTapGesture {portrait.close()}
      PortraitPicker(p:portrait)
        .glass(14,weight:0.94).shadow(color:.black.opacity(0.18),radius:14,y:3)
        .padding(.leading,10)
    }
    .onExitCommand {portrait.close()}
  }
}

struct PortraitPicker:View {
  @ObservedObject var p:Portrait
  var body:some View {
    ZStack(alignment:.topLeading) {
      Button {p.copy()} label:{
        HStack(spacing:6) {
          if p.progress {ProgressView().controlSize(.small)}
          else {Image(systemName:"camera")}
          Text("Capture in Portrait Mode")
        }.font(.system(size:13,weight:.medium))
          .frame(width:240,height:32).background(.primary.opacity(0.08),in:RoundedRectangle(cornerRadius:7))
          .contentShape(Rectangle())
      }.offset(x:10,y:10).keyboardShortcut(.defaultAction)
      if let img=p.art.render(preview:true) {
        Image(decorative:img,scale:2).clipShape(RoundedRectangle(cornerRadius:10))
          .offset(x:10,y:50)
      }
      Button {p.apply("watermark")} label:{
        Image(systemName:p.watermark ? "checkmark.circle.fill":"circle")
          .font(.system(size:17,weight:.semibold)).frame(width:32,height:32)
          .contentShape(Rectangle())
      }.offset(x:14,y:142).help(p.watermark ? "Hide Watermark":"Show Watermark")
        .accessibilityLabel(p.watermark ? "Hide Watermark":"Show Watermark")
        .foregroundStyle(luminance>0.5 && p.background != "wallpaper" ? .black:.white)
      if let text=p.warning {
        Text(text).font(.caption.bold()).foregroundStyle(.white).padding(6)
          .background(.black.opacity(0.72),in:Capsule()).offset(x:16,y:60)
      }
      dot(website:true).offset(x:10.5,y:186)
      slider.offset(x:42,y:186)
      dot(website:false).offset(x:226,y:186)
    }.buttonStyle(.plain).frame(width:260,height:220,alignment:.topLeading).disabled(p.progress)
    .accessibilityElement(children:.contain).accessibilityLabel("Capture in Portrait Mode")
  }
  var luminance:Double {
    let a=p.color.gradient.0
    return a.red*0.299+a.green*0.587+a.blue*0.114
  }
  func dot(website:Bool)->some View {
    let key=website ? "website":"wallpaper"
    let title=website ? "Use Website Color":"Use Desktop Wallpaper"
    return Button {p.apply(key)} label:{
      ZStack {
        if website {Circle().fill(Color((p.website ?? PortraitTint.at(p.position)).ns)).frame(width:17,height:17)}
        else if let picture=p.wallpaper {
          Image(decorative:picture,scale:2).resizable().scaledToFill().frame(width:16,height:16).clipShape(Circle())
        } else {Image(systemName:"photo.circle.fill").font(.system(size:16))}
        if p.background==key {Circle().strokeBorder(.primary.opacity(0.65),lineWidth:1.5)}
      }.frame(width:24,height:24).contentShape(Rectangle())
    }.help(title).accessibilityLabel(title)
  }
  var slider:some View {
    ZStack(alignment:.leading) {
      Capsule().fill(LinearGradient(colors:PortraitTint.stops.map {Color($0.ns)},startPoint:.leading,endPoint:.trailing))
        .frame(width:176,height:12)
      Circle().fill(Color(PortraitTint.at(p.position).ns))
        .overlay(Circle().strokeBorder(.white,lineWidth:2)).shadow(radius:1)
        .frame(width:10,height:10).offset(x:p.position*166)
    }.frame(height:24).contentShape(Rectangle())
    .gesture(DragGesture(minimumDistance:0).onChanged { event in
      p.apply("color",at:(event.location.x-5)/166,save:false)
    }.onEnded {_ in p.persist()})
    .accessibilityLabel("Background Color")
    .accessibilityValue("\(Int(p.position*100))%")
    .accessibilityAdjustableAction {direction in p.apply("color",at:p.position+(direction == .increment ? 0.05 : -0.05))}
  }
}
