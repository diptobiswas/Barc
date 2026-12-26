"""Verify the fork's window policy and palette lifetime at the pipe boundary."""
import http.server
import queue
import shutil
import tempfile
import threading
from pathlib import Path
from compare import OUT
from engine_probe import Pipe
from damage import Handler


def check(pipe,port):
    visits=[]
    created=[]
    receive=pipe.receive
    def observe(*args,**kwargs):
        r=receive(*args,**kwargs)
        if r.get("method")=="Page.barcPopup":
            visits.append(r["params"])
        if r.get("method")=="Target.targetCreated":
            created.append(r["params"]["targetInfo"])
        return r
    pipe.receive=observe
    def drain():
        for _ in range(200):
            try: observe(timeout=.12)
            except queue.Empty: return
        raise AssertionError("The page did not settle")
    def read(js,gesture=False):
        result=pipe.call("Runtime.evaluate",dict(expression=js,userGesture=gesture,returnByValue=True))
        assert "exceptionDetails" not in result, result
        return result["result"].get("value")
    def colors(css):
        pipe.call("Page.barcTheme",dict(css=css))
    base=f"http://127.0.0.1:{port}"
    pipe.call("Target.setDiscoverTargets",dict(discover=True))
    parent=pipe.call("Target.createTarget",dict(url="about:blank"))["targetId"]
    pipe.session=pipe.call("Target.attachToTarget",dict(targetId=parent,flatten=True))["sessionId"]
    pipe.call("Page.enable")
    pipe.call("Runtime.enable")
    colors(":root { --arc-palette-title: #101010FF; }")
    pipe.call("Page.navigate",dict(url=base+"/source"))
    drain()
    assert read("location.href")==base+"/source"
    assert read("var f=document.createElement('iframe');f.srcdoc='<article>Frame</article>';document.body.appendChild(f);true")
    drain()
    read("function style(w){return w.getComputedStyle(w.document.documentElement).getPropertyValue('--arc-palette-title').trim()}")
    assert read("[style(window),style(f.contentWindow)]")==["#101010FF"]*2
    assert read("document.adoptedStyleSheets.length")==0
    read("var sheet=new CSSStyleSheet();sheet.replaceSync(':root{--site: yes}');document.adoptedStyleSheets=[sheet];void 0")
    assert read("!!window.open('/blocked')") is False
    assert read("var k=window.open('/child','tool');[!!k,!!window.open('/held')]",True)==[True,False]
    drain()
    assert [e["blocked"] for e in visits]==[True,False,True],visits
    assert [e["url"] for e in visits]==[base+s for s in ["/blocked","/child","/held"]]
    assert len(created)==2 and created[-1]["openerId"]==parent
    assert read("[style(window),style(k)]")==["#101010FF",""]
    assert read("window.open('/reused','tool')===k")
    drain()
    assert read("k.location.href")==base+"/reused" and len(created)==2
    colors("")
    assert read("[style(window),style(f.contentWindow),style(k)]")==["","",""]
    assert read("document.adoptedStyleSheets.length===1&&getComputedStyle(document.documentElement).getPropertyValue('--site').trim()==='yes'")
    try:
        colors(":root { --arc-palette-title: url(/bad); }")
    except RuntimeError as e:
        assert "Invalid palette" in str(e)
    else:
        raise AssertionError("Unexpected CSS accepted")
    pipe.call("Page.barcPopupHosts",dict(hosts=["127.0.0.10"]))
    assert read("!!window.open('/wrong-host')") is False
    pipe.call("Page.barcPopupHosts",dict(hosts=["127.0.0.1"]))
    assert read("!!window.open('/permitted')")
    drain()
    assert len(created)==3 and len(visits)==5
    pipe.call("Page.barcPopupHosts",dict(hosts=[]))
    assert read("!!window.open('/revoked')") is False
    drain()
    assert visits[-1]["blocked"] and len(created)==3
    print("PASS Window creation, reuse, transient activation, site grant, revocation, frame and popup theme isolation")


if __name__=="__main__":
    with tempfile.TemporaryDirectory(prefix="barc-window-",dir="/private/tmp") as temp, \
            http.server.ThreadingHTTPServer(("127.0.0.1",0),Handler) as server:
        threading.Thread(target=server.serve_forever,daemon=True).start()
        home=Path(temp)
        font=home/"Library/Caches/blood-browser/fonts.idx"
        font.parent.mkdir(parents=True)
        shutil.copyfile(OUT/"fonts.idx",font)
        pipe=Pipe(OUT/"barc-browser",home,["--barc-popup-policy"])
        try: check(pipe,server.server_port)
        finally:
            pipe.close()
            server.shutdown()
