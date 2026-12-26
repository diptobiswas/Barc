"""The first cast must wait for a short page and still show a slow page promptly."""
import http.server
import json
import shutil
import subprocess
import tempfile
import threading
from pathlib import Path
from time import perf_counter_ns as now
from compare import OUT
from engine_probe import Pipe


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self,*args):
        pass
    def do_GET(self):
        if self.path.startswith("/finish.js"):
            self.server.script.set()
            self.server.release.wait(3)
            data=b"document.body.style.backgroundColor='rgb(25, 96, 180)';document.title='finished'"
            mime="application/javascript"
        else:
            if self.path=="/slow-headers":
                # No document bytes available until after the paint budget.
                self.server.headers_sent.wait(.27)
                self.server.headers_time=now()
            data=b"""<!doctype html><meta charset=utf-8><title>initial</title>
            <style>body{background:rgb(130,210,190);font:24px system-ui}</style>
            <body>Already committed<script src="/finish.js"></script>"""
            mime="text/html"
        self.send_response(200)
        self.send_header("Content-Type",mime)
        self.send_header("Content-Length",str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def run(home,server,wait_long,headers=False):
    server.release.clear()
    server.script.clear()
    pipe=Pipe(OUT/"barc-browser",home)
    frames=[]
    pipe.frame=lambda timestamp,args:frames.append((timestamp,args))
    def frame_after(count):
        while len(frames)<=count:
            pipe.receive(timeout=4)
        return frames[count]
    try:
        url=f"http://127.0.0.1:{server.server_port}/"+('slow-headers' if headers else 'story')
        target=pipe.call("Target.createTarget",dict(url="about:blank"))["targetId"]
        pipe.session=pipe.call("Target.attachToTarget",dict(targetId=target,flatten=True))["sessionId"]
        pipe.call("Page.enable")
        pipe.call("Emulation.setDeviceMetricsOverride",dict(width=600,height=320,deviceScaleFactor=1,mobile=False))
        start=now()
        pipe.send("Page.navigate",dict(url=url))
        pipe.send("Page.startScreencast",dict(format="png",maxFramesInFlight=1,barcSurface=True,
                                             barcGeneration=1,barcAwaitLoad=True))
        assert server.script.wait(2),"script never requested"
        if not wait_long:
            # The script keeps the document incomplete for a few frames.
            threading.Event().wait(.072)
            released=now()
            server.release.set()
        first,params=frame_after(0)
        elapsed=(first-start)/1e6
        rows=[dict(cast=params)]
        if wait_long:
            assert 160<=elapsed<1100,elapsed
            if headers:assert first>server.headers_time,"previous document sent during navigation"
            rows.append(dict(shot=pipe.call("Page.captureScreenshot",dict(format="png"))))
            server.release.set()
            _,second=frame_after(1)
            rows.append(dict(cast=second))
        else:
            assert first>released,"intermediate document drawn before script"
        result=pipe.call("Runtime.evaluate",dict(expression="document.title",returnByValue=True))
        assert result["result"]["value"]=="finished",result
        rows.append(dict(shot=pipe.call("Page.captureScreenshot",dict(format="png"))))
        file=home/"captures.json"
        file.write_text(json.dumps(rows))
        checks=subprocess.check_output([OUT/"framecheck",file],text=True)
        assert f"PASS {2 if wait_long else 1} reference images" in checks,checks
        print("PASS", "delayed headers" if headers else "streaming" if wait_long else "complete",round(elapsed,2),checks.splitlines()[-1])
    finally:
        server.release.set()
        pipe.close()


if __name__=="__main__":
    base=Path(__file__).resolve().parents[1]
    subprocess.run(["swiftc","-O",base/"Mac/Frames.swift",base/"Tests/CompareFrames.swift",
                    "-o",OUT/"framecheck"],check=True)
    with http.server.ThreadingHTTPServer(("127.0.0.1",0),Handler) as server:
        server.headers_sent=threading.Event()
        server.release=threading.Event()
        server.script=threading.Event()
        threading.Thread(target=server.serve_forever,daemon=True).start()
        try:
            for long,headers in [(False,False),(True,False),(True,True)]:
                with tempfile.TemporaryDirectory(prefix="barc-paint-",dir="/private/tmp") as tmp:
                    home=Path(tmp)
                    idx=home/"Library/Caches/blood-browser/fonts.idx"
                    idx.parent.mkdir(parents=True)
                    shutil.copyfile(OUT/"fonts.idx",idx)
                    run(home,server,long,headers)
        finally:
            server.shutdown()
