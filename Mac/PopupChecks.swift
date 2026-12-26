import AppKit

extension Checks {
  func exercisePopups() async {
    let root=URL(string:"/page.html?n=",relativeTo:URL(string:original)!)!.absoluteString
    func open(_ suffix:String)->String {"window.open("+string(root+suffix)+")"}
    let owner=p.tabID
    check(m.page===p && p.blockedWindows.isEmpty && m.permission(p) != nil,"Opener has a fresh window policy")
    let result=await gesture(p,"[1,2,3].map(n=>!!window.open(\(string(root))+'p'+n)).join()")
    check(result as? String=="true,false,false","One gesture creates only the first window")
    await until("New window uses a live child tab and two blocked URLs stay on the opener") {
      m.page?.journey?.current==root+"p1" && m.page?.adopted==true &&
      p.blockedWindows==[root+"p2",root+"p3"] && m.active?.referrer==owner
    }
    let child=m.page!
    check(await eval(child,"window.opener && opener.location.href") as? String==original,
      "The child reaches its real same-origin opener")
    m.back()
    await until("Back closes the linked page and returns to the original tab") {
      m.page===p && m.state.visible.count==1 && !p.loading
    }
    capture("blocked")
    check(PopupIndicator.title("https://www.museum.example/")=="museum.example" &&
          PopupIndicator.title(root+String(repeating:"z",count:100)).count==60,
          "The blocked list shows short site names and limits long addresses")
    check(await eval(p,"!!"+open("p3")) as? Bool==false,"Retry without a gesture stays blocked")
    check(p.blockedWindows.count==2,"Duplicate blocked URLs share a menu row")
    check(await gesture(p,"!!"+open("p2")) as? Bool==true,"A new gesture opens the requested window")
    await until("Only the successful retry leaves the blocked list") {
      p.blockedWindows==[root+"p3"] && m.page?.journey?.current==root+"p2"
    }
    m.back()
    await until("The parent stays alive across popup closes") {m.page===p}
    m.openBlocked(p)
    await until("Open All puts the waiting page in Today") {
      p.blockedWindows.isEmpty && m.page?.journey?.current==root+"p3" && m.state.visible.count==2
    }
    m.back()
    await until("An explicitly opened popup still has a Back destination") {m.page===p}
    check(await eval(p,"!!"+open("p4")) as? Bool==false,"An untrusted popup stays blocked")
    await until("The popup button now has one entry") {p.blockedWindows==[root+"p4"]}
    _=await eval(p,"window.beforeReload=true")
    m.reload()
    await until("Reload drops the page's blocked list") {p.blockedWindows.isEmpty && !p.loading}
    check(await eval(p,"typeof beforeReload") as? String=="undefined","Reload installed a new document")
    for prefix in ["","pinned-"] {
      if !prefix.isEmpty {m.send("rank",owner,"","",1)}
      let js="""
      window.reply=null;window.onmessage=e=>window.reply=e.data;
      window.D=\(open(prefix+"placeholder"));!!D
      """
      check(await gesture(p,js) as? Bool==true,prefix+"placeholder accepted")
      await until(prefix+"placeholder attaches once") {
        m.frontPage?.journey?.current==root+prefix+"placeholder" && m.frontPage?.lastFrame != nil
      }
      let popup=m.frontPage!
      check(popup.adopted && (prefix.isEmpty ? m.peek==nil : m.peek===popup),
            prefix+"popup attached in the expected surface")
      _=await eval(p,"D.location.href="+string(root+prefix+"pdf"))
      await until(prefix+"opener redirects the same target after the first page") {
        m.frontPage===popup && popup.url==root+prefix+"pdf" && !popup.loading
      }
      _=await eval(popup,"opener.postMessage('complete',location.origin)")
      var received=false
      for _ in 0..<60 {
        if await eval(p,"window.reply") as? String=="complete" {received=true;break}
        await wait(40)
      }
      check(received,prefix+"popup delivers a postMessage reply")
      _=await eval(popup,"window.close()")
      await until(prefix+"script close removes the visible child") {m.frontPage===p && popup.hasClosed}
    }
    let blank=await gesture(p,"window.draft=window.open('');draft.document.body.innerHTML='<p>Draft</p>'; !!draft")
    check(blank as? Bool==true,"Initially blank window has a live document")
    await until("Blank child uses a dedicated live tab") { m.page?.url=="about:blank" && m.page?.lastFrame != nil }
    let draft=m.page!
    check(await eval(draft,"document.body.innerText.trim()") as? String=="Draft",
          "Attaching to a blank child preserves the opener's markup")
    _=await eval(p,"draft.location.href="+string(root+"blank-edit"))
    await until("Opener navigates its former blank child") {m.page===draft && draft.journey?.current==root+"blank-edit"}
    m.back()
    await until("Back returns from a filled blank window") {
      m.page===p && p.surface?.window===self.window
    }
    _=await eval(p,"""
      document.body.innerHTML='<button style="position:fixed;top:0;left:0;height:80px;width:140px">Open</button>';
      document.querySelector('button').onclick=()=>{window.clicked=!!\(open("link"))};
      """)
    click(p,40,30)
    await until("Genuine Blood button input opens a live Peek from the pinned page") {
      m.peek?.journey?.current==root+"link"
    }
    m.back()
    await until("Back closes the single page Peek") {m.peek==nil}
    m.send("rank",owner,"","",0)
    let key=m.permission(p)!
    m.send("flag",0,key,"",1)
    check(p.popupHosts==["127.0.0.1"] && m.state.flag(key),"Allow site belongs to the right profile")
    let allowed=await eval(p,"[5,6].map(n=>!!window.open(\(string(root))+'p'+n)).join()")
    check(allowed as? String=="true,true","Site exception opens both windows without a gesture")
    await until("Both granted pages keep their live state") {
      m.pages.values.contains {$0.journey?.current==root+"p5"} && m.pages.values.contains {$0.journey?.current==root+"p6"}
    }
    m.send("flag",0,key,"",0)
    check(p.popupHosts.isEmpty,"Revocation updates the hidden owner")
    check(await eval(p,"!!"+open("denied")) as? Bool==false,"No window opens after revocation")
    check(m.family.openings.isEmpty,"Discovery has no unclaimed children")
  }
}
