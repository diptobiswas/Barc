// Installed only in Barc's editing world. The host keeps the current marked
// text and caret geometry. Field contents never form part of the geometry reply.
(() => {
  if (globalThis.__barcInput) return true
  let pending = null
  const current = () => {
    let n = document.activeElement
    while (n && n.shadowRoot && n.shadowRoot.activeElement) n = n.shadowRoot.activeElement
    return n
  }
  const control = n => !!n && /^(INPUT|TEXTAREA)$/.test(n.tagName) && typeof n.selectionStart === 'number'
  const secret = n => n && n.tagName === 'INPUT' && n.type === 'password'
  const editable = n => n && ((control(n) && !n.readOnly && !n.disabled) || n.isContentEditable)
  const composition = (n, type, data) => n.dispatchEvent(new CompositionEvent(
    type, { bubbles:true, composed:true, cancelable:type==='compositionstart', data }))
  const notify = (n, type, data) => n.dispatchEvent(new InputEvent(
    type,{bubbles:true, composed:true, cancelable:type==='beforeinput', inputType:'insertCompositionText', isComposing:true, data}))
  const valid = p => p && p.n.isConnected && (p.field
    ? p.n.value.length === p.size && p.n.value.slice(p.start,p.start+p.text.length) === p.text
    : p.node.isConnected && p.node.data === p.text)
  function rollback(p) {
    if (!valid(p)) return false
    if (p.field) {
      p.n.setRangeText(p.old,p.start,p.start+p.text.length,'select')
    } else {
      const range = document.createRange()
      range.selectNode(p.node)
      range.deleteContents()
      if (p.old.childNodes.length) {
        const first = p.old.firstChild, last = p.old.lastChild
        range.insertNode(p.old)
        range.setStartBefore(first)
        range.setEndAfter(last)
      }
      const sel=getSelection()
      sel.removeAllRanges()
      sel.addRange(range)
    }
    return true
  }
  function finish(text, cancel) {
    const p = pending
    pending = null
    if (!p) return false
    const ok = rollback(p)
    if (ok && !cancel && current()===p.n && editable(p.n)) {
      document.execCommand('insertText',false,text)
    }
    composition(p.n,'compositionend',ok && !cancel ? text:'')
    return ok
  }
  function begin(n,a,b) {
    if (!editable(n) || !composition(n,'compositionstart','') || current()!==n) return null
    if (control(n)) {
      const start=a<0?n.selectionStart:Math.min(a,n.value.length)
      const end=a<0?n.selectionEnd:Math.max(start,Math.min(b,n.value.length))
      const old=n.value.slice(start,end)
      return {n,field:true,old,text:old,start,size:n.value.length}
    }
    const s=getSelection()
    if (s.rangeCount!==1) return null
    const range=s.getRangeAt(0)
    if (!n.contains(range.commonAncestorContainer)) return null
    const old=range.extractContents(),node=document.createTextNode('')
    range.insertNode(node)
    return {n,field:false,old,node,text:''}
  }
  function mark(n,text,from,to,a,b) {
    if (!text.length) return finish('',true)
    if (pending && n!==pending.n) finish('',true)
    const p=pending || begin(n,a,b)
    if (!p) return false
    pending=p
    composition(n,'compositionupdate',text)
    if (!notify(n,'beforeinput',text) || !valid(p) || current()!==n) {finish('',true);return false}
    from=Math.max(0,Math.min(text.length,from))
    to=Math.max(from,Math.min(text.length,to))
    if (p.field) {
      n.setRangeText(text,p.start,p.start+p.text.length,'end')
      p.size=n.value.length
      n.setSelectionRange(p.start+from,p.start+to)
    } else {
      p.node.data=text
      const range=document.createRange()
      range.setStart(p.node,from)
      range.setEnd(p.node,to)
      const s=getSelection()
      s.removeAllRanges()
      s.addRange(range)
    }
    p.text=text
    notify(n,'input',text)
    return true
  }
  function geometry(n) {
    if (!editable(n)) return null
    let x=0,y=0,h=0,start=0,end=0
    if (control(n)) {
      const bounds=n.getBoundingClientRect(),css=getComputedStyle(n)
      start=n.selectionStart
      end=n.selectionEnd
      const offset=n.selectionDirection==='backward'?start:end
      const rows=n.value.slice(0,offset).split('\n')
      const line=rows.pop()
      h=parseFloat(css.lineHeight) || (parseFloat(css.fontSize)||13)*1.2
      const ctx=document.createElement('canvas').getContext('2d')
      if (ctx) ctx.font=css.font || css.fontSize+' '+css.fontFamily
      const width=ctx?ctx.measureText(secret(n)?'•'.repeat(line.length):line).width:0
      x=bounds.left+(parseFloat(css.paddingLeft)||0)+(parseFloat(css.borderLeftWidth)||0)+width-n.scrollLeft
      x=Math.max(bounds.left,Math.min(x,bounds.right))
      y=n.tagName==='INPUT'?bounds.top+(bounds.height-h)/2:bounds.top+(parseFloat(css.paddingTop)||0)+rows.length*h-n.scrollTop
    } else {
      const s=getSelection()
      if (!s.rangeCount) return null
      const r=s.getRangeAt(0),rect=r.getBoundingClientRect()
      const bounds=rect && rect.height?rect:n.getBoundingClientRect()
      x=bounds.left
      y=bounds.top
      h=bounds.height || 16
      start=r.startOffset
      end=r.endOffset
    }
    return [x,y,h,start,end,pending && pending.field?pending.start:-1]
  }
  document.addEventListener('focusout',e=>{if(pending && e.target===pending.n)finish('',true)},true)
  globalThis.__barcInput = (op, text='', x=0, y=0, a=-1, b=-1) => {
    const n=current()
    if (!n) return null
    if (op==='mark') return mark(n,text,x,y,a,b)?geometry(n):null
    if (op==='cancel') return finish('',true)
    if (op==='complete') return finish(text,false)
    if (op==='commit') {
      if (pending) return finish(text,false)
      if (!editable(n)) return false
      if (a>=0 && control(n)) n.setSelectionRange(a,b)
      return document.execCommand('insertText',false,text)
    }
    if (op==='geometry') return geometry(n)
    if (op==='select') {
      if (control(n)) n.select()
      else getSelection().selectAllChildren(n.isContentEditable?n:document.body)
      return true
    }
    if (op==='copy' || op==='cut') {
      if (secret(n)) return ''
      const selected=control(n)?n.value.slice(n.selectionStart,n.selectionEnd):String(getSelection())
      if (selected.length>4*1024*1024) return ''
      if (selected && op==='cut' && editable(n)) document.execCommand('delete',false,null)
      return selected
    }
    if (op==='undo' || op==='redo') return document.execCommand(op,false,null)
    return false
  }
  return true
})()
