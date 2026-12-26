import AppKit

final class BoardToolButton:NSButton {
  var chosen=false {didSet{needsDisplay=true}}
  var hovered=false {didSet{needsDisplay=true}}
  var hint=""
  var symbol=""
  var style=BoardAppearance(dark:false) {didSet{needsDisplay=true}}
  private var tracking:NSTrackingArea?
  override var isFlipped:Bool {true}
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let tracking {removeTrackingArea(tracking)}
    let item=NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.inVisibleRect,.activeInActiveApp],owner:self)
    addTrackingArea(item)
    tracking=item
  }
  override func mouseEntered(with event:NSEvent) {hovered=true}
  override func mouseExited(with event:NSEvent) {hovered=false}
  override func draw(_ rect:NSRect) {
    if chosen || hovered || isHighlighted {
      (chosen || isHighlighted ? style.picked:style.hover).setFill()
      NSBezierPath(roundedRect:bounds,xRadius:7,yRadius:7).fill()
    }
    let configuration=NSImage.SymbolConfiguration(pointSize:16,weight:.medium)
      .applying(.init(paletteColors:[style.glyph]))
    if let icon=NSImage(systemSymbolName:symbol,accessibilityDescription:nil)?.withSymbolConfiguration(configuration) {
      let x=bounds.midX-icon.size.width/2,y=bounds.midY-icon.size.height/2
      icon.draw(in:CGRect(origin:CGPoint(x:x,y:y),size:icon.size),from:.zero,operation:.sourceOver,fraction:isEnabled ? 1:0.4,respectFlipped:true,hints:nil)
    }
    if chosen || hovered {
      let f=NSFont.boldSystemFont(ofSize:10)
      let x=bounds.width-5.5-(hint as NSString).size(withAttributes:[.font:f]).width
      (hint as NSString).draw(at:CGPoint(x:x,y:bounds.height-4.2-f.ascender),withAttributes:[.font:f,.foregroundColor:style.glyph])
    }
  }
}

final class BoardToolbar:NSView {
  static let size=CGSize(width:313,height:44)
  override var isFlipped:Bool {true}
  var buttons=[BoardToolButton]()
  var current=DrawingTool.pointer {didSet{apply()}}
  var onPick:((DrawingTool?)->Void)?
  var style=BoardAppearance(dark:false) {didSet{apply()}}
  override init(frame:NSRect) {
    super.init(frame:frame)
    for i in 0...7 {
      let tool=i<7 ? DrawingTool.allCases[i]:nil
      let name=tool.map{$0 == .pen ? "Freehand":$0.rawValue.capitalized} ?? "Duplicate"
      let button=BoardToolButton(frame:.zero)
      button.tag=i
      button.title=name
      button.hint=tool == .pointer ? "":tool?.letter ?? ""
      button.symbol=tool?.symbol ?? "plus.square.on.square"
      button.isBordered=false
      button.target=self
      button.action=#selector(chosen(_:))
      button.setAccessibilityLabel(name)
      button.toolTip=tool.map{name+" ("+$0.letter.uppercased()+")"} ?? name
      addSubview(button)
      buttons.append(button)
    }
    setAccessibilityLabel("Easel tools")
    apply()
  }
  required init?(coder:NSCoder) {nil}
  override func layout() {
    super.layout()
    let w=min(1,bounds.width/Self.size.width)
    for (i,b) in buttons.enumerated() {
      b.frame=CGRect(x:CGFloat(i<7 ? 4+i*38:273)*w,y:4,width:36*w,height:36)
    }
  }
  func apply() {
    for (i,b) in buttons.enumerated() {
      b.style=style
      b.chosen=i<7 && current==DrawingTool.allCases[i]
      b.setAccessibilityValue(b.chosen ? "Selected":"")
    }
    needsDisplay=true
  }
  @objc func chosen(_ b:BoardToolButton) {onPick?(b.tag<7 ? DrawingTool.allCases[b.tag]:nil)}
  override func draw(_ dirtyRect:NSRect) {
    style.toolbar.setFill()
    NSBezierPath(roundedRect:bounds,xRadius:10,yRadius:10).fill()
    style.text.withAlphaComponent(0.1).setFill()
    CGRect(x:270*bounds.width/Self.size.width,y:4,width:1,height:36).fill()
  }
}
