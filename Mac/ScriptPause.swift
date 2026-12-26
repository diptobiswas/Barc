import AppKit

@MainActor enum ScriptPause {
  struct Report {
    var paused=0,keptPlaying=[String]()
  }
  @MainActor struct Selection {
    var pages=Set<ObjectIdentifier>()
    mutating func add(_ input:Any) {
      if let ref=input as? NSScriptObjectSpecifier,let result=ref.objectsByEvaluatingSpecifier {add(result)}
      else if let all=input as? [Any] {for value in all {add(value)}}
      else if let tab=input as? ScriptTab,let p=tab.page {pages.insert(ObjectIdentifier(p))}
      else if let space=input as? ScriptSpace {add(space.scriptTabs)}
      else if let window=input as? ScriptWindow {
        add(window.scriptTabs)
        if let host=window.owner {
          if let peek=host.peek {pages.insert(ObjectIdentifier(peek))}
          for peek in host.peeks.parked.values {pages.insert(ObjectIdentifier(peek))}
        }
      }
    }
  }
  static func perform(_ desktop:Desktop,parameters:Object,complete:@escaping(Report)->Void) {
    var permitted=Selection(),excluded=Selection()
    if let scope=parameters["scope"] {permitted.add(scope)}
    if let except=parameters["excluded"] {excluded.add(except)}
    let named=parameters["profile"] as? String
    let close=(parameters["closePlayer"] as? Bool)==true
    var held=[(Page,String)](),seen=Set<ObjectIdentifier>()
    for m in desktop.scriptModels {
      var candidates=m.state.tabs.compactMap { t -> (Page,Int,String)? in
        guard t.archived==0,let p=m.pages[t.id] else {return nil}
        return (p,m.state.profile(t),t.name)
      }
      var previews=m.peeks.parked
      if let peek=m.peek {previews[m.peeks.active]=peek}
      for (key,page) in previews {
        if let host=m.state.tab(key) {candidates.append((page,m.state.profile(host),page.title))}
      }
      for (page,profile,title) in candidates {
        if let named,named != m.state.scriptProfile(profile) {continue}
        guard !page.hasClosed else {continue}
        let key=ObjectIdentifier(page)
        if parameters["scope"] != nil && !permitted.pages.contains(key) {continue}
        guard !excluded.pages.contains(key),seen.insert(key).inserted else {continue}
        let active=page.media.requested || page.isPlaying
        if active {held.append((page,title))}
        page.media.pauseAll(closePlayer:close)
        page.eval("document.querySelectorAll('audio,video').forEach(element=>element.pause())")
      }
    }
    let targets=held
    DispatchQueue.main.asyncAfter(deadline:.now()+1.0) {
      var answer=Report()
      for (page,name) in targets {
        if !page.hasClosed && (page.media.requested || page.isPlaying) {answer.keptPlaying.append(name)}
        else {answer.paused+=1}
      }
      complete(answer)
    }
  }
}

@objc(BarcPauseMediaCommand) final class PauseMediaEvent:NSScriptCommand {
  override func performDefaultImplementation()->Any? {
    MainActor.assumeIsolated {
      let desktop=Desktop.shared
      let args=evaluatedArguments ?? [:]
      if let profile=args["profile"] as? String,!desktop.scriptModels.contains(where:{m in
        m.state.spaces.contains{m.state.scriptProfile($0.profile)==profile}
      }) {
        scriptErrorNumber = -1728
        scriptErrorString="There is no Barc profile with this name."
        return
      }
      suspendExecution()
      ScriptPause.perform(desktop,parameters:args) { [self] answer in
        let result:NSDictionary=["paused":answer.paused,"keptPlaying":answer.keptPlaying]
        resumeExecution(withResult:result)
      }
    }
    return nil
  }
}
