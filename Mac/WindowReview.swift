import AppKit
import UniformTypeIdentifiers

@MainActor final class WindowReview {
  let review:ReviewedLayout
  let alert=NSAlert()
  var toggles=[NSButton]()
  init(_ review:ReviewedLayout) {
    self.review=review
    let choices=review.choices,available=choices.filter(\.eligible).count
    alert.messageText="Review \(choices.count) window records"
    alert.informativeText="You can open \(available). Check each uncertain match before opening it. Your existing tabs stay in place."
    let height=CGFloat(choices.count)*33
    let list=NSView(frame:NSRect(x:0,y:0,width:438,height:height))
    for (i,row) in choices.enumerated() {
      let description=row.label.components(separatedBy:.newlines).joined(separator:" ")
      let item=NSButton(checkboxWithTitle:description,target:nil,action:nil)
      item.frame=CGRect(x:7,y:height-33*CGFloat(i+1),width:414,height:33)
      item.cell?.lineBreakMode = .byTruncatingMiddle
      item.toolTip=description
      item.isEnabled=row.eligible
      item.state=i<8 && row.selected ? .on:.off
      list.addSubview(item)
      toggles.append(item)
    }
    let scroll=NSScrollView(frame:CGRect(x:0,y:0,width:460,height:min(295,height+4)))
    scroll.hasVerticalScroller=true
    scroll.borderType = .bezelBorder
    scroll.documentView=list
    if let first=toggles.first {list.scrollToVisible(first.frame)}
    alert.accessoryView=scroll
    if available>0 {alert.addButton(withTitle:"Open Selected")}
    alert.addButton(withTitle:available>0 ? "Cancel":"Done")
  }
  var checked:Set<Int> {
    Set(toggles.indices.filter{toggles[$0].state == .on && toggles[$0].isEnabled})
  }
  static func chooser()->NSAlert {
    let alert=NSAlert()
    alert.messageText="Window workspace"
    alert.informativeText="Save the windows you have open or restore a saved layout. Restore your sidebar first if you moved to a new Mac.\n\nPrivate, Blank and Little Windows stay out of the file. The file contains Space and profile names, identifiers and tab matching codes."
    alert.addButton(withTitle:"Preview Workspace…")
    alert.addButton(withTitle:"Save Workspace…")
    alert.addButton(withTitle:"Cancel")
    return alert
  }
  static func present(in source:Store) {
    guard WindowLayout.eligible(source),let window=source.window,window.attachedSheet==nil else {
      source.notice=WindowLayout.Problem.unavailable.localizedDescription
      return
    }
    let menu=chooser()
    menu.beginSheetModal(for:window) { result in
      guard !source.stopped,!fixture else {return}
      if result == .alertFirstButtonReturn {previewFile(in:source,window:window)}
      if result == .alertSecondButtonReturn {saveFile(in:source,window:window)}
    }
  }
  private static func previewFile(in source:Store,window:NSWindow) {
    let picker=NSOpenPanel()
    picker.allowedContentTypes=[.json]
    picker.allowsMultipleSelection=false
    picker.prompt="Preview"
    picker.beginSheetModal(for:window) { answer in
      guard answer == .OK,let file=picker.url,!source.stopped else {return}
      do {
        let parsed=try ReviewedLayout(WindowLayout.read(file),in:source)
        let panel=WindowReview(parsed)
        panel.alert.beginSheetModal(for:window) { [panel] response in
          guard response == .alertFirstButtonReturn,!panel.checked.isEmpty,!source.stopped else {return}
          do {
            let opened=try parsed.open(selected:panel.checked,verify:WindowLayout.read(file),in:source)
            source.notice="Opened \(opened.count) of \(panel.checked.count) selected windows."
          } catch {source.notice=error.localizedDescription}
        }
      } catch {source.notice=error.localizedDescription}
    }
  }
  private static func saveFile(in source:Store,window:NSWindow) {
    let layout=WindowLayout.capture(Desktop.shared)
    do {
      let data=try layout.encode()
      let picker=NSSavePanel()
      picker.allowedContentTypes=[.json]
      picker.nameFieldStringValue="Barc Workspace.json"
      picker.message="Keep this file private. It contains Space and profile names and matching keys for \(layout.windows.count) windows."
      picker.beginSheetModal(for:window) { answer in
        guard answer == .OK,let url=picker.url else {return}
        do {
          try data.write(to:url,options:.atomic)
          source.notice="Saved your window layout."
        } catch {source.notice=error.localizedDescription}
      }
    } catch {source.notice=error.localizedDescription}
  }
}
