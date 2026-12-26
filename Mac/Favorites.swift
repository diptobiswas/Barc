import AppKit
import SwiftUI

extension Workspace {
  var sidebarScale:CGFloat {max(1,textSize/14)}
  var favoriteLimit:Int {min(8,max(4,prefs.favoritesPerRow ?? 4))}
}

enum AttentionBadge:String {
  case gmail, messenger, whatsapp, x

  static func kind(_ address:String) -> Self? {
    guard let link=URLComponents(string:address) else {return nil}
    switch link.host?.lowercased() {
    case "mail.google.com":return .gmail
    case "x.com","twitter.com","mobile.x.com","mobile.twitter.com":return .x
    case "web.whatsapp.com":return .whatsapp
    case "www.messenger.com","messenger.com":return .messenger
    case "www.facebook.com","facebook.com","web.facebook.com":
      return link.path=="/messages" || link.path.hasPrefix("/messages/") ? .messenger:nil
    default:return nil
    }
  }

  func count(_ title:String) -> Int? {
    var label=title.trimmingCharacters(in:.whitespacesAndNewlines)[...]
    if self == .gmail {
      if let divider=label.range(of:" - ") {label=label[..<divider.lowerBound]}
      guard label.last==")",let start=label.lastIndex(of:"(") else {return nil}
      label=label[start...]
    } else {
      guard label.first=="(", let end=label.firstIndex(of:")") else {return nil}
      label=label[...end]
    }
    label=label.dropFirst().dropLast()
    if label.last=="+" {label=label.dropLast()}
    guard label.first?.isNumber==true,
          label.allSatisfy({$0.isNumber || ",. \u{a0}\u{202f}".contains($0)}),
          let n=Int(label.filter(\.isNumber)),n>0 else {return nil}
    return n
  }
}

extension Store {
  func hasPeek(_ id:Int) -> Bool {
    (peeks.active==id && peek != nil) || peeks.parked[id] != nil
  }

  func clearPeekFor(_ id:Int) {
    if peeks.active==id {closePeek()}
    peeks.parked.removeValue(forKey:id)?.close()
    peeks.anchors[id]=nil
  }

  func favoritePress(_ id:Int,clicks:Int=1,modifiers:NSEvent.ModifierFlags=[]) {
    guard let t=state.tab(id),t.rank>0 else {return}
    let keys=modifiers.intersection([.shift,.control,.command,.option])
    let decision=barc_favorite_action(UInt32(clamping:clicks),keys == .command ? 4:0,t.url != t.home)
    switch decision {
    case 2:
      clearPeekFor(id)
      send("separatePin",id)
    case 1:
      clearPeekFor(id)
      if state.space.active != id {send("choose",id)}
      send("navigate",id,t.home)
    default:
      send("choose",id)
    }
  }

  func faded(_ t:Tab)->Bool {
    let flag=t.rank==2 ? "fadeUnloadedFavorites":(t.rank==1 ? "fadeUnloadedPinnedTabs":"fadeUnloadedTodayTabs")
    return t.kind=="page" && state.flag(flag) && !state.shown.contains(t.id) && pages[t.id]==nil
  }

  func badge(_ t:Tab) -> AttentionBadge? {
    guard let page=pages[t.id],let host=URLComponents(string:page.url)?.host?.lowercased(),
          !state.flag("badge.off."+host) else {return nil}
    let app=AttentionBadge.kind(page.url) ?? (fixture ? fixtureBadges[host]:nil)
    return app?.count(page.title)==nil ? nil:app
  }

  func transferToToday(id:Int,newID:Int) {
    guard let live=pages.removeValue(forKey:id) else {return}
    // Redirect all callbacks before the home tab can accept any new loads.
    // The old target remains alive, including DOM, scroll and script state.
    attach(live,id:newID)
    let intercept=state.flag("peekEveryTab") && state.flag("peek",true)
    live.eval("window.__barcPinned = " + (intercept ? "true":"false"))
    recent.removeAll {$0==newID}
    if let index=recent.firstIndex(of:id) {recent.insert(newID,at:index+1)}
    lastSpace[newID]=state.current
  }
}

struct FavoriteSettings:View {
  @ObservedObject var m:Store
  var body:some View {
    Section("Favorites") {
      Picker("Favorites per row",selection:Binding(get:{m.state.favoriteLimit},
                      set:{m.send("tabSize",0,"favorites","",$0)})) {
        ForEach(4...8,id:\.self){n in Text("\(n)").tag(n)}
      }.pickerStyle(.segmented)
      Toggle("Narrow sidebar",isOn:m.flagBinding("narrowSidebar"))
      Toggle("Stretch the last row",isOn:m.flagBinding("stretchLastFavoritesRow"))
      Toggle("Show Favorite previews",isOn:m.flagBinding("favoritePreviews",true))
      ForEach(CardSource.allCases.filter{m.state.flag("preview.off."+$0.rawValue)},id:\.self) { source in
        Button("Restore \(source.title) Previews") {m.send("flag",0,"preview.off."+source.rawValue,"",0)}
      }
      Toggle("Fade unloaded Favorites",isOn:m.flagBinding("fadeUnloadedFavorites"))
      Toggle("Fade unloaded pinned tabs",isOn:m.flagBinding("fadeUnloadedPinnedTabs"))
      Toggle("Fade unloaded Today tabs",isOn:m.flagBinding("fadeUnloadedTodayTabs"))
    }
  }
}
