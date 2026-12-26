import Foundation

enum CardSource:String,Codable,CaseIterable {
  case notion,figma,linear,confluence,gmail,googleCalendar,outlookMail,outlookCalendar,notionCalendar

  var mail:Bool {self == .gmail || self == .outlookMail}
  var calendar:Bool {self == .googleCalendar || self == .outlookCalendar || self == .notionCalendar}
  var history:Bool {!mail && !calendar}
  var title:String {
    switch self {
    case .notion:return "Notion"
    case .figma:return "Figma"
    case .linear:return "Linear"
    case .confluence:return "Confluence"
    case .gmail:return "Gmail"
    case .googleCalendar:return "Google Calendar"
    case .outlookMail:return "Outlook"
    case .outlookCalendar:return "Outlook Calendar"
    case .notionCalendar:return "Notion Calendar"
    }
  }
  var createLabel:String {
    if calendar {return "New Event"}
    if mail {return "Compose"}
    switch self {
    case .linear:return "New Issue"
    case .figma:return "New File"
    default:return "New Page"
    }
  }
  static func identify(_ address:String) -> Self? {
    guard let link=URLComponents(string:address),link.user==nil,link.password==nil,
          let raw=link.host?.lowercased(),let scheme=link.scheme?.lowercased(),
          scheme=="http" || scheme=="https" else {return nil}
    let host=raw.hasPrefix("www.") ? String(raw.dropFirst(4)):raw
    switch host {
    case "figma.com":return .figma
    case "linear.app":return .linear
    case "notion.com","notion.so","app.notion.com":return .notion
    case _ where host.hasSuffix(".notion.site"):return .notion
    case _ where host.hasSuffix(".atlassian.net") && (link.path=="/wiki" || link.path.hasPrefix("/wiki/")):return .confluence
    default:break
    }
    guard scheme=="https",raw==host,link.port==nil || link.port==443 else {return nil}
    switch host {
    case "mail.google.com":return .gmail
    case "calendar.google.com":return .googleCalendar
    case "calendar.notion.so","calendar.notion.com":return .notionCalendar
    case "outlook.live.com","outlook.office.com","outlook.office365.com","outlook.cloud.microsoft":
      switch link.path.lowercased().split(separator:"/").first {
      case "calendar":return .outlookCalendar
      case nil,"mail","owa":return .outlookMail
      default:return nil
      }
    default:return nil
    }
  }
  static func account(_ address:String) -> String {
    let path=(URLComponents(string:address)?.path ?? "").split(separator:"/")
    guard let i=path.firstIndex(of:"u"),i+1<path.count else {return "0"}
    let value=String(path[i+1])
    return value.count<=128 && value.range(of:#"^[0-9a-zA-Z_.+@-]+$"#,options:.regularExpression) != nil &&
      value != "." && value != ".." ? value:"0"
  }
  func createURL(_ address:String)->String? {
    guard Self.identify(address)==self,let url=URLComponents(string:address),let host=url.host else {return nil}
    let account=Self.account(address)
    switch self {
    case .linear:return "https://linear.app/new"
    case .figma:return "https://figma.com/new"
    case .notion:return "https://notion.so/new"
    case .confluence:return "https://confluence.new"
    case .gmail:return "https://mail.google.com/mail/u/\(account)/#inbox?compose=new"
    case .googleCalendar:return "https://calendar.google.com/calendar/u/\(account)/r/eventedit"
    case .notionCalendar:return "https://calendar.notion.so/event/create"
    case .outlookMail,.outlookCalendar:
      let n=url.path.split(separator:"/").dropFirst().first
      let scope=n.flatMap{Int($0)}.map{"\($0)/"} ?? ""
      return "https://\(host)/\(mail ? "mail":"calendar")/\(scope)deeplink/compose"
    }
  }
}

struct CardRecord:Hashable,Identifiable {
  let label:String,url:String
  var summary:String="",sender:String="",at:Date?=nil,join:String?=nil
  var id:String {url+"|"+label}
}

private struct PreviewInput:Encodable {
  let pinned:Address
  let rows:[Address]

  struct Address:Codable {
    var profile:Int,site:CardSource,host:String,key:String,title:String,url:String,at:Int

    init?(_ history:Visit) {
      guard let source=CardSource.identify(history.url),source.history,
            let u=URLComponents(string:history.url),let raw=u.host?.lowercased() else {return nil}
      profile=history.profile
      site=source
      host=raw.hasPrefix("www.") ? String(raw.dropFirst(4)):raw
      var path=u.path
      while path.last=="/" {path.removeLast()}
      let ids=(u.queryItems ?? []).filter{["p","pageId"].contains($0.name)}
        .map{$0.name+"="+($0.value ?? "")}.sorted()
      key=host+path+(ids.isEmpty ? "":"?"+ids.joined(separator:"&"))
      url=history.url
      at=history.at
      var text=history.title.trimmingCharacters(in:.whitespacesAndNewlines)
      for end in [" – "," — "," - "," | "] {
        let tail=end+source.title
        if text.hasSuffix(tail) {text.removeLast(tail.count);break}
      }
      title=String(text.trimmingCharacters(in:.whitespacesAndNewlines).prefix(1000))
    }
  }
}

enum PreviewHistory {
  static func rows(_ url:String,profile:Int,visits:[Visit]) -> [CardRecord] {
    let home=Visit(url:url,title:"",profile:profile,at:0)
    guard let pin=PreviewInput.Address(home) else {return []}
    let request=PreviewInput(pinned:pin,rows:visits.filter{$0.profile==profile}.compactMap(PreviewInput.Address.init))
    guard let payload=try? JSONEncoder().encode(request) else {return []}
    var output=Data(count:128*1024)
    let n=payload.withUnsafeBytes { raw in
      output.withUnsafeMutableBytes { bytes in
        barc_recent_pages(raw.bindMemory(to:UInt8.self).baseAddress,raw.count,
                          bytes.bindMemory(to:UInt8.self).baseAddress,bytes.count)
      }
    }
    guard n<=output.count,let list=try? JSONDecoder().decode([PreviewInput.Address].self,from:output.prefix(Int(n))) else {return []}
    return list.map {CardRecord(label:$0.title,url:$0.url,at:Date(timeIntervalSince1970:Double($0.at)))}
  }
}

// An already-open Gmail tab can request its own Atom feed through Blood.
// Only the visible card holds the parsed rows. Reject unrelated destinations.
final class MailFeed:NSObject,XMLParserDelegate {
  private(set) var items=[CardRecord]()
  private var root=false,entry=false,author=false
  private var content="",title="",href="",sender="",summary=""
  private var date:Date?
  private var ids=Set<String>()
  private let iso=ISO8601DateFormatter()

  static func read(_ xml:String) -> [CardRecord]? {
    guard xml.utf8.count<=1024*1024,!xml.contains("<!DOCTYPE"),!xml.contains("<!ENTITY") else {return nil}
    let reader=XMLParser(data:Data(xml.utf8))
    let handler=MailFeed()
    reader.shouldResolveExternalEntities=false
    reader.delegate=handler
    return reader.parse() && handler.root ? handler.items:nil
  }
  func parser(_ parser:XMLParser,didStartElement name:String,namespaceURI:String?,
              qualifiedName:String?,attributes:[String:String]=[:]) {
    content=""
    switch name {
    case "feed":root=true
    case "entry":entry=true;title="";href="";date=nil;sender="";summary=""
    case "author":author=true
    case "link":if entry,let url=attributes["href"],CardSource.identify(url) == .gmail {href=url}
    default:break
    }
  }
  func parser(_ parser:XMLParser,foundCharacters text:String) {if content.utf8.count<8192 {content+=text}}
  func parser(_ parser:XMLParser,foundCDATA data:Data) {content+=String(decoding:data,as:UTF8.self)}
  func parser(_ parser:XMLParser,didEndElement name:String,namespaceURI:String?,qualifiedName:String?) {
    let value=String(content.trimmingCharacters(in:.whitespacesAndNewlines).prefix(1024))
    switch name {
    case "title" where entry:title=value
    case "summary" where entry:summary=value
    case "issued","updated","modified":date=iso.date(from:value)
    case "name" where author:sender=value
    case "author":author=false
    case "entry":
      entry=false
      guard items.count<20,!href.isEmpty,ids.insert(href).inserted else {return}
      items.append(CardRecord(label:title.isEmpty ? "(No subject)":title,url:href,summary:summary,sender:sender,at:date))
    default:break
    }
  }
}
