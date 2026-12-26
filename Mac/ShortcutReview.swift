import SwiftUI
import UniformTypeIdentifiers

struct ShortcutReview:View {
  @ObservedObject var m:Store
  @Binding var showing:Bool
  @State private var review:ShortcutPlan?
  @State private var selection=Set<Int>()
  @State private var status=""
  @State private var title=""
  private var change:ShortcutPlan.Change? {review?.preview(selection)}
  private func choose() {
    guard !fixture else {return}
    let dialog=NSOpenPanel()
    dialog.message="Choose a Pi shortcut export, keybindings.json or an exported Arc shortcuts file."
    dialog.allowsMultipleSelection=false
    dialog.canChooseDirectories=false
    guard dialog.runModal() == .OK,let file=dialog.url else {return}
    do {
      let records=try ShortcutFile.decode(ShortcutFile.read(file),backup:file.lastPathComponent.lowercased()=="keybindings.json")
      let checked=ShortcutPlan(records,in:m)
      title=file.lastPathComponent
      selection=checked.valid
      review=checked
      status=""
    } catch {review=nil;status=error.localizedDescription}
  }
  private func export() {
    guard !fixture else {return}
    let dialog=NSSavePanel()
    dialog.nameFieldStringValue="Barc Shortcuts.json"
    dialog.allowedContentTypes=[.json]
    dialog.message="Save your custom keys, pin identifiers and link gestures."
    guard dialog.runModal() == .OK,let file=dialog.url else {return}
    do {try ShortcutFile.encode(KeySnapshot(m)).write(to:file,options:.atomic);status="Shortcuts exported."}
    catch {status=error.localizedDescription}
  }
  private func finish(undo:Bool) {
    do {
      if undo {try KeyJournal.restore(m)}
      else {try review?.commit(selection,to:m)}
      review=nil
      status=undo ? "Undid your last import.":"Shortcuts imported."
    } catch {status=error.localizedDescription}
  }
  var body:some View {
    let result=change
    VStack(alignment:.leading,spacing:14) {
      Text("Shortcuts & gestures").font(.title2.bold())
      HStack {
        Button("Choose File…") {choose()}
        Button("Export…") {export()}
        Spacer()
        Button("Undo Last Import") {finish(undo:true)}.disabled((m.state.prefs.keyUndo ?? "").isEmpty)
      }
      if let review {
        HStack {
          Text(title).lineLimit(1).truncationMode(.middle).font(.headline)
          Spacer()
          Button("All") {selection=review.valid}
          Button("None") {selection.removeAll()}
        }
        List(review.items) { row in
          Toggle(isOn:Binding(get:{selection.contains(row.id)},set:{on in
            if on {selection.insert(row.id)} else {selection.remove(row.id)}
          })) {
            VStack(alignment:.leading,spacing:2) {
              Text(review.labels[row.target] ?? row.source).lineLimit(1)
              Text(row.detail).font(.caption).foregroundStyle(.secondary)
            }
          }.disabled(row.issue != nil)
        }.listStyle(.bordered(alternatesRowBackgrounds:true))
        if let result,!result.errors.isEmpty || !result.remapped.isEmpty {
          ScrollView {
            VStack(alignment:.leading,spacing:6) {
              ForEach(Array(result.errors.enumerated()),id:\.offset) {_,s in Text(s).foregroundStyle(.red)}
              ForEach(Array(result.remapped.enumerated()),id:\.offset) {_,s in Text(s).foregroundStyle(.secondary)}
            }.frame(maxWidth:.infinity,alignment:.leading)
          }.frame(maxHeight:82)
        }
      } else {
        ContentUnavailableView("Review shortcuts before importing",systemImage:"keyboard",description:
          Text("Choose an exported Pi or Arc file. You’ll see which commands change, any conflicts and any keys that move."))
      }
      if !status.isEmpty {Text(status).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)}
      HStack {
        Spacer()
        Button(review == nil ? "Done":"Cancel") {showing=false}.keyboardShortcut(.cancelAction)
        if let result {
          Button("Import \(result.count)") {finish(undo:false)}
            .disabled(result.count==0 || !result.errors.isEmpty).keyboardShortcut(.defaultAction)
        }
      }
    }.padding(24).frame(width:560,height:508)
  }
}
