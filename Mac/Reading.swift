import SwiftUI

final class Reading:ObservableObject {
  weak var source:Page?
  @Published private(set) var document:Page?
  @Published private(set) var offered=false
  private(set) var article:ReadingArticle?
  private var sheet=""
  private var realm:(UUID,Int)?
  private var attempt:UUID?
  private var discovery:DispatchWorkItem?
  private var evaluated:UUID?
  private var engine:Engine?
  var busy:Bool {attempt != nil}
  private static let extract:String = {
    guard let file=Bundle.main.url(forResource:"Reading",withExtension:"js") else {return ""}
    return (try? String(contentsOf:file,encoding:.utf8)) ?? ""
  }()
  init(_ page:Page) {source=page}
  func reset() {
    discovery?.cancel()
    realm=nil
    evaluated=nil
    if offered {offered=false}
    stop()
  }
  func stop(focus:Bool=false) {
    attempt=nil
    guard let child=document else {return}
    let window=child.surface?.window
    document=nil
    article=nil
    child.close()
    engine?.stop()
    engine=nil
    if focus,let view=source?.surface {
      (window ?? view.window)?.makeFirstResponder(view)
    }
  }

  func probe() {
    guard let p=source,p.isCasting,!p.hasClosed,evaluated != p.documentRevision else {return}
    discovery?.cancel()
    let version=p.documentRevision
    let item=DispatchWorkItem { [weak self,weak p] in
      guard let self,let p,!p.hasClosed,p.isCasting,p.documentRevision==version,
            self.evaluated != version,self.attempt==nil else {return}
      // Only a Boolean affordance depends on this first read. Use the existing
      // context for scoring. Extraction always uses a separate script world.
      p.eval(Self.extract+"(false)") { [weak self,weak p] score in
        guard let self,let p,!p.hasClosed,p.documentRevision==version else {return}
        self.evaluated=version
        let visible=(score as? Int ?? 0)>=600
        if self.offered != visible {self.offered=visible}
      }
    }
    discovery=item
    DispatchQueue.main.asyncAfter(deadline:.now()+0.36,execute:item)
  }

  private func extract(_ p:Page,_ version:UUID,_ receive:@escaping (Object)->Void) {
    func read(_ id:Int) {
      guard !p.hasClosed,p.documentRevision==version else {return}
      self.realm=(version,id)
      p.command("signal",["x":id,"text":Self.extract+"(true)"]) { reply in
        receive(reply.mapAt("result").mapAt("value"))
      }
    }
    if let realm,realm.0==version {read(realm.1);return}
    p.command("frames") { reply in
      let id=reply.mapAt("frameTree").mapAt("frame").textAt("id")
      guard !id.isEmpty else {receive([:]);return}
      p.command("readerWorld",["text":id]) { result in
        guard let context=result["executionContextId"] as? Int else {receive([:]);return}
        read(context)
      }
    }
  }

  func show(_ m:Store) {
    guard let p=source,!p.hasClosed,document==nil,attempt==nil else {return}
    let request=UUID(),version=p.documentRevision
    attempt=request
    extract(p,version) { [weak self,weak p,weak m] result in
      guard let self,let p,let m,self.attempt==request else {return}
      self.attempt=nil
      guard m.frontPage===p,p.documentRevision==version,!p.hasClosed else {return}
      self.offered=(result["score"] as? Int ?? 0)>=600
      self.evaluated=version
      guard let article=ReadingArticle(result) else {
        m.notice="No article to read on this page"
        return
      }
      let dark=m.window?.effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
      self.sheet=ReadingStyle(m.state.prefs).css(dark:dark)
      // Separate broker, no saved profile, storage restore, downloads, host
      // scripts from the original page, file grants or page permissions.
      let engine=Engine()
      engine.send("denyDownloads")
      let child=Page(engine,"about:blank",article:article.document(self.sheet))
      self.engine=engine
      self.article=article
      self.document=child
      child.onFrame={ [weak child,weak m] _ in
        guard let child,let m,let view=child.surface else {return}
        child.onFrame=nil
        guard m.reading?.document===child,m.pane == .none || m.pane == .peek else {return}
        m.window?.makeFirstResponder(view)
      }
      child.onLink={ [weak self,weak m,weak p,weak child] action,address in
        guard let self,let p,let m,let child,self.document===child,
              HoverAddress.link(address) != nil else {return}
        if action=="background" {
          m.send("background",0,address,peer:p.tabID)
        } else {
          self.stop(focus:true)
          if m.peek===p {p.navigate(address)}
          else {m.send("navigate",p.tabID,address)}
        }
      }
      child.setVisible(true)
      m.objectWillChange.send()
    }
  }

  func restyle(_ style:ReadingStyle,dark:Bool) {
    let css=style.css(dark:dark)
    guard let document,sheet != css else {return}
    sheet=css
    document.eval("document.getElementById('reading-style').textContent="+string(css))
  }
}
extension Store {
  var reading:Reading? {frontPage?.reading}
  var showingReader:Bool {reading?.document != nil}
  var readerTitle:String {showingReader ? "Hide Reader":"Show Reader"}
  func toggleReader() {
    guard let reading else {return}
    if showingReader || reading.busy {
      reading.stop(focus:true)
      objectWillChange.send()
    } else {
      if pane != .none && pane != .peek {dismiss()}
      reading.show(self)
    }
  }
}
