import AppKit

enum BoardFont:String,Codable,CaseIterable {
  case standard,serif,wide,mono
  var next:Self {let all=Self.allCases;return all[(all.firstIndex(of:self)!+1)%all.count]}
  func font(_ size:CGFloat)->NSFont {
    let base=NSFont.boldSystemFont(ofSize:size)
    switch self {
    case .standard:return base
    case .mono:return .monospacedSystemFont(ofSize:size,weight:.bold)
    case .serif:
      if let d=base.fontDescriptor.withDesign(.serif),let f=NSFont(descriptor:d,size:size) {return f}
    case .wide:return NSFontManager.shared.convert(base,toHaveTrait:.expandedFontMask)
    }
    return base
  }
}

enum BoardShade:String,Codable,CaseIterable {
  case black,gray,white,pink,red,yellow,lightGreen,darkGreen,lightBlue,darkBlue,purple
  static let rows:[[Self]]=[[.black,.yellow,.pink,.red,.lightGreen,.darkGreen],[.white,.gray,.purple,.lightBlue,.darkBlue]]
  func rgb(chill:Bool,dark:Bool)->Int {
    switch self {
    case .black:return dark ? 0xffffff:0
    case .white:return dark ? 0:0xffffff
    case .gray:return 0xbbbbbb
    case .pink:return chill ? 0xf2c2ac:0xff994e
    case .red:return chill ? 0xd74807:0xf53714
    case .yellow:return chill ? 0xc2a12a:0xffd335
    case .lightGreen:return chill ? 0xd0d87f:0x34e895
    case .darkGreen:return chill ? 0x1d5914:0x107a00
    case .lightBlue:return chill ? 0x55a2bd:0x00c7f3
    case .darkBlue:return 0x3139fb
    case .purple:return chill ? 0xa6729d:0xc0009f
    }
  }
  func ink(chill:Bool,dark:Bool)->NSColor {
    let code=rgb(chill:chill,dark:dark)
    let r=CGFloat(code>>16)/255,g=CGFloat((code>>8)&255)/255,b=CGFloat(code&255)/255
    if self == .lightGreen || self == .lightBlue {return NSColor(displayP3Red:r,green:g,blue:b,alpha:1)}
    return NSColor(srgbRed:r,green:g,blue:b,alpha:1)
  }
}

struct BoardObject:Codable,Identifiable,Equatable {
  enum Kind:String,Codable {case text,ellipse,rectangle,arrow,freehand,image,link,capture}
  var id=UUID()
  var kind:Kind
  var frame:CGRect
  var points=[CGPoint]()
  var text=""
  var font=BoardFont.standard
  var size:CGFloat=18
  var fixed=false
  var labelColor:String?
  var shade:BoardShade?
  var outline=false
  var image:CaptureFile?
  var icon:CaptureFile?
  var summary:String?
  var alt=""
  var url=""
  var space:Int?
  var live:Bool?
  var needsSource:Bool?
  var captured:Date?
  var area:CGRect?
  var scroll:CGPoint?
  var viewport:CGSize?
  var isShape:Bool {kind == .rectangle || kind == .ellipse}
  var isCard:Bool {kind == .link || kind == .capture}
  var canColor:Bool {kind != .image && !isCard}
  var typeface:NSFont {font.font(size)}
  static func link(_ address:String)->URL? {NoteMarkdown.link(address)}
  var valid:Bool {
    let a=frame
    if let p=scroll,abs(p.x)>1e6 || abs(p.y)>1e6 {return false}
    if let v=viewport,!(1...1e5).contains(v.width) || !(1...1e5).contains(v.height) {return false}
    if let r=area,r.size.width<1 || r.size.height<1 || [r.origin.x,r.origin.y,r.width,r.height].contains(where:{abs($0)>1e6}) {return false}
    return [a.origin.x,a.origin.y,a.size.width,a.size.height].allSatisfy{$0.isFinite && abs($0)<=1e6}
        && a.size.width>=0 && a.size.height>=0 && (4...512).contains(size)
        && points.count<=100000 && points.allSatisfy{$0.x.isFinite && abs($0.x)<=1e6 && $0.y.isFinite && abs($0.y)<=1e6}
        && (kind != .arrow || points.count==2) && (kind != .freehand || !points.isEmpty)
        && (icon==nil || (icon?.valid == true && icon?.shelf == .easel))
        && (url.isEmpty || Self.link(url) != nil) && (image?.valid ?? true) && (image==nil || image?.shelf == .easel)
  }
  static func pasted(_ source:CaptureSource,in space:Int,at point:CGPoint)->Self {
    let h=min(510,max(28,459*source.size.height/max(1,source.size.width)))
    let url=Self.link(source.location)?.absoluteString ?? ""
    return Self(kind:.capture,frame:CGRect(origin:point,size:CGSize(width:459,height:h)),
                text:source.title,image:source.item,url:url,space:space,captured:Date(),area:source.area,scroll:source.scroll,viewport:source.viewport)
  }
  func contains(_ p:CGPoint,slop:CGFloat=6)->Bool {
    guard frame.insetBy(dx:-slop,dy:-slop).contains(p) else {return false}
    if kind == .ellipse {return NSBezierPath(ovalIn:frame.insetBy(dx:-slop,dy:-slop)).contains(p)}
    guard points.count>=2 else {return true}
    for i in 1..<points.count {
      let a=points[i-1],b=points[i]
      let x=b.x-a.x,y=b.y-a.y,t=max(0,min(1,((p.x-a.x)*x+(p.y-a.y)*y)/max(1e-9,x*x+y*y)))
      if hypot(p.x-a.x-t*x,p.y-a.y-t*y)<=slop {return true}
    }
    return false
  }
  mutating func shift(_ dx:CGFloat,_ dy:CGFloat) {
    frame=frame.offsetBy(dx:dx,dy:dy)
    for i in points.indices {points[i].x+=dx;points[i].y+=dy}
  }
  mutating func resize(_ next:CGRect) {
    let before=frame
    points=points.map { p in
      CGPoint(x:next.minX+(p.x-before.minX)*next.width/max(0.001,before.width),
              y:next.minY+(p.y-before.minY)*next.height/max(0.001,before.height))
    }
    frame=next
    if kind == .text {fixed=true;fit()}
  }
  mutating func fit() {
    let f=typeface
    let s=text as NSString
    if !fixed {
      let wide=s.boundingRect(with:CGSize(width:3000,height:1e6),options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:[.font:f]).width
      frame.size.width=min(3000,max(80,ceil(wide)+12))
    }
    let h=s.boundingRect(with:CGSize(width:max(1,frame.width-10),height:1e6),options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:[.font:f]).height
    frame.size.height=max(ceil(size*1.45),ceil(h))
  }
}

struct Easel:Codable,Identifiable,Equatable {
  var id=UUID()
  var title=""
  var titleStyle=BoardFont.standard
  var titleSize:CGFloat=34
  var chill=false
  var guides=true
  var thumbnail:UUID?
  var items=[BoardObject]()
  var name:String {title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? "Untitled Easel":title}
  var address:String {"easel://"+id.uuidString}
  static func identifier(_ raw:String)->UUID? {
    guard raw.lowercased().hasPrefix("easel://"),raw.utf8.count==44 else {return nil}
    return UUID(uuidString:String(raw.dropFirst(8)))
  }
  func valid(profile:Int)->Bool {
    items.count<=50000 && (4...512).contains(titleSize) && Set(items.map(\.id)).count==items.count &&
      items.allSatisfy{$0.valid && ($0.image?.profile ?? profile)==profile && ($0.icon?.profile ?? profile)==profile}
  }
  func matches(_ term:String)->Bool {
    let options:String.CompareOptions=[.caseInsensitive,.diacriticInsensitive]
    if term.isEmpty || name.range(of:term,options:options) != nil {return true}
    return items.contains {[$0.text,$0.alt,$0.url,$0.summary ?? ""].contains{$0.range(of:term,options:options) != nil}}
  }
  func index(_ id:UUID)->Int? {items.firstIndex {$0.id==id}}
  func hit(_ p:CGPoint,slop:CGFloat)->BoardObject? {items.last{$0.contains(p,slop:slop)}}
  func bounds(_ selected:Set<UUID>?=nil)->CGRect {
    items.reduce(CGRect.null) { sum,t in
      if let selected,!selected.contains(t.id) {return sum}
      return sum.union(t.frame)
    }
  }
}
