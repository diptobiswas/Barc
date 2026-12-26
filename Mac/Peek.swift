import AppKit
import SwiftUI

// Bound restored visits to the journal length of a single Blood window.
// No request body, control token, storage or page-supplied script is saved.
struct PageJourney:Codable {
  var left=0.0,top=0.0
  var index:Int
  var entries:[String]
  var current:String { entries[2*index] }
  init?(entries:[Object],at:Int) {
    guard entries.indices.contains(at) else { return nil }
    var addresses=[String](), currentIndex:Int?
    for (i,item) in entries.enumerated() {
      guard let url=item["url"] as? String, url.utf8.count<=16384,
            let parsed=URLComponents(string:url), parsed.user==nil,parsed.password==nil,
            parsed.host != nil, ["https","http"].contains(parsed.scheme) else { continue }
      if i==at { currentIndex=addresses.count/2 }
      addresses.append(url)
      addresses.append(String(((item["title"] as? String) ?? "").unicodeScalars.prefix(900)))
    }
    guard addresses.count <= 100, let currentIndex else { return nil }
    self.entries=addresses
    index=currentIndex
  }
}

struct PeekRestore {
  let id:Int
  let profile:Int
  let url:String
  let journey:PageJourney?
  let order:Int
  let origin:CGRect?
}

final class PeekState {
  var active=0
  var parked=[Int:Page]()
  var anchors=[Int:CGRect]()
  var closed=[PeekRestore]()
  var travel:CGFloat=0
  var started:TimeInterval=0
  var recent=[(TimeInterval,CGFloat)]()
  var swipe=false
  var rejected=false
  var generation=0
  var escapePress:Date?
  var escapeTicket=0
  func invalidateTravel() {
    travel=0
    recent=[]
    swipe=false
    rejected=false
  }
}

extension Store {
  var frontPage:Page? { peek ?? page }
  func resolvedAddress(_ text:String) -> String? {
    let step=Step(op:"open",id:0,text:text,arg:"",value:0,now:1,state:state)
    guard let input=try? JSONEncoder().encode(step), let out=blood(input),
      let result=try? JSONDecoder().decode(Workspace.self,from:out),result.valid,
      result.serial>state.serial else {return nil}
    return result.tab(result.space.active)?.url
  }
  var peekToolbar:Bool { usesToolbar || state.flag("peekToolbar") }
  func showPeek(_ url:String, restore:PeekRestore? = nil, existing:Page?=nil) {
    if let key=Easel.identifier(url),let held=try? family.boards.open(key,on:easelDisk) {peekBoard(held);return}
    guard let t=active, HoverAddress.link(url) != nil || (url=="about:blank" && existing != nil) else { return }
    let profile=state.profile(t)
    guard restore == nil || restore?.profile==profile else { return }
    closePeek(record:false)
    peeks.parked.removeValue(forKey:t.id)?.close()
    let child=existing ?? Page(engine(profile),url)
    child.popupHosts=allowedWindows(for:child)
    theme(child)
    applyBoost(child,run:false)
    child.toRestore=restore?.journey
    child.filters=patterns(profile)
    child.onLink = { [weak self,weak child] kind,address in
      guard let self,let child,self.peek===child else {return}
      self.openLink(kind,address,from:t.id,fromPeek:true)
    }
    child.onLoad = { [weak self,weak child] _,_ in
      guard let self,let child, self.peek===child || self.peeks.parked[t.id]===child else {return}
      self.applyBoost(child)
      if self.peek===child {
        self.objectWillChange.send()
      }
    }
    child.onDialog = { [weak self,weak child] info,reply in
      guard let self,let child,self.peek===child,!fixture else {reply(false,"");return}
      let response=self.prompt("Message from \(URL(string:child.url)?.host ?? "page")",
        info["defaultPrompt"] as? String ?? "",message:info["message"] as? String ?? "")
      reply(response != nil,response ?? "")
    }
    peeks.active=t.id
    peeks.anchors[t.id]=restore?.origin ?? clickOrigin
    clickOrigin=nil
    peek=child
    pane = .peek
    child.setVisible(true)
  }
  func closePeek(record:Bool=true) {
    guard let p=peek else {return}
    capture?.stop()
    portrait?.close()
    if boostEditor?.page===p {finishBoost()}
    clearEscape()
    let id=peeks.active
    if record, let t=state.tab(id), HoverAddress.link(p.url) != nil {
      peeks.closed.append(PeekRestore(id:id,profile:state.profile(t),url:p.url,
        journey:p.journey?.current==p.url ? p.journey:nil,
        order:state.lastClose ?? 0,origin:peeks.anchors[id]))
      if peeks.closed.count>20 { peeks.closed.removeFirst() }
    }
    peeks.anchors[id]=nil
    peeks.active=0
    peeks.invalidateTravel()
    peekTug=0
    p.close()
    peek=nil
    if pane == .peek { pane = .none }
  }
  func closeAllPeeks() {
    closePeek(record:false)
    for p in peeks.parked.values { p.close() }
    peeks.parked.removeAll()
    peeks.anchors.removeAll()
    peeks.closed.removeAll()
  }
  func returnToPeek() {
    if pane == .none, peek != nil {pane = .peek}
  }
  func syncPeeks() {
    guard peek != nil || !peeks.parked.isEmpty else {return}
    func disposition(_ id:Int, _ p:Page)->UInt32 {
      let tab=state.tab(id)
      let valid=tab.map { family.engines[state.profile($0)]===p.engine } ?? false
      return barc_peek_presence(tab != nil,valid,state.shown.contains(id))
    }
    for (id,p) in peeks.parked where disposition(id,p)==0 {
      peeks.parked[id]=nil
      peeks.anchors[id]=nil
      p.close()
    }
    if let child=peek {
      let id=peeks.active
      switch disposition(id,child) {
      case 0: closePeek(record:false)
      case 1:
        clearEscape()
        child.setVisible(false)
        peeks.parked[id]=child
        peek=nil
        peeks.active=0
        peeks.invalidateTravel()
        peekTug=0
        if pane == .peek { pane = .none }
      default: return
      }
    }
    guard let id=([state.space.active]+state.shown).first(where:{ peeks.parked[$0] != nil }),
          let child=peeks.parked.removeValue(forKey:id) else {return}
    peeks.active=id
    peek=child
    child.setVisible(true)
    returnToPeek()
  }
  func reopen() {
    while let last=peeks.closed.last {
      guard let t=state.tab(last.id), state.profile(t)==last.profile else {
        peeks.closed.removeLast()
        continue
      }
      if state.tabs.contains(where:{ $0.archived>0 && ($0.closeOrder ?? 0)>last.order }) { break }
      peeks.closed.removeLast()
      send("choose",last.id)
      if state.space.active==last.id { showPeek(last.url,restore:last) }
      return
    }
    send("reopen")
  }
  func promotePeek(split:Bool=false, replace:Bool=false) {
    guard let live=peek,let t=state.tab(peeks.active) else {return}
    if split && !state.canAddPane {notice="Cannot Add New Pane";return}
    if state.space.active != t.id {send("choose",t.id)}
    clearEscape()
    peeks.active=0
    peeks.anchors[t.id]=nil
    peeks.invalidateTravel()
    peekTug=0
    peek=nil
    pane = .none
    if replace {
      let old=pages.removeValue(forKey:t.id)
      attach(live,id:t.id)
      if send("loaded",t.id,live.url,live.title) {
        old?.close()
        live.setVisible(true)
      } else {
        pages[t.id]=old
        live.close()
      }
    } else {
      pendingPage=live
      defer { pendingPage=nil }
      if !send(split ? "split":"open",0,live.url,split ? "right":live.title) || pendingPage != nil {
        peek=live
        peeks.active=t.id
        pane = .peek
        return
      }
    }
    dismiss()
  }

  func peekGesture(dx:CGFloat,dy:CGFloat,begin:Bool,end:Bool,cancel:Bool,time:TimeInterval)->Bool {
    guard peek != nil, pane == .peek else {return false}
    if begin {
      peeks.invalidateTravel()
      peeks.started=time
      peeks.recent=[(time,0)]
    }
    if peeks.rejected {return false}
    if !peeks.swipe && abs(dy)>abs(dx) {peeks.rejected=true;return false}
    peeks.travel+=dx
    if !peeks.swipe && abs(peeks.travel)>6 {peeks.swipe=true}
    peeks.recent.removeAll { time-$0.0 > 0.1 }
    peeks.recent.append((time,peeks.travel))
    let tracking=peeks.swipe
    if tracking { peekTug=min(72,max(-72,peeks.travel*0.06)) }
    if end || cancel {
      let base=peeks.recent.first ?? (time,peeks.travel)
      let speed=time>base.0 ? (peeks.travel-base.1)/(time-base.0):0
      if tracking && !cancel && barc_peek_swipe(peeks.travel,speed) { dismiss() }
      else { withAnimation(.easeOut(duration:0.19)) {peekTug=0} }
      peeks.invalidateTravel()
    }
    return tracking
  }
}

extension Store {
  func back() {
    if let peek, !peek.canBack { dismiss() }
    else if peek==nil, !little, let tab=active, (tab.referrer ?? 0)>0,
            let page,!page.canBack,!page.loading {send("returnLink",tab.id)}
    else {frontPage?.history(-1)}
  }
}

struct PeekGeometry {
  let card:CGRect
  var column:CGPoint { CGPoint(x:card.maxX+30,y:card.minY+7) }
  init(_ size:CGSize) {
    let width=max(0,min((size.width*0.8).rounded(),size.width-50))
    let x=max(0,min(((size.width-width)/2).rounded(),size.width-width-50))
    card=CGRect(x:x,y:12,width:width,height:max(0,size.height-24))
  }
  func source(_ origin:CGRect?, in size:CGSize, shift:CGFloat) -> CGRect {
    guard var input=origin, input.width>0,input.height>0 else {return CGRect(origin:.zero,size:size)}
    input.origin.x-=shift
    let inside=input.intersection(CGRect(origin:.zero,size:size))
    return inside.isNull || inside.isEmpty ? CGRect(origin:.zero,size:size):inside
  }
}

// Only the page area recedes. The sidebar stays live and keeps its size.
struct PeekLayer: ViewModifier {
  @ObservedObject var m:Store
  let fixed:Bool
  let sidebarWidth:CGFloat
  let edge:CGFloat
  @Environment(\.accessibilityReduceMotion) var reduced
  func body(content:Content)->some View {
    let visible=m.peek != nil
    let left=fixed && !m.sideRight ? 0:edge
    let right=fixed && m.sideRight ? 0:edge
    content
      .opacity(visible ? 0.3:1)
      .modifier(BehindPeek(inset:visible && edge != 0 ? 9:0))
      .allowsHitTesting(!visible)
      .accessibilityHidden(visible)
      .animation(reduced ? nil:.spring(response:visible ? 0.225:0.245,dampingFraction:0.88),value:visible)
      .overlay {
        if let page=m.peek {
          PeekDeck(m:m,page:page,shift:fixed && !m.sideRight ? sidebarWidth:0)
            .padding(.leading,-left).padding(.trailing,-right).padding(.vertical,-edge)
            .id(ObjectIdentifier(page))
            .transition(.opacity)
        }
      }
      .animation(reduced ? nil:.easeOut(duration:visible ? 0.075:0.12),value:visible)
  }
}
private struct BehindPeek:ViewModifier {
  let inset:CGFloat
  @State private var dimensions=CGSize(width:900,height:720)
  func body(content:Content)->some View {
    content.onGeometryChange(for:CGSize.self) { $0.size } action: {dimensions=$0}
      .scaleEffect(x:1-2*inset/max(100,dimensions.width),y:1-2*inset/max(100,dimensions.height))
  }
}
private struct PeekTool:View {
  let title:String
  let symbol:String
  let run:()->Void
  @State private var hover=false
  var body:some View {
    Button(action:run) {
      Image(systemName:symbol).font(.system(size:14,weight:.semibold))
        .frame(width:34,height:33).contentShape(Circle())
    }.buttonStyle(PeekButton(hover:hover)).help(title).accessibilityLabel(title)
      .onHover { hover=$0 }
  }
  struct PeekButton:ButtonStyle {
    let hover:Bool
    @Environment(\.accessibilityReduceMotion) var reduced
    func makeBody(configuration:Configuration)->some View {
      configuration.label.glass(17,weight:0.88)
        .shadow(color:.black.opacity(hover ? 0.3:0.2),radius:hover && !configuration.isPressed ? 6:4,y:1)
        .offset(y:hover ? -1:0)
        .scaleEffect(configuration.isPressed ? 0.95:1)
        .animation(reduced ? nil:.spring(response:0.15,dampingFraction:0.95),value:hover)
        .animation(reduced ? nil:.spring(response:0.28,dampingFraction:0.63),value:configuration.isPressed)
    }
  }
}

struct PeekDeck:View {
  @ObservedObject var m:Store
  @ObservedObject var page:Page
  let shift:CGFloat
  @Environment(\.colorScheme) var scheme
  @Environment(\.accessibilityReduceMotion) var reduced
  @State private var opened=false
  @State private var controls=false
  @State private var bar=false
  private var quickBar:some View {
    HStack(spacing:2) {
      Nav(m:m)
      Address(m:m,centered:true)
    }.padding(.horizontal,6).frame(height:32)
  }
  private var preview:some View {
    VStack(spacing:0) {
      if m.usesToolbar { quickBar }
      Render(page:page,model:m).overlay(alignment:.top) {
        if m.state.flag("peekToolbar") && !m.usesToolbar {
          ZStack(alignment:.top) {
            Color.clear.frame(height:bar ? 42:8).contentShape(Rectangle())
            if bar {quickBar.glass(8,weight:0.95).transition(.move(edge:.top))}
          }.onHover { h in withAnimation(reduced ? nil:.easeOut(duration:0.12)) {bar=h} }
        }
      }
    }.background(SpaceBackdrop(paint:m.palette.paint(scheme),dark:m.palette.isDark(scheme)))
      .clipShape(RoundedRectangle(cornerRadius:8))
      .shadow(color:.black.opacity(0.33),radius:4)
  }
  private func tools(room:CGFloat)->some View {
    let width=38+ceil(("Confirm" as NSString).size(withAttributes:[.font:NSFont.systemFont(ofSize:13,weight:.medium)]).width)
    let spring:Animation?=reduced ? nil:.spring(response:0.25,dampingFraction:0.8)
    return VStack(spacing:10.5) {
      PeekTool(title:"Close Peek",symbol:"xmark") {m.closePeek()}
        .opacity(m.escapeConfirm ? 0:1)
        .accessibilityHidden(m.escapeConfirm)
        .overlay(alignment:.leading) {
          Button {m.closePeek()} label: {
            HStack(spacing:4) {
              Image(systemName:"xmark").frame(width:18).font(.system(size:14,weight:.semibold))
              Text("Confirm").font(.system(size:13,weight:.medium)).fixedSize().opacity(m.escapeConfirm ? 1:0)
            }.padding(.horizontal,8).foregroundStyle(.white)
              .frame(width:m.escapeConfirm ? width:34,height:33,alignment:.leading)
              .background(Color(red:245/255,green:55/255,blue:20/255))
              .clipShape(Capsule()).contentShape(Capsule())
          }.buttonStyle(.plain).help("Close").accessibilityLabel("Confirm Close")
            .offset(x:m.escapeConfirm ? min(0,room-width-6):0)
            .opacity(m.escapeConfirm ? 1:0)
            .allowsHitTesting(m.escapeConfirm).accessibilityHidden(!m.escapeConfirm)
        }.animation(spring,value:m.escapeConfirm)
      PeekTool(title:"Open in Tab",symbol:"arrow.up.left.and.arrow.down.right") {
        m.promotePeek(replace:NSEvent.modifierFlags.contains(.command) && m.state.flag("peekReplace"))
      }
      PeekTool(title:"Add to Split View",symbol:"rectangle.split.2x1") {m.promotePeek(split:true)}
        .disabled(!m.state.canAddPane)
    }.opacity(controls ? 1:0)
  }
  var body:some View {
    GeometryReader { proxy in
      let geometry=PeekGeometry(proxy.size)
      let rect=geometry.card
      let toolsX=geometry.column.x-m.peekTug*(m.peekTug>0 ? 0.64:0.78)
      let source=geometry.source(m.peeks.anchors[m.peeks.active],in:proxy.size,shift:shift)
      let x=opened ? 1:max(0.02,source.width/max(1,rect.width))
      let y=opened ? 1:max(0.02,source.height/max(1,rect.height))
      ZStack(alignment:.topLeading) {
        Color.clear.padding(3).contentShape(Rectangle()).onTapGesture { m.dismiss() }
        preview.frame(width:rect.width,height:rect.height)
          .scaleEffect(x:x,y:y)
          .scaleEffect(1-m.peekTug*0.001)
          .position(x:(opened ? rect.midX:source.midX)+m.peekTug,y:opened ? rect.midY:source.midY)
        tools(room:proxy.size.width-toolsX+17).frame(width:34,height:120)
          .position(x:toolsX,y:geometry.column.y+60)
      }.frame(width:proxy.size.width,height:proxy.size.height)
        .environment(\.colorScheme,m.palette.lightInk(scheme) ? .dark:.light)
        .onAppear {
          withAnimation(reduced ? nil:.spring(response:0.245,dampingFraction:0.865)) {opened=true}
          withAnimation(reduced ? nil:.easeOut(duration:0.06).delay(0.075)) {controls=true}
          DispatchQueue.main.async {
            if m.peek===page, let view=page.surface, m.pane == .peek {m.window?.makeFirstResponder(view)}
          }
        }
    }
  }
}

extension Store {
  func clearEscape() {
    peeks.escapeTicket+=1
    peeks.escapePress=nil
    if escapeConfirm { escapeConfirm=false }
  }
  func escape(_ page:Page) {
    guard peek===page else {return}
    if page.findState.open {page.closeFind();return}
    if escapeConfirm || peeks.escapePress != nil {
      closePeek()
      return
    }
    clearEscape()
    peeks.escapePress=Date()
    let ticket=peeks.escapeTicket
    page.command("key",["text":"Escape","x":27]) { [weak self,weak page] result in
      guard let self,let page,self.peek===page,ticket==self.peeks.escapeTicket else {return}
      if result["handled"] as? Bool==false { self.closePeek() }
    }
    // A busy page might never answer the key event. Always give the
    // user the same way to leave, even when JavaScript is blocked.
    DispatchQueue.main.asyncAfter(deadline:.now()+0.5) { [weak self,weak page] in
      guard let self,let page,self.peek===page,ticket==self.peeks.escapeTicket else {return}
      self.escapeConfirm=true
      DispatchQueue.main.asyncAfter(deadline:.now()+1) { [weak self] in
        guard let self,self.peeks.escapeTicket==ticket else {return}
        self.clearEscape()
      }
    }
  }
}
