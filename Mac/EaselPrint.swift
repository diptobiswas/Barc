import AppKit
import UniformTypeIdentifiers

enum BoardPrint {
  static func geometry(_ board:Easel,_ limit:CGFloat)->(bounds:CGRect,size:CGSize) {
    var box=board.bounds()
    if box.isNull {box=CGRect(x:0,y:0,width:640,height:320)}
    let width=max(box.width,min(1280,CGFloat(board.name.count)*board.titleSize*0.65),300)
    box=CGRect(x:box.midX-width/2-32,y:box.minY-48-board.titleSize*1.5,width:width+64,
               height:max(160,box.height+80+board.titleSize*1.5))
    let scale=min(2,limit/max(box.width,box.height))
    let size=CGSize(width:max(1,ceil(box.width*scale)),height:max(1,ceil(box.height*scale)))
    return (box,size)
  }
  static func draw(_ board:Easel,photos:BoardPictures,context ctx:CGContext,bounds box:CGRect,size:CGSize) {
    ctx.saveGState()
    NSGraphicsContext.saveGraphicsState()
    defer {NSGraphicsContext.restoreGraphicsState();ctx.restoreGState()}
    ctx.setFillColor(CGColor(gray:1,alpha:1))
    ctx.fill(CGRect(origin:.zero,size:size))
    ctx.translateBy(x:0,y:size.height)
    ctx.scaleBy(x:size.width/box.width,y:-size.height/box.height)
    ctx.translateBy(x:-box.minX,y:-box.minY)
    NSGraphicsContext.current=NSGraphicsContext(cgContext:ctx,flipped:true)
    let para=NSMutableParagraphStyle()
    para.alignment = .center
    para.lineBreakMode = .byTruncatingTail
    (board.name as NSString).draw(in:CGRect(x:box.minX+12,y:box.minY+18,width:box.width-24,height:board.titleSize*1.5),
      withAttributes:[.font:board.titleStyle.font(board.titleSize),.foregroundColor:NSColor.black,.paragraphStyle:para])
    let style=BoardAppearance(dark:false)
    for item in board.items {
      autoreleasepool {
        let edge=Int(max(8,min(4096,ceil(max(item.frame.width,item.frame.height)*size.width/box.width))))
        let photo=photos.read(item.image,edge:edge).map {NSImage(cgImage:$0,size:.zero)}
        item.draw(style,chill:board.chill,picture:photo)
      }
    }
  }
  static func raster(_ board:Easel,in m:Store,limit:CGFloat=4096)->CGImage? {
    raster(board,photos:BoardPictures(board,m),limit:limit)
  }
  static func raster(_ board:Easel,photos:BoardPictures,limit:CGFloat)->CGImage? {
    let (box,size)=geometry(board,limit)
    guard let space=CGColorSpace(name:CGColorSpace.sRGB),
      let ctx=CGContext(data:nil,width:Int(size.width),height:Int(size.height),bitsPerComponent:8,bytesPerRow:0,
                        space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {return nil}
    draw(board,photos:photos,context:ctx,bounds:box,size:size)
    return ctx.makeImage()
  }
  static func content(_ board:Easel,in m:Store,type:UTType)throws->Data {
    guard board.valid(profile:m.easelDisk.profile) else {throw BoardArchive.invalid}
    if type == .json {
      guard let bytes=try BoardArchive.backup(board,in:m).bytes else {throw BoardArchive.invalid}
      return bytes
    }
    if type == .pdf {
      let (box,size)=geometry(board,4096)
      var media=CGRect(origin:.zero,size:size)
      let result=NSMutableData()
      guard let sink=CGDataConsumer(data:result),let ctx=CGContext(consumer:sink,mediaBox:&media,nil) else {throw BoardArchive.invalid}
      ctx.beginPDFPage(nil)
      draw(board,photos:BoardPictures(board,m),context:ctx,bounds:box,size:size)
      ctx.endPDFPage();ctx.closePDF()
      return result as Data
    }
    guard type == .png,let pixels=raster(board,in:m),
      let bytes=NSBitmapImageRep(cgImage:pixels).representation(using:.png,properties:[:]) else {throw BoardArchive.invalid}
    return bytes
  }
  static func escaped(_ text:String)->String {
    text.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;")
      .replacingOccurrences(of:">",with:"&gt;").replacingOccurrences(of:"\"",with:"&quot;").replacingOccurrences(of:"'",with:"&#39;")
  }
  static let header="""
  <!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
  <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src 'self'; style-src 'unsafe-inline'">
  <style>body{font:16px/1.45 system-ui;max-width:72em;margin:4vh auto;padding:0 4vw}img{max-width:100%;border:1px solid #ddd;border-radius:12px}li{margin:.7em 0}a{color:#4351be}</style>
  """
  static func offline(_ boards:[Easel],in m:Store,folder:URL,editable:Bool)throws->(url:URL,warnings:Int) {
    guard folder.isFileURL,!boards.isEmpty else {throw BoardArchive.invalid}
    let dir=folder.appendingPathComponent("Easels "+String(UUID().uuidString.prefix(8)),isDirectory:true)
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    var completed=false,warnings=0
    defer {if !completed {try? FileManager.default.removeItem(at:dir)}}
    func write(_ data:Data,_ name:String)throws {
      try data.write(to:dir.appendingPathComponent(name),options:.withoutOverwriting)
    }
    var index=header+"<title>Easels</title><h1>Easels</h1><ol>"
    for (i,board) in boards.enumerated() {
      try autoreleasepool {
        let stem="easel-\(i+1)",title=escaped(board.name)
        let picture=try content(board,in:m,type:.png)
        try write(picture,stem+".png")
        let backup=try BoardArchive.backup(board,in:m)
        var note=""
        if backup.missing>0 {
          warnings+=backup.missing
          note=" Unavailable or oversized pictures: \(backup.missing)."
          if editable {note+=" Editable backup omitted."}
        }
        if editable,let data=backup.bytes {try write(data,stem+".json")}
        index+="<li><a href=\"\(stem).html\">\(title)</a>\(note)</li>"
        let labels=board.items.compactMap {row->String? in
          let parts=[row.text,row.alt,row.summary ?? ""].filter{!$0.isEmpty}.map(escaped)
          return parts.isEmpty ? nil:"<li>"+parts.joined(separator:" — ")+"</li>"
        }.joined()
        let page=header+"<title>\(title)</title><a href=\"index.html\">Easels</a><h1>\(title)</h1><p>\(note)</p>"
          + "<img src=\"\(stem).png\" alt=\"\(title)\"><ul>\(labels)</ul>"
        try write(Data(page.utf8),stem+".html")
      }
    }
    try write(Data((index+"</ol>").utf8),"index.html")
    completed=true
    return (dir,warnings)
  }
}

extension Store {
  @MainActor func exportBoard(_ session:BoardSession,format:String) {
    guard !fixture,let window,session.disk==easelDisk,!session.deleted else {return}
    let type:UTType=format.contains("PDF") ? .pdf:format.contains("PNG") ? .png:.json
    let chooser=NSSavePanel()
    chooser.allowedContentTypes=[type]
    chooser.nameFieldStringValue=String(session.board.name.replacingOccurrences(of:"/",with:"-").prefix(90))
      + "."+(type.preferredFilenameExtension ?? "json")
    chooser.beginSheetModal(for:window) { [weak self] answer in
      guard let self,answer == .OK,let url=chooser.url,session.disk==self.easelDisk,!session.deleted else {return}
      do {
        let data=try BoardPrint.content(session.board,in:self,type:type)
        try data.write(to:url,options:.atomic)
        self.notice="Saved "+url.lastPathComponent
      } catch {self.notice=error.localizedDescription}
    }
  }
  @MainActor func exportBoards(_ sessions:[BoardSession],editable:Bool) {
    guard !fixture,let window,!sessions.isEmpty else {return}
    let chooser=NSOpenPanel()
    chooser.canChooseFiles=false
    chooser.canChooseDirectories=true
    chooser.canCreateDirectories=true
    chooser.prompt="Export"
    chooser.message=editable ? "Include private editable backups with the offline pages.":"Export view-only copies for offline reading."
    chooser.beginSheetModal(for:window) { [weak self] answer in
      guard let self,answer == .OK,let url=chooser.url,sessions.allSatisfy({!$0.deleted && $0.disk==self.easelDisk}) else {return}
      do {
        let report=try BoardPrint.offline(sessions.map(\.board),in:self,folder:url,editable:editable)
        self.notice="Saved "+report.url.lastPathComponent+(report.warnings>0 ? " · \(report.warnings) missing pictures":"")
      } catch {self.notice=error.localizedDescription}
    }
  }
  @MainActor func restoreBoardFile(_ tab:Tab?) {
    guard !fixture,let window else {return}
    let owner=easelDisk
    let chooser=NSOpenPanel()
    chooser.allowedContentTypes=[.json]
    chooser.beginSheetModal(for:window) { [weak self] answer in
      guard let self,answer == .OK,let url=chooser.url,self.easelDisk==owner else {return}
      do {
        let set=try JSONDecoder().decode(BoardArchive.self,from:BoardArchive.read(url))
        let matches=set.easels.filter{tab==nil || $0.easel.id==Easel.identifier(tab?.url ?? "")}
        guard matches.count==1,let source=matches.first else {throw BoardArchive.invalid}
        let draft=try source.prepare(profile:owner.profile,retainID:tab != nil)
        self.boardOffer=BoardOffer(incoming:draft,reconnect:tab,disk:owner)
      } catch {self.notice=error.localizedDescription}
    }
  }
}
