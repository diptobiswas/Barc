import AppKit

extension Checks {
  func exerciseInput() async {
    guard let view=p.surface else {check(false,"Input host");return}
    let none=NSRange(location:NSNotFound,length:0)
    func select(_ start:Int,_ length:Int=0)->NSRange {NSRange(location:start,length:length)}
    func read(_ source:String) async->String {
      await eval(p,source) as? String ?? "#unreadable"
    }
    func field() async->String {await read("testField.value")}
    func flush() async {
      await withCheckedContinuation { k in p.editing.perform("geometry") {_ in k.resume()} }
    }
    func mark(_ text:String,_ s:NSRange,_ r:NSRange?=nil) {
      view.setMarkedText(NSAttributedString(string:text),selectedRange:s,replacementRange:r ?? none)
    }
    let setup="""
      document.body.innerHTML='<input id=f value="😀 abc"><textarea id=g>second</textarea>'+
        '<input id=h type=password value="private fixture"><div id=i contenteditable=true><b>block</b> test</div>';
      window.testField=document.querySelector('#f');
      window.logs=[];
      for(let ev of ['compositionstart','compositionupdate','compositionend','beforeinput','input'])
        document.addEventListener(ev,e=>logs.push([e.type,e.data,e.inputType,e.isComposing]));
      testField.focus();testField.setSelectionRange(3,6);
      true
      """
    check(await eval(p,setup) as? Bool==true,"Editing fixture and ranges")
    mark("し",select(1))
    mark("しん",select(0,2))
    view.insertText("新",replacementRange:none)
    await flush()
    check(await field()=="😀 新" && !view.hasMarkedText(),"First use preserves composition order and UTF-16 indices")
    check(await eval(p,"typeof __barcInput==='undefined' && logs.filter(e=>e[0]==='compositionstart').length===1 && logs.filter(e=>e[0]==='input' && e[3]).length===2 && logs.at(-1)[1]==='新'") as? Bool==true,
      "Isolated editing sends one composition with two provisional values")
    view.undo(nil)
    check(await field()=="😀 abc","Undo restores whole replacement in one step")
    view.redo(nil)
    check(await field()=="😀 新","Redo commits replacement exactly once")
    mark("한국",select(1,1),select(3,1))
    await flush()
    var actual=NSRange()
    let sample=view.attributedSubstring(forProposedRange:select(0,5),actualRange:&actual)
    check(await field()=="😀 한국" && sample?.string=="한국" && actual==select(3,2) &&
      view.markedRange()==select(3,2) && view.selectedRange()==select(4,1),
      "Native marked and selected ranges match provisional Korean text")
    let rect=view.firstRect(forCharacterRange:select(4,1),actualRange:&actual)
    check(rect.height>5 && view.characterIndex(for:rect.origin)==4 && actual==select(4,1),
      "Candidate rect returns screen coordinates for the active selection")
    key(p,"\u{1b}",53)
    check(await field()=="😀 新" && !view.hasMarkedText(),"Escape rolls back only the provisional replacement")
    mark("你好",select(2),select(3,1))
    view.unmarkText()
    check(await field()=="😀 你好","Unmark accepts the current candidate")
    view.insertText("𝄞",replacementRange:select(0,2))
    check(await field()=="𝄞 你好","Explicit replacement preserves supplementary characters")
    let board=NSPasteboard.withUniqueName()
    defer {board.releaseGlobally()}
    func transfer(_ cut:Bool=false) async->String {
      await withCheckedContinuation { done in view.transfer(to:board,cut:cut) {done.resume()} }
      return board.string(forType:.string) ?? ""
    }
    view.selectAll(nil)
    check(await transfer()=="𝄞 你好","Select All and Copy use the control selection")
    check(await transfer(true)=="𝄞 你好","Cut transfers the selected text")
    check(await field()=="","Cut deletes the real selection")
    view.undo(nil)
    check(await field()=="𝄞 你好","Cut leaves an undoable edit")
    _=await eval(p,"document.querySelector('#h').focus()")
    view.selectAll(nil)
    board.clearContents()
    board.setString("protected",forType:.string)
    check(await transfer(true)=="protected","Password control cannot write to the clipboard")
    check(await eval(p,"document.activeElement.value==='private fixture'") as? Bool==true,"Password Cut preserves the field")
    _=await eval(p,"testField.focus();testField.select()")
    mark("仮",select(1))
    _=await eval(p,"document.querySelector('#g').focus()")
    view.insertText("確定",replacementRange:none)
    check(await eval(p,"testField.value==='𝄞 你好' && document.activeElement.value==='second'") as? Bool==true,
      "A focus change rolls back preedit and cannot transfer a late commit")
    view.selectAll(nil)
    view.insertText("A\nB",replacementRange:none)
    check(await read("document.activeElement.value")=="A\nB","Direct insertion follows selection in the textarea")
    _=await eval(p,"document.querySelector('#i').focus()")
    view.selectAll(nil)
    mark("É",select(1))
    check(await read("document.activeElement.textContent")=="É","Contenteditable shows preedit")
    view.cancelComposition()
    check(await read("document.activeElement.innerHTML")=="<b>block</b> test","Cancelling restores rich text nodes")
    view.selectAll(nil)
    mark("न",select(1))
    view.insertText("नमस्ते",replacementRange:none)
    check(await read("document.activeElement.textContent")=="नमस्ते","Contenteditable accepts a composed word")
    _=await eval(p,"testField.focus();testField.select();testField.addEventListener('beforeinput',e=>{if(e.isComposing)e.preventDefault()},{once:true})")
    mark("文",select(1))
    await flush()
    check(await field()=="𝄞 你好" && !view.hasMarkedText(),"Cancelled beforeinput leaves no marked range")
    _=await eval(p,"testField.select();testField.onkeydown=e=>e.preventDefault()")
    key(p,"a",0)
    check(await field()=="𝄞 你好","Page keyboard cancellation still applies to ordinary text")
    _=await eval(p,"testField.onkeydown=null;testField.select()")
    key(p,"a",0)
    check(await field()=="a","Ordinary keystrokes still follow the engine event path")
    mark("東京",select(2))
    await flush()
    let revision=p.documentRevision,context=p.media.context
    p.command("reload")
    check(!view.hasMarkedText() && p.documentRevision != revision,"Navigation invalidates marked state before the next paint")
    await until("Reload completed after composition") {self.p.media.context != 0 && self.p.media.context != context && !self.p.loading}
    _=await eval(p,setup)
    view.insertText("late commit",replacementRange:none)
    check(await field()=="😀 abc","A delayed native commit cannot write into a new document")
  }
}
