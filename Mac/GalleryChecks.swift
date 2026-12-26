import AppKit

private struct GalleryData:Decodable {
  let links:[String],js:String
}
extension Checks {
  func exerciseGallery() async {
    let raw=try! Data(contentsOf:folder.appendingPathComponent("share-input.json"))
    let test=try! JSONDecoder().decode(GalleryData.self,from:raw)
    let app=Desktop.shared
    let links=test.links
    m.send("flag",0,"boostsEnabled","",0)
    func offer(_ n:Int)->BoostOffer {
      check(app.routeExternal(URL(string:links[n])!)===m,"A shared link opens in the expected window")
      check(m.boostOffer != nil,"Pi v1 link \(n) decoded")
      return m.boostOffer!
    }
    let first=offer(0)
    check(first.existing==nil && first.look.site=="youtube.com" && first.look.name=="Hide Shorts","First link offers an addition")
    check(m.state.boosts.isEmpty && m.frontPage===p,"An offer is inert until confirmed")
    await wait(140)
    capture("boost-install")
    m.answerBoost(first,accept:true)
    check(m.state.flag("boostsEnabled",false) && m.state.boosts.count==1,"Accept adds the Boost and enables styles")
    let old=m.state.boosts.first!
    let replacement=offer(1)
    check(replacement.existing==old,"Repeating the same link offers replacement")
    m.answerBoost(replacement,accept:true)
    check(m.state.boosts==[old],"Replacing preserves the database identity and leaves one row")
    let link=string(links[0])
    _=await eval(p,"""
      const anchor=document.createElement('a');
      anchor.href=\(link);anchor.textContent='Open in Barc';
      anchor.style.cssText='position:fixed;left:8px;top:10px;display:block;width:210px;height:50px;z-index:99999;background:#ffc';
      document.body.appendChild(anchor);
      anchor.dispatchEvent(new MouseEvent('click',{bubbles:true,cancelable:true}));
      """)
    await wait(110)
    check(m.boostOffer==nil,"Synthetic script events cannot offer a Boost")
    click(p,45,31)
    await until("Native click offers the shared Boost") {self.m.boostOffer != nil}
    let fromPage=m.boostOffer!
    check(fromPage.source=="127.0.0.1" && fromPage.look.site=="youtube.com","Offer records requester and target site independently")
    m.answerBoost(fromPage,accept:false)
    check(m.boostOffer==nil && m.state.boosts==[old],"Cancel leaves the previous edition untouched")
    _=app.routeExternal(URL(string:links[2])!)
    check(m.boostOffer==nil && m.notice.contains("network") && m.state.boosts==[old],"Rejected a shared stylesheet with an external URL")
    m.notice=""
    let local=offer(3)
    m.answerBoost(local,accept:true)
    check(m.siteBoosts.first?.js=="" && m.siteBoosts.first?.authorized==false,"Script in the imported JSON was discarded")
    await wait(120)
    let value=await eval(p,test.js) as? String ?? ""
    try! JSONEncoder().encode(value).write(to:folder.appendingPathComponent("share-output.json"))
    check(value=="boost-rgb(1, 2, 3)-none-nojs","Installed CSS and hidden selector work on the live page")
    let board=NSPasteboard.withUniqueName()
    defer {board.releaseGlobally()}
    var own=m.siteBoosts[0]
    own.js="window.unshared=true"
    own.authorized=true;own.font=22;own.darkHue=0.68;own.strength=0.72
    m.shareBoost(own,to:board)
    let copied=board.string(forType:.string) ?? ""
    guard let looked=BoostLook.read(copied) else {check(false,"Copied Boost can be re-opened");return}
    check(copied.hasPrefix(BoostLook.prefix) && looked.item(profile:2).js.isEmpty && looked.font=="PT Mono",
          "Named clipboard link excludes scripts and preserves the actual font family")
    let web=BoostLook.pi+copied.dropFirst(BoostLook.prefix.count)
    check(BoostLook.read(web)?.item(profile:1).strength==0.72,"Decodes the web link form locally")
    m.submit(copied)
    let saved=m.boostOffer!
    m.send("newSpace",0,"Other")
    m.answerBoost(saved,accept:true)
    check(m.state.boosts.count==2 && m.siteBoosts.isEmpty,"An old dialog cannot write to a new profile")
    check(BoostLook.read(BoostLook.prefix+String(repeating:"X",count:65537))==nil,"Bounded decoder refuses a long payload")
    for bad in ["@import 'sheet';","a{color:var(--a);background: url(ignored)}","a{background:image-set('x' 1x)}"] {
      own.css=bad
      check(BoostLook(own).link==nil,"Outgoing visual link rejects a resource load")
    }
  }
}
