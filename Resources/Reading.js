// Extract in an isolated world. No temporary nodes, ranges or scroll changes
// on the source page. Serialize only the supported elements and attributes.
(full => {
  const root = document.body
  if (!root) return null
  const skip = 'nav, footer, form, aside, dialog, .ad, .ads, .advert, .advertisement, .sidebar, .comments, .related-posts, .share, .social, .newsletter, .subscribe, .promo, [hidden], [aria-hidden="true"], [inert], [role="navigation"], [role="banner"], [role="contentinfo"]'
  const junk = new Set('SCRIPT STYLE LINK META BASE NOSCRIPT TEMPLATE IFRAME OBJECT EMBED CANVAS FORM INPUT SELECT TEXTAREA BUTTON AUDIO VIDEO SOURCE SVG MATH'.split(' '))
  const visible = node => {
    if (node.closest(skip)) return false
    if (node.checkVisibility && !node.checkVisibility({visibilityProperty:true})) return false
    return true
  }
  const blocks = 'article, main, [role="main"], [itemprop="articleBody"], .post-content, .entry-content, .article-body, .story-body'
  const bySection = new Map(), byParent = new Map()
  const add = (map, item, n) => map.set(item, (map.get(item) || 0) + n)
  const paragraphs = root.getElementsByTagName('p')
  for (let i=0; i<Math.min(paragraphs.length,5000); ++i) {
    const p = paragraphs[i]
    if (!visible(p)) continue
    const n = (p.querySelector('script,style') ? p.innerText : p.textContent).trim().length
    for (let owner=p.parentElement; owner; owner=owner.parentElement) {
      if (owner.matches(blocks)) add(bySection,owner,Math.min(600,n))
    }
    if (p.parentElement?.matches('div,section')) add(byParent,p.parentElement,n)
  }
  let chosen = root, score = 0
  const pick = map => {
    for (const [node,n] of map) if (n>score) {score=n;chosen=node}
  }
  pick(bySection)
  if (score<400) pick(byParent)
  if (!full) return score

  const meta = key => document.querySelector('meta[name="'+key+'"],meta[property="'+key+'"]')?.content || ''
  const title = (meta('og:title') || document.querySelector('h1')?.innerText || document.title || location.hostname).trim().slice(0,1500)
  const byline = (meta('author') || meta('article:author')).trim().slice(0,1500)
  const site = location.hostname.replace(/^www\./,'')
  const keep = new Set('P H1 H2 H3 H4 H5 H6 UL OL LI DL DT DD BLOCKQUOTE PRE CODE KBD EM STRONG B I U S SMALL SUB SUP MARK A BR HR IMG FIGURE FIGCAPTION TABLE TBODY THEAD TFOOT TR TD TH CAPTION'.split(' '))
  const escape = text => text.replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/"/g,'&quot;')
  const words = text => text.replace(/\s+/g,' ').trim().toLowerCase()
  let dropped=false, total=0, nodes=0
  const emit = (node,depth) => {
    if (depth>96 || ++nodes>60000 || total>4000000) return ''
    if (node.nodeType===3) {
      const part = escape(node.nodeValue.slice(0,4000000-total))
      total += part.length
      return part
    }
    if (node.nodeType!==1 || node.namespaceURI!=='http://www.w3.org/1999/xhtml') return ''
    const tag = node.tagName
    if (junk.has(tag) || node.matches(skip)) return ''
    const style = getComputedStyle(node)
    if (style.display==='none' || style.visibility==='hidden') return ''
    if (!dropped && (tag==='H1'||tag==='H2') && words(node.textContent)===words(title)) {
      dropped=true
      return ''
    }
    if (tag==='IMG') {
      const url = node.currentSrc || node.src
      const web = /^https?:\/\//i.test(url) && url.length<=16384
      const embedded = url.length<=524288 && /^data:image\/(?:png|gif|jpe?g|webp);base64,[a-z0-9+\/=]+$/i.test(url)
      if (!web && !embedded) return ''
      total+=url.length
      return '<img referrerpolicy="no-referrer" alt="'+escape(node.alt.slice(0,2048))+'" src="'+escape(url)+'">'
    }
    if (tag==='BR') return '<br>'
    if (tag==='HR') return '<hr>'
    const parts=[]
    for (let c=node.firstChild;c && total<=4000000 && nodes<=60000;c=c.nextSibling) parts.push(emit(c,depth+1))
    const body=parts.join('')
    if (!keep.has(tag)) return body
    const name = tag.toLowerCase()
    let attrs = ''
    if (tag==='A' && node.href.length<=16384 && /^https?:\/\//i.test(node.href)) {
      attrs=' rel="noreferrer" target="_blank" href="'+escape(node.href)+'"'
      total+=attrs.length
    }
    return '<'+name+attrs+'>'+body+'</'+name+'>'
  }
  const html=emit(chosen,0)
  return {title,byline,site,html,score}
})
