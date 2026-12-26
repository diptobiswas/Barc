// Install full playback support only for a document using media.
(() => {
  if (typeof __barcNative !== "function" || window.__barcMedia) return;
  const host = __barcNative, proto = HTMLMediaElement.prototype;
  // The headless MediaSession validates registrations but has no system
  // transport keys. Keep the pause handler local to its registering realm.
  const session = navigator.mediaSession;
  let pause = null;
  if (session && typeof session.setActionHandler === "function") {
    const register = session.setActionHandler;
    Object.defineProperty(session,"setActionHandler",{configurable:true,writable:true,value:function(action,handler) {
      const result=Reflect.apply(register,this,arguments);
      if (this===session && action==="pause") pause=typeof handler==="function"?handler:null;
      return result;
    }});
  }
  Object.defineProperty(window,"__barcPauseSession",{value:()=>{
    if (pause) {try {pause({action:"pause"})} catch {}}
  }});
  const pending = [];
  let loading = false;
  function load() {
    if (loading) return;
    loading = true;
    watch.disconnect();
    host('{"op":"media"}');
  }
  function scan() {
    if (!loading && (document.querySelector("video") || document.querySelector("audio"))) load();
  }
  const watch = new MutationObserver(scan);
  function ready() {
    scan();
    if (!loading) watch.observe(document,{subtree:true,childList:true});
  }
  Object.defineProperty(window,"__barcStartMedia",{value:()=>{
    for (const run of pending.splice(0)) run();
  }});
  for (const name of ["play","load","fastSeek"]) {
    proto[name] = function(...args) {
      load();
      if (name === "play") return new Promise((resolve,reject)=>{
        pending.push(()=>{try { resolve(this.play()) } catch (error) { reject(error) }});
      });
      pending.push(()=>this[name](...args));
    };
  }
  if (document.readyState==="loading") document.addEventListener("DOMContentLoaded",ready,{once:true});
  else ready();
})();
