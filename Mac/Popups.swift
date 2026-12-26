import SwiftUI

extension Page {
  func handlePopup(_ event:Object) {
    guard let url=HoverAddress.link(event["url"]),let blocked=event["blocked"] as? Bool else {return}
    if blocked {
      if !blockedWindows.contains(url), blockedWindows.count<128 {blockedWindows.append(url)}
    } else if let index=blockedWindows.firstIndex(of:url) {
      reopenedWindows.insert(url)
      blockedWindows.remove(at:index)
    }
  }

  var windowHost:String? {
    guard HoverAddress.link(url) != nil else {return nil}
    return LinkRoute.host(url)
  }
}

extension BrowserFamily {
  private func locate(_ target:String,in engine:Engine)->(Store,Page)? {
    for store in members.allObjects {
      if let p=store.peek,p.engine===engine,p.target==target {return (store,p)}
      if let p=store.peeks.parked.values.first(where:{$0.engine===engine && $0.target==target}) {
        return (store,p)
      }
      if let p=store.pages.values.first(where:{$0.engine===engine && $0.target==target}) {
        return (owner(of:p) ?? store,p)
      }
    }
    return nil
  }

  // A script-created target has already begun navigating in Blood. Observe its
  // first address, then attach to that ID exactly once. Discovery also reports
  // our own createTarget calls, workers and extension contexts. Ignore them.
  func targetEvent(_ event:String,_ args:Object,engine:Engine) {
    if event=="Target.targetDestroyed",let id=args["targetId"] as? String {
      openings.removeValue(forKey:id)
      guard let (m,p)=locate(id,in:engine),p.adopted,!p.hasClosed else {return}
      p.close(destroyed:true)
      if m.peek===p {m.closePeek(record:false)}
      else if let k=m.peeks.parked.first(where:{$0.value===p})?.key {
        m.peeks.parked[k]=nil
        m.peeks.anchors[k]=nil
      } else if let tab=m.state.tab(p.tabID) {
        if m.page===p {m.send("returnLink",tab.id)}
        if m.state.tab(tab.id) != nil {m.closeTab(tab)}
      }
      return
    }
    let info=args.mapAt("targetInfo")
    guard info["type"] as? String=="page",let id=info["targetId"] as? String else {return}
    if event=="Target.targetInfoChanged",let caption=info["title"] as? String,
       !caption.isEmpty,let (m,p)=locate(id,in:engine),!p.loading,!p.hasClosed,
       p.url==info["url"] as? String,m.pages[p.tabID]===p,m.state.tab(p.tabID)?.url==p.url,
       caption != p.title {
      p.title=String(caption.prefix(2048))
      m.send("title",p.tabID,p.title)
    }
    if event=="Target.targetCreated" {
      guard let source=info["openerId"] as? String,source != id,
            locate(source,in:engine) != nil else {return}
      openings[id]=source
    }
    guard let url=info["url"] as? String,!url.isEmpty,
          let source=openings.removeValue(forKey:id) else {return}
    guard let (m,p)=locate(source,in:engine),!p.hasClosed,
          (url=="about:blank" || HoverAddress.link(url) != nil),
          m.family.engines[m.state.space.profile]===engine else {
      engine.send("close",["text":id])
      return
    }
    let child=Page(engine,url,adopting:id)
    let reopened=p.reopenedWindows.remove(url) != nil
    let from=m.peek===p ? m.peeks.active : p.tabID
    let peeks=(m.state.tab(from)?.rank ?? 0)>0 || m.state.flag("peekEveryTab")
    if m.page===p && m.peek==nil && !m.little && !reopened && peeks && m.state.flag("peek",true)
      && url != "about:blank" {
      m.showPeek(url,existing:child)
      if m.peek !== child {child.close()}
      return
    }
    if m.little {
      MainActor.assumeIsolated {
        _=Desktop.shared.newWindow(little:true,privateMode:m.isPrivate,localFiles:m.localFiles,from:m,
          targetSpace:m.state.current,adopting:child)
      }
    } else {
      m.adoptPopup(child,from:from)
    }
  }
}

extension Store {
  func adoptPopup(_ child:Page,from source:Int) {
    pendingPage=child
    defer {pendingPage=nil}
    guard send("adopt",0,child.url,peer:source),page===child else {child.close();return}
  }
  func permission(_ p:Page)->String? {
    guard let id=family.engines.first(where:{$0.value===p.engine})?.key,
          let host=p.windowHost else {return nil}
    return "popup.\(id).\(host)"
  }
  func allowedWindows(for p:Page)->[String] {
    guard let id=family.engines.first(where:{$0.value===p.engine})?.key else {return []}
    let prefix="popup.\(id)."
    return state.prefs.flags.lazy.filter {$0.value && $0.name.hasPrefix(prefix)}
      .prefix(4096).map {String($0.name.dropFirst(prefix.count))}
  }
  func syncPopupHosts() {
    for page in pages.values {page.popupHosts=allowedWindows(for:page)}
    for page in peeks.parked.values {page.popupHosts=allowedWindows(for:page)}
    if let peek {peek.popupHosts=allowedWindows(for:peek)}
  }
  func openBlocked(_ p:Page,only url:String?=nil) {
    guard p===frontPage else {return}
    let picked=p.blockedWindows.filter {url==nil || $0==url}
    guard let first=picked.first else {return}
    let parent=p===peek ? peeks.active:p.tabID
    let items=state.flag("newTabsTop",true) ? Array(picked.reversed()):picked
    for address in items {
      let before=state.serial
      if send(first==address ? "open":"background",0,address,peer:parent),
         state.serial != before || little {
        p.blockedWindows.removeAll {$0==address}
      }
    }
  }
}

struct PopupPermission:View {
  @ObservedObject var m:Store
  @ObservedObject var page:Page
  var body:some View {
    if let host=page.windowHost,let key=m.permission(page) {
      Toggle("Always Allow Pop-ups from \(host)",isOn:m.flagBinding(key))
      if let ticket=page.media.peers.ticket {
        Button(page.media.peers.granted ? "Stop WebRTC Network Access":"Allow WebRTC Network Access…") {
          let peers=page.media.peers
          if peers.granted {_=peers.grant(false,ticket:ticket);return}
          guard !fixture,let window=m.window else {return}
          let dialog=NSAlert()
          dialog.messageText="Allow peer connections on \(ticket.site)?"
          dialog.informativeText="This page will be able to contact other devices and call servers on the internet and local network. They can learn your public IP address. Existing peer connections will end. Access expires when you leave or reload this page."
          dialog.addButton(withTitle:"Allow for This Page")
          dialog.addButton(withTitle:"Cancel")
          dialog.beginSheetModal(for:window) { result in
            if result == .alertFirstButtonReturn,m.frontPage===page {
              _=peers.grant(true,ticket:ticket)
            }
          }
        }
      }
    }
  }
}

struct PopupIndicator:View {
  @ObservedObject var m:Store
  @ObservedObject var page:Page
  static func title(_ url:String)->String {
    var label=url
    if let start=label.range(of:"://") {label.removeSubrange(label.startIndex..<start.upperBound)}
    if label.hasPrefix("www.") {label.removeFirst(4)}
    if label.hasSuffix("/") && !label.dropLast().contains("/") {label.removeLast()}
    return label.count>60 ? String(label.prefix(59))+"…":label
  }
  var body:some View {
    let count=page.blockedWindows.count
    if count>0 {
      let title=count==1 ? "Pop-up Blocked":"Pop-ups Blocked"
      Menu {
        Text("\(count) \(title) on This Page")
        ForEach(page.blockedWindows,id:\.self) { address in
          Button(Self.title(address)) {m.openBlocked(page,only:address)}.help(address)
        }
        if count>1 {
          Divider()
          Button("Open All \(count) Pop-ups") {m.openBlocked(page)}
        }
        Divider()
        PopupPermission(m:m,page:page)
      } label:{
        HStack(spacing:2) {
          Image(systemName:"macwindow.badge.plus")
          Text("\(count)").font(.caption.weight(.semibold))
        }.contentShape(Rectangle())
      }.buttonStyle(.plain).menuStyle(.borderlessButton).menuIndicator(.hidden)
        .fixedSize().help(title).accessibilityLabel(title).accessibilityValue("\(count)")
    }
  }
}
