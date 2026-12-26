// Read current text without rewriting DOM nodes, then select one range.
// Only the ordinal and match count leave the page.
((query, step, previous, useSelection) => {
  const selection = getSelection();
  function clear() {
    selection?.removeAllRanges();
    const field=document.activeElement;
    if (field && typeof field.setSelectionRange==="function" && field.selectionEnd!=null) {
      field.setSelectionRange(field.selectionEnd,field.selectionEnd);
    }
  }
  if (!query) { clear(); return [0,0]; }
  if (!document.body) return [0,0];
  const re=new RegExp(query.replace(/[.*+?^{}$()|[\]\\]/g,"\\$&"),"giu");
  const tree=document.createTreeWalker(document.body,5);
  const omit="script,style,noscript,template,select,option,[hidden],datalist";
  const old=useSelection && selection?.rangeCount ? selection.getRangeAt(0) : null;
  const hits=[];
  let selected=-1, node, run="", parts=[], parent=null;
  function visible(el) {
    if (!el || el.closest(omit) || !el.getClientRects().length) return false;
    const style=getComputedStyle(el);
    return !/^(hidden|collapse)$/.test(style.visibility) && style.display!=="none";
  }
  function flush() {
    if (run.length>=query.length) {
      let from=0, m;
      re.lastIndex=0;
      while ((m=re.exec(run)) && hits.length<100000) {
        while (from+1<parts.length && parts[from+1].start<=m.index) from++;
        let through=from;
        const end=m.index+m[0].length;
        while (through+1<parts.length && parts[through+1].start<end) through++;
        const a=parts[from], b=parts[through];
        const left=m.index-a.start, right=end-b.start;
        if (!visible(a.el) || (b!==a && !visible(b.el))) continue;
        if (a.field) {
          if (useSelection && a.el===document.activeElement && a.el.selectionStart===left &&
              a.el.selectionEnd===right) selected=hits.length;
        } else if (old && ((old.startContainer===a.node && old.startOffset===left) ||
            (old.startContainer===a.el && left===0 && old.startOffset===0))) selected=hits.length;
        hits.push({a,b,left,right});
      }
    }
    run=""; parts=[];
  }
  while ((node=tree.nextNode()) && hits.length<100000) {
    if (node.nodeType===1) {
      if (/^(INPUT|TEXTAREA)$/.test(node.tagName)) {
        flush();
        if (!/^(password|file|hidden|color|checkbox|radio|button|submit|image)$/i.test(node.type)) {
          run=node.value||"";
          parts=[{field:true,el:node,start:0}];
          flush();
        }
        parent=null;
      } else if (/^(BR|HR|IMG|IFRAME)$/.test(node.tagName)) { flush(); parent=null; }
      continue;
    }
    const el=node.parentElement;
    if (!node.data || !el || el.closest("textarea,"+omit)) continue;
    const block=el.closest("p,div,li,h1,h2,h3,h4,h5,h6,header,footer,main,section,article,nav,aside,td,th,tr,pre,blockquote,body");
    if (block!==parent) { flush(); parent=block; }
    parts.push({node,el,start:run.length});
    run+=node.data;
  }
  flush();
  if (!hits.length) { clear(); return [0,0]; }
  const index=selected>=0 ? selected :
    (previous>0 ? (previous-1+step+hits.length)%hits.length : (step<0 ? hits.length-1 : 0));
  const hit=hits[index];
  clear();
  if (hit.a.field) {
    hit.a.el.focus({preventScroll:true});
    try { hit.a.el.setSelectionRange(hit.left,hit.right); } catch {}
  } else {
    const r=document.createRange();
    r.setStart(hit.a.node,hit.left); r.setEnd(hit.b.node,hit.right);
    selection?.addRange(r);
  }
  const rect=hit.a.el.getBoundingClientRect();
  if (rect.top<42 || rect.bottom>innerHeight) hit.a.el.scrollIntoView({block:"center"});
  return [index+1,hits.length];
})
