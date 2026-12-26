"""Blood live-stream benchmark. Also require exact pixels vs. a full Blood capture."""
import argparse
import http.server
import json
from pathlib import Path
import shutil
from statistics import median
import subprocess
import tempfile
import threading

from engine_probe import Pipe, worker, now
from compare import OUT

class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        body = """<!doctype html><meta charset="utf-8"><title>Strip test</title>
        <style>html{background:#f8f7f5}body{margin:0;color:#192430;font:18px system-ui}
        li{height:27px} #block{position:fixed;top:169px;left:200px;width:227px;height:26px;
        background:#ffa350} ul{margin:0}</style><ul>""" + "".join(
            f'<li>Entry {n} on the live page</li>' for n in range(80)
        ) + """</ul><div id="block"></div>"""
        content=body.encode()
        self.send_response(200)
        self.send_header("Content-Type","text/html; charset=utf-8")
        self.send_header("Content-Length",str(len(content)))
        self.end_headers()
        self.wfile.write(content)


def run(binary, mode, port, count, pair):
    with tempfile.TemporaryDirectory(prefix="barc-surface-",dir="/private/tmp") as path:
        home = Path(path)
        seed = home / "Library/Caches/blood-browser/fonts.idx"
        seed.parent.mkdir(parents=True)
        shutil.copyfile(OUT/"fonts.idx",seed)
        b = Pipe(binary,home)
        rows, stamps, changes = [], [], []
        def frame(at,p):
            rows.append({"cast":p})
            stamps.append(at)

        def wait_frame(before):
            while len(stamps) == before:
                b.receive()

        def reference():
            shot=b.call("Page.captureScreenshot",{"format":"png"})
            rows.append({"shot":shot})

        def size(w,h,dpr):
            b.call("Emulation.setDeviceMetricsOverride",
                   dict(width=w,height=h,deviceScaleFactor=dpr,mobile=False))

        def change(script):
            before=len(stamps)
            start=now()
            b.send("Runtime.evaluate",dict(expression=script+"; document.body.offsetHeight",returnByValue=True))
            try:
                wait_frame(before)
            except Exception:
                print("No update after",script,b.events[-5:],flush=True)
                raise
            return round((stamps[-1]-start)/1e6,3),len(rows[-1]["cast"]["data"])

        try:
            target=b.call("Target.createTarget",{"url":"about:blank"})["targetId"]
            b.session=b.call("Target.attachToTarget",{"targetId":target,"flatten":True})["sessionId"]
            b.call("Page.enable")
            size(960,700,2)
            b.send("Page.navigate",{"url":f"http://127.0.0.1:{port}/doc"})
            while not any(e[1]=="Page.loadEventFired" for e in b.events):
                b.receive()
            # Guarantee an initial layout in both modes before recording a frame.
            result=b.call("Runtime.evaluate",dict(expression="document.body.offsetHeight",returnByValue=True))
            assert result["result"]["value"] >= 2100
            b.frame=frame
            b.send("Page.startScreencast",dict(format="png",maxFramesInFlight=1,barcSurface=mode=="strips"))
            wait_frame(0)
            reference()
            # Same pixels every time, changing a single small region.
            before=worker(b.process.pid)
            for n in range(count):
                color=["#127376","#ffa350"][n%2]
                sample=change("document.querySelector('#block').style.background='"+color+"'")
                changes.append(sample)
            after=worker(b.process.pid)
            reference()
            change("document.querySelector('#block').style.top='444px'")
            reference()
            change("scrollTo(0,243)")
            reference()
            previous=len(stamps)
            size(711,455,1)
            wait_frame(previous)
            reference()
            change("document.querySelector('#block').style.top='70px'")
            reference()
            if mode=="strips":
                # No layout query here. Changing the document must paint
                # without relying on the interactive client to flush styles.
                previous=len(stamps)
                b.send("Runtime.evaluate",dict(expression="document.querySelector('#block').innerText='Painted'"))
                wait_frame(previous)
                reference()
        finally:
            b.close()
        recordings=home/"events.json"
        recordings.write_text(json.dumps(rows))
        check=subprocess.check_output([OUT/"framecheck",recordings],text=True)
        assert ("PASS 7 reference images" if mode=="strips" else "PASS 6 reference images") in check, check
        if mode=="strips":
            assert " 0 strips " not in check, check
        trials=[r[0] for r in changes]
        sizes=[r[1] for r in changes]
        print(pair,mode,check.splitlines()[-1],median(trials),"ms",median(sizes),"bytes/update",flush=True)
        return dict(pair=pair,mode=mode,ms=trials,base64_bytes=sizes,
                    cpu_ms=round((after[2]-before[2])*1e3,1),rss_mib=after[1],checks=7 if mode=="strips" else 6)


def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("--binary",type=Path,default=OUT/"barc-browser")
    parser.add_argument("--full-only",action="store_true")
    parser.add_argument("--pairs",type=int,default=3)
    parser.add_argument("--count",type=int,default=16)
    parser.add_argument("--save",type=Path)
    opts=parser.parse_args()
    base=Path(__file__).resolve().parents[1]
    subprocess.run(["swiftc","-O",base/"Mac/Frames.swift",base/"Tests/CompareFrames.swift",
                    "-o",OUT/"framecheck"],check=True)
    server=http.server.ThreadingHTTPServer(("127.0.0.1",0),Handler)
    threading.Thread(target=server.serve_forever,daemon=True).start()
    runs=[]
    for pair in range(1,opts.pairs+1):
        modes=["full"] if opts.full_only else ["full","strips"]
        if pair%2==0: modes.reverse()
        for mode in modes:
            runs.append(run(opts.binary,mode,server.server_port,opts.count,pair))
    for mode in modes:
        trials=[r for r in runs if r["mode"]==mode]
        print(mode,{key:median([x for t in trials for x in t[key]]) for key in ("ms","base64_bytes")})
    if opts.save: opts.save.write_text(json.dumps(runs,indent=2)+"\n")


if __name__=="__main__":
    main()
