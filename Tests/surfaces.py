"""Isolate the cost of retained full-size images in the offscreen Barc app."""
from pathlib import Path
import argparse
import hashlib
import http.server
import json
import os
import queue
import statistics
import subprocess
import tempfile
import threading
import time

import compare
from compare import OUT


def trial(exe,port,pair,role,edit=False,timing=False,draw=False):
    with tempfile.TemporaryDirectory(prefix="barc-check-",dir="/private/tmp") as tmp:
        folder=Path(tmp)
        marker=folder/"previews"
        env=dict(HOME=tmp,CFFIXED_USER_HOME=tmp,TMPDIR=os.environ["TMPDIR"],
                 PATH="/usr/bin:/bin:/usr/sbin:/sbin",LANG="en_US.UTF-8")
        flags={"before":["--previous-surfaces"],"thumbnail":["--thumbnail-only"],"after":[],
               "cold":["--cold-cast"],"resume":["--patch-cast"],"auto":[]}[role]
        if edit: flags.append("--edit-hidden")
        if timing: flags.append("--time-switch")
        if draw: flags.append("--draw-surfaces")
        if not pair: flags.append("--compare-pixels")
        cmd=[exe,"--fixture",f"http://127.0.0.1:{port}/bench?tabs{pair}{role}",
             "--exercise","--surfaces",*flags]
        with (folder/"log").open("wb") as log:
            p=subprocess.Popen(cmd,env=env,stdout=log,stderr=log)
            try:
                start=time.monotonic()
                while not marker.exists() and p.poll() is None and time.monotonic()-start<60:
                    time.sleep(.01)
                if not marker.exists():
                    raise RuntimeError((folder/"log").read_text(errors="replace")[-700:])
                count,w,h,data,packed=map(int,marker.read_text().split())
                assert count==8 and min(w,h)>=1000
                resident,processes=compare.rss(p.pid)
                app_rss=int(subprocess.check_output(["ps","-p",str(p.pid),"-o","rss="]))/1024
                assert processes>=count+2
                (folder/"sampled").touch()
                p.wait(timeout=60)
            finally:
                if p.poll() is None:
                    p.terminate()
                    p.wait(timeout=5)
        if p.returncode!=0:
            raise RuntimeError((folder/"log").read_text(errors="replace")[-700:])
        if timing:
            events=[]
            for line in (folder/"log").read_text(errors="replace").splitlines():
                if line.startswith("STAMP "):
                    _,stamp,kind=line.split()
                    if kind=="choose": origin=int(stamp); events=["start"]
                    if events: events.append(f"{kind} {((int(stamp)-origin)/1e6):.2f}")
                    if kind=="ready": print(role,edit," ".join(events)); events=[]
        times=json.loads((folder/"return-times").read_text())
        assert len(times)==count-1 and all(0<ms<4000 for ms in times)
        sharp=json.loads((folder/"sharp-times").read_text())
        assert len(sharp)==count-1 and all(0<t<=ms for t,ms in zip(sharp,times))
        assert (0<packed<=(count-1)*2**20) if role in ("after","cold","resume","auto") else packed==0
        print(pair,role,"images",round((data+packed)/2**20,2),"MiB, app",app_rss,"tree",resident,
              "sharp",round(statistics.median(sharp),2),
              "return",round(statistics.median(times),2),"ms",flush=True)
        outcomes=json.loads((folder/"responses").read_text()) if (folder/"responses").is_file() else {}
        return dict(pair=pair,role=role,count=count,bitmap=[w,h],edit=edit,**outcomes,bytes=data+packed,packed=packed,sharp_ms=sharp,rss_mib=resident,
                    processes=processes,app_mib=app_rss,return_ms=times)


def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("--pairs",type=int,default=5)
    parser.add_argument("--save",type=Path,required=True)
    opt=parser.parse_args()
    assert 1<=opt.pairs<=30
    exe=compare.build("paint-path")
    assert exe.is_file()
    compare.starts={}
    compare.replies=queue.Queue()
    runs=[]
    with http.server.ThreadingHTTPServer(("127.0.0.1",0),compare.Handler) as server:
        threading.Thread(target=server.serve_forever,daemon=True).start()
        for pair in range(opt.pairs+1):
            order=["before","thumbnail","after"]
            offset=pair%3
            order=order[offset:]+order[:offset]
            if pair%2: order.reverse()
            for role in order:
                runs.append(trial(exe,server.server_port,pair,role))
        server.shutdown()
    for role in ["before","thumbnail","after"]:
        data=[x for x in runs if x["role"]==role and x["pair"]>0]
        print(role,{k:statistics.median(t[k] for t in data) for k in ["bytes","rss_mib","app_mib"]},
              "sharp",statistics.median(x for t in data for x in t["sharp_ms"]),
              "returns",statistics.median(x for t in data for x in t["return_ms"]))
    opt.save.write_text(json.dumps(dict(
        sha=hashlib.sha256(exe.read_bytes()).hexdigest(),samples=runs),indent=2)+"\n")


if __name__=="__main__":
    main()
