import AppKit

// Keep script object identifiers independent of titles, URLs, position,
// window drag tokens and engine target IDs. A window closes over its own
// namespace for standalone tabs; shared tabs retain identity across windows.
final class ScriptNames {
  private var keys=[String:UUID]()
  private var backing:URL?
  private var started=false
  private func start(_ owner:Store) {
    guard !started else {return}
    started=true
    guard !owner.isolatedList,!owner.localFiles,!owner.isPrivate,owner.family.archive != nil else {return}
    let folder=owner.root
    try? FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
    let file=folder.appendingPathComponent("Script Objects.json")
    if FileManager.default.fileExists(atPath:file.path) {
      guard let meta=try? file.resourceValues(forKeys:[.isSymbolicLinkKey,.isRegularFileKey,.fileSizeKey]),
            meta.isRegularFile==true,meta.isSymbolicLink==false,(meta.fileSize ?? Int.max)<32*1024*1024,
            let bytes=try? Data(contentsOf:file),let list=try? JSONDecoder().decode([String:UUID].self,from:bytes),
            Set(list.values).count==list.count else {return}
      keys=list
    }
    backing=file
  }
  func name(_ key:String,in owner:Store)->String {
    start(owner)
    if let value=keys[key] {return value.uuidString}
    // Batch the work on first enumeration. A script asking for a hundred
    // tab IDs should not require a hundred full-file rewrites.
    for item in owner.state.tabs where keys["tab-\(item.id)"]==nil {keys["tab-\(item.id)"]=UUID()}
    for place in owner.state.spaces where keys["space-\(place.id)"]==nil {keys["space-\(place.id)"]=UUID()}
    if let backing,let bytes=try? JSONEncoder().encode(keys) {
      try? bytes.write(to:backing,options:.atomic)
      try? FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:backing.path)
    }
    return keys[key]?.uuidString ?? ""
  }
}

extension Workspace {
  func scriptProfile(_ id:Int)->String {id==1 ? "Default":profileName(id)}
}

extension Store {
  var scriptNames:ScriptNames {isolatedList ? ownScriptNames:family.scriptNames}
  func scriptTabs(in place:Int)->[Tab] {
    guard let space=state.spaces.first(where:{$0.id==place}) else {return []}
    let rows=state.tabs.filter{$0.archived==0 && ($0.space==place || ($0.rank==2 && state.profile($0)==space.profile))}
    return [2,1,0].flatMap {rank in rows.filter{$0.rank==rank}}
  }
  var scriptOrder:[Tab] {
    var ids=Set<Int>()
    let places=[state.current]+state.spaces.map(\.id).filter{$0 != state.current}
    return places.flatMap{scriptTabs(in:$0)}.filter{ids.insert($0.id).inserted}
  }
}

extension Desktop {
  static let scriptPreference="Allow JavaScript from Apple Events"
  @objc func application(_ sender:NSApplication,delegateHandlesKey key:String)->Bool {
    key=="scriptWindows" || key=="scriptTabs"
  }
  var scriptModels:[Store] {
    let order=NSApp.orderedWindows.filter{$0.isVisible || $0.isMiniaturized}
    return models.values.filter { m in
      guard !m.stopped,let window=m.window else {return false}
      return fixture || window.isVisible || window.isMiniaturized
    }.sorted { a,b in
      let x=order.firstIndex{$0===a.window} ?? Int.max
      let y=order.firstIndex{$0===b.window} ?? Int.max
      if x != y {return x<y}
      return a.born>b.born
    }
  }
  @objc var scriptWindows:[ScriptWindow] {scriptModels.map(ScriptWindow.init)}
  @objc var scriptTabs:[ScriptTab] {[]}
  @objc func insertInScriptWindows(_ item:ScriptWindow) {
    item.attach(newWindow(privateMode:item.privateMode))
  }
  @objc func insertInScriptTabs(_ item:ScriptTab) {
    let raw=item.address
    guard raw.isEmpty || ScriptTab.accept(raw) else {return}
    let model=newWindow(little:true,url:raw)
    if let t=model.active {item.attach(t,in:ScriptWindow(model))}
  }
  func toggleScriptAccess(_ m:Store) {
    if m.state.flag("scriptJavaScript") {
      m.send("flag",0,"scriptJavaScript","",0)
      return
    }
    guard !fixture,let window=m.window,window.attachedSheet==nil else {return}
    let alert=NSAlert()
    alert.messageText="Allow JavaScript from Apple Events?"
    alert.informativeText="Apps with permission to control Barc will be able to read and change open webpages, including signed-in content. Only allow this for scripts and apps you trust."
    alert.addButton(withTitle:"Cancel")
    alert.addButton(withTitle:"Allow")
    alert.beginSheetModal(for:window) { [weak m] result in
      guard result == .alertSecondButtonReturn,let m,!m.stopped else {return}
      m.send("flag",0,"scriptJavaScript","",1)
    }
  }
}

@MainActor @objc(BarcScriptWindow) final class ScriptWindow:NSObject {
  private(set) weak var owner:Store?
  private var requestedPrivate=false
  override init() {super.init()}
  init(_ m:Store) {owner=m;super.init()}
  func attach(_ m:Store) {owner=m}
  private var window:NSWindow? {owner?.window}
  @objc var id:String {owner?.scriptWindowID.uuidString ?? ""}
  @objc var title:String {window?.title ?? ""}
  @objc var position:Int {(Desktop.shared.scriptModels.firstIndex{$0===owner} ?? -1)+1}
  @objc var closeable:Bool {window?.styleMask.contains(.closable)==true}
  @objc var minimizable:Bool {window?.styleMask.contains(.miniaturizable)==true}
  @objc var resizable:Bool {window?.styleMask.contains(.resizable)==true}
  @objc var zoomable:Bool {resizable}
  @objc var minimized:Bool {
    get {window?.isMiniaturized==true}
    set {
      if fixture || newValue==minimized {return}
      if newValue {window?.miniaturize(nil)} else {window?.deminiaturize(nil)}
    }
  }
  @objc var visible:Bool {
    get {window?.isVisible==true}
    set {
      guard !fixture else {return}
      if newValue {window?.makeKeyAndOrderFront(nil)} else {window?.orderOut(nil)}
    }
  }
  @objc var zoomed:Bool {
    get {window?.isZoomed==true}
    set {if !fixture && newValue != zoomed {window?.zoom(nil)}}
  }
  @objc var privateMode:Bool {
    get {owner?.isPrivate ?? requestedPrivate}
    set {
      if owner==nil {requestedPrivate=newValue}
      else {ScriptTab.deny(-10006,"A window’s mode can only be chosen when it is created.")}
    }
  }
  @objc var mode:String {
    get {privateMode ? "incognito":"normal"}
    set {privateMode=newValue=="incognito"}
  }
  @objc var scriptSpaces:[ScriptSpace] {
    guard let m=owner else {return []}
    return (m.isolatedList ? [m.state.space]:m.state.spaces).map{ScriptSpace($0,in:self)}
  }
  @objc var scriptTabs:[ScriptTab] {owner?.scriptOrder.map{ScriptTab($0,in:self)} ?? []}
  @objc var selectedTab:ScriptTab? {owner?.active.map{ScriptTab($0,in:self)}}
  @objc var selectedSpace:ScriptSpace? {owner.map{ScriptSpace($0.state.space,in:self)}}
  @objc(insertInScriptTabs:atIndex:) func append(_ row:ScriptTab,at index:Int) {
    insertInScriptTabs(row)
  }
  @objc func insertInScriptTabs(_ row:ScriptTab) {
    guard let m=owner,!m.stopped else {return}
    if row.address.isEmpty {m.handle("command");return}
    guard ScriptTab.accept(row.address) else {return}
    let prior=m.state.serial
    m.dismiss()
    if m.send("open",0,row.address),let tab=m.active,tab.id>prior {row.attach(tab,in:self)}
  }
  @objc func closeWindow(_ command:NSScriptCommand)->Any? {
    window?.performClose(nil)
    return nil
  }
  override var objectSpecifier:NSScriptObjectSpecifier? {
    guard owner != nil,let app=NSScriptClassDescription(for:NSApplication.self) else {return nil}
    return NSUniqueIDSpecifier(containerClassDescription:app,containerSpecifier:nil,key:"scriptWindows",uniqueID:id)
  }
  func reference(_ key:String,_ name:String)->NSScriptObjectSpecifier? {
    guard !name.isEmpty,let root=objectSpecifier,let desc=root.keyClassDescription else {return nil}
    return NSUniqueIDSpecifier(containerClassDescription:desc,containerSpecifier:root,key:key,uniqueID:name)
  }
}

@MainActor @objc(BarcScriptSpace) final class ScriptSpace:NSObject {
  let host:ScriptWindow,number:Int
  init(_ space:Space,in window:ScriptWindow) {number=space.id;host=window;super.init()}
  var place:Space? {host.owner?.state.spaces.first{$0.id==number}}
  @objc var id:String {guard let m=host.owner else {return ""};return m.scriptNames.name("space-\(number)",in:m)}
  @objc var title:String {host.owner?.blankWindow==true ? "This Window":place?.name ?? ""}
  @objc var profile:String {guard let m=host.owner,let place else {return ""};return m.state.scriptProfile(place.profile)}
  @objc var scriptTabs:[ScriptTab] {host.owner?.scriptTabs(in:number).map{ScriptTab($0,in:host)} ?? []}
  @objc func focus(_ command:NSScriptCommand)->Any? {
    if place != nil {host.owner?.send("space",number)}
    return nil
  }
  override var objectSpecifier:NSScriptObjectSpecifier? {host.reference("scriptSpaces",id)}
}
