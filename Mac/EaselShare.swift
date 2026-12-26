import SwiftUI

enum BoardShare {
  static let prefix="https://crabrowser.app/easel#"
  static let schemes=[prefix,"cra-easel:","barc-easel:"]
  static let limit=400000,cap=8000000
  static func recognizes(_ s:String)->Bool {
    let head=s.prefix(48).lowercased()
    return schemes.contains{head.hasPrefix($0)}
  }
  struct Item:Codable {
    var k:String,f:[CGFloat]
    var c:String?,sh:BoardShade?,o:Bool?,alt:String?
    var s:String?,z:CGFloat?,st:BoardFont?,fw:Bool?
    var a:[CGFloat]?,pts:[CGFloat]?,m:Int?,ic:Int?,u:String?,ti:String?,su:String?
  }
  struct Packet:Codable {
    var v:Int,t:String?,ts:BoardFont?,tz:CGFloat?,p:String?,i:[Item],m:[Data]?
  }
  static func clip(_ s:String?,_ n:Int=200)->String? {
    guard let text=s?.trimmingCharacters(in:.whitespacesAndNewlines),!text.isEmpty else {return nil}
    return text.count<=n ? text:String(text.prefix(n-1))+"…"
  }
  static func decode(_ link:String,profile:Int)->BoardImport? {
    guard link.utf8.count<=limit,let start=schemes.first(where:{link.prefix($0.count).lowercased()==$0}) else {return nil}
    var payload=link.dropFirst(start.count)
    if start != prefix {while payload.first=="/" {payload=payload.dropFirst()}}
    guard let raw=PackedLink.decode(payload,bytes:cap,limit:limit),
      let wire=try? JSONDecoder().decode(Packet.self,from:raw),wire.v==1,!wire.i.isEmpty,wire.i.count<=2000,
      (wire.m?.count ?? 0)<=4000 else {return nil}
    var images=[Int:CaptureFile](),assets=[CaptureFile:Data]()
    func image(_ slot:Int?)->CaptureFile? {
      guard let slot,let all=wire.m,all.indices.contains(slot) else {return nil}
      if let known=images[slot] {return known}
      let bytes=all[slot]
      guard bytes.starts(with:[0xff,0xd8,0xff]) || bytes.starts(with:[137,80,78,71,13,10,26,10]),
            BoardArchive.validImage(bytes) else {return nil}
      let file=CaptureFile(name:CaptureFile.name(),profile:profile,shelf:.easel)
      images[slot]=file;assets[file]=bytes
      return file
    }
    var data=Easel(title:clip(wire.t) ?? "Untitled Easel",titleStyle:wire.ts ?? .standard,chill:wire.p=="chill")
    if let size=wire.tz,(6...400).contains(size) {data.titleSize=size}
    for value in wire.i {
      let box=value.f
      guard box.count==4 else {return nil}
      var item=BoardObject(kind:.text,frame:CGRect(x:box[0],y:box[1],width:box[2],height:box[3]))
      item.labelColor=value.c
      item.shade=value.sh;item.outline=value.o ?? false;item.alt=clip(value.alt,1000) ?? ""
      switch value.k {
      case "text":
        guard let text=value.s,let size=value.z,(4...400).contains(size) else {return nil}
        item.text=String(text.prefix(20000));item.size=size;item.fixed=value.fw ?? false;item.font=value.st ?? .standard
      case "rect":item.kind = .rectangle
      case "ellipse":item.kind = .ellipse
      case "arrow","draw":
        let arrow=value.k=="arrow"
        guard let path=arrow ? value.a:value.pts,path.count%2==0,
              arrow ? path.count==4:(2...10000).contains(path.count) else {return nil}
        item.kind=arrow ? .arrow:.freehand
        item.points=stride(from:0,to:path.count,by:2).map{CGPoint(x:path[$0],y:path[$0+1])}
      case "picture","capture","link":
        let url=value.u.flatMap(BoardObject.link)?.absoluteString ?? ""
        item.kind=value.k=="link" ? .link:value.k=="capture" && !url.isEmpty ? .capture:.image
        if item.kind == .link && url.isEmpty {continue}
        item.image=image(value.m)
        if item.image==nil && (value.m != nil || item.kind != .link) {return nil}
        if item.kind == .link {item.icon=image(value.ic);item.summary=clip(value.su,1000)}
        if item.kind != .image {item.text=clip(value.ti) ?? "";item.url=url}
      default:return nil
      }
      data.items.append(item)
    }
    guard !data.items.isEmpty,data.valid(profile:profile) else {return nil}
    return BoardImport(board:data,assets:assets)
  }
  static func encode(_ data:Easel,in m:Store)->(url:String,reduced:Bool)? {
    guard (1...2000).contains(data.items.count),data.valid(profile:m.easelDisk.profile) else {return nil}
    for edge in [1280,800,512,320,0] {
      if let answer=autoreleasepool(invoking:{encode(data,in:m,edge:edge)}) {return answer}
    }
    return nil
  }
  static func encode(_ data:Easel,in m:Store,edge:Int)->(url:String,reduced:Bool)? {
    var slots=[CaptureFile:Int](),assets=[Data](),items=[Item](),remaining=cap/2
    var reduced=edge<1280
    func add(_ file:CaptureFile?,icon:Bool=false)->Int? {
      guard let file,edge>0 else {return nil}
      if let slot=slots[file] {return slot}
      guard remaining>0,let pixels=file.image(m,maxPixels:icon ? 64:edge),
        let bytes=NSBitmapImageRep(cgImage:pixels).representation(using:icon ? .png:.jpeg,properties:[.compressionFactor:0.78]) else {
        reduced=true
        return nil
      }
      let slot=assets.count
      remaining-=bytes.count
      assets.append(bytes);slots[file]=slot
      return slot
    }
    func r(_ n:CGFloat)->CGFloat {(n*10).rounded()/10}
    for obj in data.items {
      let a=obj.frame
      var row=Item(k:"",f:[a.minX,a.minY,a.width,a.height].map(r))
      row.c=obj.labelColor;row.sh=obj.shade;row.o=obj.outline ? true:nil;row.alt=clip(obj.alt,1000)
      switch obj.kind {
      case .text:
        row.k="text";row.s=String(obj.text.prefix(20000));row.z=r(min(400,obj.size));row.st=obj.font;row.fw=obj.fixed ? true:nil
        if row.s != obj.text {reduced=true}
      case .rectangle:row.k="rect"
      case .ellipse:row.k="ellipse"
      case .arrow:row.k="arrow";row.a=obj.points.flatMap{[r($0.x),r($0.y)]}
      case .freehand:
        row.k="draw";row.pts=obj.points.prefix(5000).flatMap{[r($0.x),r($0.y)]}
        if obj.points.count>5000 {reduced=true}
      case .image,.capture,.link:
        row.m=add(obj.image)
        if obj.kind == .image {
          guard row.m != nil else {continue}
          row.k="picture"
        } else {
          row.u=BoardObject.link(obj.url)?.absoluteString;row.ti=clip(obj.text)
          if obj.kind == .capture,row.m != nil {row.k="capture"}
          else {
            guard row.u != nil else {continue}
            row.k="link";row.su=clip(obj.summary,1000);row.ic=add(obj.icon,icon:true)
          }
        }
      }
      if remaining<0 {return nil}
      items.append(row)
    }
    let packet=Packet(v:1,t:clip(data.name),ts:data.titleStyle,tz:r(data.titleSize),p:data.chill ? "chill":"vibrant",
                      i:items,m:assets.isEmpty ? nil:assets)
    guard !items.isEmpty,let payload=PackedLink.encode(packet,bytes:cap,limit:limit-prefix.count) else {return nil}
    return (prefix+payload,reduced)
  }
}

struct BoardOffer:Identifiable {
  let id=UUID()
  var incoming:BoardImport?
  var reconnect:Tab?
  var source:BoardSession?
  var revision:Int?
  var link:String?
  var reduced=false
  var disk:BoardDisk
  var name:String {incoming?.board.name ?? source?.board.name ?? "Easel"}
}

extension Store {
  @MainActor func receiveBoard(_ url:String) {
    guard let draft=BoardShare.decode(url,profile:easelDisk.profile) else {notice="This Easel link is incomplete or invalid.";return}
    boardOffer=BoardOffer(incoming:draft,disk:easelDisk)
  }
  @MainActor func offerBoardLink(_ session:BoardSession) {
    guard !session.deleted,session.disk==easelDisk else {return}
    guard let result=BoardShare.encode(session.board,in:self) else {
      notice="This Easel is empty or too large for a link. Try Export Easel.";return
    }
    boardOffer=BoardOffer(source:session,revision:session.record.revision,link:result.url,reduced:result.reduced,disk:easelDisk)
  }
  @MainActor func answerBoard(_ offer:BoardOffer,accept:Bool) {
    guard boardOffer?.id==offer.id else {return}
    boardOffer=nil
    guard accept,offer.disk==easelDisk else {return}
    if let draft=offer.incoming {
      do {
        let session=try draft.save(in:self,reconnect:offer.reconnect)
        openEasel(session)
      } catch {notice=error.localizedDescription}
    } else if let url=offer.link,let session=offer.source,!session.deleted,
        session.record.revision==offer.revision,let board=imageBoard {
      SharedLink.write(url,to:board)
      notice="Copied Easel Link"
    } else {notice="The Easel changed. Share it again."}
  }
}

struct BoardConfirmation:View {
  @ObservedObject var m:Store
  let offer:BoardOffer
  var body:some View {
    ZStack {
      Color.black.opacity(0.35).ignoresSafeArea().onTapGesture {m.answerBoard(offer,accept:false)}
      VStack(alignment:.leading,spacing:14) {
        Label(offer.link != nil ? "Send this Easel to anyone, on any browser.":offer.reconnect==nil ? "Add the “\(offer.name)” Easel?":"Restore “\(offer.name)”?",systemImage:"easel").font(.title2.weight(.semibold)).lineLimit(2)
        if let draft=offer.incoming {
          Text("\(draft.board.items.count) objects · \(draft.assets.count) pictures").foregroundStyle(.secondary)
          Text(offer.reconnect==nil ? "Add an independent copy to this profile? Captures open as still images.":"Reconnect the missing Easel to this backup?")
        } else {
          Text("Anyone with this link can read the Easel, including the text, pictures and page addresses it contains.")
          if offer.reduced {Text("Some content was shortened, reduced or omitted to fit the link.").foregroundStyle(.secondary)}
        }
        HStack {
          Spacer()
          Button("Cancel") {m.answerBoard(offer,accept:false)}.keyboardShortcut(.cancelAction)
          Button(offer.incoming==nil ? "Copy Link to Easel":offer.reconnect==nil ? "Add Easel":"Restore Easel") {
            m.answerBoard(offer,accept:true)
          }.buttonStyle(.borderedProminent)
        }
      }.padding(24).frame(width:390).glass(weight:0.97)
    }
  }
}
