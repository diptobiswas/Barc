import SwiftUI

struct FavoriteContent:Identifiable {
  let tab:Int
  let source:CardSource
  let address:String
  let anchor:CGRect
  let profile:Int
  var rows=[CardRecord]()
  var status=""
  let id=UUID()

  var height:CGFloat {
    if source.calendar {return 255}
    if rows.isEmpty {return source.mail ? 115:66}
    return min(270,CGFloat(rows.count)*(source.mail ? 85:37)-1)
  }
  var buttonRow:Bool {height>86}
  func origin(_ available:CGSize,right:Bool) -> CGPoint {
    let requested=right ? anchor.minX+4-238:anchor.maxX-4
    return CGPoint(x:min(max(6,requested),max(6,available.width-244)),
                   y:min(max(6,anchor.minY-3.5),max(6,available.height-height-6)))
  }
}

extension Store {
  func endFavoriteCard(animate:Bool=true) {
    let flight=cardFlight
    flight.cancel()
    if favoriteDetail != nil {
      withAnimation(animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ?
                    .easeOut(duration:0.07):nil) {favoriteDetail=nil}
    }
  }
  func leaveFavorite(_ id:Int) {
    guard cardFlight.pending==id || favoriteDetail?.tab==id else {return}
    if favoriteDetail?.tab != id {
      cardFlight.cancel()
      return
    }
    cardFlight.schedule(0.15,id:id) { [weak self] in self?.endFavoriteCard() }
  }
  func hoverFavorite(_ id:Int,anchor:CGRect) {
    endFolderSearch()
    guard let tab=state.tab(id),let source=CardSource.identify(tab.home),
          state.flag("favoritePreviews",true),!state.flag("preview.off."+source.rawValue),
          tab.rank==2,activeCardAllowed else {endFavoriteCard();return}
    if favoriteDetail?.tab==id {cardFlight.cancel();return}
    if favoriteDetail != nil {endFavoriteCard()}
    cardFlight.schedule(0.25,id:id) { [weak self] in
      guard let self,self.activeCardAllowed,self.state.tab(id)?.home==tab.home,
            self.state.visible.contains(where:{$0.id==id && $0.rank==2}) else {return}
      var card=FavoriteContent(tab:id,source:source,address:tab.home,anchor:anchor,profile:self.state.profile(tab))
      if source.history {
        card.rows=PreviewHistory.rows(tab.home,profile:card.profile,visits:self.state.visits)
      } else {
        card.status="Open \(source.title) to see a preview."
      }
      withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil:.easeOut(duration:0.075)) {
        self.favoriteDetail=card
      }
      if !source.history {self.fillCard(card)}
    }
  }

  var activeCardAllowed:Bool {
    !stopped && !little && (pane == .none || pane == .peek) && !state.welcome &&
      switcher.isEmpty && state.flag("favoritePreviews",true)
  }

  func visitCard(_ card:FavoriteContent,address:String,newTab:Bool=false) {
    guard favoriteDetail?.id==card.id,state.space.profile==card.profile,
          state.tab(card.tab)?.home==card.address,HoverAddress.link(address) != nil else {return}
    endFavoriteCard()
    if newTab {send("open",0,address);return}
    clearPeekFor(card.tab)
    if state.space.active != card.tab {send("choose",card.tab)}
    send("navigate",card.tab,address)
  }

  func fillCard(_ card:FavoriteContent) {
    // Only ask the selected profile's existing renderer. A preview must
    // never wake a sleeping page or turn into a cross-account request.
    guard let page=pages[card.tab],!page.loading,CardSource.identify(page.url)==card.source,
          let pin=URLComponents(string:card.address),let actual=URLComponents(string:page.url),
          pin.host==actual.host,CardSource.account(card.address)==CardSource.account(page.url) else {return}
    let revision=page.documentRevision
    let script:String
    if card.source == .gmail {
      let source="/mail/u/"+CardSource.account(card.address)+"/feed/atom"
      script="""
        (async()=>{
          if(location.origin!=="https://mail.google.com")return null;
          const c=new AbortController(),timeout=setTimeout(()=>c.abort(),3500);
          try{
            const res=await fetch(\(string(source)),{mode:'same-origin',credentials:'same-origin',
              redirect:'error',signal:c.signal});
            if(!res.ok)return null;
            const text=await res.text();return text.length<=1048576?text:null;
          }catch(_){return null}finally{clearTimeout(timeout)}
        })()
        """
    } else {
      script=Self.extractCard(calendar:card.source.calendar)
    }
    page.eval(script) { [weak page,weak self] value in
      guard let self,let page,page.documentRevision==revision,self.pages[card.tab]===page,
            self.favoriteDetail?.id==card.id,self.state.space.profile==card.profile else {return}
      var found:[CardRecord]?
      if card.source == .gmail,let xml=value as? String {found=MailFeed.read(xml)}
      else if let list=value as? [Object] {
        found=Self.cardLinks(list,base:card.address)
      }
      if let found {
        var result=card
        result.rows=found
        result.status=found.isEmpty ? (card.source == .gmail ? "No unread messages":"No items visible on this page."):""
        self.favoriteDetail=result
      }
    }
  }

  static func extractCard(calendar:Bool)->String {
    let selector=calendar ?
      "[data-eventid],[data-event-id],[data-calendar-event],a[href*='event?'],a[href*='/event/']":
      "[data-convid],[data-itemid],[role='option'][aria-label],a[href*='mail/inbox/id/']"
    return """
    (()=>{
      const out=[],seen=new Set();
      for(const el of document.querySelectorAll(\(string(selector)))) {
        if(out.length===20)break;
        const label=(el.getAttribute('aria-label')||el.innerText||'').trim().slice(0,512);
        const a=el.closest('a[href]')||el.querySelector('a[href]');
        if(!label||!a||!a.href||seen.has(a.href))continue;
        seen.add(a.href);
        out.push({label,url:a.href,time:el.querySelector('time')?.getAttribute('datetime')||''});
      }
      return out;
    })()
    """
  }

  static func cardLinks(_ list:[Object],base:String) -> [CardRecord] {
    guard let host=URLComponents(string:base)?.host else {return []}
    var used=Set<String>()
    let iso=ISO8601DateFormatter()
    return list.prefix(20).compactMap {row in
      guard let name=row["label"] as? String,!name.isEmpty,
            let link=row["url"] as? String,let target=URLComponents(string:link),
            target.scheme=="https",target.host==host,target.user==nil,target.password==nil,
            target.port==nil || target.port==443,used.insert(link).inserted else {return nil}
      return CardRecord(label:String(name.prefix(512)),url:link,at:iso.date(from:row["time"] as? String ?? ""))
    }
  }
}

final class CardFlight {
  private var task:DispatchWorkItem?
  private var revision=UUID()
  private(set) var pending:Int?
  func cancel() {
    revision=UUID()
    task?.cancel()
    task=nil
    pending=nil
  }
  func schedule(_ delay:Double,id:Int,action:@escaping ()->Void) {
    cancel()
    pending=id
    let stamp=revision
    let job=DispatchWorkItem { [weak self] in
      guard let self,self.revision==stamp else {return}
      self.task=nil
      self.pending=nil
      action()
    }
    task=job
    DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:job)
  }
}

struct FavoriteLayer:View {
  @ObservedObject var m:Store
  var body:some View {
    GeometryReader { proxy in
      if let card=m.favoriteDetail {
        let origin=card.origin(proxy.size,right:m.sideRight)
        FavoritePanel(m:m,card:card)
          .offset(x:origin.x,y:origin.y)
          .transition(.asymmetric(insertion:.scale(scale:0.8,anchor:m.sideRight ? .topTrailing:.topLeading).combined(with:.opacity),
                                   removal:.scale(scale:0.95).combined(with:.opacity)))
          .id(card.id)
      }
    }
    .allowsHitTesting(m.favoriteDetail != nil)
    .onChange(of:m.state.current) { _,_ in m.endFavoriteCard() }
    .onChange(of:m.state.space.active) { _,_ in m.endFavoriteCard() }
    .onChange(of:m.pane) { _,_ in m.endFavoriteCard() }
    .onChange(of:m.state.sidebar) { _,_ in m.endFavoriteCard() }
  }
}

private struct FavoritePanel:View {
  @ObservedObject var m:Store
  let card:FavoriteContent
  @State private var hovered:String?
  @State private var inside=false
  @Environment(\.colorScheme) private var scheme
  private var radius:CGFloat {16}
  private var background:Color {
    scheme == .dark ? Color(white:0.16):.white
  }

  var body:some View {
    Group {
      if card.rows.isEmpty {
        HStack(spacing:9) {
          Image(systemName:card.source.mail ? "envelope":card.source.calendar ? "calendar":"clock.arrow.circlepath")
            .font(.title2)
          Text(card.status.isEmpty ? "Recent \(card.source.title) pages appear here.":card.status)
            .font(.system(size:12,weight:.medium)).fixedSize(horizontal:false,vertical:true)
          Spacer(minLength:0)
        }.padding(14)
      } else {
        ScrollView {
          LazyVStack(spacing:0) {
            if card.source.calendar {
              Text(Date(),format:.dateTime.weekday(.wide).day()).font(.headline)
                .frame(maxWidth:.infinity,alignment:.leading).padding(11)
            }
            ForEach(card.rows) { item in
              row(item)
              if item.id != card.rows.last?.id { Divider().padding(.horizontal,11).frame(height:1) }
            }
          }
        }
      }
    }
    .frame(width:238,height:card.height)
    .background(background,in:RoundedRectangle(cornerRadius:radius,style:.continuous))
    .clipShape(RoundedRectangle(cornerRadius:radius,style:.continuous))
    .overlay {RoundedRectangle(cornerRadius:radius,style:.continuous).strokeBorder(.primary.opacity(0.08))}
    .shadow(color:.black.opacity(0.24),radius:13,y:5)
    .overlay(alignment:.bottomTrailing) {
      if inside {
        HStack(spacing:8) {
          if let link=card.source.createURL(card.address) {
            Button {m.visitCard(card,address:link,newTab:true)} label: {
              Image(systemName:"plus").frame(width:32,height:32).glass(16)
            }.help(card.source.createLabel).accessibilityLabel(card.source.createLabel)
          }
          Menu {
            Button("Turn Off \(card.source.title) Previews") {
              m.endFavoriteCard()
              m.send("flag",0,"preview.off."+card.source.rawValue,"",1)
            }
            Button("Hide Previews for All Favorites") {
              m.endFavoriteCard()
              m.send("flag",0,"favoritePreviews","",0)
            }
          } label: {
            Image(systemName:"ellipsis").frame(width:32,height:32).glass(16)
          }.menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Preview Options")
        }.buttonStyle(.plain).padding(9.5)
      }
    }
    .contentShape(Rectangle())
    .onHover { over in
      inside=over
      if over {m.cardFlight.cancel()} else {m.leaveFavorite(card.tab)}
    }
  }

  private func row(_ item:CardRecord) -> some View {
    Button {m.visitCard(card,address:item.url)} label: {
      HStack(spacing:9) {
        if card.source.history {
          let entry=m.state.tabs.first{$0.url==item.url && m.state.profile($0)==card.profile}
          SiteIcon(favicon:entry?.favicon,symbol:"doc.text").frame(width:17,height:17)
        }
        VStack(alignment:.leading,spacing:3) {
          if !item.sender.isEmpty { Text(item.sender).font(.system(size:13,weight:.semibold)).lineLimit(1) }
          Text(item.label).font(.system(size:13,weight:.medium)).lineLimit(card.source.calendar ? 2:1)
          if !item.summary.isEmpty {
            Text(item.summary).font(.system(size:11)).lineLimit(2).foregroundStyle(.secondary)
          }
        }
        Spacer(minLength:0)
        if let at=item.at {
          if card.source.calendar {
            Text(at,style:.time).font(.system(size:11)).foregroundStyle(.secondary)
          } else {
            Text(Self.age(at)).font(.system(size:11)).foregroundStyle(.secondary)
          }
        }
      }
      .padding(.horizontal,11)
      .frame(height:card.source.mail ? 84:card.source.calendar ? 42:36)
      .background {
        if hovered==item.id {RoundedRectangle(cornerRadius:9).fill(.primary.opacity(0.075)).padding(3)}
      }
      .contentShape(Rectangle())
    }.buttonStyle(.plain)
    .onHover { over in
      if over {hovered=item.id} else if hovered==item.id {hovered=nil}
    }
    .help(item.url)
  }

  private static func age(_ date:Date)->String {
    let elapsed=Int(max(0,-date.timeIntervalSinceNow))
    if elapsed<60 {return "\(elapsed)s"}
    if elapsed<3600 {return "\(elapsed/60)m"}
    if elapsed<86400 {return "\(elapsed/3600)h"}
    return "\(elapsed/86400)d"
  }
}
