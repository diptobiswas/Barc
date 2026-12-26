// DevTools element references live only in this isolated document realm.
(() => {
  if (globalThis.__barcInspect) return true
  const nodes = new Map(), ids = new WeakMap(), undo = []
  let current, sequence = 0
  const tag = n => n.localName || String(n.nodeName).toLowerCase()
  const label = n => {
    let value = tag(n)
    if (n.id) value += '#' + n.id
    if (typeof n.className === 'string' && n.className)
      value += '.' + n.className.trim().split(/\s+/).join('.')
    return value.slice(0,180)
  }
  const frame = n => {
    const r=n.getBoundingClientRect()
    return [r.left,r.top,r.width,r.height]
  }
  function row(n) {
    if (!ids.has(n)) ids.set(n, ++sequence)
    const id=ids.get(n)
    nodes.set(id,n)
    let depth=0
    for (let e=n.parentElement;e && depth<64;e=e.parentElement) depth++
    return {id,depth,tag:label(n)}
  }
  function detail(n) {
    const computed=getComputedStyle(n)
    const attributes=Array.from(n.attributes).slice(0,24)
      .filter(a=>!/^(value|srcdoc|nonce|on\w+)$/i.test(a.name))
      .map(a=>a.name+'="'+a.value.slice(0,220)+'"')
    const styles=['display','position','box-sizing','width','height','color','background-color',
      'font-family','font-size','font-weight','line-height','margin','padding','border','opacity','z-index',
      'overflow','visibility','transform'].map(key=>[key,computed.getPropertyValue(key).slice(0,260)])
    const text=/^(textarea|input|script|style|select)$/.test(tag(n))||n.isContentEditable
      ? '' : Array.from(n.childNodes).filter(x=>x.nodeType===3).map(x=>x.data.trim().slice(0,150)).slice(0,6).join(' ')
    return {...row(n),attributes,styles,rect:frame(n),text,inline:(n.getAttribute('style')||'').slice(0,8192)}
  }
  globalThis.__barcInspect = (op,key,x,y) => {
    if (op==='hover') {
      const n=document.elementFromPoint(x,y)
      return n?{tag:label(n),rect:frame(n)}:null
    }
    let selected=current
    if (op==='pick') selected=document.elementFromPoint(x,y)
    if (op==='select') selected=nodes.get(x)
    if (op==='search') {
      try { selected=document.querySelector(key) } catch { return {error:'Invalid selector'} }
    }
    if (op==='style') {
      if (!current || !current.isConnected || ids.get(current)!==x) return {error:'Select the element again'}
      const previous=current.getAttribute('style')
      current.setAttribute('style',key)
      undo.push({n:current,previous,now:current.getAttribute('style')})
      if (undo.length>30) undo.shift()
    }
    if (op==='undo') {
      const item=undo.at(-1)
      if (!item || !item.n.isConnected || item.n.getAttribute('style')!==item.now)
        return {error:'Element changed since this edit'}
      undo.pop()
      if (item.previous===null) item.n.removeAttribute('style')
      else item.n.setAttribute('style',item.previous)
      selected=item.n
    }
    if ((!selected || !selected.isConnected) && op!=='tree') return {error:'No matching element'}
    current=selected?.isConnected?selected:(document.body || document.documentElement)
    if (!current) return {error:'Waiting for the document'}
    const rows=[]
    nodes.clear()
    const root=document.documentElement
    if (root) {
      const walk=document.createTreeWalker(root,NodeFilter.SHOW_ELEMENT)
      let n=walk.currentNode
      while (n && rows.length<512) { rows.push(row(n)); n=walk.nextNode() }
      if (!nodes.has(ids.get(current))) rows.push(row(current))
    }
    return {rows,selected:detail(current),count:document.getElementsByTagName('*').length,undo:undo.length}
  }
  return true
})()
