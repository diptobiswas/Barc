import SwiftUI

struct CaptureSource:Codable {
  var item:CaptureFile
  var location:String
  var title:String
  var scroll:CGPoint?
  var size:CGSize
  var viewport:CGSize?
  var area:CGRect?
}

extension Capture {
  // The old page is still on screen during a provisional navigation. Its
  // scroll coordinates would be incorrect for the pending destination.
  func readPosition(_ done:@escaping(CGPoint?)->Void) {
    var finished=false
    func reply(_ point:CGPoint?) {
      if !finished {finished=true;done(point)}
    }
    DispatchQueue.main.asyncAfter(deadline:.now()+0.50) {reply(nil)}
    guard let page,!page.loading,page.documentRevision==revision else {return}
    let command="JSON.stringify([scrollX,scrollY])"
    page.eval(command) { [weak self] value in
      guard let self,self.current,self.page?.documentRevision==self.revision,
            let str=value as? String,let coords=try? JSONDecoder().decode([Double].self,from:Data(str.utf8)),
            coords.count==2,coords.allSatisfy({$0.isFinite && abs($0)<1e8}) else {reply(nil);return}
      reply(CGPoint(x:coords[0],y:coords[1]))
    }
  }
  func toEasel(_ target:Int?) {
    guard let image,!sending,current else {return}
    sending=true
    readPosition { [weak self] position in
      guard let self,self.current,let m=self.owner,self.image===image else {self?.sending=false;return}
      CaptureFile.store(image,in:m,profile:self.profile,shelf:.easel) { [weak self] item in
        guard let self else {return}
        self.sending=false
        guard self.current,m.state.space.profile==self.profile,self.image===image else {return}
        guard let item else {self.showToast("Couldn’t save this capture.");return}
        let factor=1/max(0.1,self.zoom)
        let page=CGSize(width:self.viewport.width*factor,height:self.viewport.height*factor)
        let crop=self.lens?.applying(CGAffineTransform(scaleX:factor,y:factor))
        let inside=crop.map{$0.width>=1 && $0.height>=1 && CGRect(origin:.zero,size:page).insetBy(dx:-0.01,dy:-0.01).contains($0)} ?? false
        let source=CaptureSource(item:item,location:self.source,title:self.title,scroll:position,
          size:CGSize(width:image.width,height:image.height),viewport:inside ? page:nil,area:inside ? crop:nil)
        self.stop()
        if m.peek != nil {m.closePeek()}
        guard m.put(source,on:target) else {m.notice="Couldn’t add the capture to this Easel.";return}
      }
    }
  }
}


extension Store {
  func put(_ source:CaptureSource,on target:Int?)->Bool {
    let space=state.current
    if let target {
      guard let tab=state.tab(target),tab.kind=="easel",state.profile(tab)==state.space.profile else {return false}
      send("choose",target)
    } else {send("easel")}
    guard let tab=active,tab.kind=="easel",target==nil || tab.id==target,let session=board(tab) else {return false}
    var data=session.board
    let bottom=data.items.map{$0.frame.maxY}.max() ?? 160
    data.items.append(.pasted(source,in:space,at:CGPoint(x:120,y:bottom+40)))
    return session.apply(data,named:"Add Capture",selection:[],in:self)
  }
}
