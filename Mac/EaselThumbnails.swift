import AppKit
import ImageIO

// Snapshot just the resources this board references. No mutable Store or
// view is touched from the drawing queue.
struct BoardPictures {
  var files=[CaptureFile:URL]()
  var cache=[CaptureFile:CGImage]()
  init(_ board:Easel,_ m:Store) {
    for item in board.items {
      guard let file=item.image,file.valid,file.profile==m.state.space.profile,file.shelf == .easel else {continue}
      if let url=file.location(m) {files[file]=url}
      else {cache[file]=m.family.gallery.images[file]}
    }
  }
  func read(_ file:CaptureFile?,edge:Int)->CGImage? {
    guard let file else {return nil}
    if let cached=cache[file] {return cached}
    guard let path=files[file] else {return nil}
    let parent=path.deletingLastPathComponent()
    for component in [path,parent,parent.deletingLastPathComponent()] {
      guard (try? component.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink)==false else {return nil}
    }
    guard let source=CGImageSourceCreateWithURL(path as CFURL,nil) else {return nil}
    return CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,
      kCGImageSourceThumbnailMaxPixelSize:edge,kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary)
  }
}

final class BoardThumbnails {
  private let queue=DispatchQueue(label:"Barc.Easels.Pictures",qos:.userInitiated)
  private let pictures=NSCache<NSString,CGImage>()
  private(set) var rendered=0
  private(set) var onMain=0
  init() {pictures.totalCostLimit=24*1024*1024}
  @MainActor func draw(_ session:BoardSession,in m:Store) async ->CGImage? {
    guard session.disk==m.easelDisk,!session.deleted else {return nil}
    let board=session.board,revision=session.record.revision
    let key="\(session.disk.profile).\(board.id).\(revision).\(session.record.changed.timeIntervalSinceReferenceDate)"
    if let cached=pictures.object(forKey:key as NSString) {return cached}
    let input=BoardPictures(board,m)
    let (output,main):(CGImage?,Bool)=await withCheckedContinuation { done in
      queue.async {
        let result=autoreleasepool { ()->CGImage? in
          if let id=board.thumbnail,let i=board.index(id),let picture=input.read(board.items[i].image,edge:512) {return picture}
          return BoardPrint.raster(board,photos:input,limit:484)
        }
        done.resume(returning:(result,Thread.isMainThread))
      }
    }
    rendered+=1
    if main {onMain+=1}
    guard session.disk==m.easelDisk,!session.deleted,revision==session.record.revision,!Task.isCancelled,let output else {return nil}
    pictures.setObject(output,forKey:key as NSString,cost:output.height*output.bytesPerRow)
    return output
  }
}
