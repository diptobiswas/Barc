// Evaluated in a document-specific isolated world. The page supplies
// layout. The browser draws the affordances and consumes the gestures.
(() => {
  const box = node => {
    const r = node.getBoundingClientRect();
    return [r.left, r.top, r.width, r.height];
  };
  const token = s => !!s && /^[a-zA-Z_][\w-]{0,63}$/.test(s) && !/[0-9]{6}/.test(s);
  const tag = n => token(n.localName) ? n.localName : '*';
  const names = n => {
    const result = [];
    if (token(n.id)) result.push('#'+n.id);
    for (const name of ['data-testid','role','aria-label']) {
      const v = n.getAttribute(name);
      if (v && /^[a-zA-Z0-9 _.-]{1,80}$/.test(v)) result.push('['+name+'="'+v+'"]');
    }
    const classes = Array.from(n.classList || []).filter(token).slice(0,3);
    for (const c of classes) result.push('.'+c);
    if (classes.length>1) result.push('.'+classes.join('.'));
    if (token(n.localName)) result.push(n.localName);
    return result;
  };
  function exact(n) {
    let sel = '';
    for (let step=0;step<24 && n && n!==document.body;step++, n=n.parentElement) {
      let at=1;
      for (let sib=n.previousElementSibling;sib;sib=sib.previousElementSibling) at++;
      sel=tag(n)+':nth-child('+at+')'+(sel?' > '+sel:'');
      if (document.querySelectorAll(sel).length===1) break;
    }
    return sel;
  }
  window.__barcZap = (x,y,freeze) => {
    const n=document.elementFromPoint(x,y);
    if (!n || !n.parentElement || n===document.body || n===document.documentElement) return null;
    const rect=box(n);
    if (!freeze) return {rect};
    const hits=new Map();
    const consider=selector=>{
      if (!selector || selector.length>1024) return;
      const list=document.querySelectorAll(selector);
      const count=list.length;
      if (!count || count>100 || hits.has(count)) return;
      const items=Array.from(list);
      if (items.indexOf(n)<0 || items.some(m=>m!==n && (n.contains(m)||m.contains(n)))) return;
      hits.set(count,{selector,count,boxes:items.map(box)});
    };
    const parts=names(n);
    for (const term of parts) consider(term);
    if (!hits.has(1)) consider(exact(n));
    for (let i=0,p=n.parentElement;i<4 && p && p!==document.body;i++,p=p.parentElement) {
      for (const from of names(p).slice(0,4)) {
        for (const to of parts.slice(0,5)) consider(from+(i===0?' > ':' ')+to);
      }
    }
    return {rect,groups:[...hits.values()].sort((a,b)=>a.count-b.count)};
  };
})();
