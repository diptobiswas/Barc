import AppKit
import SwiftUI

extension Store {
  func boardDisk(_ profile:Int)->BoardDisk {BoardDisk(root:root,profile:profile,temporary:isPrivate || localFiles)}
  var easelDisk:BoardDisk {boardDisk(state.space.profile)}
  func board(_ tab:Tab?)->BoardSession? {
    guard let tab,tab.kind=="easel",let id=Easel.identifier(tab.url),tab.ownerProfile==state.profile(tab) else {return nil}
    return try? family.boards.open(id,on:boardDisk(state.profile(tab)))
  }
  func openEasel(_ held:BoardSession) {
    guard held.disk==easelDisk,!held.deleted else {return}
    if boardPeek != nil {closeBoardPeek()}
    if pane != .none {dismiss()}
    if peek != nil {closePeek()}
    send("easel",0,held.board.address,held.board.name)
  }
  func routeEasel(_ value:String)->Bool? {
    if value.isEmpty {
      do {
        let held=try family.boards.create(Easel(),on:easelDisk)
        return send("easel",0,held.board.address,held.board.name)
      } catch {notice=error.localizedDescription;return false}
    }
    guard let key=Easel.identifier(value),let session=try? family.boards.open(key,on:easelDisk),
          value==session.board.address else {notice="This Easel is unavailable in this profile.";return false}
    if let tab=state.visible.first(where:{$0.kind=="easel" && $0.url==value && $0.ownerProfile==state.space.profile}) {
      return send("choose",tab.id)
    }
    return nil
  }
  func migrateEasels() {
    guard !isPrivate,!localFiles,file != nil else {return}
    for tab in state.tabs where tab.kind=="easel" && tab.url.isEmpty {
      let storage=boardDisk(state.profile(tab))
      do {
        var board=Easel(title:tab.name=="Untitled Easel" ? "":tab.name)
        let old=tab.body.isEmpty ? []:try JSONDecoder().decode([Card].self,from:Data(tab.body.utf8))
        for entry in old {
          let point=CGPoint(x:entry.x,y:entry.y+110)
          if let captured=entry.attachment {
            board.items.append(.pasted(captured,in:tab.space,at:point))
          } else {
            var item=BoardObject(id:entry.id,kind:.text,frame:CGRect(origin:point,size:CGSize(width:212,height:32)),text:entry.text,fixed:true)
            item.fit()
            board.items.append(item)
          }
        }
        _=try family.boards.create(board,on:storage)
        guard try storage.read(board.id).0.board==board else {throw BoardDisk.Problem.broken}
        send("linkEasel",tab.id,board.address,board.name,storage.profile)
      } catch {notice="Kept the original Easel. "+error.localizedDescription}
    }
  }
}
