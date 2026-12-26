// A page can influence layout, never the controls or the screenshot.
// Run once per document in the private capture world.
(() => {
  globalThis.__barcCapture = (x,y) => {
    let root=document;
    let rows=[];
    for (let level=0;root && level<16;level++) {
      const local=[];
      for (const el of root.elementsFromPoint(x,y)) {
        if (level && el.getRootNode()!==root) continue;
        const r=el.getBoundingClientRect();
        local.push({el,row:{tag:el.tagName,
          rect:[r.left,r.top,r.width,r.height],
          inline:getComputedStyle(el).display==='inline', shadow:level>0}});
        if (local.length>=96) break;
      }
      rows=local.map(hit=>hit.row).concat(rows).slice(0,96);
      root=local.length ? local[0].el.shadowRoot : null;
    }
    return {width:innerWidth,height:innerHeight,rows};
  };
})();
