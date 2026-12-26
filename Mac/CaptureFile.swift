import SwiftUI
import ImageIO
import UniformTypeIdentifiers

struct CaptureFile:Codable,Hashable,Identifiable {
  enum Shelf:String,Codable {case media="Captures",easel="Easel Images"}
  var name:String
  var profile:Int
  var shelf:Shelf
  var id:String {String(profile)+"/"+shelf.rawValue+"/"+name}
  static func name()->String {
    let format=DateFormatter()
    format.locale=Locale(identifier:"en_US_POSIX")
    format.dateFormat="yyyy-MM-dd HH.mm.ss"
    return "Barc Capture "+format.string(from:Date())+" "+UUID().uuidString+".png"
  }
  var valid:Bool {
    guard profile>0,name.hasPrefix("Barc Capture "),name.hasSuffix(".png"),
      name.utf8.count<=92,name.allSatisfy({$0.isASCII && ($0.isLetter || $0.isNumber || " .-".contains($0))}) else {return false}
    return UUID(uuidString:String(name.dropLast(4).suffix(36))) != nil
  }
  func location(_ m:Store)->URL? {
    guard valid,!m.isPrivate,!m.localFiles else {return nil}
    return Self.directory(m,profile,shelf).appendingPathComponent(name)
  }
  static func directory(_ m:Store,_ profile:Int,_ shelf:Shelf)->URL {
    m.root.appendingPathComponent(shelf.rawValue,isDirectory:true).appendingPathComponent("\(profile)",isDirectory:true)
  }
  static func write(_ image:CGImage,to file:URL,replace:Bool,done:@escaping(Bool)->Void) {
    DispatchQueue.global(qos:.userInitiated).async {
      let success:Bool=autoreleasepool {
        let data=NSMutableData()
        guard let dest=CGImageDestinationCreateWithData(data,UTType.png.identifier as CFString,1,nil) else {return false}
        CGImageDestinationAddImage(dest,image,nil)
        guard CGImageDestinationFinalize(dest) else {return false}
        do {
          if replace {try (data as Data).write(to:file,options:.atomic)}
          else {
            try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true,
                                                    attributes:[.posixPermissions:0o700])
            try (data as Data).write(to:file,options:.withoutOverwriting)
          }
          return true
        } catch {return false}
      }
      DispatchQueue.main.async {done(success)}
    }
  }
  static func store(_ image:CGImage,in m:Store,profile:Int,shelf:Shelf,done:@escaping(CaptureFile?)->Void) {
    let item=CaptureFile(name:name(),profile:profile,shelf:shelf)
    if let file=item.location(m) {
      write(image,to:file,replace:false) { success in
        if success {m.family.gallery.changed()}
        done(success ? item:nil)
      }
    } else {
      m.family.gallery.images[item]=image
      m.family.gallery.changed()
      done(item)
    }
  }
  func image(_ m:Store,maxPixels:Int=0)->CGImage? {
    guard valid,m.state.space.profile==profile else {return nil}
    if let image=m.family.gallery.images[self] {return image}
    guard let file=location(m),(try? file.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink)==false,
      let src=CGImageSourceCreateWithURL(file as CFURL,nil) else {return nil}
    if maxPixels==0 {return CGImageSourceCreateImageAtIndex(src,0,nil)}
    return CGImageSourceCreateThumbnailAtIndex(src,0,[
      kCGImageSourceThumbnailMaxPixelSize:maxPixels,kCGImageSourceCreateThumbnailFromImageAlways:true,
      kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary)
  }
  func remove(_ m:Store)->Bool {
    guard shelf == .media,valid,m.state.space.profile==profile else {return false}
    if let file=location(m) {
      guard (try? FileManager.default.removeItem(at:file)) != nil else {return false}
    } else {m.family.gallery.images[self]=nil}
    m.family.gallery.changed()
    return true
  }
}

final class Gallery:ObservableObject {
  var images=[CaptureFile:CGImage]()
  @Published private(set) var revision=0
  func changed() {revision &+= 1}
  func list(_ m:Store)->[CaptureFile] {
    let profile=m.state.space.profile
    if m.isPrivate || m.localFiles {
      return images.keys.filter {$0.profile==profile && $0.shelf == .media}.sorted {$0.name>$1.name}
    }
    let dir=CaptureFile.directory(m,profile,.media)
    let names=(try? FileManager.default.contentsOfDirectory(atPath:dir.path)) ?? []
    return names.sorted(by:>).map {CaptureFile(name:$0,profile:profile,shelf:.media)}.filter(\.valid)
  }
}

struct MediaLibrary:View {
  @ObservedObject var gallery:Gallery
  let m:Store,query:String
  @State private var selected:CaptureFile?
  var body:some View {
    ForEach(gallery.list(m).filter {query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)}) { item in
      Button {selected=item} label:{
        HStack {
          if let cg=item.image(m,maxPixels:160) {
            Image(decorative:cg,scale:2).resizable().scaledToFit().frame(width:80,height:56)
          }
          Text(String(item.name.dropLast(41))).lineLimit(1)
          Spacer()
        }.contentShape(Rectangle())
      }.buttonStyle(.plain).contextMenu {
        Button("Copy") {copy(item)}
        if let u=item.location(m) {
          Button("Show in Finder") {NSWorkspace.shared.activateFileViewerSelecting([u])}
        }
      }
    }.sheet(item:$selected) {item in
      VStack {
        if let cg=item.image(m) {
          Image(decorative:cg,scale:2).resizable().scaledToFit()
        } else {Text("Image unavailable.")}
        HStack {
          Button("Copy") {copy(item)}
          Spacer()
          Button("Done") {selected=nil}.keyboardShortcut(.defaultAction)
        }
      }.padding().frame(width:680,height:490)
    }
  }
  func copy(_ item:CaptureFile) {
    if let bg=item.image(m),let board=m.imageBoard {_=Capture.copy(bg,to:board)}
  }
}

extension Capture {
  func toggleLibrary(_ shot:CGImage) {
    guard let m=owner,!writing else {return}
    if let saved {
      if saved.remove(m) {self.saved=nil;showToast("Removed from Library")}
      else {showToast("Couldn’t remove the image.")}
      return
    }
    writing=true
    CaptureFile.store(shot,in:m,profile:profile,shelf:.media) { [weak self] item in
      guard let self else {return}
      self.writing=false
      if self.image===shot {self.saved=item;self.showToast(item==nil ? "Couldn’t save the image.":"Saved to Library")}
    }
  }
}
