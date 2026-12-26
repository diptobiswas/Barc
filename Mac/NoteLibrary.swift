import AppKit
import UniformTypeIdentifiers

struct NoteImport {
  var drafts=[NoteItem](),failures=[String]()
  init(_ urls:[URL],store:NoteStore) {
    for url in urls {
      do {drafts.append(try store.preview(url))}
      catch {failures.append(url.lastPathComponent+" · "+error.localizedDescription)}
    }
  }
  var summary:String {
    let sample=drafts.prefix(10).map {String($0.title.prefix(160))+"\n"+String($0.body.prefix(400))}
    return (failures.prefix(12).map {"Skipped "+$0}+sample).joined(separator:"\n\n")
  }
  func apply(_ store:NoteStore)->String {
    var count=0
    for item in drafts {if (try? store.create(item)) != nil {count+=1}}
    return "Imported \(count). Skipped \(failures.count). Save failures \(drafts.count-count)."
  }
}

final class NoteLibrary:NoteSurface,NSTableViewDataSource,NSTableViewDelegate,NSSearchFieldDelegate {
  weak var m:Store?
  let store:NoteStore,field=NSSearchField(),list=NSTableView()
  let title=NSTextField(labelWithString:"Notes"),scroll=NSScrollView()
  let location=NSTextField(labelWithString:"")
  let open=NSButton(title:"Open",target:nil,action:nil)
  var actions=[NSButton](),index=NoteStore.Index(),rows=[NoteItem]()
  var version = -1
  init(_ m:Store) {
    self.m=m
    store=m.noteStore
    super.init(frame:CGRect(x:0,y:0,width:660,height:480))
    m.noteLibraries.add(self)
    title.font = .systemFont(ofSize:24,weight:.semibold)
    location.font = .systemFont(ofSize:11)
    location.textColor = .secondaryLabelColor
    location.lineBreakMode = .byTruncatingTail
    open.bezelStyle = .rounded
    for v in [title,location,field,scroll,status,open] as [NSView] {addSubview(v)}
    actions=[icon("New Note","square.and.pencil",#selector(create)),
             icon("Import Markdown or text","square.and.arrow.down",#selector(selectFiles)),
             icon("Export all Notes as Markdown","square.and.arrow.up",#selector(export))]
    field.placeholderString="Search Notes"
    updateProfile()
    field.delegate=self
    field.target=self
    field.action=#selector(openFirst)
    field.sendsSearchStringImmediately=false
    let col=NSTableColumn(identifier:NSUserInterfaceItemIdentifier("title"))
    col.resizingMask = .autoresizingMask
    list.addTableColumn(col)
    list.headerView=nil
    list.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
    list.rowHeight=58
    list.style = .inset
    list.delegate=self
    list.dataSource=self
    list.target=self
    list.doubleAction=#selector(openSelected)
    list.setAccessibilityLabel("Local Notes")
    scroll.hasVerticalScroller=true
    scroll.autohidesScrollers=true
    scroll.documentView=list
    open.target=self
    open.action=#selector(openSelected)
    reload()
  }
  required init?(coder:NSCoder) {nil}
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil {
      DispatchQueue.main.async { [weak self] in
        guard let self,self.m?.active?.url==NoteItem.library else {return}
        self.window?.makeFirstResponder(self.field)
      }
    }
  }
  override func layout() {
    super.layout()
    let w=bounds.width,h=bounds.height
    title.frame=CGRect(x:14,y:18,width:max(1,w-115),height:32)
    for (i,a) in actions.enumerated() {place(a,w-91+27*Double(i),20)}
    location.frame=CGRect(x:14,y:60,width:max(1,w-28),height:14)
    field.frame=CGRect(x:14,y:84,width:max(1,w-28),height:24)
    scroll.frame=CGRect(x:14,y:118,width:max(1,w-28),height:max(1,h-166))
    open.frame=CGRect(x:w-86,y:h-39,width:72,height:27)
    status.frame=CGRect(x:14,y:h-33,width:max(1,w-112),height:16)
  }
  func updateProfile() {
    let name=m?.state.profileName(store.profile) ?? "Profile"
    location.stringValue=name+"  ·  On this Mac"
    field.setAccessibilityLabel("Search Notes in "+name)
  }
  func reloadIfNeeded() {updateProfile();if m?.family.noteVersion != version {reload()}}
  func reload() {
    version=m?.family.noteVersion ?? version
    do {index=try store.index();filter()}
    catch {message("Couldn’t read Notes. "+error.localizedDescription,warning:true)}
  }
  func filter() {
    let previous=rows.indices.contains(list.selectedRow) ? rows[list.selectedRow].id:nil
    let term=field.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
    rows=index.items.filter {$0.matches(term)}
    list.reloadData()
    if !rows.isEmpty {
      list.selectRowIndexes(IndexSet(integer:rows.firstIndex(where:{$0.id==previous}) ?? 0),byExtendingSelection:false)
    }
    open.isEnabled = !rows.isEmpty
    message(index.summary(rows.count,term:term))
  }
  func numberOfRows(in tableView:NSTableView)->Int {rows.count}
  func tableView(_ tableView:NSTableView,viewFor column:NSTableColumn?,row:Int)->NSView? {
    guard rows.indices.contains(row) else {return nil}
    let item=rows[row]
    let cell=NSTableCellView(frame:CGRect(x:0,y:0,width:tableView.bounds.width,height:58))
    let headline=NSTextField(labelWithString:item.name)
    headline.font = .systemFont(ofSize:15,weight:.semibold)
    let prefix=item.body.prefix(160).split(whereSeparator:{$0.isWhitespace}).joined(separator:" ")
    let date=item.changed.formatted(date:.abbreviated,time:.shortened)
    let info=[item.originFolder,date,prefix.isEmpty ? nil:prefix].compactMap{$0}.joined(separator:"  ·  ")
    let sub=NSTextField(labelWithString:info)
    sub.font = .systemFont(ofSize:11)
    sub.textColor = .secondaryLabelColor
    sub.toolTip=info
    for text in [headline,sub] {
      text.lineBreakMode = .byTruncatingTail
      text.frame=CGRect(x:6,y:text===headline ? 29:9,width:max(1,cell.bounds.width-12),height:20)
      text.autoresizingMask=[.width]
      cell.addSubview(text)
    }
    cell.textField=headline
    return cell
  }
  func controlTextDidChange(_ obj:Notification) {filter()}
  @objc func create() {if let m,m.noteStore.profile==store.profile {Desktop.shared.runAction("New Note",in:m)}}
  @objc func openFirst() {
    guard NSApp.currentEvent?.keyCode==36 || NSApp.currentEvent?.keyCode==76 else {return}
    if let first=rows.first,m?.noteStore.profile==store.profile {m?.openNote(first)}
  }
  @objc func openSelected() {
    guard rows.indices.contains(list.selectedRow),m?.noteStore.profile==store.profile else {return}
    m?.openNote(rows[list.selectedRow])
  }
  @objc func selectFiles() {
    guard !fixture,let window else {return}
    let picker=NSOpenPanel()
    picker.allowedContentTypes=[.plainText]+["md","markdown"].compactMap {UTType(filenameExtension:$0)}
    picker.allowsMultipleSelection=true
    picker.beginSheetModal(for:window) { [weak self,weak window] response in
      guard let self,let window,response == .OK else {return}
      let batch=NoteImport(picker.urls,store:self.store)
      let prompt=NSAlert()
      let count=batch.drafts.count
      let profile=self.m?.state.profileName(self.store.profile) ?? "this profile"
      prompt.messageText=count==0 ? "No readable notes":"Import \(count) \(count==1 ? "note":"notes") into \(profile)?"
      prompt.informativeText="Existing notes are preserved. Each file becomes a new note. Linked files stay in place."
      let scroll=NSScrollView(frame:CGRect(x:0,y:0,width:400,height:190))
      let view=NSTextView(frame:scroll.contentView.bounds)
      view.isRichText=false
      view.isEditable=false
      view.isVerticallyResizable=true
      view.string=batch.summary
      view.setAccessibilityLabel("Import preview")
      view.textContainerInset=NSSize(width:8,height:8)
      scroll.documentView=view
      scroll.hasVerticalScroller=true
      prompt.accessoryView=scroll
      if count>0 {prompt.addButton(withTitle:"Import")}
      prompt.addButton(withTitle:count>0 ? "Cancel":"Close")
      prompt.beginSheetModal(for:window) { [weak self] answer in
        guard let self,count>0,answer == .alertFirstButtonReturn else {return}
        let result=batch.apply(self.store)
        self.m?.family.noteVersion &+= 1
        self.field.stringValue=""
        self.reload()
        self.message(result)
      }
    }
  }
  @objc func export() {
    guard !fixture,let window else {return}
    reload()
    let all=index
    let folder=NSOpenPanel()
    folder.canChooseFiles=false
    folder.canChooseDirectories=true
    folder.canCreateDirectories=true
    folder.beginSheetModal(for:window) { [weak self] result in
      guard let self,result == .OK,let dir=folder.url else {return}
      do {
        let output=try self.store.export(all.items,to:dir)
        self.message("Exported \(all.items.count) · \(all.damaged) skipped · "+output.lastPathComponent)
      } catch {self.message("Export failed. "+error.localizedDescription,warning:true)}
    }
  }
}
