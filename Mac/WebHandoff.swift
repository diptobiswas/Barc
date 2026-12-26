import AppKit

@MainActor final class WebHandoff {
  private(set) var offered:URL?
  private(set) var activity:NSUserActivity?
  private weak var current:Store?
  static func eligible(_ url:URL?)->URL? {
    guard let url,let scheme=url.scheme?.lowercased(),["http","https"].contains(scheme),
          url.host?.isEmpty==false,url.user==nil,url.password==nil,url.absoluteString.utf8.count<=16384
    else {return nil}
    return url
  }
  func observe(_ m:Store?) {
    current=m
    update()
  }
  func changed(_ m:Store) {
    if current===m {update()}
  }
  func retire(_ m:Store) {
    if current===m {observe(nil)}
  }
  private func address()->URL? {
    guard let m=current,!m.isPrivate,!m.localFiles,!m.stopped,!m.state.welcome,
          let tab=m.active,tab.kind=="page",m.page?.openedFile==nil else {return nil}
    // Use the sidebar's committed address. Synthetic previews and
    // document contents have no public web address.
    return Self.eligible(URL(string:tab.url))
  }
  private func update() {
    let next=address()
    guard next != offered else {return}
    offered=next
    activity?.invalidate()
    activity=nil
    guard let url=offered,!fixture else {return}
    let offer=NSUserActivity(activityType:NSUserActivityTypeBrowsingWeb)
    offer.webpageURL=url
    offer.isEligibleForHandoff=true
    offer.isEligibleForSearch=false
    offer.isEligibleForPublicIndexing=false
    activity=offer
    offer.becomeCurrent()
  }
}

extension Desktop {
  func application(_ application:NSApplication,willContinueUserActivityWithType type:String)->Bool {
    type==NSUserActivityTypeBrowsingWeb
  }
  func application(_ application:NSApplication,continue incoming:NSUserActivity,
                   restorationHandler:@escaping ([NSUserActivityRestoring])->Void)->Bool {
    guard incoming.activityType==NSUserActivityTypeBrowsingWeb,
          let url=WebHandoff.eligible(incoming.webpageURL) else {return false}
    self.application(application,open:[url])
    return true
  }
}
