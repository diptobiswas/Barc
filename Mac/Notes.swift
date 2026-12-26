import AppKit
import SwiftUI

extension Store {
  var noteStore:NoteStore {NoteStore(root:root,profile:state.space.profile)}
  func noteValue(_ tab:Tab?)->NoteItem? {
    guard let tab,tab.kind=="note",!isPrivate,!localFiles else {return nil}
    let profile=state.profile(tab)
    guard let id=NoteItem.identifier(tab.url),tab.ownerProfile==profile else {return nil}
    return try? NoteStore(root:root,profile:profile).load(id).item
  }
  func openNotes() {
    guard !isPrivate,!localFiles else {notice="Open Notes in a regular window";return}
    if pane != .none {dismiss()}
    send("note",0,NoteItem.library,"Notes")
  }
  func openNote(_ item:NoteItem) {
    if pane != .none {dismiss()}
    send("note",0,item.address,item.name)
  }
  func routeNote(_ op:String,_ address:String)->Bool? {
    guard !isPrivate,!localFiles else {notice="Open Notes in a regular window";return false}
    if op=="splitNote",!state.canAddPane {notice="Cannot Add New Pane";return false}
    if address.isEmpty {
      do {
        let created=try noteStore.create()
        family.noteVersion &+= 1
        return send(op,0,created.address,created.name)
      } catch {notice="Couldn’t save the note. "+error.localizedDescription;return false}
    }
    if address != NoteItem.library {
      guard let id=NoteItem.identifier(address),(try? noteStore.load(id)) != nil else {
        notice="Open this note in its original profile."
        return false
      }
    }
    let s=state.space
    if let old=state.visible.first(where:{$0.kind=="note" && $0.space==s.id && $0.ownerProfile==s.profile && $0.url==address}) {
      return send("choose",old.id)
    }
    return nil
  }
  func updateNote(_ tab:Tab,source:String)->Bool {
    guard let old=noteValue(tab) else {return false}
    let profile=state.profile(tab)
    do {
      let new=try NoteStore(root:root,profile:profile).save(old,title:old.title,body:source)
      family.noteVersion &+= 1
      return send("linkNote",tab.id,new.address,new.name,profile)
    } catch {notice=error.localizedDescription;return false}
  }
  // Earlier previews embedded text in the tab. Only remove the inline copy
  // once a new file exists, round-trips and has a durable profile owner.
  func linkOldNotes() {
    guard !isPrivate,!localFiles,!little,file != nil else {return}
    for tab in state.tabs where tab.kind=="note" && tab.url.isEmpty {
      let profile=state.profile(tab)
      let store=NoteStore(root:root,profile:profile)
      do {
        let draft=NoteItem(title:tab.name=="Untitled Note" ? "":tab.name,body:tab.body)
        let current=try store.create(draft)
        guard try store.load(current.id).item==current else {throw NoteStore.Problem.unavailable}
        send("linkNote",tab.id,current.address,current.name,profile)
      } catch {notice="Kept the original Note. "+error.localizedDescription}
    }
  }
  func flushNotes() {
    if Thread.isMainThread {
      MainActor.assumeIsolated {
        for editor in noteEditors.allObjects where editor.dirty {editor.flush()}
      }
    }
  }
}

struct NotePane:NSViewRepresentable {
  let m:Store,tab:Tab
  func makeNSView(context:Context)->NSView {
    let store=m.noteStore
    guard !m.isPrivate,!m.localFiles,store.profile==tab.ownerProfile else {
      return missing("Open this note in its original profile.")
    }
    if tab.url==NoteItem.library {return NoteLibrary(m)}
    guard let id=NoteItem.identifier(tab.url),let record=try? store.load(id) else {
      return missing("This note is unavailable. Open Notes in its original profile to check the local copy.")
    }
    let editor=NoteEditor(m,tab:tab,record:record)
    m.noteEditors.add(editor)
    return editor
  }
  func missing(_ text:String)->NSView {
    let box=NSView(frame:.zero)
    let label=NSTextField(wrappingLabelWithString:text)
    label.translatesAutoresizingMaskIntoConstraints=false
    label.alignment = .center
    box.addSubview(label)
    NSLayoutConstraint.activate([label.widthAnchor.constraint(lessThanOrEqualTo:box.widthAnchor,multiplier:0.8),
      label.centerXAnchor.constraint(equalTo:box.centerXAnchor),label.centerYAnchor.constraint(equalTo:box.centerYAnchor)])
    return box
  }
  func updateNSView(_ view:NSView,context:Context) {
    if let editor=view as? NoteEditor,m.active?.id==tab.id {editor.refreshIfNeeded()}
    if let list=view as? NoteLibrary,m.active?.id==tab.id {list.reloadIfNeeded()}
  }
  static func dismantleNSView(_ v:NSView,coordinator:()) {
    guard let editor=v as? NoteEditor,editor.dirty else {return}
    editor.flush()
  }
}

struct LibraryNotes:NSViewRepresentable {
  let m:Store
  func makeNSView(context:Context)->NoteLibrary {NoteLibrary(m)}
  func updateNSView(_ view:NoteLibrary,context:Context) {view.reloadIfNeeded()}
}
