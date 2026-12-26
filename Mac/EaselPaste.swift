import AppKit
import UniformTypeIdentifiers

final class BoardPaste {
  static let tab=NSPasteboard.PasteboardType(UTType.barcTab.identifier)
  static let clipping=NSPasteboard.PasteboardType("com.dipto.studio.barc.easel-fragment")
  static let types:[NSPasteboard.PasteboardType]=[tab,clipping,.URL,.png,.tiff,.string,.fileURL]
  var token="",profile=0,items=[BoardObject]()
  func write(_ selected:[BoardObject],in m:Store)->Bool {
    guard !selected.isEmpty,let pasteboard=m.imageBoard else {return false}
    profile=m.state.space.profile
    items=selected
    token=UUID().uuidString
    pasteboard.clearContents()
    let ok=pasteboard.setString(token,forType:Self.clipping)
    if items.count==1,let item=items.first {
      if item.kind == .text {pasteboard.setString(item.text,forType:.string)}
      else if item.kind == .link,!item.url.isEmpty {
        pasteboard.setString(item.url,forType:.string)
        pasteboard.setString(item.url,forType:.URL)
      }
      else if let cg=item.image?.image(m),let data=NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:]) {
        pasteboard.setData(data,forType:.png)
      }
    }
    return ok
  }
}

extension BoardCanvas {
  func canDrop(_ source:any NSDraggingInfo)->NSDragOperation {
    source.draggingPasteboard.availableType(from:BoardPaste.types) != nil ? .copy:[]
  }
  func drop(_ source:any NSDraggingInfo)->Bool {
    paste(source.draggingPasteboard,point:camera.world(convert(source.draggingLocation,from:nil)))
  }
  func copyObjects(cut:Bool=false) {
    guard let m else {return}
    let objects=board.items.filter{selected.contains($0.id)}
    if m.family.boardPaste.write(objects,in:m),cut {deleteSelection()}
  }
  @discardableResult func paste(_ pb:NSPasteboard,point:CGPoint?=nil)->Bool {
    guard let m,m.state.space.profile==session.disk.profile else {return false}
    let target=point ?? camera.world(CGPoint(x:bounds.width*0.20,y:bounds.height*0.35))
    let types=pb.types ?? []
    if types.contains(BoardPaste.tab) {
      guard let data=pb.data(forType:BoardPaste.tab) else {return false}
      return pasteTab(data,point:target)
    }
    if types.contains(BoardPaste.clipping) {
      let cache=m.family.boardPaste
      guard cache.profile==m.state.space.profile,cache.token==pb.string(forType:BoardPaste.clipping),!cache.items.isEmpty else {return false}
      let origin=cache.items.reduce(CGRect.null){$0.union($1.frame)}.origin
      let shift=point.map {CGPoint(x:$0.x-origin.x,y:$0.y-origin.y)} ?? CGPoint(x:24,y:24)
      alter("Paste") {selected=$0.addCopies(cache.items,delta:shift)}
      return true
    }
    if types.contains(.fileURL) {
      guard let raw=pb.string(forType:.fileURL),let file=URL(string:raw),file.isFileURL else {return false}
      return pickFile(file,at:target)
    }
    if let data=pb.data(forType:.png) ?? pb.data(forType:.tiff) {return pasteImage(data,at:target)}
    if let text=pb.string(forType:.URL) ?? pb.string(forType:.string),!text.isEmpty,text.utf8.count<=500000 {
      if let url=BoardObject.link(text) {
        addCard(url.absoluteString,title:url.host ?? "",space:nil,at:target)
      } else {
        var item=BoardObject(kind:.text,frame:CGRect(origin:target,size:CGSize(width:300,height:32)),text:text)
        item.fit()
        alter("Paste Text") {$0.items.append(item);selected=[item.id]}
      }
      return true
    }
    return false
  }
  func pasteTab(_ data:Data,point:CGPoint)->Bool {
    guard let m,!m.isPrivate,!m.localFiles,data.count<=80 else {return false}
    let bits=String(decoding:data,as:UTF8.self).split(separator:"|")
    guard bits.count==2,let id=Int(bits[1]),let source=m.family.regular.first(where:{$0.dragKey.uuidString==bits[0]}),
      let tab=source.state.visible.first(where:{$0.id==id && $0.kind=="page"}),
      let url=BoardObject.link(tab.url) else {return false}
    addCard(url.absoluteString,title:tab.name,space:tab.space,at:point)
    return true
  }
  func addCard(_ url:String,title:String,space:Int?,at p:CGPoint) {
    guard BoardObject.link(url) != nil else {return}
    let item=BoardObject(kind:.link,frame:CGRect(x:p.x,y:p.y,width:459,height:324),text:title,url:url,space:space)
    alter("Add Link") {$0.items.append(item);selected=[item.id]}
  }
  func chooseImage() {
    guard !fixture,let window else {return}
    let picker=NSOpenPanel()
    picker.allowedContentTypes=[.image]
    picker.allowsMultipleSelection=true
    let p=camera.world(CGPoint(x:bounds.width*0.22,y:bounds.height*0.33))
    picker.beginSheetModal(for:window) { [weak self] result in
      guard let self,result == .OK else {return}
      for (n,file) in picker.urls.enumerated() {
        let delta=CGFloat(n)*24
        if !self.pickFile(file,at:CGPoint(x:p.x+delta,y:p.y+delta)) {self.info.stringValue="Couldn’t open image"}
      }
    }
  }
  func pickFile(_ file:URL,at p:CGPoint)->Bool {
    guard file.isFileURL,let meta=try? file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
          meta.isRegularFile==true,meta.isSymbolicLink==false,let bytes=meta.fileSize,bytes<=32*1024*1024,
          let data=try? Data(contentsOf:file) else {return false}
    return pasteImage(data,at:p)
  }
  @discardableResult func pasteImage(_ data:Data,at p:CGPoint)->Bool {
    guard let m,let image=Self.decodeImage(data,maxEdge:4096) else {return false}
    let w=min(540,CGFloat(image.width))
    let h=w*CGFloat(image.height)/CGFloat(image.width)
    let rect=CGRect(origin:p,size:CGSize(width:w,height:h))
    CaptureFile.store(image,in:m,profile:session.disk.profile,shelf:.easel) { [weak self] file in
      guard let self,!self.detached,!self.session.deleted,let file else {return}
      let object=BoardObject(kind:.image,frame:rect,image:file)
      self.alter("Insert Image") {$0.items.append(object);self.selected=[object.id]}
    }
    return true
  }
  static func decodeImage(_ data:Data,maxEdge:Int)->CGImage? {
    guard data.count<=32*1024*1024,let src=CGImageSourceCreateWithData(data as CFData,nil),
      let props=CGImageSourceCopyPropertiesAtIndex(src,0,nil) as? [CFString:Any],
      let w=props[kCGImagePropertyPixelWidth] as? Int,let h=props[kCGImagePropertyPixelHeight] as? Int,
      w>0,h>0,w<=16384,h<=16384,w*h<=60000000 else {return nil}
    return CGImageSourceCreateThumbnailAtIndex(src,0,[
      kCGImageSourceThumbnailMaxPixelSize:maxEdge,kCGImageSourceCreateThumbnailFromImageAlways:true,
      kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary)
  }
}
