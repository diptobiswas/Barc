"""Isolated app launches on a deterministic, high-entropy canvas workload."""
import argparse
import hashlib
import http.server
import json
import os
import plistlib
import queue
import statistics
import subprocess
import tempfile
import threading
import time
from pathlib import Path
from time import perf_counter_ns as now

from compare import OUT

HTML = b"""<!doctype html><meta charset=utf-8><title>Paint fixture</title>
<style>body{margin:0}canvas{display:block;image-rendering:pixelated}</style>
<canvas id="paint" width="WIDTH" height="HEIGHT"></canvas>
<script>
const canvas=document.querySelector('#paint'), c=canvas.getContext('2d');
const im=c.createImageData(canvas.width,canvas.height), p=im.data;
let seed=800813;
for(let i=0;i<p.length;i+=4){
 seed=(Math.imul(seed,1664525)+1013904223)>>>0;
 p[i]=seed&255;p[i+1]=(seed>>>8)&255;p[i+2]=(seed>>>16)&255;p[i+3]=255;
}
c.putImageData(im,0,0);
const pixels=c.getImageData(0,0,canvas.width,canvas.height).data;
let sum=0;
for(let i=0;i<pixels.length;i+=4) sum=(sum+pixels[i]+pixels[i+1]*3+pixels[i+2]*7+pixels[i+3])>>>0;
fetch('/ready'+location.search,{method:'POST',body:JSON.stringify([canvas.offsetWidth,canvas.offsetHeight,sum])});
</script>"""

def expected(w,h):
    seed, total = 800813, 0
    for _ in range(w*h):
        seed = (seed*1664525+1013904223) & 0xffffffff
        total += (seed&255) + ((seed>>8)&255)*3 + ((seed>>16)&255)*7 + 255
    return [w,h,total&0xffffffff]

class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self,*args):
        pass
    def do_GET(self):
        if not self.path.startswith("/image?"):
            self.send_error(404)
            return
        self.server.starts[self.path[7:]]=now()
        body=self.server.payload
        self.send_response(200)
        self.send_header("Content-Type","text/html")
        self.send_header("Content-Length",str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def do_POST(self):
        if not self.path.startswith("/ready?"):
            self.send_error(404)
            return
        value=json.loads(self.rfile.read(min(100,int(self.headers["Content-Length"]))))
        self.server.results.put((self.path[7:],now(),value))
        self.send_response(204)
        self.end_headers()

def measure(server,source,binary,pair,verify,legacy=None):
    key=str(pair)+source
    with tempfile.TemporaryDirectory(dir="/private/tmp",prefix="barc-check-") as home:
        env=dict(HOME=home,CFFIXED_USER_HOME=home,PATH="/usr/bin:/bin:/usr/sbin:/sbin",
                 LANG="en_US.UTF-8",TMPDIR=os.environ["TMPDIR"])
        url=f"http://127.0.0.1:{server.server_port}/image?{key}"
        frame=Path(home)/"verified-frame"
        old=source=="before" if legacy is None else legacy
        extra=["--previous-reader"] if old else []
        if verify[0]==720:
            extra.append("--paint-large")
        start=now()
        p=subprocess.Popen([binary,"--fixture",url]+extra,env=env,stdout=subprocess.DEVNULL,
                           stderr=subprocess.PIPE)
        try:
            ticket,done,data=server.results.get(timeout=20)
            assert (ticket,data)==(key,verify),(ticket,data,key,verify)
            while not (frame.exists() and frame.stat().st_size):
                if now()-start>20e9 or p.poll() is not None:
                    p.terminate()
                    output=p.communicate(timeout=4)[1]
                    raise RuntimeError("No verified frame: "+output.decode(errors="replace")[:320])
                time.sleep(.005)
            decoded,skipped,count=map(int,frame.read_text().split())
            assert count==4*verify[0]*verify[1]
            got=server.starts[key]
            assert start<got<done<decoded,("Frame preceded canvas acknowledgement",key,
                                          (decoded-done)/1e6)
            return dict(reader=source,pair=pair,check=data,pixels=count,skipped=skipped,
                        launch_ms=(decoded-start)/1e6,request_ms=(decoded-got)/1e6,
                        canvas_ms=(done-got)/1e6,after_canvas_ms=(decoded-done)/1e6)
        finally:
            if p.poll() is None:
                p.terminate()
                try:
                    p.wait(timeout=4)
                except subprocess.TimeoutExpired:
                    p.kill()
                    p.wait()

def main():
    arg=argparse.ArgumentParser()
    arg.add_argument("--test-app",type=Path,help="Folder containing the instrumented Barc.app")
    arg.add_argument("--pairs",type=int,default=6)
    arg.add_argument("--before-app",type=Path,help="Compare two instrumented builds with their ordinary pipe readers")
    arg.add_argument("--reverse",action="store_true")
    arg.add_argument("--save",type=Path,required=True)
    opt=arg.parse_args()
    assert 1<=opt.pairs<=64
    binaries={}
    report={"builds":{},"pairs":opt.pairs,"reverse":opt.reverse,"samples":[]}
    folder=opt.test_app or Path((OUT/"paint-path").read_text().strip())
    for name in ("before","after"):
        selected=opt.before_app if opt.before_app and name=="before" else folder
        root=selected/"Barc.app/Contents"
        meta=plistlib.loads((root/"Info.plist").read_bytes())
        assert meta["CFBundleIdentifier"]=="com.dipto.studio.barc"
        executable=root/"MacOS/Barc"
        assert (root/"Helpers/blood-browser").is_file() and executable.is_file()
        binaries[name]=str(executable)
        report["builds"][name]=dict(version=meta["CFBundleVersion"],
              engine=hashlib.sha256((root/"Helpers/blood-browser").read_bytes()).hexdigest(),
              legacy_reader=name=="before" and not opt.before_app,
              digest=hashlib.sha256(executable.read_bytes()).hexdigest())
    sizes=[(320,240),(720,540)]
    if opt.reverse:
        sizes.reverse()
    with http.server.ThreadingHTTPServer(("127.0.0.1",0),Handler) as server:
        server.results=queue.Queue()
        server.starts={}
        threading.Thread(target=server.serve_forever,daemon=True).start()
        for w,h in sizes:
            server.payload=HTML.replace(b"WIDTH",str(w).encode()).replace(b"HEIGHT",str(h).encode())
            verify=expected(w,h)
            for i in range(opt.pairs+1):
                for name in (binaries if (i+int(opt.reverse))%2==0 else reversed(binaries)):
                    row=measure(server,name,binaries[name],i,verify,report["builds"][name]["legacy_reader"])
                    report["samples"].append(row)
                    print(w,name,i,round(row["launch_ms"],2),round(row["after_canvas_ms"],2),flush=True)
            for name in binaries:
                rows=[r for r in report["samples"] if r["reader"]==name and r["pair"] and r["check"]==verify]
                print("Median",name,w,{k:round(statistics.median(r[k] for r in rows),3)
                     for k in ["launch_ms","request_ms","canvas_ms","after_canvas_ms"]},flush=True)
        server.shutdown()
    opt.save.write_text(json.dumps(report,indent=2)+"\n")

if __name__=="__main__":
    main()
