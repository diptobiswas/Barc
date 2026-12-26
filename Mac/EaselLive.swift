import AppKit

@MainActor final class BoardPlayback {
  let item:UUID,original:String,profile:Int
  let page:Page
  let surface:Surface
  let clip=BoardLiveClip(frame:.zero)
  var active:Bool {canvas?.sessions[item]===self}
  var finishing=false
  let refreshing:Bool
  weak var canvas:BoardCanvas?
  var wait:DispatchWorkItem?
  var read=false
  init(_ target:BoardObject,on canvas:BoardCanvas,model:Store,profile:Int,refresh:Bool) {
    item=target.id
    original=target.url
    self.profile=profile
    self.refreshing=refresh
    self.canvas=canvas
    let page=Page(model.engine(profile),target.url)
    self.page=page
    surface=Surface(page)
    surface.setAccessibilityLabel("Live Easel card")
    surface.layer?.cornerRadius=8
    page.filters=model.patterns(profile)
    page.onLoad={ [weak self] _,_ in self?.loaded(target) }
    page.onFrame={ [weak self] _ in self?.frame() }
    page.onLink={ [weak self] _,raw in
      guard let self,let canvas=self.canvas,self.active,let url=BoardObject.link(raw) else {return}
      canvas.visit(target,requested:url.absoluteString)
    }
    page.onDialog={_,done in done(false,"")}
  }
  func start() {
    guard let canvas else {return}
    if !refreshing {
      canvas.addSubview(clip,positioned:.below,relativeTo:canvas.toolbar)
      clip.addSubview(surface)
    }
    canvas.placeLive()
    guard active else {return}
    page.setVisible(true)
    let limit=DispatchWorkItem { [weak self] in
      guard let self,let view=self.canvas,self.active,self.refreshing || self.page.lastFrame==nil else {return}
      view.info.stringValue="The page didn’t respond"
      view.stopLive(self.item)
    }
    wait=limit
    DispatchQueue.main.asyncAfter(deadline:.now()+15,execute:limit)
  }
  func loaded(_ target:BoardObject) {
    guard !read,self.active else {return}
    read=true
    if let p=target.scroll,p.x.isFinite,p.y.isFinite {
      page.eval("scrollTo("+String(Int(min(1e7,max(-1e7,p.x))))+","+String(Int(min(1e7,max(-1e7,p.y))))+")")
    }
    frame()
  }
  func frame() {
    guard read,page.lastFrame != nil,self.active else {return}
    if !refreshing {wait?.cancel();return}
    guard !finishing else {return}
    finishing=true
    DispatchQueue.main.asyncAfter(deadline:.now()+0.15) { [weak self] in
      guard let self,let c=self.canvas,let m=c.m,self.active,let full=self.page.lastFrame,
            !self.page.hasClosed,let i=c.board.index(self.item) else {return}
      let bitmap:CGImage
      if let layout=c.board.items[i].captureLayout {
        let w=CGFloat(full.width)/layout.page.width,h=CGFloat(full.height)/layout.page.height
        let region=layout.area.applying(CGAffineTransform(scaleX:w,y:h)).integral
        guard let sub=full.cropping(to:region) else {c.stopLive(self.item);return}
        bitmap=sub
      } else {bitmap=full}
      let title=self.page.title
      CaptureFile.store(bitmap,in:m,profile:c.session.disk.profile,shelf:.easel) { [weak self] file in
        guard let self,let view=self.canvas,self.active else {return}
        defer {view.stopLive(self.item)}
        guard let file,let index=view.board.index(self.item),view.board.items[index].url==self.original,
              view.profileFor(view.board.items[index])==self.profile else {return}
        view.alter("Refresh Preview") {
          $0.items[index].image=file
          if !title.isEmpty {$0.items[index].text=title}
        }
      }
    }
  }
  func stop() {
    wait?.cancel()
    page.setVisible(false)
    surface.detach()
    surface.removeFromSuperview()
    clip.removeFromSuperview()
    page.close()
  }
}

extension BoardCanvas {
  func profileFor(_ item:BoardObject)->Int? {
    guard let m,m.state.space.profile==session.disk.profile,let i=board.index(item.id),
          board.items[i].url==item.url,board.items[i].space==item.space,BoardObject.link(item.url) != nil else {return nil}
    if item.needsSource==true && item.space==nil {return nil}
    if let space=item.space {return m.state.spaces.first{$0.id==space}?.profile}
    return m.state.space.profile
  }
  func visit(_ item:BoardObject,requested:String?=nil) {
    guard let m,profileFor(item) != nil,let url=BoardObject.link(requested ?? item.url) else {
      info.stringValue="This source Space is unavailable"
      return
    }
    stopLive()
    if peek {m.closeBoardPeek()}
    if let space=item.space,space != m.state.current {
      m.send("space",space)
      if m.state.current != space {return}
    }
    m.send("open",0,url.absoluteString)
  }
  func toggleLive(_ target:BoardObject,refresh:Bool=false) {
    guard let m,!detached,!session.deleted,let profile=profileFor(target) else {info.stringValue="This source Space is unavailable";return}
    let id=target.id,same=sessions[id] != nil
    if target.kind == .capture && !refresh {
      guard target.captureLayout != nil else {info.stringValue="Only the still picture is available";return}
      if !same && !m.family.knownLiveProfiles.contains(profile) {
        cancelLivePrompt()
        let prompt=BoardLivePrompt(target,on:self)
        question=prompt
        addSubview(prompt,positioned:.above,relativeTo:nil)
        return
      }
      alter(same ? "Show Screenshot":"Show Live Website") {data in
        data.forSelection([id]) {$0.live=same ? nil:true}
      }
      guard !same,let i=board.index(id),board.items[i].live==true else {return}
    }
    stopLive(id)
    if same && !refresh {return}
    startLive(target,profile:profile,refresh:refresh)
  }
  func startLive(_ target:BoardObject,profile:Int,refresh:Bool) {
    guard let m,!detached,sessions[target.id]==nil,profileFor(target)==profile else {return}
    let live=BoardPlayback(target,on:self,model:m,profile:profile,refresh:refresh)
    sessions[target.id]=live
    live.start()
    needsDisplay=true
  }
  func resumeLive() {
    guard let m,!detached,!session.deleted,window != nil,
          peek ? m.boardPeek===session:m.state.shown.contains(tabID) else {return}
    for target in board.items where target.kind == .capture && target.live==true && target.captureLayout != nil {
      guard let profile=profileFor(target),m.family.knownLiveProfiles.contains(profile),
            camera.local(target.frame).intersects(bounds),sessions[target.id]==nil else {continue}
      startLive(target,profile:profile,refresh:false)
    }
  }
  func stopLive(_ id:UUID?=nil) {
    let ids=id.map{[$0]} ?? Array(sessions.keys)
    for key in ids {sessions.removeValue(forKey:key)?.stop()}
    needsDisplay=true
  }
  func placeLive() {
    for (id,live) in Array(sessions) {
      guard let i=shown.index(id) else {continue}
      let object=shown.items[i]
      guard profileFor(object)==live.profile else {stopLive(id);continue}
      let layout=object.captureLayout
      if live.refreshing {
        let resolution=layout?.page ?? CGSize(width:918,height:530)
        live.surface.frame=CGRect(origin:.zero,size:resolution)
        live.surface.bounds=CGRect(origin:.zero,size:resolution)
        live.page.resize(resolution,1)
        continue
      }
      var box=camera.local(object.pictureRect)
      let full=box
      if object.kind == .capture {box.size.height=max(12,box.height-48*camera.zoom)}
      guard box.width>=1,box.height>=1,box.width<=4096,box.height<=4096,box.intersects(bounds) else {stopLive(id);continue}
      live.clip.frame=box
      if let layout {
        let sx=full.width/layout.area.width,sy=full.height/layout.area.height
        let frame=CGRect(x:-layout.area.minX*sx,y:-layout.area.minY*sy,width:layout.page.width*sx,height:layout.page.height*sy)
        guard frame.width<=32768 && frame.height<=32768 else {stopLive(id);continue}
        live.surface.frame=frame
        live.surface.bounds=CGRect(origin:.zero,size:layout.page)
      } else {
        live.surface.frame=CGRect(origin:.zero,size:box.size)
        live.surface.bounds=CGRect(origin:.zero,size:box.size)
      }
      live.page.resize(live.surface.bounds.size,window?.backingScaleFactor ?? 1)
    }
  }
}
