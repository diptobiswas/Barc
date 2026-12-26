"""Measure a stationary canvas and JS-only redraws on two pinned Blood builds."""
from pathlib import Path
import argparse
import json
import http.server
import threading
import queue
import tempfile
import subprocess
import hashlib
import shutil
import statistics
import time

from compare import OUT
from engine_probe import now, Pipe, worker
from paint import HTML, Handler, expected

def sample(path,server,role,pair,seconds,changes):
    with tempfile.TemporaryDirectory(prefix="barc-canvas-",dir="/private/tmp") as tmp:
        folder=Path(tmp)
        idx=folder/"Library/Caches/blood-browser/fonts.idx"
        idx.parent.mkdir(parents=True)
        shutil.copyfile(OUT/"fonts.idx",idx)
        b=Pipe(path,folder)
        rows=[]
        times=[]
        def frame(stamp,packet):
            rows.append({"cast":packet})
            times.append(stamp)
        def until(count):
            deadline=now()+5_000_000_000
            while len(times)<count and now()<deadline:
                try:
                    b.receive(.2)
                except queue.Empty:
                    continue
            assert len(times)==count,("missing or duplicate frame",len(times),count)
        def compare():
            shot=b.call("Page.captureScreenshot",{"format":"png"})
            rows.append({"shot":shot})
        delays=[]
        try:
            t=b.call("Target.createTarget",{"url":"about:blank"})["targetId"]
            b.session=b.call("Target.attachToTarget",{"targetId":t,"flatten":True})["sessionId"]
            b.call("Page.enable")
            b.call("Emulation.setDeviceMetricsOverride",dict(width=960,height=700,deviceScaleFactor=2,mobile=False))
            ticket=f"{role}{pair}"
            b.send("Page.navigate",dict(url=f"http://127.0.0.1:{server.server_port}/image?{ticket}"))
            while b.receive().get("method")!="Page.loadEventFired":
                pass
            key,_,data=server.results.get(timeout=5)
            assert key==ticket and data==server.verify
            b.frame=frame
            b.send("Page.startScreencast",dict(format="png",barcSurface=True,maxFramesInFlight=1))
            until(1)
            compare()
            time.sleep(.25)
            before=worker(b.process.pid)
            assert before[0]!=0
            start=now()
            time.sleep(seconds)
            after=worker(b.process.pid)
            end=now()
            assert after[0]==before[0]
            duration=(end-start)/1e9
            idle=(after[2]-before[2])/duration
            for n in range(changes):
                color=["#9465ee","#ff8833"][n%2]
                # No style change, layout read or DOM mutation to signal this update.
                code=f"c.fillStyle='{color}';c.fillRect(37,54,96,12);true"
                start=now()
                b.send("Runtime.evaluate",dict(expression=code,returnByValue=True))
                until(n+2)
                delays.append(round((times[-1]-start)/1e6,3))
            compare()
            # A range lives in the page's JS realm, just like the canvas.
            b.call("Runtime.evaluate",dict(expression="""
              const elem=document.createElement("p");
              elem.textContent="Selection probe";
              document.body.appendChild(elem);
              const r=document.createRange();r.selectNodeContents(elem);
              getSelection().removeAllRanges();getSelection().addRange(r);true
            """))
            until(changes+2)
            compare()
        finally:
            b.close()
        results=folder/"frames.json"
        results.write_text(json.dumps(rows))
        p=subprocess.run([OUT/"framecheck",results],capture_output=True,text=True)
        assert p.returncode==0 and "PASS 3 reference images" in p.stdout,(p.stdout,p.stderr[:120])
        result=dict(pair=pair,role=role,idle_percent=round(idle*100,3),idle_seconds=duration,
                    rss_mib=after[1],delay_ms=delays,frames=len(times),image_checks=3)
        print(pair,role,round(idle*100,2),"% of a core",round(statistics.median(delays),3),
              "ms per update",len(times),"frames",flush=True)
        return result

def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("--before",type=Path)
    parser.add_argument("--after",type=Path,default=OUT/"barc-browser")
    parser.add_argument("--seconds",type=float,default=2.5)
    parser.add_argument("--pairs",type=int,default=4)
    parser.add_argument("--changes",type=int,default=16)
    parser.add_argument("--save",type=Path)
    args=parser.parse_args()
    assert 1<=args.seconds<=30 and 0<args.pairs<=50 and 2<=args.changes<=120
    base=Path(__file__).resolve().parents[1]
    if not (OUT/"framecheck").exists() or any((OUT/"framecheck").stat().st_mtime < f.stat().st_mtime
            for f in [base/"Mac/Frames.swift",base/"Tests/CompareFrames.swift"]):
        subprocess.run(["swiftc","-O",base/"Mac/Frames.swift",base/"Tests/CompareFrames.swift",
                        "-o",OUT/"framecheck"],check=True)
    paths={"before":args.before,"after":args.after} if args.before else {"after":args.after}
    runs=[]
    with http.server.ThreadingHTTPServer(("127.0.0.1",0),Handler) as server:
        server.payload=HTML.replace(b"WIDTH",b"320").replace(b"HEIGHT",b"240")
        server.verify=expected(320,240)
        server.results=queue.Queue()
        server.starts={}
        threading.Thread(target=server.serve_forever,daemon=True).start()
        for i in range(1,args.pairs+1):
            for role in (paths if i%2 else reversed(paths)):
                runs.append(sample(paths[role],server,role,i,args.seconds,args.changes))
        server.shutdown()
    for role in paths:
        current=[r for r in runs if r["role"]==role]
        print(role,"median idle",statistics.median(r["idle_percent"] for r in current),
              "median update",statistics.median(d for r in current for d in r["delay_ms"]))
    if args.save:
        args.save.write_text(json.dumps(dict(
          builds={name:hashlib.sha256(path.read_bytes()).hexdigest() for name,path in paths.items()},
          samples=runs),indent=2)+"\n")

if __name__=="__main__":
    main()
