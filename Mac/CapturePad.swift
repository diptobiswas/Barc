import SwiftUI

// Keep AppKit pointer tracking in the page, including when a drag leaves
// its bounds. Never request a screen recording or sample another window.
final class CapturePad:NSView {
  weak var c:Capture?
  private var area:NSTrackingArea?
  private var down:CGPoint?
  override var isFlipped:Bool {true}
  override var acceptsFirstResponder:Bool {true}
  override func updateTrackingAreas() {
    if let area {removeTrackingArea(area)}
    let track=NSTrackingArea(rect:.zero,options:[.activeInKeyWindow,.inVisibleRect,.mouseEnteredAndExited,.mouseMoved],
                             owner:self,userInfo:nil)
    area=track
    addTrackingArea(track)
    super.updateTrackingAreas()
  }
  override func resetCursorRects() {
    if c?.image==nil {addCursorRect(bounds,cursor:.crosshair)}
  }
  func point(_ e:NSEvent)->CGPoint {
    let p=convert(e.locationInWindow,from:nil)
    guard let c,bounds.width>0,bounds.height>0 else {return p}
    return CGPoint(x:p.x*c.viewport.width/bounds.width,y:p.y*c.viewport.height/bounds.height)
  }
  override func mouseMoved(with e:NSEvent) {
    guard down==nil,let c,c.image==nil else {return}
    c.modifiers(e.modifierFlags.contains(.option))
    c.inspect(point(e))
  }
  override func mouseEntered(with e:NSEvent) {mouseMoved(with:e)}
  override func mouseExited(with e:NSEvent) {if down==nil {c?.exit()}}
  override func mouseDown(with e:NSEvent) {
    guard let c,!c.picking else {return}
    if c.image != nil {c.restart()}
    c.modifiers(e.modifierFlags.contains(.option))
    down=point(e)
    window?.makeFirstResponder(self)
  }
  override func mouseDragged(with e:NSEvent) {
    if let down {c?.drag(down,point(e),done:false)}
  }
  override func mouseUp(with e:NSEvent) {
    if let down {c?.drag(down,point(e),done:true)}
    down=nil
  }
  override func scrollWheel(with e:NSEvent) {
    guard let c,down==nil,c.image==nil,c.editing==nil,!c.picking,c.page?.documentRevision==c.revision else {return}
    let step=e.hasPreciseScrollingDeltas ? 1.0:28.0
    c.wheel(point(e),dx:Int(-e.scrollingDeltaX*step),dy:Int(-e.scrollingDeltaY*step))
  }
  override func flagsChanged(with event:NSEvent) {c?.modifiers(event.modifierFlags.contains(.option))}
  override func keyDown(with event:NSEvent) {
    if c?.route(event) != true {super.keyDown(with:event)}
  }
  override func cancelOperation(_ sender: Any?) {c?.stop()}
}

struct CaptureArea:NSViewRepresentable {
  let c:Capture
  let selected:Bool
  func makeNSView(context:Context)->CapturePad {
    let v=CapturePad()
    v.c=c
    c.pad=v
    DispatchQueue.main.async { [weak c,weak v] in
      guard let c,c.current,c.image==nil,let v,let window=v.window else {return}
      window.makeFirstResponder(v)
      let p=v.convert(window.mouseLocationOutsideOfEventStream,from:nil)
      if !fixture,v.bounds.contains(p) {c.inspect(p)}
    }
    return v
  }
  func updateNSView(_ v:CapturePad,context:Context) {v.window?.invalidateCursorRects(for:v)}
}

extension Capture {
  func focusDestination() {
    let generation=fieldToken
    DispatchQueue.main.async { [weak self] in
      guard let self,self.current,self.fieldToken==generation,self.image != nil,self.editing==nil,!self.away,
        let field=self.field,let window=field.window,window===self.owner?.window,window.attachedSheet==nil else {return}
      if field.currentEditor()==nil {window.makeFirstResponder(field)}
    }
  }
}

final class DestinationField:NSTextField {
  weak var capture:Capture?
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil,capture?.field===self {capture?.focusDestination()}
  }
}

struct SendField:NSViewRepresentable {
  let c:Capture
  let value:String
  class Monitor:NSObject,NSTextFieldDelegate {
    weak var c:Capture?
    func controlTextDidChange(_ notification:Notification) {
      guard let view=notification.object as? NSTextField else {return}
      c?.filter=view.stringValue
    }
  }
  func makeCoordinator()->Monitor {Monitor()}
  func makeNSView(context:Context)->NSTextField {
    let field=DestinationField()
    field.capture=c
    field.isBordered=false
    field.drawsBackground=false
    field.focusRingType = .none
    field.font = .systemFont(ofSize:14,weight:.medium)
    field.lineBreakMode = .byTruncatingTail
    field.usesSingleLineMode=true
    field.placeholderString="Send To…"
    field.setAccessibilityLabel("Send To…")
    context.coordinator.c=c
    field.delegate=context.coordinator
    c.field=field
    return field
  }
  func updateNSView(_ v:NSTextField,context:Context) {
    if v.stringValue != value {v.stringValue=value}
  }
}
