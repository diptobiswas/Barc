import SwiftUI

private struct KeyIndex {
  var others=[String:KeyItem]()
  var groups=[(String,[KeyItem])]()
  @MainActor init(_ nav:SettingsNavigation,_ m:Store,_ query:String,_ conflicts:Bool) {
    let pins=nav.keys.pins(m)
    let rows=nav.keys.items
    var byKey=[Chord:KeyItem]()
    for item in rows+pins where item.available {
      for key in item.chords(m) {
        if let earlier=byKey[key] {
          others[earlier.id]=item
          others[item.id]=earlier
        } else {byKey[key]=item}
      }
    }
    let text=query.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
    let words=text.replacingOccurrences(of:"command",with:"⌘").replacingOccurrences(of:"cmd",with:"⌘")
      .replacingOccurrences(of:"control",with:"⌃").replacingOccurrences(of:"ctrl",with:"⌃")
      .replacingOccurrences(of:"shift",with:"⇧").replacingOccurrences(of:"option",with:"⌥")
      .replacingOccurrences(of:"alt",with:"⌥").replacingOccurrences(of:" ",with:"")
    let visible=(nav.showingPins ? pins:rows).filter { item in
      if conflicts && others[item.id]==nil {return false}
      if text.isEmpty {return true}
      if [item.title,item.section,item.id].contains(where:{$0.localizedCaseInsensitiveContains(text)}) {return true}
      if let tab=item.pin.flatMap({m.state.tab($0)}),
         m.state.spaces.first(where:{$0.id==tab.space})?.name.localizedCaseInsensitiveContains(text)==true {return true}
      if item.chords(m).contains(where:{$0.label.lowercased().contains(words)}) {return true}
      return ShortcutFile.compatible.contains {$0.value==item.id && $0.key.lowercased().contains(text)}
    }
    if nav.showingPins {
      for title in ["Favorites","Pinned Tabs","Unavailable Tabs"] {
        let items=visible.filter {$0.section==title}
        if !items.isEmpty {groups.append((title,items))}
      }
    } else {
      let sorted=visible.sorted {$0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending}
      let changed=Set((m.state.prefs.bindings ?? []).map(\.action))
      let custom=sorted.filter {changed.contains($0.id)},normal=sorted.filter {!changed.contains($0.id)}
      if !custom.isEmpty {groups.append(("Customized Shortcuts",custom))}
      if !normal.isEmpty {groups.append(("Default Shortcuts",normal))}
    }
  }
}

struct Keycap:View {
  let key:String
  var play=false
  @Environment(\.colorScheme) private var scheme
  @State private var wink=false
  var body:some View {
    let dark=scheme == .dark
    ZStack {
      RoundedRectangle(cornerRadius:11).fill(Color(white:dark ? 0.16:0.76))
        .shadow(color:.black.opacity(0.19),radius:1.8,y:1.5)
      RoundedRectangle(cornerRadius:10)
        .fill(LinearGradient(colors:[Color(white:dark ? 0.4:1.0),Color(white:dark ? 0.28:0.92)],
                             startPoint:.top,endPoint:.bottom)).padding(.bottom,4).padding(.horizontal,1)
      if key=="☺" {
        ZStack {
          Circle().stroke(lineWidth:2.5)
          HStack(spacing:10) {
            Capsule().frame(width:3,height:6)
            Capsule().frame(width:3,height:wink ? 1.8:6)
          }.offset(y:-4)
          Path { p in
            p.move(to:CGPoint(x:9,y:20))
            p.addQuadCurve(to:CGPoint(x:23,y:20),control:CGPoint(x:16,y:28))
          }.stroke(style:StrokeStyle(lineWidth:2.2,lineCap:.round))
        }.frame(width:32,height:32).offset(y:-2).rotationEffect(.degrees(wink ? -10:0))
          .task(id:play) {
            guard play else {return}
            do {
              try await Task.sleep(for:.milliseconds(230))
              withAnimation(.easeInOut(duration:0.11)) {wink=true}
              try await Task.sleep(for:.milliseconds(260))
              withAnimation(.spring(duration:0.3)) {wink=false}
            } catch {}
          }.accessibilityLabel("Smiling key")
      } else {
        Text(key).font(.system(size:30,weight:.medium)).lineLimit(1).minimumScaleFactor(0.4)
          .padding(.horizontal,5).offset(y:-2)
      }
    }.frame(width:64,height:64).foregroundStyle(.primary.opacity(0.83))
  }
}

private struct BindingRow:View {
  @ObservedObject var m:Store
  @ObservedObject var nav:SettingsNavigation
  let item:KeyItem
  let conflict:KeyItem?
  var body:some View {
    let recording=nav.recording==item.id
    let chords=item.chords(m)
    let value=(chords.first?.label ?? "")+(recording ? "●":"")+(conflict==nil ? "":"!")
    return HStack(spacing:6) {
      Button {
        nav.cancelRecord()
        nav.selectedKey=item.id
      } label: {
        VStack(alignment:.leading,spacing:2) {
          Text(item.title).lineLimit(1)
          if let t=item.pin.flatMap({m.state.tab($0)}) {
            Text((m.state.spaces.first(where:{$0.id==t.space})?.name ?? "")+" · "+t.host)
              .font(.caption).lineLimit(1).foregroundStyle(.secondary)
          }
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading).contentShape(Rectangle())
      }.buttonStyle(.plain)
      if let conflict {
        Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(.orange).help("Also assigned to "+conflict.title)
      }
      Button {nav.beginRecord(item.id)} label: {
        HStack(spacing:4) {
          if recording {Circle().fill(.red).frame(width:6,height:6)}
          Text(recording ? "Type shortcut":chords.first?.label ?? "—")
            .font(.system(size:13,weight:.medium)).lineLimit(1)
          if !recording && chords.count>1 {Text("+\(chords.count-1)").font(.caption)}
        }.frame(minWidth:39,minHeight:23).padding(.horizontal,6)
          .background(Color.primary.opacity(0.08),in:RoundedRectangle(cornerRadius:6))
          .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(recording ? Color.accentColor:Color.primary.opacity(0.12),
                                                                lineWidth:recording ? 2:1))
      }.buttonStyle(.plain).help(chords.map(\.label).joined(separator:", "))
        .accessibilityLabel("Record shortcut for "+item.title)
        .disabled(!item.available || item.noteCommand && !m.state.flag("noteKeys"))
    }.padding(.horizontal,12).frame(height:48)
      .background(Color.accentColor.opacity(nav.selectedKey==item.id ? 0.14:0))
      .overlay(alignment:.bottom) {Divider().padding(.leading,12)}
      .onChange(of:value,initial:true) {if fixture {nav.drawn[item.id]=value}}
  }
}

struct ShortcutPane:View {
  @ObservedObject var nav:SettingsNavigation
  @ObservedObject var m:Store
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var query=""
  @State private var conflicts=false
  @State private var sidebar=false
  @State private var animateFace=false
  @State private var reset=false
  private var basics:some View {
    VStack(spacing:9) {
      HStack(spacing:8) {
        Text("Start with the basics").foregroundStyle(.secondary)
        Button {
          nav.cancelRecord()
          Desktop.shared.essentials(m)
        } label: {
          Label("Learn the Essential Shortcuts",systemImage:"command.circle.fill").fontWeight(.medium)
            .foregroundStyle(.white).padding(.horizontal,10).frame(height:24)
            .background(Color.accentColor,in:RoundedRectangle(cornerRadius:5.5))
        }.buttonStyle(.plain)
        Spacer(minLength:4)
        Button("Import…") {nav.cancelRecord();nav.importKeys=true}.disabled(m.isPrivate || m.isolatedList)
      }.padding(.horizontal,12).frame(height:36).background(Color.primary.opacity(0.14),in:RoundedRectangle(cornerRadius:6))
      HStack {
        Toggle("Use classic Note shortcuts",isOn:Binding(get:{m.state.flag("noteKeys")},set:{on in
          nav.cancelRecord()
          m.send("flag",0,"noteKeys","",on ? 1:0)
          nav.keys.refresh(m)
        }))
        Spacer()
        Text("New Note ⌃⇧N    Split ⌃⌥N").foregroundStyle(.secondary)
      }
      HStack(spacing:6) {
        Toggle("Use the classic New Window chooser",isOn:m.flagBinding("windowChooser"))
        Spacer(minLength:0)
        Button("Classic Sidebar…") {nav.cancelRecord();sidebar=true}
          .popover(isPresented:$sidebar) {ClassicControls(m:m)}
        Button("Change Window Order…") {nav.cancelRecord();Desktop.shared.chooseWindow(m)}
      }
    }.toggleStyle(.checkbox).lineLimit(1).minimumScaleFactor(0.88)
  }
  private func list(_ index:KeyIndex)->some View {
    VStack(spacing:0) {
      Picker("Shortcut Type",selection:Binding(get:{nav.showingPins},set:{on in
        nav.cancelRecord();nav.selectedKey=nil;nav.showingPins=on;query=""
      })) {
        Text("Commands").tag(false)
        Text("Pinned Tabs & Favorites").tag(true)
      }.pickerStyle(.segmented).labelsHidden().padding(10)
      HStack(spacing:8) {
        Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
        TextField(nav.showingPins ? "Search tabs, spaces or shortcuts":"Type a feature name or shortcut (like “⌘E”)",text:$query)
          .textFieldStyle(.plain).onChange(of:query) {nav.cancelRecord()}
        if !query.isEmpty {Button {query=""} label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain)}
        Button {nav.cancelRecord();conflicts.toggle()} label: {
          Image(systemName:"line.3.horizontal.decrease.circle"+(conflicts ? ".fill":""))
            .foregroundStyle(conflicts ? Color.accentColor:Color.secondary)
        }.buttonStyle(.plain).help(conflicts ? "Show all shortcuts":"Show only conflicting shortcuts")
      }.padding(.horizontal,14).frame(height:46).background(Color.primary.opacity(0.08))
      ScrollViewReader { reader in
        ScrollView {
          LazyVStack(alignment:.leading,spacing:0) {
            if index.groups.isEmpty {
              Text(conflicts ? "No matching conflicts":nav.showingPins ? "No matching tabs":"No matching commands")
                .foregroundStyle(.secondary).frame(maxWidth:.infinity).padding(.vertical,28)
            }
            ForEach(index.groups,id:\.0) { section,items in
              Text(section).font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                .padding(.horizontal,12).padding(.top,15).padding(.bottom,6)
              ForEach(items) { item in
                BindingRow(m:m,nav:nav,item:item,conflict:index.others[item.id]).id(item.id)
              }
            }
          }
          .id(m.state.prefs.bindings ?? [])
        }.onChange(of:nav.recording) {
          if let id=nav.recording ?? nav.selectedKey {
            DispatchQueue.main.async {reader.scrollTo(id,anchor:.center)}
          }
        }
      }
    }.frame(width:340).frame(maxHeight:.infinity)
      .background(Color.primary.opacity(0.035)).clipShape(RoundedRectangle(cornerRadius:9))
      .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(Color.primary.opacity(0.14)))
  }
  private func detail(_ index:KeyIndex)->some View {
    let item=nav.chosen
    let caps=nav.keycaps
    return VStack(alignment:.leading,spacing:0) {
      ScrollView(.horizontal,showsIndicators:false) {
        HStack(spacing:6) {
          ForEach(Array(caps.enumerated()),id:\.offset) {_,cap in Keycap(key:cap,play:animateFace)}
        }.padding(.vertical,4).fixedSize()
          .onGeometryChange(for:CGFloat.self) {$0.size.width} action:{nav.capsWidth=$0}
          .opacity(caps==["",""] ? 0.45:1)
      }.frame(height:caps.isEmpty ? 0:72).scrollClipDisabled()
        .accessibilityLabel("Shortcut "+caps.joined())
      Text(item?.title ?? (nav.showingPins ? "Pinned Tabs & Favorites":"Custom Shortcuts"))
        .font(.system(size:15,weight:.semibold)).lineLimit(2).padding(.top,caps.isEmpty ? 10:18)
      Group {
        if let item {
          Text(nav.recording != nil ? "Press a shortcut. Delete clears it. Escape cancels recording." :
                  "Click the keys beside the name to record a new shortcut.")
          if let conflict=index.others[item.id] {
            Text("Also assigned to \(conflict.title). Reassign or remove one shortcut.").foregroundStyle(.orange)
          }
          if nav.invalidKey || !nav.problem.isEmpty {
            Text(nav.problem.isEmpty ? "Add a modifier to this key.":nav.problem).foregroundStyle(.red)
          }
          if item.pin==nil && !item.chords(m).isEmpty {
            Picker("Priority",selection:Binding(get:{item.priority(m)},set:{nav.keys.change(item,in:m,priority:$0)})) {
              ForEach(KeyPreference.allCases) {Text($0.name).tag($0)}
            }.labelsHidden().frame(maxWidth:.infinity).padding(.top,10)
            Text(item.priority(m).detail)
          }
        } else {
          Text(nav.showingPins ? "Assign Command or Control shortcuts to your pinned tabs and Favorites." :
            "Choose a command on the left. Click its keys to record a shortcut, or select a command to change its priority.")
        }
      }.font(.system(size:12)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true).padding(.top,6)
      Spacer(minLength:10)
      VStack(alignment:.leading,spacing:8) {
        if let item,item.custom(m) != nil,item.pin==nil {
          Button("Reset Shortcut to Default") {nav.cancelRecord();nav.keys.change(item,in:m,reset:true)}
        }
        if let item,!item.chords(m).isEmpty {
          Button("Remove Shortcut") {nav.cancelRecord();nav.keys.change(item,in:m,keys:[])}
        }
        if !nav.showingPins {
          Button("Reset All Shortcuts") {nav.cancelRecord();reset=true}
            .disabled((m.state.prefs.bindings ?? []).isEmpty)
            .alert("Reset all shortcuts?",isPresented:$reset) {
              Button("Cancel",role:.cancel) {}
              Button("Reset",role:.destructive) {_=nav.keys.save([],in:m)}
            }
          Button("Extension Shortcuts…") {nav.show(.extensions)}
        }
      }
    }.frame(width:200,alignment:.leading).frame(maxHeight:.infinity,alignment:.top)
  }
  var body:some View {
    let index=KeyIndex(nav,m,query,conflicts)
    VStack(spacing:16) {
      basics
      HStack(alignment:.top,spacing:16) {list(index);detail(index)}
    }.padding(.horizontal,64).padding(.vertical,20).frame(width:684)
      .frame(maxHeight:.infinity,alignment:.top)
      .onGeometryChange(for:CGFloat.self) {$0.size.width} action:{nav.keyPaneWidth=$0}
      .onAppear {
        if !reduced && nav.appearances<2 {nav.appearances+=1;animateFace=true}
      }.onDisappear {nav.cancelRecord()}
      .sheet(isPresented:$nav.importKeys) {ShortcutReview(m:m,showing:$nav.importKeys)}
  }
}
