import AppKit
import ImageIO

// Portable Pi v1 backup. Neither native file paths nor local Space/profile
// identifiers are trusted inputs to the decoder or written to the archive.
struct BoardArchive:Codable {
  static let cap=128*1024*1024
  static let invalid=BoardDisk.Problem.unsupported
  var piDocumentFormat=1
  var easels:[Page]
  var notes:[String]?=[]
  var boosts:[String]?=[]
  enum CodingKeys:String,CodingKey {case piDocumentFormat,easels,notes,boosts}
  init(_ list:[Page]) {easels=list}
  init(from decoder:Decoder)throws {
    let dict=try decoder.container(keyedBy:CodingKeys.self)
    piDocumentFormat=try dict.decode(Int.self,forKey:.piDocumentFormat)
    guard piDocumentFormat==1 else {throw Self.invalid}
    easels=try dict.decode([Page].self,forKey:.easels)
  }
  struct Point:Codable {
    var x,y:CGFloat
    init(_ p:CGPoint) {x=p.x;y=p.y}
    var native:CGPoint {CGPoint(x:x,y:y)}
  }
  struct Size:Codable {
    var width,height:CGFloat
    init(_ p:CGSize) {width=p.width;height=p.height}
    var native:CGSize {CGSize(width:width,height:height)}
  }
  struct Box:Codable {
    var x,y,width,height:CGFloat
    init(_ r:CGRect) {x=r.origin.x;y=r.origin.y;width=r.size.width;height=r.size.height}
    var native:CGRect {CGRect(x:x,y:y,width:width,height:height)}
  }
  struct Link:Codable {var url:String,title:String?,summary:String?,image:String?,icon:String?,requiresLocalSource:Bool?}
  struct Picture:Codable {
    var url:String,title:String?,image:String,captured:Date?
    var viewport:Size?,scroll:Point?,area:Box?,live:Bool?
  }
  enum Content:Codable {
    case rectangle,ellipse,text(String,size:CGFloat),image(file:String)
    case freehand([Point]),arrow(from:Point,to:Point)
    case capture(Picture),link(Link)
  }
  struct Entry:Codable {
    var id:UUID,frame:Box,kind:Content,z:Int?
    var style:BoardFont?,color:String?,shade:BoardShade?,altText:String?,fixedWidth:Bool?,outlined:Bool?
    init(_ item:BoardObject,_ order:Int)throws {
      id=item.id;frame=Box(item.frame);z=order
      style=item.font;color=item.labelColor;shade=item.shade
      altText=item.alt.isEmpty ? nil:item.alt
      fixedWidth=item.fixed;outlined=item.outline
      switch item.kind {
      case .rectangle:kind = .rectangle
      case .ellipse:kind = .ellipse
      case .arrow:
        guard item.points.count==2 else {throw invalid}
        kind = .arrow(from:Point(item.points[0]),to:Point(item.points[1]))
      case .freehand:kind = .freehand(item.points.map(Point.init))
      case .text:kind = .text(item.text,size:item.size)
      case .image:
        guard let file=item.image else {throw invalid}
        kind = .image(file:file.name)
      case .capture:
        guard let file=item.image else {throw invalid}
        if item.url.isEmpty {kind = .image(file:file.name)}
        else {
          kind = .capture(Picture(url:item.url,title:item.text,image:file.name,captured:item.captured,
            viewport:item.viewport.map(Size.init),scroll:item.scroll.map(Point.init),area:item.area.map(Box.init),live:false))
        }
      case .link:
        kind = .link(Link(url:item.url,title:item.text,summary:item.summary,image:item.image?.name,icon:item.icon?.name,
                          requiresLocalSource:item.space != nil || item.needsSource==true))
      }
    }
    func object(file:(String)throws->CaptureFile)throws->BoardObject {
      var result=BoardObject(id:id,kind:.text,frame:frame.native)
      result.font=style ?? .standard
      result.shade=shade
      result.labelColor=color
      result.alt=altText ?? ""
      result.fixed=fixedWidth ?? false
      result.outline=outlined ?? false
      switch kind {
      case .text(let s,let n):result.text=s;result.size=n
      case .rectangle:result.kind = .rectangle
      case .ellipse:result.kind = .ellipse
      case .arrow(let a,let b):result.kind = .arrow;result.points=[a.native,b.native]
      case .freehand(let path):result.kind = .freehand;result.points=path.map(\.native)
      case .image(let name):result.kind = .image;result.image=try file(name)
      case .link(let data):
        guard BoardObject.link(data.url) != nil else {throw invalid}
        result.kind = .link;result.url=data.url;result.text=data.title ?? ""
        result.summary=data.summary;result.image=try data.image.map(file);result.icon=try data.icon.map(file)
        result.needsSource=data.requiresLocalSource
      case .capture(let data):
        guard BoardObject.link(data.url) != nil else {throw invalid}
        result.kind = .capture;result.url=data.url;result.text=data.title ?? ""
        result.image=try file(data.image);result.viewport=data.viewport?.native;result.captured=data.captured
        result.area=data.area?.native;result.scroll=data.scroll?.native
      }
      guard result.valid,result.size<=400 else {throw invalid}
      return result
    }
  }
  struct Paper:Codable {
    let id:UUID,title:String
    var titleStyle:BoardFont?,titleSize:CGFloat?,palette:String?,thumbnail:UUID?,guides:Bool?
    var items:[Entry]?,cards:[Entry]?
    init(_ board:Easel)throws {
      id=board.id;title=board.title;titleStyle=board.titleStyle;titleSize=board.titleSize
      palette=board.chill ? "chill":"vibrant";thumbnail=board.thumbnail;guides=board.guides
      items=[];cards=[]
      for (z,item) in board.items.enumerated() {
        let row=try Entry(item,z)
        switch row.kind {
        case .link,.capture:cards?.append(row)
        default:items?.append(row)
        }
      }
    }
    var ordered:[Entry] {
      let all=(items ?? [])+(cards ?? [])
      return all.enumerated().sorted { a,b in
        let left=a.element.z ?? a.offset,right=b.element.z ?? b.offset
        return left==right ? a.offset<b.offset:left<right
      }.map(\.element)
    }
  }
  struct Page:Codable {
    var easel:Paper
    var pictures:[String:Data]
    func prepare(profile:Int,retainID:Bool=false)throws->BoardImport {
      guard (easel.items?.count ?? 0)+(easel.cards?.count ?? 0)<=20000 else {throw invalid}
      var data=Easel(id:retainID ? easel.id:UUID(),title:easel.title,titleStyle:easel.titleStyle ?? .standard,
                     titleSize:easel.titleSize ?? 34,chill:easel.palette=="chill",guides:easel.guides ?? true,thumbnail:easel.thumbnail)
      var names=[String:CaptureFile](),assets=[CaptureFile:Data](),budget=cap
      func map(_ name:String)throws->CaptureFile {
        if let old=names[name] {return old}
        guard !name.isEmpty,name.utf8.count<=255,!name.hasPrefix("."),!name.contains("/"),!name.contains("\\"),
              !name.contains(":"),!name.contains("\0"),let bytes=pictures[name],bytes.count<=budget,validImage(bytes) else {throw invalid}
        budget-=bytes.count
        let file=CaptureFile(name:CaptureFile.name(),profile:profile,shelf:.easel)
        names[name]=file
        assets[file]=bytes
        return file
      }
      for entry in easel.ordered {data.items.append(try entry.object(file:map))}
      guard data.titleSize<=400,data.valid(profile:profile) else {throw invalid}
      return BoardImport(board:data,assets:assets)
    }
  }
  static func validImage(_ bytes:Data)->Bool {
    guard bytes.count<=cap,let src=CGImageSourceCreateWithData(bytes as CFData,nil),
      let type=CGImageSourceGetType(src) as String?,
      ["public.png","public.jpeg","public.heic","public.tiff","com.compuserve.gif","org.webmproject.webp"].contains(type),
      let props=CGImageSourceCopyPropertiesAtIndex(src,0,nil) as? [CFString:Any],
      let w=props[kCGImagePropertyPixelWidth] as? Int,let h=props[kCGImagePropertyPixelHeight] as? Int,
      (1...32768).contains(w),(1...32768).contains(h),w*h<=80_000_000 else {return false}
    return CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceThumbnailMaxPixelSize:100,
      kCGImageSourceCreateThumbnailFromImageAlways:true] as CFDictionary) != nil
  }
  static func read(_ url:URL,_ remaining:Int=cap)throws->Data {
    let info=try url.resourceValues(forKeys:[.fileSizeKey,.isSymbolicLinkKey,.isRegularFileKey])
    guard url.isFileURL,info.isSymbolicLink==false,info.isRegularFile==true,let size=info.fileSize,size<=remaining else {throw invalid}
    let bytes=try Data(contentsOf:url)
    guard bytes.count<=remaining else {throw invalid}
    return bytes
  }
  static func backup(_ data:Easel,in m:Store)throws->(bytes:Data?,missing:Int) {
    guard data.valid(profile:m.easelDisk.profile) else {throw invalid}
    let photos=Set(data.items.flatMap{[$0.image,$0.icon].compactMap{$0}})
    var pictures=[String:Data](),left=cap,missing=0
    for file in photos {
      let content:Data?
      if let path=file.location(m) {
        try m.easelDisk.safe(path.deletingLastPathComponent())
        try m.easelDisk.safe(path.deletingLastPathComponent().deletingLastPathComponent())
        content=try? read(path,left)
      } else if let image=file.image(m) {
        content=NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])
      } else {content=nil}
      guard let bytes=content,bytes.count<=left,validImage(bytes) else {missing+=1;continue}
      left-=bytes.count;pictures[file.name]=bytes
    }
    if missing>0 {return (nil,missing)}
    let saved=BoardArchive([Page(easel:try Paper(data),pictures:pictures)])
    let result=try JSONEncoder().encode(saved)
    return result.count>cap ? (nil,1):(result,0)
  }
}

struct BoardImport {
  var board:Easel
  var assets:[CaptureFile:Data]
  @MainActor func save(in m:Store,reconnect:Tab?=nil)throws->BoardSession {
    let disk=m.easelDisk
    guard board.valid(profile:disk.profile) else {throw BoardArchive.invalid}
    if let tab=reconnect {
      guard let current=m.state.tab(tab.id),current.kind=="easel",current.url==board.address,
        current.ownerProfile==disk.profile,m.state.profile(current)==disk.profile,
        !disk.temporary,!FileManager.default.fileExists(atPath:disk.file(board.id).path),
        !FileManager.default.fileExists(atPath:disk.file(board.id,true).path) else {throw BoardDisk.Problem.stale}
    }
    var writes=[URL](),temporary=[CaptureFile]()
    do {
      let required=Set(board.items.flatMap{[$0.image,$0.icon].compactMap{$0}})
      var budget=BoardArchive.cap
      for file in required {
        guard let data=assets[file],data.count<=budget,BoardArchive.validImage(data) else {throw BoardArchive.invalid}
        budget-=data.count
        if let url=file.location(m) {
          let dir=url.deletingLastPathComponent()
          try disk.safe(dir.deletingLastPathComponent());try disk.safe(dir)
          try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
          try data.write(to:url,options:.withoutOverwriting)
          writes.append(url)
          try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
        } else {
          guard let image=BoardCanvas.decodeImage(data,maxEdge:4096) else {throw BoardArchive.invalid}
          m.family.gallery.images[file]=image
          temporary.append(file)
        }
      }
      let session=try m.family.boards.create(board,on:disk)
      if reconnect != nil {
        m.send("linkEasel",0,board.address,board.name,disk.profile)
        for member in m.family.members.allObjects {member.boardVersion &+= 1}
      }
      return session
    } catch {
      for file in writes {try? FileManager.default.removeItem(at:file)}
      for file in temporary {m.family.gallery.images[file]=nil}
      throw error
    }
  }
}
