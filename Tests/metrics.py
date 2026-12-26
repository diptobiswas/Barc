"""Compare native Blood renderers across generic font selection, fallback and reflow."""
import argparse
import base64
import hashlib
import http.server
import json
from pathlib import Path
import shutil
import tempfile
import threading

from engine_probe import Pipe
from compare import OUT

pages = [
    ("system-ui", ""),
    ("sans-serif", "li:nth-child(odd){font-weight:700}"),
    ("serif", "li::first-letter{font-style:italic}"),
    ("monospace", "li{width:34ch;line-height:1.18}"),
    ("-apple-system", "li{letter-spacing:.2px}"),
    ("ui-sans-serif", "li{display:inline-block;padding:4px}"),
    ("UnknownFace, sans-serif", "ul{display:grid;grid-template-columns:repeat(3,1fr)}"),
    ("LocalTest, sans-serif", '@font-face{font-family:LocalTest;src:local("Helvetica")}'),
    ("system-ui", "ul{writing-mode:vertical-rl}li{writing-mode:horizontal-tb}"),
    ("serif", "li:nth-child(3n){display:none}li:nth-child(2n){font:18px system-ui}"),
]
samples = ["Café π e\u0301 👩🏽‍💻", "مرحباً بالعالم 👋 שלום", "終わり 螢幕 문자열", "100% • 上海 • 29.9°", "Ürün #2683", "Copy → paste", "हिन्दी Grüße"]

class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self,*args):
        pass

    def do_GET(self):
        if not self.path[1:].isdigit():
            self.send_error(404)
            return
        family, rule = pages[int(self.path[1:])]
        items = "".join("<li>"+samples[i%len(samples)]+"</li>" for i in range(80))
        data = (f'<!doctype html><meta charset="utf-8"><style>body{{font:16px {family}}}'
                f'{rule}</style><p><button>Choose</button> <input value="Sample"></p><ul>{items}</ul>'
                '<script>window.boxes=()=>Array.from(document.querySelectorAll("li"),e=>{'
                'let b=e.getBoundingClientRect();return [b.x,b.y,b.width,b.height]});'
                'window.before=boxes()</script>').encode()
        self.send_response(200)
        self.send_header("Content-Type","text/html")
        self.send_header("Content-Length",str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def sample(binary,url,scale):
    with tempfile.TemporaryDirectory(prefix="barc-metrics-",dir="/private/tmp") as tmp:
        home=Path(tmp)
        idx=home/"Library/Caches/blood-browser/fonts.idx"
        idx.parent.mkdir(parents=True)
        shutil.copyfile(OUT/"fonts.idx",idx)
        b=Pipe(binary,home)
        try:
            t=b.call("Target.createTarget",{"url":"about:blank"})["targetId"]
            b.session=b.call("Target.attachToTarget",{"targetId":t,"flatten":True})["sessionId"]
            b.call("Page.enable")
            b.call("Emulation.setDeviceMetricsOverride",dict(width=660,height=420,deviceScaleFactor=scale,mobile=False))
            b.call("Page.navigate",dict(url=url))
            while not any(x[1]=="Page.loadEventFired" for x in b.events):
                b.receive()
            result=[]
            for expression in ("window.before", "document.body.style.fontSize='20px';boxes()"):
                values=b.call("Runtime.evaluate",dict(expression=expression,returnByValue=True))["result"]["value"]
                assert len(values)==80 and any(v[2]>0 and v[3]>0 for v in values), values[:2]
                raw=base64.b64decode(b.call("Page.captureScreenshot",dict(format="png"))["data"],validate=True)
                assert raw.startswith(b"\x89PNG") and len(raw)>4000
                result.append(dict(pixels=digest(raw),layout=digest(json.dumps(values).encode())))
            return result
        finally:
            b.close()


if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("before",type=Path)
    parser.add_argument("candidate",type=Path)
    parser.add_argument("--save",type=Path)
    args=parser.parse_args()
    evidence=dict(before=digest(args.before.read_bytes()),candidate=digest(args.candidate.read_bytes()),cases=[])
    with http.server.ThreadingHTTPServer(("127.0.0.1",0),Handler) as server:
        threading.Thread(target=server.serve_forever,daemon=True).start()
        try:
            for i,(face,rule) in enumerate(pages):
                for scale in [1,2]:
                    url=f"http://127.0.0.1:{server.server_port}/{i}"
                    a=sample(args.before,url,scale)
                    b=sample(args.candidate,url,scale)
                    assert a==b, (i,face,scale,a,b)
                    evidence["cases"].append(dict(index=i,family=face,scale=scale,frames=a))
                print("PASS",i,face,"at both scales",flush=True)
        finally:
            server.shutdown()
    if args.save:
        args.save.write_text(json.dumps(evidence,indent=2)+"\n")
