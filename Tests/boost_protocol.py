"""Check site selection inside Blood, independent of navigation callbacks."""
import http.server
import queue
import shutil
import tempfile
import threading
from pathlib import Path
from compare import OUT
from engine_probe import Pipe


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self,*args): pass

    def do_GET(self):
        mime="text/html"
        if self.path=="/late.js":
            self.server.pending.set()
            self.server.release.wait(8)
            data=b"document.title='done'"
            mime="application/javascript"
        elif self.path=="/redirect":
            self.send_response(302)
            self.send_header("Location",f"http://localhost:{self.server.server_port}/end")
            self.end_headers()
            return
        elif self.path=="/source":
            data=b"""<!doctype html><title>waiting</title><body><h1>One</h1>
            <script>window.early=getComputedStyle(document.documentElement).getPropertyValue('--pi-profile').trim()</script>
            <script async src="/late.js"></script>"""
        else:
            data=b"<!doctype html><title>Other</title><body><h1>Two</h1>"
        self.send_response(200)
        self.send_header("Content-Type",mime)
        self.send_header("Content-Length",str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def check(pipe,server):
    def settle():
        for _ in range(100):
            try: pipe.receive(.14)
            except queue.Empty: return
        raise AssertionError("Page did not settle")

    def read(js,gesture=False):
        result=pipe.call("Runtime.evaluate",dict(expression=js,userGesture=gesture,returnByValue=True))
        assert "exceptionDetails" not in result, result
        return result["result"].get("value")

    def apply(styles):
        pipe.call("Page.barcBoosts",dict(styles=styles))

    base=f"http://127.0.0.1:{server.server_port}"
    target=pipe.call("Target.createTarget",dict(url="about:blank"))["targetId"]
    pipe.session=pipe.call("Target.attachToTarget",dict(targetId=target,flatten=True))["sessionId"]
    pipe.call("Page.enable")
    pipe.call("Runtime.enable")
    sheet=":root { --pi-profile: barc; } h1 { display:none !important }"
    rules=["127.0.0.1",sheet,"other.test",":root { --pi-profile: wrong; }"]
    apply(rules)
    pipe.send("Page.navigate",dict(url=base+"/source"))
    assert server.pending.wait(3)
    settle()
    read("function style(w){return w.getComputedStyle(w.document.documentElement).getPropertyValue('--pi-profile').trim()}")
    pending=read("[document.readyState,window.early,style(window),getComputedStyle(document.querySelector('h1')).display]")
    assert pending[0]!="complete" and pending[1:]==["barc","barc","none"], pending
    apply([])
    assert read("style(window)")=="" and read("document.title")=="waiting"
    apply(rules)
    server.release.set()
    settle()
    assert read("[document.title,style(window)]")==["done","barc"]
    for bad in (["invalid"],["bad/host",sheet],["*",sheet],["127.0.0.1",""]):
        try: apply(bad)
        except RuntimeError as e: assert "Invalid Boost" in str(e)
        else: raise AssertionError("Malformed update accepted")
        assert read("style(window)")=="barc"
    read("var f=document.createElement('iframe');f.src='/frame';document.body.appendChild(f);true")
    assert read("var p=window.open('/popup');!!p",True)
    settle()
    assert read("[style(window),style(f.contentWindow),style(p)]")==["barc","",""]
    assert read("[document.adoptedStyleSheets.length,document.querySelectorAll('style').length]")==[0,0]
    pipe.send("Page.navigate",dict(url=base+"/redirect"))
    settle()
    final=read("[location.hostname,getComputedStyle(document.documentElement).getPropertyValue('--pi-profile').trim()]")
    assert final==["localhost",""],final
    apply(["localhost",sheet])
    assert read("getComputedStyle(document.querySelector('h1')).display")=="none"
    apply([])
    assert read("getComputedStyle(document.querySelector('h1')).display")!="none"
    print("PASS Boosts before load, live replacement, invalid input, frame and popup isolation, redirect, removal")


if __name__=="__main__":
    with tempfile.TemporaryDirectory(prefix="barc-boost-",dir="/private/tmp") as tmp, \
            http.server.ThreadingHTTPServer(("127.0.0.1",0),Handler) as server:
        server.pending=threading.Event()
        server.release=threading.Event()
        threading.Thread(target=server.serve_forever,daemon=True).start()
        home=Path(tmp)
        idx=home/"Library/Caches/blood-browser/fonts.idx"
        idx.parent.mkdir(parents=True)
        shutil.copyfile(OUT/"fonts.idx",idx)
        pipe=Pipe(OUT/"barc-browser",home,["--barc-popup-policy"])
        try: check(pipe,server)
        finally:
            server.release.set()
            pipe.close()
            server.shutdown()
