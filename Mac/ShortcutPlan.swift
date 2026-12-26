import AppKit

struct KeySnapshot:Codable,Equatable {
  var entries=[String:KeyChoice]()
  var gestures=[String:Bool]()
  init(_ m:Store) {
    for entry in m.state.prefs.bindings ?? [] {entries[entry.action]=entry}
    for key in ShortcutFile.names.values {gestures[key]=m.state.flag(key,key != "globalLittle")}
  }

  @MainActor func apply(_ target:Self,to m:Store,undo:Bool=false)throws {
    guard self==Self(m) else {throw BindingError("Shortcuts changed during review. Reopen the file to see those edits.")}
    let journal=undo ? "":String(decoding:try JSONEncoder().encode(KeyJournal(before:self,after:target)),as:UTF8.self)
    let changes=target.gestures.keys.sorted().compactMap { key->Preference? in
      guard let value=target.gestures[key],gestures[key] != value else {return nil}
      return Preference(name:key,value:value)
    }
    let batch=KeyList(entries:target.entries.values.sorted {$0.action<$1.action},gestures:changes,importing:true,undo:journal)
    let data=try JSONEncoder().encode(batch)
    guard m.send("keymap",0,String(decoding:data,as:UTF8.self)),Self(m)==target,
          m.state.prefs.keyUndo==journal else {throw BindingError("Barc could not save this shortcut set.")}
    Desktop.shared.keys.refresh(m)
    m.persist()
  }
}

struct KeyJournal:Codable {
  let before:KeySnapshot,after:KeySnapshot
  @MainActor static func restore(_ m:Store)throws {
    guard let text=m.state.prefs.keyUndo,let log=try? JSONDecoder().decode(Self.self,from:Data(text.utf8))
      else {throw BindingError("No shortcut import is available to undo.")}
    let current=KeySnapshot(m),prior=log.before,later=log.after
    var replacement=current
    let ids=Set(prior.entries.keys).union(later.entries.keys).filter {prior.entries[$0] != later.entries[$0]}
    for id in ids {
      guard current.entries[id]==later.entries[id] else {
        throw BindingError("You edited an imported shortcut. Undo would overwrite that edit.")
      }
      replacement.entries[id]=prior.entries[id]
    }
    for key in ShortcutFile.names.values where prior.gestures[key] != later.gestures[key] {
      guard current.gestures[key]==later.gestures[key] else {throw BindingError("A gesture has changed since import.")}
      replacement.gestures[key]=prior.gestures[key]
    }
    for id in ids {
      let original=prior.entries[id]?.keys ?? Desktop.shared.keys[id]?.defaults ?? []
      for key in original {
        for (other,row) in current.entries where !ids.contains(other) && row.keys.contains(key) &&
          prior.entries[other]?.keys.contains(key) != true {
          throw BindingError("A later assignment uses \(key.label). Resolve it before undoing.")
        }
      }
    }
    try current.apply(replacement,to:m,undo:true)
  }
}

@MainActor struct ShortcutPlan {
  let before:KeySnapshot
  let items:[BindingInput]
  let commands:[KeyItem]
  let labels:[String:String]
  let noteKeys:Bool
  init(_ records:[BindingInput],in m:Store) {
    before=KeySnapshot(m)
    noteKeys=m.state.flag("noteKeys")
    let keys=Desktop.shared.keys,other=keys.reserved
    let listed=keys.items + keys.pins(m)
    commands=listed
    let lookup=Dictionary(listed.map {($0.id,$0)},uniquingKeysWith:{a,_ in a})
    labels=lookup.mapValues(\.title).merging(ShortcutFile.titles,uniquingKeysWith:{a,_ in a})
    items=records.map { input in
      var row=input
      if row.issue != nil || row.gesture != nil {return row}
      guard let action=lookup[row.target],action.available,let chords=row.keys else {
        row.issue=row.target.hasPrefix("pinnedTab:") ? "The original pin is unavailable.":"Unknown command."
        return row
      }
      for chord in chords {
        if action.pin != nil && chord.flags.intersection([.control,.command]).isEmpty {
          row.issue="Tab shortcuts need Command or Control."
        }
        if let name=other[chord] {row.issue=chord.label+" is reserved for "+name+"."}
      }
      return row
    }
  }
  struct Change {
    var after:KeySnapshot
    var errors=[String](),remapped=[String]()
    var count=0
  }
  var valid:Set<Int> {Set(items.filter {$0.issue==nil}.map(\.id))}
  func preview(_ selection:Set<Int>)->Change {
    var change=Change(after:before)
    var selected=Set<String>(),claims=[Chord:Set<String>]()
    for row in items where selection.contains(row.id) {
      if let issue=row.issue {change.errors.append(issue);continue}
      let id=row.target
      guard selected.insert(id).inserted else {
        change.errors.append("Choose one assignment for "+(labels[id] ?? id)+".")
        continue
      }
      if let keys=row.keys {
        let preference=keys.isEmpty ? "":row.priority?.rawValue ?? before.entries[id]?.priority ?? ""
        change.after.entries[id]=keys.isEmpty && id.hasPrefix("pinnedTab:") ? nil:
          KeyChoice(action:id,keys:keys,priority:preference)
        for key in keys {claims[key,default:[]].insert(id)}
      } else if let gesture=row.gesture {change.after.gestures[id]=gesture}
    }
    // Resolve owners after reading every selected row. A swap must never
    // depend on the order of entries in an exported JSON dictionary.
    var existing=[Chord:[KeyItem]]()
    for item in commands where item.available && !selected.contains(item.id) {
      let keys=before.entries[item.id]?.keys ?? (item.noteCommand && !noteKeys ? []:item.defaults)
      for key in keys {existing[key,default:[]].append(item)}
    }
    for key in claims.keys.sorted(by:{$0.label<$1.label}) {
      let users=claims[key] ?? []
      let titles=users.sorted().map {labels[$0] ?? $0}.joined(separator:", ")
      if users.count>1 {change.errors.append("Choose one owner of \(key.label) from \(titles).");continue}
      for item in existing[key] ?? [] {
        if item.pin != nil || before.entries[item.id] != nil || users.contains(where:{$0.hasPrefix("pinnedTab:")}) {
          change.errors.append("\(key.label) is assigned to \(item.title). Reassign it or deselect \(titles).")
          continue
        }
        if !item.noteCommand {
          let left=(change.after.entries[item.id]?.keys ?? item.defaults).filter {$0 != key}
          change.after.entries[item.id]=KeyChoice(action:item.id,keys:left,priority:"")
        }
        change.remapped.append("\(key.label) moves from \(item.title) to \(titles).")
      }
    }
    change.count=selected.filter {change.after.entries[$0] != before.entries[$0] || change.after.gestures[$0] != before.gestures[$0]}.count
    return change
  }
  func commit(_ selection:Set<Int>,to m:Store)throws {
    let change=preview(selection)
    guard change.errors.isEmpty,change.count>0 else {throw BindingError(change.errors.first ?? "Nothing to change.")}
    guard noteKeys==m.state.flag("noteKeys") else {throw BindingError("Note preferences changed during review.")}
    for row in items where selection.contains(row.id) && row.target.hasPrefix("pinnedTab:") {
      guard Desktop.shared.keys.lookup(row.target,m)?.available==true else {throw BindingError("A selected pin is no longer available.")}
    }
    try before.apply(change.after,to:m)
  }
}
