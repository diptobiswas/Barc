import AppKit

struct KeyChoice:Codable,Hashable {
  let action:String
  var keys:[Chord]
  var priority:String
}
struct KeyList:Codable {
  let entries:[KeyChoice]
  var gestures:[Preference]=[]
  var importing=false
  var undo=""
}

struct KeyItem:Identifiable {
  let id:String
  let title:String
  let section:String
  let defaults:[Chord]
  let menu:NSMenuItem
  var pin:Int? {id.hasPrefix("pinnedTab:") ? Int(id.dropFirst(10)):nil}
  var available:Bool {section != "Unavailable Tabs"}
  func custom(_ m:Store)->KeyChoice? {m.state.prefs.bindings?.first { $0.action==id }}
  var noteCommand:Bool {id=="piNewNote" || id=="piNewNoteSplit"}
  func chords(_ m:Store)->[Chord] {
    if noteCommand && !m.state.flag("noteKeys") {return []}
    if let custom=custom(m) {return custom.keys}
    if noteCommand {
      return defaults.filter { key in
        m.state.prefs.bindings?.contains(where:{$0.action != id && $0.keys.contains(key)}) != true
      }
    }
    return defaults
  }
  func priority(_ m:Store)->KeyPreference {
    KeyPreference(rawValue:custom(m)?.priority ?? "") ?? .standard(id)
  }
  func choice(_ m:Store)->KeyChoice {
    custom(m) ?? KeyChoice(action:id,keys:defaults,priority:"")
  }
}

@MainActor final class KeyBook {
  private(set) var items=[KeyItem]()
  private var byID=[String:Int]()
  let layout=LayoutKeys()
  private let pinMenu=NSMenuItem()
  func pin(_ t:Tab)->KeyItem {
    KeyItem(id:"pinnedTab:"+String(t.id),title:t.name.isEmpty ? t.host:t.name,
      section:t.rank==2 ? "Favorites":"Pinned Tabs",defaults:[],menu:pinMenu)
  }
  func lookup(_ id:String,_ m:Store)->KeyItem? {
    if let command=self[id] {return command}
    guard id.hasPrefix("pinnedTab:"),let n=Int(id.dropFirst(10)),n>0 else {return nil}
    if let t=m.state.tab(n),t.rank>0,!m.isolatedList,
      !(m.state.folders ?? []).contains(where:{$0.id==t.folderID && !$0.liveURL.isEmpty}) {return pin(t)}
    guard m.state.prefs.bindings?.contains(where:{$0.action==id})==true else {return nil}
    return KeyItem(id:id,title:"Unavailable tab",section:"Unavailable Tabs",defaults:[],menu:pinMenu)
  }
  func pins(_ m:Store)->[KeyItem] {
    if m.isolatedList {return []}
    let excluded=Set((m.state.folders ?? []).filter {!$0.liveURL.isEmpty}.map(\.id))
    var found=m.state.tabs.filter {$0.rank>0 && $0.archived==0 && !excluded.contains($0.folderID ?? 0)}.map(pin)
    let visible=Set(found.map(\.id))
    for item in m.state.prefs.bindings ?? [] where item.action.hasPrefix("pinnedTab:") && !visible.contains(item.action) {
      if let missing=lookup(item.action,m) {found.append(missing)}
    }
    return found
  }
  func activePins(_ m:Store)->[KeyItem] {
    (m.state.prefs.bindings ?? []).compactMap {
      guard $0.action.hasPrefix("pinnedTab:"),let item=lookup($0.action,m),item.available else {return nil}
      return item
    }
  }
  func perform(_ item:KeyItem,in m:Store) {
    if let tab=item.pin {
      guard let target=lookup(item.id,m),target.available else {return}
      m.dismiss()
      m.send("choose",tab)
    } else {Desktop.shared.runAction(item.title,in:m)}
  }
  func issue(_ item:KeyItem,key:Chord,in m:Store)->String? {
    guard item.pin != nil else {return nil}
    if !item.available {return "This pin is unavailable."}
    guard !key.flags.intersection([.command,.control]).isEmpty else {return "Use Command or Control for pinned tabs."}
    if let other=(items+activePins(m)).first(where:{$0.id != item.id && $0.chords(m).contains(key)}) {
      return key.label+" already belongs to "+other.title+"."
    }
    return reserved[key].map {key.label+" is reserved for "+$0+"."}
  }
  var reserved:[Chord:String] {
    var other=[Chord:String]()
    func walk(_ menu:NSMenu?) {
      for entry in menu?.items ?? [] {
        if let submenu=entry.submenu {walk(submenu)}
        if !entry.keyEquivalent.isEmpty && entry.identifier?.rawValue.hasPrefix("Barc.keys.") != true {
          other[Chord(entry.keyEquivalent,entry.keyEquivalentModifierMask)]=entry.title
        }
      }
    }
    walk(NSApp.mainMenu)
    return other
  }
  static let names:[String:String]=[
    "Essential Keyboard Shortcuts":"essentialShortcuts","Import Shortcuts & Gestures…":"piShortcutImport",
    "Settings…":"settings","New Tab":"newTab","New Window":"newWindow",
    "Choose New Window…":"piNewWindowChooser","New Window Without Chooser":"piDirectWindow",
    "New Blank Window":"newBlankWindow","Open in Space":"promoteLittleWindow",
    "New Private Window":"newIncognitoWindow","New Little Window":"newLittleWindow",
    "New Local Window…":"localWindow","New Folder…":"newFolder","New Space…":"newSpace",
    "Notes":"piNotes","New Note":"piNewNote","New Note in Split View":"piNewNoteSplit","New Easel":"newEasel",
    "Import from Another Browser…":"importBrowser","Undo Sidebar Import":"undoImport",
    "Save Page as PDF…":"savePDF","Capture…":"capturePage","Capture Full Page":"captureFullPage","Capture in Portrait Mode":"capturePortrait",
    "Save Page As…":"savePageAs","Print…":"print","Close Tab":"closeTab","Close Window":"closeWindow",
    "Paste and Go":"pasteAndGo","Copy URL as Markdown":"copyURLMarkdown","Copy URL as Quote":"copyURLQuote","Share Selected Quote…":"piQuote",
    "Find…":"find","Find Next":"findNext","Find Previous":"findPrevious",
    "Use Selection to Find":"useSelection","Jump to Selection":"jumpToSelection",
    "Toggle Sidebar":"toggleSidebar","Show Toolbar":"toggleToolbar","Move Sidebar to Other Side":"sidebarSide",
    "Show Library":"openLibrary","Show Reader":"readerMode","New Boost…":"newBoost",
    "Zoom In":"zoomIn","Zoom Out":"zoomOut","Actual Size":"resetZoom",
    "Add Split View":"addSplitView","Add Right Split":"addRightSplit","Add Bottom Split":"addBottomSplit",
    "Close Split Pane":"closeSplitPane","Next Split Pane":"nextPane","Previous Split Pane":"previousPane",
    "Swap Panes":"swapPanes","Expand Current Split":"expandSplit","Equalize Panes":"equalize",
    "Separate Tab from Split":"detachTab","Change Split Direction":"flipSplit","Separate Split View":"separateSplit",
    "Focus Pane Left":"focusPaneLeft","Focus Pane Right":"focusPaneRight",
    "Focus Pane Up":"focusPaneUp","Focus Pane Down":"focusPaneDown",
    "View Source":"viewSource","Back":"goBack","Forward":"goForward","Reload":"reload","Stop":"stop",
    "Reload Without Cache":"hardReload","Reopen Closed Tab":"reopenClosedTab","Show History":"viewHistory",
    "View Easels…":"viewEasels","View Media…":"viewMedia","View Boosts…":"viewBoosts",
    "Show Downloads":"viewDownloads","Show Archive":"viewArchive","Clear Browsing Data…":"clearBrowsingData",
    "Edit Address":"editURL","Copy URL":"copyURL","Pin Tab":"pinTab","Duplicate Tab":"duplicateTab",
    "Unload Tab":"unloadTab","Mute Tab":"muteTab","Next Tab":"nextTab","Previous Tab":"previousTab",
    "Cycle Tabs":"recentTab","Cycle Backward":"recentTabBackward","Clear Today":"clearToday",
    "Next Space":"nextSpace","Previous Space":"previousSpace","Edit Theme…":"editTheme",
    "New Profile…":"newProfile","Ask Barc…":"piAI","Extensions…":"openExtensions","Reveal Tab":"revealTab",
    "Network Panel":"networkPanel","Developer Mode":"toggleDeveloperMode","Developer Tools":"devTools","JavaScript Console":"jsConsole",
    "Inspect Element":"inspectElement","New Tab in Group":"newTabInGroup"
  ]
  func register(_ menu:NSMenuItem,section:String) {
    let name=menu.title
    let id:String
    if let value=Self.names[name] {id=value}
    else if let n=Int(name.split(separator:" ").last ?? ""),(1...9).contains(n) {
      if name.hasPrefix("Tab ") {id="item\(n)"}
      else if name.hasPrefix("Go to Space ") {id="space\(n)"}
      else if name.hasPrefix("Move Tab to Space ") {id="moveTabToSpace\(n)"}
      else {return}
    } else {return}
    var keys=menu.keyEquivalent.isEmpty ? []:[Chord(menu.keyEquivalent,menu.keyEquivalentModifierMask)]
    let both:NSEvent.ModifierFlags=[.command,.control]
    let option:NSEvent.ModifierFlags=[.command,.option]
    switch id {
    case "nextTab":keys.insert(Chord("\u{f701}",option),at:0);keys.append(Chord("\u{f703}",both))
    case "previousTab":keys.insert(Chord("\u{f700}",option),at:0);keys.append(Chord("\u{f702}",both))
    case "goBack":keys.append(Chord("\u{f702}",.command))
    case "goForward":keys.append(Chord("\u{f703}",.command))
    case "zoomIn":keys.append(Chord("=",[.command,.shift]))
    case "zoomOut":keys.append(Chord("-",[.command,.shift]))
    case "devTools":keys.append(Chord("\u{f70f}",[]))
    default:break
    }
    precondition(byID[id]==nil)
    byID[id]=items.count
    menu.identifier=NSUserInterfaceItemIdentifier("Barc.keys."+id)
    items.append(KeyItem(id:id,title:name,section:section,defaults:keys,menu:menu))
  }
  subscript(_ id:String)->KeyItem? {byID[id].map {items[$0]}}
  func refresh(_ m:Store) {
    Desktop.shared.littleShortcut.update(m)
    for item in items {
      let binding=item.chords(m).first
      item.menu.keyEquivalent=binding?.key ?? ""
      item.menu.keyEquivalentModifierMask=binding?.flags ?? []
    }
  }
  func conflicts(_ m:Store,for item:KeyItem)->[KeyItem] {
    let own=Set(item.chords(m))
    guard !own.isEmpty else {return []}
    return (items+activePins(m)).filter { $0.id != item.id && !own.isDisjoint(with:$0.chords(m)) }
  }
  @discardableResult func save(_ entries:[KeyChoice],in m:Store)->Bool {
    guard let encoded=try? JSONEncoder().encode(KeyList(entries:entries)),
        m.send("keymap",0,String(decoding:encoded,as:UTF8.self)),m.state.prefs.bindings==entries else {return false}
    refresh(m)
    return true
  }
  func change(_ item:KeyItem,in m:Store,keys:[Chord]?=nil,priority:KeyPreference?=nil,reset:Bool=false) {
    var all=m.state.prefs.bindings ?? []
    var entry=item.choice(m)
    all.removeAll {$0.action==item.id}
    if !reset && !(item.pin != nil && keys?.isEmpty==true) {
      if let keys {entry.keys=keys}
      if let priority {entry.priority=priority.rawValue}
      all.append(entry)
    }
    if !save(all,in:m) {m.notice="Couldn’t save this shortcut"}
  }
}
