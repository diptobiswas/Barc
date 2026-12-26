import AppKit
import SwiftUI

struct Lifetime: Codable {
  let profile:Int, hours:Int
}
struct ActiveSite: Equatable {
  let host:String, includes:Bool
  var rule:String { (includes ? "" : ".")+host }
  init?(_ value:String, subdomains:Bool = true) {
    var text=value.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
    var all=subdomains
    for prefix in ["[*.]","*.","."] where text.hasPrefix(prefix) {
      text.removeFirst(prefix.count)
      all=prefix != "."
      break
    }
    guard !text.contains("*"),!text.contains(where:\.isWhitespace),
          let url=URLComponents(string:text.contains("://") ? text : "https://"+text),
          url.user==nil,url.password==nil,var name=url.host?.lowercased() else { return nil }
    while name.hasSuffix(".") { name.removeLast() }
    guard !name.isEmpty,!name.hasPrefix("."),!name.contains(".."),name.utf8.count<256 else { return nil }
    host=name
    includes=all && !name.contains(":") && name.contains { !$0.isNumber && $0 != "." }
  }
  func matches(_ address:String) -> Bool {
    guard var destination=URLComponents(string:address)?.host?.lowercased() else { return false }
    while destination.hasSuffix(".") { destination.removeLast() }
    return destination==host || (includes && destination.hasSuffix("."+host))
  }
}

extension Workspace {
  func lifetime(_ profile:Int) -> Int {
    settings?.lifetimes?.first { $0.profile==profile }?.hours ??
      settings?.lifetimes?.first { $0.profile==1 }?.hours ?? archiveHours
  }
  func archiveDue(_ t:Tab,at instant:Int)->Bool {
    t.archived==0 && t.kind=="page" && t.rank==0 &&
      barc_archive_due(UInt64(clamping:lifetime(profile(t))),UInt64(clamping:instant),UInt64(clamping:t.touched))
  }
  func kept(_ t:Tab) -> Bool {
    t.kept == true || prefs.keepSites?.contains(where:{ ActiveSite($0)?.matches(t.url)==true }) == true
  }
}

final class RestCache {
  // Page values stay in the renderer. The browser only asks whether the
  // document can sleep. A failed or missing answer keeps it running.
  static let observer = """
    (()=>{
      let edited=false;
      const mark=e=>{if(e.isTrusted)edited=true};
      window.addEventListener('input',mark,true);
      window.addEventListener('change',mark,true);
      Object.defineProperty(window,'__barcRestOK',{value:()=>{
        if(edited||window.onbeforeunload||document.pictureInPictureElement||
          (typeof Notification!=='undefined'&&Notification.permission==='granted'))return false;
        return !document.querySelector('iframe,frame,object,embed');
      }});
    })();
    """
  private var records=[Int:(profile:Int,journey:PageJourney)]()
  private var order=[Int]()
  var count:Int { records.count }
  private var timer:Date?, pressure:Date?, previous:UInt32=0
  var pending=Set<Int>()
  var refused=[Int:Date]()
  func limit(level:UInt32,now:Date) -> Int {
    let last = level==0 ? timer:pressure
    let elapsed=last.map { UInt64(max(0,now.timeIntervalSince($0))) } ?? UInt64.max
    let result=Int(barc_rest_limit(level,elapsed,previous))
    if result>0 {
      if level==0 {timer=now} else {pressure=now;previous=level}
    }
    return result
  }
  func forget(_ profile:Int) {
    records=records.filter { $0.value.profile != profile }
    order.removeAll { records[$0]==nil }
  }
  func remember(_ page:Page, _ t:Tab, profile:Int) {
    order.removeAll {$0==t.id}
    records.removeValue(forKey:t.id)
    guard let record=page.sessionJourney,record.current==t.url,page.url==t.url,
          record.entries.count>2 || record.top>=100 || abs(record.left)>=100 else {return}
    records[t.id]=(profile,record)
    order.append(t.id)
    while order.count>100 {records.removeValue(forKey:order.removeFirst())}
  }
  func session(_ t:Tab,profile:Int)->PageJourney? {
    guard let row=records[t.id],row.profile==profile,row.journey.current==t.url else {return nil}
    return row.journey
  }
  func put(_ history:PageJourney,tab:Int,profile:Int) {
    order.removeAll{$0==tab}
    records[tab]=(profile,history)
    order.append(tab)
  }
  func take(_ t:Tab, profile:Int) -> PageJourney? {
    order.removeAll {$0==t.id}
    guard let row=records.removeValue(forKey:t.id),row.profile==profile,
          row.journey.current==t.url else {return nil}
    return row.journey
  }
}

extension Store {
  var visibleTabs:Set<Int> {
    Set(isolatedList ? state.shown : family.regular.flatMap { $0.state.shown })
  }
  private func recentlyShown() -> Set<Int> {
    let rows=pages.filter { id,_ in state.tab(id).map { !state.kept($0) } ?? false }
    return Set(rows.sorted { ($0.value.hiddenAt ?? .distantFuture) > ($1.value.hiddenAt ?? .distantFuture) }
      .prefix(10).map(\.key))
  }
  private func priority(_ p:Page, id:Int, now:Date, level:UInt32, recent:Set<Int>) -> UInt32 {
    guard let t=state.tab(id),pages[id]===p,t.url==p.url,
          let since=p.hiddenAt,!p.hasClosed,!p.engine.failed else {return 0}
    let busy=p.loading || p.media.audible || p.media.primary?.floating==true || p.chooser != nil
       || p.inspecting || p.failure != "" || p.toRestore != nil
       || family.members.allObjects.contains { $0.pages[id] === p && $0.peeks.parked[id] != nil }
    let hidden=UInt64(max(0,now.timeIntervalSince(since)))
    let quiet=p.audibleAt.map { UInt64(max(0,now.timeIntervalSince($0))) } ?? UInt64.max
    // The archive timer operates independently of the sleep preference.
    // Still probe a live page for an active form, media or a call.
    if level==0 && !busy && !visibleTabs.contains(id) && hidden>300 && quiet>300 &&
        state.archiveDue(t,at:Int(now.timeIntervalSince1970)) {
      return 1
    }
    return barc_rest(hidden,quiet,UInt64(max(0,state.prefs.sleepMinutes ?? 240)),level,
        visibleTabs.contains(id),busy,recent.contains(id),state.kept(t))
  }
  @MainActor @discardableResult
  func putToSleep(level:UInt32=0,now:Date=Date()) async -> [Int] {
    if level>0 && (!state.flag("sleepPressure",true) || (level==1 && !state.flag("sleepWarning"))) {return []}
    let limit=rest.limit(level:level,now:now)
    guard limit>0 else {return []}
    let recent=recentlyShown()
    rest.refused=rest.refused.filter { now.timeIntervalSince($0.value)<300 && pages[$0.key] != nil }
    let candidates=pages.compactMap { id,page -> (Int,Page,UInt32,Date,UUID)? in
      guard page.openedFile==nil,!rest.pending.contains(id),rest.refused[id]==nil,let date=page.hiddenAt else {return nil}
      let weight=priority(page,id:id,now:now,level:level,recent:recent)
      return weight==0 ? nil : (id,page,weight,date,page.lastActivity)
    }.sorted { ($0.2,$0.3,$0.0) < ($1.2,$1.3,$1.0) }.prefix(limit)

    var closed=[Int]()
    // Probe concurrently so an unresponsive page doesn't delay the others.
    await withCheckedContinuation { (done:CheckedContinuation<Void,Never>) in
      var pending=candidates.count
      if pending==0 { done.resume(); return }
      for (id,page,_,_,stamp) in candidates {
        rest.pending.insert(id)
        page.eval("window.__barcRestOK?.()") { [self] answer in
          defer {
            rest.pending.remove(id)
            pending-=1
            if pending==0 { done.resume() }
          }
          guard page.lastActivity==stamp,let tab=state.tab(id),
                priority(page,id:id,now:now,level:level,recent:recentlyShown())>0 else {return}
          guard answer as? Bool == true else {rest.refused[id]=now;return}
          rest.remember(page,tab,profile:state.profile(tab))
          pages.removeValue(forKey:id)
          page.close()
          closed.append(id)
          for member in family.members.allObjects { member.objectWillChange.send() }
        }
      }
    }
    if level==0 { expireInactive(now:now) }
    return closed
  }

  func expireInactive(now:Date) {
    // A live tab that still has a renderer may hold a draft, a call or a
    // protected site. Only inactive, unloaded pages can expire on this pass.
    let instant=Int(now.timeIntervalSince1970)
    let safe=visibleTabs.union(pages.keys)
    let due=state.tabs.contains { !safe.contains($0.id) && state.archiveDue($0,at:instant) }
    if due {send("expire",at:instant,preserving:Array(safe))}
  }
}

@MainActor final class RestMonitor {
  private var timer:Timer?
  private var source:DispatchSourceMemoryPressure?
  private var wake:NSObjectProtocol?
  private var level:UInt32=0
  private weak var desktop:Desktop?
  func start(_ host:Desktop) {
    desktop=host
    timer=Timer.scheduledTimer(withTimeInterval:60,repeats:true) { [weak self] _ in
      Task { @MainActor in self?.pass() }
    }
    wake=NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didWakeNotification,
      object:nil,queue:.main) { [weak self] _ in Task { @MainActor in self?.pass() } }
    let events=DispatchSource.makeMemoryPressureSource(eventMask:[.normal,.warning,.critical],queue:.main)
    events.setEventHandler { [weak self] in
      guard let self,let mask=self.source?.data else { return }
      self.level=mask.contains(.critical) ? 2:(mask.contains(.warning) ? 1:0)
      if self.level>0 { self.pass(onlyPressure:true) }
    }
    source=events
    events.resume()
  }
  func stop() {
    if let wake {NSWorkspace.shared.notificationCenter.removeObserver(wake)}
    timer?.invalidate()
    source?.cancel()
    source=nil
  }
  private func pass(onlyPressure:Bool=false) {
    guard let desktop else {return}
    var seen=Set<ObjectIdentifier>()
    for store in desktop.models.values where seen.insert(ObjectIdentifier(store.rest)).inserted {
      let current=level
      Task { @MainActor [weak store] in
        guard let store else {return}
        if current>0 { await store.putToSleep(level:current) }
        if !onlyPressure { await store.putToSleep() }
      }
    }
  }
}


struct ArchiveSetting:View {
  @ObservedObject var m:Store
  var body:some View {
    let profile=m.state.space.profile
    let current=m.state.lifetime(profile)
    let choices=Set([0,12,24,168,720,2160,4320,current])
    Picker("Archive tabs after",selection:Binding(get:{ current }, set:{ m.send("lifetime",0,"","",$0) })) {
      ForEach(choices.sorted(),id:\.self) { h in
        Text(h==0 ? "Never" : (h<=24 ? "\(h) hours" : "\(h/24) days"))
      }
    }.help("Applies to \(m.state.profileName(profile))")
  }
}
struct MemorySettings:View {
  @ObservedObject var m:Store
  @State private var adding=""
  @State private var subdomains=true
  private var candidate:ActiveSite? {ActiveSite(adding,subdomains:subdomains)}
  var body:some View {
    Section("Memory") {
      Picker("Force tabs out of memory after",selection:Binding(
        get:{m.state.prefs.sleepMinutes ?? 240}, set:{m.send("sleepMinutes",0,"","",$0)})) {
        ForEach([15,30,60,120,240,480,0],id:\.self) { n in
          Text(n==0 ? "Never" : (n<60 ? "\(n) minutes" : (n==60 ? "1 hour" : "\(n/60) hours")))
        }
      }
      Toggle("Free memory when the Mac runs short",isOn:m.flagBinding("sleepPressure",true))
      if m.state.flag("sleepPressure",true) {
        Picker("When memory is",selection:m.flagBinding("sleepWarning")) {
          Text("Critically low").tag(false)
          Text("Running low").tag(true)
        }
      }
    }
    Section("Always keep these sites active") {
      ForEach(m.state.prefs.keepSites ?? [],id:\.self) { rule in
        if let site=ActiveSite(rule) {
          HStack {
            Text(site.host)
            Text(site.includes ? "and its subdomains" : "this address only").foregroundStyle(.secondary)
            Spacer()
            Button("Remove",systemImage:"minus.circle") { m.send("keepSite",0,rule) }.labelStyle(.iconOnly)
          }
        }
      }
      HStack {
        TextField("Address",text:$adding,prompt:Text("example.com")).labelsHidden()
        Toggle("Include subdomains",isOn:$subdomains)
        Button("Add") {
          if let candidate { m.send("keepSite",0,candidate.rule,"",1);adding="" }
        }.disabled(candidate==nil || (m.state.prefs.keepSites ?? []).contains(candidate?.rule ?? ""))
      }
    }
  }
}
