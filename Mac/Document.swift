import SwiftUI

struct Card: Codable, Identifiable {
  var id = UUID()
  var x: CGFloat = 36, y: CGFloat = 64
  var text = "New card"
  var tint = 0
  var attachment:CaptureSource?
}

struct Document:NSViewRepresentable {
  let m:Store
  let tab:Tab
  var preview=false
  func makeNSView(context:Context)->NSView {
    guard let live=m.board(tab),live.disk==m.easelDisk else {
      return BoardMissing(m:m,tab:tab)
    }
    let view=BoardCanvas(m,live,id:tab.id,preview:preview)
    m.boardCanvases.add(view)
    return view
  }
  func updateNSView(_ view:NSView,context:Context) {
    (view as? BoardCanvas)?.refreshVisibility()
  }
  static func dismantleNSView(_ v:NSView,coordinator:()) {
    (v as? BoardCanvas)?.detach()
  }
}

final class BoardMissing:NSView {
  weak var m:Store?
  let tab:Tab
  let text=NSTextField(wrappingLabelWithString:"This Easel is missing. Restore its original JSON to reconnect it.")
  let restore=NSButton(title:"Restore Easel…",target:nil,action:nil)
  init(m:Store,tab:Tab) {
    self.m=m
    self.tab=tab
    super.init(frame:.zero)
    text.alignment = .center
    restore.target=self
    restore.action=#selector(recover)
    addSubview(text)
    addSubview(restore)
  }
  required init?(coder:NSCoder) {nil}
  override func layout() {
    super.layout()
    text.frame=CGRect(x:18,y:bounds.midY+5,width:max(1,bounds.width-36),height:62)
    restore.frame=CGRect(x:bounds.midX-76,y:bounds.midY-37,width:152,height:31)
  }
  @objc func recover() {m?.restoreBoardFile(tab)}
}
