"""Probe Blood's app-facing pipe without a native GUI, sign-in or external network."""
import argparse
import http.server
import json
import os
import queue
import statistics
import subprocess
import tempfile
import threading
import uuid
from pathlib import Path
from time import perf_counter_ns as now

import compare


class Pipe:
    def __init__(self, binary, home, options=()):
        env = dict(HOME=str(home), PATH="/usr/bin:/bin",
                   TMPDIR=str(home), BLOOD_BROWSER_TOKEN=uuid.uuid4().hex)
        self.start = now()
        self.process = subprocess.Popen(
            ["/bin/sh", "-c", 'exec 3<&0 4>&1 </dev/null >/dev/null; exec "$@"',
             "BarcProbe", str(binary), "--remote-debugging-pipe", "--no-startup-window",
             "--process-per-page", "--enable-back-forward-cache", "--allow-private-networks", *options],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env)
        self.serial = 0
        self.inbox = queue.Queue()
        self.events = []
        self.session = None
        self.frame = None
        threading.Thread(target=self.read, daemon=True).start()

    def read(self):
        buf = bytearray()
        while block := self.process.stdout.read1(262144):
            buf.extend(block)
            while (i := buf.find(b"\0")) >= 0:
                self.inbox.put((now(),json.loads(buf[:i])))
                del buf[:i+1]

    def send(self, op, args=None):
        self.serial += 1
        packet = dict(id=self.serial, method=op, params=args or {})
        if self.session:
            packet["sessionId"] = self.session
        self.process.stdin.write(json.dumps(packet).encode()+b"\0")
        self.process.stdin.flush()
        return self.serial

    def receive(self, timeout=12):
        stamp, msg = self.inbox.get(timeout=timeout)
        if "method" in msg:
            params = msg.get("params",{})
            if msg["method"] == "Page.screencastFrame":
                self.send("Page.screencastFrameAck",{"sessionId":params["sessionId"]})
                if self.frame: self.frame(stamp, params)
            self.events.append((round((stamp-self.start)/1e6,2),msg["method"],len(params.get("data",""))))
        return msg

    def call(self, op, args=None):
        key = self.send(op,args)
        while True:
            response = self.receive()
            if response.get("id") == key:
                if "error" in response:
                    raise RuntimeError(response["error"])
                return response["result"]

    def close(self):
        self.process.stdin.close()
        try: self.process.wait(timeout=3)
        except subprocess.TimeoutExpired:
            self.process.terminate()
            self.process.wait(timeout=5)
        if self.process.returncode != 0:
            print(self.process.stderr.read()[-512:].decode(errors="replace"))


def worker(pid):
    rows = subprocess.check_output(["ps","-axo","pid=,ppid=,rss=,time="],text=True)
    for row in rows.splitlines():
        fields = row.split()
        if len(fields)==4 and fields[1]==str(pid):
            parts = fields[-1].split(":")
            return int(fields[0]), round(int(fields[2])/1024,1), sum(float(s)*60**i for i,s in enumerate(parts[::-1]))
    return 0,0,0


def trial(binary,folder,server,seq,stream,trace):
    key=f"probe{seq}"
    url=f"http://127.0.0.1:{server.server_port}/shell?{key}"
    idx = folder / "Library/Caches/blood-browser/fonts.idx"
    cached = idx.is_file()
    b = Pipe(binary,folder)
    try:
        target = b.call("Target.createTarget",{"url":"about:blank"})["targetId"]
        b.session=b.call("Target.attachToTarget",{"targetId":target,"flatten":True})["sessionId"]
        b.call("Page.enable")
        b.call("Emulation.setDeviceMetricsOverride",{"width":1062,"height":820,"deviceScaleFactor":2,"mobile":False})
        start=now()
        b.send("Page.navigate",{"url":url})
        if stream: b.send("Page.startScreencast",{"format":stream,"maxFramesInFlight":1})
        k,done,result = compare.replies.get(timeout=20)
        assert key==k and result["total"]==46680 and result["height"]==143000
        post=now()
        b.call("Runtime.evaluate",{"expression":"1+1","returnByValue":True})
        latency=(now()-post)/1e6
        state=worker(b.process.pid)
        while now()-post < 1_250_000_000:
            try:b.receive(0.015)
            except queue.Empty: pass
        idle=worker(b.process.pid)
        stats=dict(cached=cached, stream=stream or "off",load=round((done-start)/1e6,1),
                   page=round((done-compare.starts[k])/1e6,1),ping=round(latency,1),
                   rss=state[1],cpu=round(state[2],2),rss_idle=idle[1],
                   cpu_idle=round(idle[2]-state[2],2), cache_written=idx.exists())
        if trace:
            print([(t,op.removeprefix("Page."),size) for t,op,size in b.events if op.startswith("Page.")],flush=True)
        return stats
    finally:b.close()


def main():
    arg=argparse.ArgumentParser()
    arg.add_argument("--binary",type=Path, default=compare.OUT/"barc-browser")
    arg.add_argument("--pairs",type=int,default=3)
    arg.add_argument("--stream",default="png")
    arg.add_argument("--trace",action="store_true")
    options=arg.parse_args()
    compare.starts={}
    compare.replies=queue.Queue()
    server=http.server.ThreadingHTTPServer(("127.0.0.1",0),compare.Handler)
    threading.Thread(target=server.serve_forever,daemon=True).start()
    stats=[]
    for pair in range(options.pairs):
        with tempfile.TemporaryDirectory(prefix="barc-probe-",dir="/private/tmp") as tmp:
            for i in range(4):
                row=trial(options.binary,Path(tmp),server,pair*4+i,options.stream if (i+pair)%2 else "",options.trace)
                print(row,flush=True)
                stats.append(row)
    for warm in [False,True]:
        for stream in ["off",options.stream]:
            rows=[r for r in stats if r["cached"]==warm and r["stream"]==stream]
            if rows: print(warm,stream,{k:statistics.median(r[k] for r in rows) for k in ("load","page","ping","rss","rss_idle","cpu_idle")})


if __name__=="__main__":
    main()
