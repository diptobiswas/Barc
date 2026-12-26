import AppKit

struct BindingError:LocalizedError {
  let message:String
  init(_ text:String) {message=text}
  var errorDescription:String? {message}
}
struct BindingInput:Identifiable {
  let id:Int,source:String,target:String
  var keys:[Chord]?
  var priority:KeyPreference?
  var gesture:Bool?
  var issue:String?
  var detail:String {
    if let issue {return issue}
    if let gesture {return gesture ? "On":"Off"}
    guard let keys,!keys.isEmpty else {return "Remove shortcut"}
    return keys.map(\.label).joined(separator:"   ")+(priority.map {" · "+$0.name} ?? "")
  }
}
enum ShortcutFile {
  // Files shared with Pi can include both command assignments and gestures.
  // An unknown name remains visible in the preview and can never be applied.
  static let names=["modalEnabled":"peek","shiftClickModalEntryPointEnabled":"shiftPeek",
    "optionCommandClickLittleArcEntryPointEnabled":"littleLinks","globalLittleBrowserHotkeyEnabled":"globalLittle"]
  static let titles=["peek":"Peek on links from pins","shiftPeek":"Shift-click to Peek",
    "littleLinks":"Option-Command-click for Little Barc","globalLittle":"Little Barc in other apps"]
  static let compatible=["newNote":"piNewNote","newNoteInSplitView":"piNewNoteSplit","showLittleArc":"newLittleWindow",
    "archiveTab":"closeTab","addressBar":"editURL","focusNextSpace":"nextSpace","focusPreviousSpace":"previousSpace",
    "viewPreferences":"settings","viewLibrary":"openLibrary","reloadPage":"reload","forceReloadPage":"hardReload",
    "stopLoading":"stop","copyCurrentURL":"copyURL","developerTools":"devTools","inspectElements":"inspectElement",
    "printPage":"print","renameCurrentTab":"renameTab","duplicateCurrentTab":"duplicateTab",
    "removeSplitView":"closeSplitPane","clearUnpinnedTabs":"clearToday","copyCurrentURLMarkdown":"copyURLMarkdown",
    "copyCurrentURLAsMarkdown":"copyURLMarkdown","copyCurrentURLAsQuote":"copyURLQuote",
    "showArchive":"viewArchive","showHistory":"viewHistory"]
  static let limit=2_000_000
  static func read(_ url:URL)throws->Data {
    guard url.isFileURL else {throw BindingError("Choose a local file.")}
    let info=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
    guard info.isRegularFile==true,info.isSymbolicLink != true,let bytes=info.fileSize,bytes<=limit
    else {throw BindingError("Choose a regular shortcuts file up to 2 MB.")}
    let file=try FileHandle(forReadingFrom:url)
    defer {try? file.close()}
    return try file.read(upToCount:limit+1) ?? Data()
  }
  static func chords(_ list:[Object],_ arc:Bool,_ level:Any?,_ row:inout BindingInput)throws {
    guard list.count<=32 else {throw BindingError("Too many shortcuts for one action.")}
    let key=arc ? "keyEquivalent":"key",mask=arc ? "deviceIndependentModifierFlags":"modifiers"
    var result=[Chord]()
    if let level {
      guard let text=level as? String,let priority=KeyPreference(rawValue:text) else {throw BindingError("Unknown website priority.")}
      row.priority=priority
    }
    for value in list {
      guard Set(value.keys).isSubset(of:[key,mask,"priority"]),
            let raw=value[key] as? String,raw.unicodeScalars.count==1,
            let number=value[mask] as? NSNumber,CFGetTypeID(number) != CFBooleanGetTypeID(),
            let bits=UInt(number.stringValue),bits & ~Chord.mask.rawValue==0 else {
        throw BindingError("Invalid key, modifiers or field.")
      }
      let chord=Chord(raw,NSEvent.ModifierFlags(rawValue:bits))
      guard chord.valid(code:.max)==3,chord.key.unicodeScalars.count==1,
            let scalar=chord.key.unicodeScalars.first,!CharacterSet.controlCharacters.contains(scalar) ||
              ["\t","\r","\u{1b}","\u{8}"].contains(chord.key) else {
        throw BindingError("This combination would interfere with typing.")
      }
      if let p=value["priority"] {
        guard let name=p as? String,let resolved=KeyPreference(rawValue:name),row.priority==nil || row.priority==resolved
          else {throw BindingError("Invalid or inconsistent priority.")}
        row.priority=resolved
      }
      if !result.contains(chord) {result.append(chord)}
    }
    row.keys=result
  }
  static func decode(_ data:Data,backup:Bool=false)throws->[BindingInput] {
    guard data.count<=limit,let root=try? JSONSerialization.jsonObject(with:data) else {throw BindingError("Choose a shortcuts JSON file up to 2 MB.")}
    var result=[BindingInput]()
    func add(_ name:String,_ keys:[Object]?=nil,arc:Bool=false,priority:Any?=nil,
             problem:String?=nil,gesture:Bool?=nil) {
      let translated=gesture != nil ? names[name]:compatible[name]
      var row=BindingInput(id:result.count,source:name,target:translated ?? name,gesture:gesture,issue:problem)
      if let keys,problem==nil {
        do {try chords(keys,arc,priority,&row)}
        catch {row.issue=error.localizedDescription}
      }
      result.append(row)
    }
    func mapping(_ dict:Object,canClear:Bool) {
      for name in dict.keys.sorted() {
        guard let entries=dict[name] as? [Object] else {add(name,problem:"Expected a list of shortcuts.");continue}
        if entries.isEmpty && !canClear {add(name,problem:"Unconfirmed removal. Clear it manually.");continue}
        add(name,entries,arc:entries.first?["keyEquivalent"] != nil)
      }
    }
    func gestures(_ dict:Object) {
      for name in dict.keys.sorted() {
        if names[name] != nil,let v=dict.boolAt(name) {add(name,gesture:v)}
        else {add(name,problem:"Unrecognized gesture or invalid value.")}
      }
    }
    func records(_ array:[Any],stored:Bool) {
      for (i,element) in array.enumerated() {
        guard let fields=element as? Object,let action=fields["action"] as? Object,
              let name=action["identifier"] as? String,!name.isEmpty else {
          add("Record \(i+1)",problem:"Missing command name.");continue
        }
        if stored {
          guard Set(fields.keys).isSubset(of:["action","state","default","source","priority"]),
                Set(action.keys).isSubset(of:["identifier","name"]),action["name"]==nil || action["name"] is String,
                fields.textAt("source")=="userDefined",let state=fields["state"] as? Object,state.count==1,
                let p=fields["priority"] as? String,KeyPreference(rawValue:p) != nil else {
            add(name,problem:"Missing a valid personal assignment.");continue
          }
          if let original=fields["default"] {
            guard let dict=original as? Object,Set(dict.keys).isSubset(of:["shortcut","priority","typeTravelTriggers"])
              else {add(name,problem:"Unsupported default fields.");continue}
          }
          if let clear=state["unset"] as? Object,clear.isEmpty {add(name,[],arc:true)}
          else if let valid=state["valid"] as? Object,valid.count==1,let chord=valid["_0"] as? Object {
            add(name,[chord],arc:true,priority:p)
          } else {add(name,problem:"Unknown or conflicting binding state.")}
        } else {
          guard Set(fields.keys).isSubset(of:["action","binding","bindings","priority","typeTravelTriggers"]),
                fields["binding"]==nil || fields["bindings"]==nil,
                let keys=(fields["binding"] as? Object).map({[$0]}) ?? fields["bindings"] as? [Object],
                !keys.isEmpty else {add(name,problem:"Unsupported or empty binding.");continue}
          add(name,keys,arc:true,priority:fields["priority"])
        }
      }
    }
    if let obj=root as? Object {
      if obj["version"] != nil || obj["userOverrides"] != nil {
        guard Set(obj.keys)==["version","userOverrides"],let v=obj["version"] as? NSNumber,
              CFGetTypeID(v) != CFBooleanGetTypeID(),v.stringValue=="1",let rows=obj["userOverrides"] as? [Any]
          else {throw BindingError("Unrecognized Arc shortcut version.")}
        records(rows,stored:true)
      } else if let format=obj["format"] {
        guard format as? String=="pi.shortcuts.v1",Set(obj.keys).isSubset(of:["format","shortcuts","gestures"]),
           obj["shortcuts"]==nil || obj["shortcuts"] is Object,obj["gestures"]==nil || obj["gestures"] is Object
          else {throw BindingError("Unsupported shortcut export.")}
        mapping(obj.mapAt("shortcuts"),canClear:true)
        gestures(obj.mapAt("gestures"))
      } else if obj.count==1,let array=(obj["keyBindings"] ?? obj["bindings"]) as? [Any] {
        records(array,stored:false)
      } else if obj.keys.contains(where:{names[$0] != nil}) {gestures(obj)}
      else {mapping(obj,canClear:backup)}
    } else if let array=root as? [Any] {records(array,stored:false)}
    guard !result.isEmpty,result.count<=512 else {throw BindingError("Choose a file with 1 to 512 assignments.")}
    return result
  }
  static func encode(_ snapshot:KeySnapshot)throws->Data {
    var map=[String:[Object]](), flags=[String:Bool]()
    for (id,choice) in snapshot.entries {
      map[id]=choice.keys.map { chord in
        var row:Object=["key":chord.key,"modifiers":chord.modifiers]
        if !choice.priority.isEmpty {row["priority"]=choice.priority}
        return row
      }
    }
    for (name,local) in names {flags[name]=snapshot.gestures[local]}
    let doc:Object=["format":"pi.shortcuts.v1","shortcuts":map,"gestures":flags]
    return try JSONSerialization.data(withJSONObject:doc,options:[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes])
  }
}
