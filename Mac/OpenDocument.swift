import AppKit
import UniformTypeIdentifiers

struct PickedDocument {
  let file:URL
  let markup:String
  static let types:[UTType]=[.html,.plainText,.svg]
  static func accepts(_ url:URL)->Bool {
    url.isFileURL && (url.host ?? "").isEmpty && url.user==nil && url.password==nil &&
      ["html","htm","xhtml","svg","txt"].contains(url.pathExtension.lowercased())
  }
  init?(_ url:URL) {
    guard Self.accepts(url) else {return nil}
    let scope=url.startAccessingSecurityScopedResource()
    defer {if scope {url.stopAccessingSecurityScopedResource()}}
    let max=4*1024*1024
    guard let attrs=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
          attrs.isRegularFile==true,attrs.isSymbolicLink==false,(attrs.fileSize ?? Int.max)<=max,
          let handle=try? FileHandle(forReadingFrom:url) else {return nil}
    defer {try? handle.close()}
    guard let bytes=try? handle.read(upToCount:max+1),bytes.count<=max,
          let text=String(data:bytes,encoding:.utf8),!text.utf8.contains(0) else {return nil}
    file=url
    if url.pathExtension.lowercased()=="txt" {
      let body=text.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;")
      markup="<!doctype html><meta charset=utf-8><pre style='white-space:pre-wrap'>"+body+"</pre>"
    } else {markup=text}
    if markup.utf8.count>max {return nil}
  }
}

extension Store {
  // Enter only from an AppKit file-open event or the user's Open panel.
  // A URL typed into the address field, a web link or a restored workspace
  // never has the authority to read this path.
  @discardableResult func showFile(_ url:URL,replacing:Int?=nil)->Bool {
    guard !stopped,!localFiles,!little,let chosen=PickedDocument(url) else {
      notice="Choose an HTML, SVG or UTF-8 text file up to 4 MB."
      return false
    }
    let profile=state.space.profile
    let loaded=Page(engine(profile),url.absoluteString,file:chosen)
    if let id=replacing {
      guard id==active?.id,pages[id]?.openedFile==url else {loaded.close();return false}
      pages.removeValue(forKey:id)?.close()
      attach(loaded,id:id)
      sync()
      objectWillChange.send()
      return true
    }
    dismiss()
    send("start")
    pendingPage=loaded
    defer {pendingPage=nil}
    guard send("adopt",0,"about:blank","Local Page"),page===loaded else {loaded.close();return false}
    return true
  }
}

extension Desktop {
  func chooseDocument(_ m:Store) {
    guard let w=m.window,!fixture else {return}
    let panel=NSOpenPanel()
    panel.allowedContentTypes=PickedDocument.types
    panel.canChooseDirectories=false
    panel.allowsMultipleSelection=true
    panel.beginSheetModal(for:w) { [weak m] response in
      guard response == .OK,let m,!m.stopped else {return}
      for url in panel.urls {_=m.showFile(url)}
    }
  }
}
