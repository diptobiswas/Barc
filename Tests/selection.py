"""Measure live range delivery. Compare every composed result with a separate full render."""
import argparse
import hashlib
import http.server
import json
from pathlib import Path
import queue
import shutil
from statistics import median
import subprocess
import tempfile
import threading

import compare
from compare import OUT, now
from engine_probe import Pipe

BASE=Path(__file__).resolve().parents[1]
FIND=(BASE/"Resources/Find.js").read_text()


def trial(binary,role,pair,server):
    with tempfile.TemporaryDirectory(prefix="barc-selection-",dir="/private/tmp") as tmp:
        path=Path(tmp)
        idx=path/"Library/Caches/blood-browser/fonts.idx"
        idx.parent.mkdir(parents=True)
        shutil.copyfile(OUT/"fonts.idx",idx)
        frames=[]
        stamps=[]
        b=Pipe(binary,path)

        def frame(t,msg):
            stamps.append(t)
            frames.append(dict(cast=msg))

        def change(js):
            n=len(stamps)
            start=now()
            if js:
                key=b.send("Runtime.evaluate",dict(expression=js,returnByValue=True))
            else:
                key=b.send("Page.startScreencast",dict(format="png",barcSurface=True,maxFramesInFlight=1))
            ok=False
            while (len(stamps)<=n or not ok) and now()<start+4e9:
                try:
                    msg=b.receive(.25)
                except queue.Empty:
                    continue
                if msg.get("id")==key:
                    assert "error" not in msg and "exceptionDetails" not in msg["result"],str(msg)[:250]
                    ok=True
            assert len(stamps)==n+1 and ok,("missed selection",role,pair,n,js[-55:])
            frames.append(dict(shot=b.call("Page.captureScreenshot",{"format":"png"})))
            return round((stamps[n]-start)/1e6,3)

        fields=[]
        try:
            target=b.call("Target.createTarget",dict(url="about:blank"))["targetId"]
            b.session=b.call("Target.attachToTarget",dict(targetId=target,flatten=True))["sessionId"]
            b.call("Page.enable")
            b.call("Runtime.enable")
            b.call("Emulation.setDeviceMetricsOverride",dict(width=960,height=700,deviceScaleFactor=2,mobile=False))
            b.send("Page.navigate",dict(url=f"http://127.0.0.1:{server.server_port}/bench?sel{pair}{role}"))
            while b.receive().get("method")!="Page.loadEventFired":
                pass
            b.frame=frame
            change("")
            delays=[change(FIND+f"('Item {i}',0,0,false)") for i in [3,9,13,6,0,4,11]]
            delays.append(change(FIND+"('',0,0,false)"))
            if role=="after":
                change("""document.body.innerHTML='<input value="Letters here"><textarea>short\\nmore text</textarea><input type=password>';
                    const [x,y,z]=document.querySelectorAll('input,textarea');z.value='🔴abc';true""")
                for code in ["x.focus();x.setSelectionRange(1,5)","x.setSelectionRange(3,3)",
                             "x.setSelectionRange(0,0)","y.focus();y.setSelectionRange(3,9)",
                             "y.setSelectionRange(9,10)","y.setSelectionRange(9,9)",
                             "z.focus();z.setSelectionRange(0,2)","z.setSelectionRange(3,4)",
                             "z.setSelectionRange(4,4)","z.blur()"]:
                    fields.append(change(code+";true"))
        finally:
            b.close()
        dump=path/"frames"
        dump.write_text(json.dumps(frames))
        checks=subprocess.run([OUT/"framecheck",dump],capture_output=True,text=True)
        assert checks.returncode==0 and f"PASS {len(stamps)} reference images" in checks.stdout,(
            checks.stdout,checks.stderr[:200])
        print(role,pair,median(delays),"ms",len(stamps),"matches",flush=True)
        return dict(role=role,pair=pair,selection_ms=delays,field_ms=fields,images=len(stamps))


def main():
    p=argparse.ArgumentParser()
    p.add_argument("--before",type=Path)
    p.add_argument("--after",type=Path,default=OUT/"barc-browser")
    p.add_argument("--pairs",type=int,default=4)
    p.add_argument("--save",type=Path)
    a=p.parse_args()
    assert 1<=a.pairs<=30
    subprocess.run(["swiftc","-O",BASE/"Mac/Frames.swift",BASE/"Tests/CompareFrames.swift",
                    "-o",OUT/"framecheck"],check=True)
    builds=dict(before=a.before,after=a.after) if a.before else dict(after=a.after)
    samples=[]
    compare.replies=queue.Queue()
    compare.starts={}
    with http.server.ThreadingHTTPServer(("127.0.0.1",0),compare.Handler) as server:
        threading.Thread(target=server.serve_forever,daemon=True).start()
        for i in range(1,a.pairs+1):
            for name in (builds if i%2 else reversed(builds)):
                samples.append(trial(builds[name],name,i,server))
        server.shutdown()
    for name in builds:
        print(name,median(x for row in samples if row["role"]==name for x in row["selection_ms"]))
    print("fields",median(x for row in samples for x in row["field_ms"]))
    if a.save:
        a.save.write_text(json.dumps(dict(
            builds={k:hashlib.sha256(v.read_bytes()).hexdigest() for k,v in builds.items()},
            samples=samples),indent=2)+"\n")


if __name__=="__main__":
    main()
