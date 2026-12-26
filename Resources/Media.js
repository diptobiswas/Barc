// One bridge per document. Resource access stays in Blood's network stack.
// The player gets bytes and bounded control values. It never receives a site URL.
(() => {
  if (typeof __barcNative !== "function" || window.__barcMedia) return;
  const post = __barcNative, slots = new Map(), states = new WeakMap();
  const proto = HTMLMediaElement.prototype, video = HTMLVideoElement.prototype;
  const send = (s, op, fields = {}) => post(JSON.stringify({op, id:s.id, ...fields}));
  const fire = (s, type) => s.el.dispatchEvent(new Event(type));
  const fail = (name, message) => new DOMException(message, name);
  let serial = 0, watching = false, floating = null;
  async function metadata(s) {
    const id = s.id, session = navigator.mediaSession?.metadata;
    const title = session?.title || document.title, artist = session?.artist || "";
    send(s,"metadata",{title:String(title).slice(0,512),artist:String(artist).slice(0,512)});
    const image = session?.artwork?.[0]?.src || document.querySelector('meta[property="og:image"]')?.content;
    if (!image || image === s.art) return;
    try {
      const url = new URL(image,document.baseURI);
      if (!["http:","https:","data:"].includes(url.protocol)) return;
      s.art = image;
      const reply = await fetch(url.href,{signal:s.abort.signal});
      if (!reply.ok || !/^image\/(png|jpeg|webp)/i.test(reply.headers.get("content-type") || "")) return;
      const blob = await reply.blob();
      if (blob.size > 49152 || id !== s.id) return;
      const data = new Uint8Array(await blob.arrayBuffer());
      if (id === s.id) send(s,"art",{bytes:data.toBase64()});
    } catch (_) {}
  }
  const observer = new ResizeObserver(() => positions());
  function state(el) {
    let s = states.get(el);
    if (s) return s;
    s = {el, id:0, src:"", paused:true, ended:false, playing:false, time:0,
         width:0, height:0, duration:NaN, error:null, ready:0, network:0,
         waiting:[], seeking:false, connected:false, requested:false};
    states.set(el, s);
    el.addEventListener("volumechange", () => settings(s));
    return s;
  }
  function position(s) {
    const e = s.el;
    if (!s.id) return;
    if (e.isConnected) s.connected = true;
    if (s.connected && !e.isConnected) {
      release(s);
      return;
    }
    const r = e.getBoundingClientRect(), style = getComputedStyle(e);
    const shown = e.isConnected && style.display !== "none" && style.visibility !== "hidden"
      && style.opacity !== "0" && (e.tagName === "VIDEO" || e.controls);
    const box = [r.x,r.y,shown ? r.width : 0,shown ? r.height : 0];
    const key = box.join(",") + e.controls + style.objectFit;
    if (key === s.geometry) return;
    s.geometry = key;
    send(s,"box",{box, controls:e.controls, fit:style.objectFit});
  }
  function positions() {
    if (!slots.size) return;
    for (const s of slots.values()) position(s);
  }
  function settings(s) {
    if (!s.id) return;
    const e = s.el;
    send(s,"settings",{muted:e.muted, loop:e.loop, rate:e.playbackRate, volume:e.volume});
  }
  function settle(s, err) {
    for (const pair of s.waiting.splice(0)) err ? pair.reject(err) : pair.resolve();
  }
  function release(s) {
    if (s.id) {
      if (floating === s) floating = null;
      const err = fail("AbortError","The resource changed.");
      if (s.enter) { s.enter.reject(err); s.enter = null; }
      if (s.leave) { s.leave.resolve(); s.leave = null; }
      send(s,"drop");
      slots.delete(s.id);
      observer.unobserve(s.el);
      if (s.abort) s.abort.abort();
      settle(s,fail("AbortError","The resource changed."));
      s.id = 0;
    }
    Object.assign(s,{geometry:null,src:"",object:null,duration:NaN,time:0,width:0,height:0,
      playing:false,paused:true,ended:false,seeking:false,error:null,network:0,ready:0,requested:false});
  }
  function reject(s, code, message) {
    s.error = {code,message};
    s.paused = true;
    s.playing = false;
    s.requested = false;
    s.network = 3;
    settle(s,fail(code === 2 ? "NetworkError" : "NotSupportedError",message));
    fire(s,"error");
  }
  async function transfer(s) {
    const id = s.id;
    try {
      let raw = s.object;
      if (!raw) {
        const u = new URL(s.src, document.baseURI);
        if (!["http:","https:","blob:","data:"].includes(u.protocol)) throw Error("Invalid protocol");
        const reply = await fetch(u.href,{signal:s.abort.signal,
          credentials:s.el.crossOrigin === "use-credentials" ? "include" : "same-origin"});
        if (!reply.ok) throw Error("Media request failed");
        if (Number(reply.headers.get("content-length")) > 33554432) throw Error("Media too large");
        raw = await reply.blob();
      }
      if (id !== s.id) return;
      if (!raw.size || raw.size > 33554432) throw Error("Media outside supported size");
      const bytes = new Uint8Array(await raw.arrayBuffer());
      if (id !== s.id) return;
      send(s,"start",{length:bytes.length});
      for (let i=0; i<bytes.length; i+=49152) {
        send(s,"data",{bytes:bytes.subarray(i,i+49152).toBase64()});
      }
      fire(s,"progress");
      send(s,"finish");
    } catch (e) {
      if (id === s.id) reject(s,2,"Unable to read media.");
    }
  }
  function ensure(el, force=false) {
    const s = state(el);
    const raw = el.getAttribute("src") || el.querySelector("source[src]")?.getAttribute("src");
    const object = el.srcObject;
    let src = "";
    if (raw && !object) { try { src = new URL(raw,document.baseURI).href; } catch (_) {} }
    if (s.id && s.src === src && s.object === object && !force) {
      position(s); settings(s); return s;
    }
    if (s.id) release(s);
    if (!src && !object) return s;
    if (!force && el.preload === "none" && !el.autoplay) return s;
    s.id = ++serial;
    s.object = object;
    s.src = src;
    s.network = 2;
    s.abort = new AbortController();
    slots.set(s.id,s);
    send(s,"new",{video:el.tagName === "VIDEO"});
    observer.observe(el);
    position(s);
    settings(s);
    fire(s,"loadstart");
    transfer(s);
    return s;
  }
  function play() {
    let s = ensure(this);
    if (!s.id) s = ensure(this,true);
    if (!s.id || s.error) return Promise.reject(fail("NotSupportedError","No playable media source."));
    if (s.playing) return Promise.resolve();
    s.requested = true;
    settings(s);
    send(s,"play");
    return new Promise((resolve,reject) => s.waiting.push({resolve,reject}));
  }
  function pause() {
    const s = state(this);
    if (!s.id) return;
    s.requested = false;
    send(s,"pause");
    settle(s,fail("AbortError","Playback was paused."));
    if (!s.paused) {
      s.paused = true;
      s.playing = false;
      fire(s,"pause");
    }
  }
  function seek(time) {
    if (!Number.isFinite(+time)) throw new TypeError("Invalid media time");
    const s = ensure(this);
    s.time = Math.max(0,Math.min(s.duration || Infinity,+time));
    if (!s.id) return;
    s.ended = false;
    s.seeking = true;
    fire(s,"seeking");
    send(s,"seek",{time:s.time});
  }
  function response(id, kind, value) {
    const s = slots.get(id);
    if (!s) return;
    switch (kind) {
    case "error": reject(s,4,"Unsupported or invalid media."); break;
    case "blocked":
      s.requested = false;
      settle(s,fail("NotAllowedError","Interact with the page before playing sound.")); break;
    case "ready":
      s.duration = value.duration;
      s.width = value.width;
      s.height = value.height;
      s.network = 1;
      s.ready = 1;
      for (const t of ["durationchange","loadedmetadata"]) fire(s,t);
      s.ready = 4;
      for (const t of ["loadeddata","canplay","canplaythrough"]) fire(s,t);
      if (s.el.autoplay && !s.requested) play.call(s.el).catch(()=>{});
      break;
    case "volume":
      s.el.volume = value;
      s.el.muted = value === 0;
      break;
    case "entered":
      floating = s;
      s.window = Object.assign(new EventTarget(),{width:s.width,height:s.height});
      s.el.dispatchEvent(Object.assign(new Event("enterpictureinpicture"),{pictureInPictureWindow:s.window}));
      if (s.enter) { s.enter.resolve(s.window); s.enter = null; }
      break;
    case "left":
      if (floating === s) floating = null;
      s.el.dispatchEvent(new Event("leavepictureinpicture"));
      if (s.leave) { s.leave.resolve(); s.leave = null; }
      break;
    case "pipBlocked":
      if (s.enter) { s.enter.reject(fail("NotAllowedError","Picture in Picture requires interaction.")); s.enter=null; }
      break;
    case "play":
      metadata(s);
      s.ended = false;
      if (s.paused) { s.paused = false; fire(s,"play"); }
      if (!s.playing) { s.playing = true; fire(s,"playing"); }
      settle(s);
      break;
    case "pause":
      if (!s.paused) { s.paused = true; s.playing = false; fire(s,"pause"); }
      break;
    case "time":
      if (!s.seeking) { s.time = value; fire(s,"timeupdate"); }
      break;
    case "seeked":
      s.seeking = false;
      s.time = value;
      fire(s,"timeupdate");
      fire(s,"seeked");
      break;
    case "end":
      s.ended = true;
      s.playing = false;
      s.requested = false;
      s.time = s.duration;
      fire(s,"timeupdate");
      if (!s.paused) { s.paused = true; fire(s,"pause"); }
      fire(s,"ended");
      break;
    }
  }
  Object.defineProperty(window,"__barcMedia",{value:response});
  const prop = (obj,k,get,set) => Object.defineProperty(obj,k,{get,set,configurable:true,enumerable:true});
  for (const [key,field] of Object.entries({paused:"paused",ended:"ended",duration:"duration",
    currentSrc:"src",error:"error",networkState:"network",readyState:"ready",seeking:"seeking"})) {
    prop(proto,key,function(){return state(this)[field]});
  }
  for (const key of ["buffered","seekable","played"]) {
    prop(proto,key,function(){
      const s=state(this), end=key==="played" ? s.time : s.duration, length=end>0 ? 1 : 0;
      function at(i,v) { if (+i !== 0 || !length) throw fail("IndexSizeError","No range"); return v; }
      return {length,start(i){return at(i,0)},end(i){return at(i,end)}};
    });
  }
  prop(proto,"currentTime",function(){return state(this).time},seek);
  prop(video,"videoWidth",function(){return state(this).width});
  prop(video,"videoHeight",function(){return state(this).height});
  const rate=Object.getOwnPropertyDescriptor(proto,"playbackRate");
  prop(proto,"playbackRate",rate.get,function(v) {
    if (!(v>=0.25 && v<=4)) throw fail("NotSupportedError","Unsupported playback rate");
    rate.set.call(this,v);
    settings(state(this));
    this.dispatchEvent(new Event("ratechange"));
  });
  prop(document,"pictureInPictureEnabled",()=>true);
  prop(document,"pictureInPictureElement",()=>floating?.el || null);
  video.requestPictureInPicture = function() {
    const s = state(this);
    if (!s.width || !s.id) return Promise.reject(fail("InvalidStateError","No video loaded."));
    if (this.disablePictureInPicture) return Promise.reject(fail("InvalidStateError","Picture in Picture disabled."));
    if (floating === s) return Promise.resolve(s.window);
    if (s.enter) return s.enter.promise;
    const slot = {};
    slot.promise = new Promise((resolve,reject)=>Object.assign(slot,{resolve,reject}));
    s.enter = slot;
    send(s,"float");
    return slot.promise;
  };
  document.exitPictureInPicture = function() {
    if (!floating) return Promise.reject(fail("InvalidStateError","No floating video."));
    if (floating.leave) return floating.leave.promise;
    const slot = {};
    slot.promise = new Promise((resolve,reject)=>Object.assign(slot,{resolve,reject}));
    floating.leave = slot;
    send(floating,"dock");
    return slot.promise;
  };
  proto.play=play;
  proto.pause=pause;
  proto.load=function(){ensure(this,true)};
  proto.fastSeek=seek;
  proto.canPlayType=function(t) {
    return /^(video\/(mp4|quicktime)|audio\/(mp4|mpeg|wav|x-wav|x-m4a))(\s*;|$)/i.test(String(t)) ? "maybe" : "";
  };
  function scan(node) {
    if (node.nodeType!==1 && node.nodeType!==9) return;
    if (node instanceof HTMLMediaElement) ensure(node);
    if (node.tagName==="SOURCE" && node.parentNode instanceof HTMLMediaElement) ensure(node.parentNode);
    if (node.tagName==="VIDEO" || node.tagName==="AUDIO" || !node.firstElementChild) return;
    for (const el of node.querySelectorAll("video,audio")) ensure(el);
  }
  function start() {
    if (watching) return;
    watching=true;
    scan(document);
    new MutationObserver(rows=>{
      let moved=false;
      for (const row of rows) {
        if (row.type==="attributes") {
          if (row.target instanceof HTMLMediaElement || row.target.tagName==="SOURCE") scan(row.target);
        } else {
          for (const n of row.addedNodes) scan(n);
          if (row.target instanceof HTMLMediaElement) ensure(row.target);
        }
        moved=true;
      }
      if (moved) positions();
    }).observe(document,{subtree:true,childList:true,attributes:true,attributeFilter:["src","controls","loop","autoplay","preload"]});
    addEventListener("scroll",positions,true);
    addEventListener("resize",positions);
    addEventListener("pagehide",()=>{for (const s of slots.values()) release(s)});
    addEventListener("pageshow",()=>scan(document));
  }
  if (document.readyState==="loading") document.addEventListener("DOMContentLoaded",start,{once:true});
  else start();
  window.__barcStartMedia?.();
})();
