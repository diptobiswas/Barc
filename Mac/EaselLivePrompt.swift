import AppKit

// Use the original CSS viewport, even when the card is resized or the
// board is zoomed. NSView's own coordinate transform maps pointer events.
extension BoardObject {
  var captureLayout:(page:CGSize,area:CGRect)? {
    guard kind == .capture,let viewport,let area,
          (12...4096).contains(viewport.width),(12...4096).contains(viewport.height),
          area.width>=1,area.height>=1,CGRect(origin:.zero,size:viewport).insetBy(dx:-0.01,dy:-0.01).contains(area)
    else {return nil}
    return (viewport,area)
  }
}

final class BoardLivePrompt:NSView {
  weak var canvas:BoardCanvas?
  let target:BoardObject,revision:Int
  let box=NSVisualEffectView()
  init(_ item:BoardObject,on canvas:BoardCanvas) {
    target=item
    self.canvas=canvas
    revision=canvas.session.record.revision
    super.init(frame:canvas.bounds)
    wantsLayer=true
    layer?.backgroundColor=NSColor.black.withAlphaComponent(0.34).cgColor
    box.material = .sheet
    box.state = .active
    box.blendingMode = .withinWindow
    box.wantsLayer=true
    box.layer?.cornerRadius=19
    addSubview(box)
    let label=NSTextField(wrappingLabelWithString:"Replace this screenshot with the live website?")
    label.font = .boldSystemFont(ofSize:17)
    label.alignment = .center
    let host=URL(string:item.url)?.host ?? ""
    let copy=NSTextField(wrappingLabelWithString:"Barc will load \(host) inside this Easel. You can switch back to the screenshot at any time.")
    copy.alignment = .center
    copy.textColor = .secondaryLabelColor
    let cancel=NSButton(title:"Cancel",target:self,action:#selector(decline))
    let allow=NSButton(title:"Show Live Website",target:self,action:#selector(confirm))
    cancel.keyEquivalent="\u{1b}"
    allow.bezelColor = .controlAccentColor
    label.frame=CGRect(x:25,y:126,width:298,height:46)
    copy.frame=CGRect(x:22,y:62,width:304,height:56)
    cancel.frame=CGRect(x:26,y:16,width:106,height:34)
    allow.frame=CGRect(x:141,y:16,width:181,height:34)
    [label,copy,cancel,allow].forEach{box.addSubview($0)}
    setAccessibilityRole(.group)
    setAccessibilityLabel(label.stringValue)
  }
  required init?(coder:NSCoder) {nil}
  override func layout() {
    super.layout()
    box.frame=CGRect(x:bounds.midX-174,y:bounds.midY-96,width:348,height:192)
  }
  @objc func decline() {if canvas?.question===self {canvas?.cancelLivePrompt()}}
  @objc func confirm() {
    guard let canvas,canvas.question===self else {return}
    canvas.cancelLivePrompt()
    guard let m=canvas.m,!canvas.detached,revision==canvas.session.record.revision,
          !canvas.session.deleted,let profile=canvas.profileFor(target) else {return}
    m.family.knownLiveProfiles.insert(profile)
    canvas.toggleLive(target)
  }
}

final class BoardLiveClip:NSView {
  override var isFlipped:Bool {true}
  override init(frame:CGRect) {
    super.init(frame:frame)
    wantsLayer=true
    clipsToBounds=true
    layer?.cornerRadius=8
    layer?.masksToBounds=true
  }
  required init?(coder:NSCoder) {nil}
}

extension BoardCanvas {
  func cancelLivePrompt() {
    question?.removeFromSuperview()
    question=nil
  }
}
