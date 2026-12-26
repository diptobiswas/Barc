"""Bidirectional renderer regression test. All content is synthetic and offline."""
import argparse
import queue
from pathlib import Path
import shutil
import tempfile
import time

from engine_probe import Pipe
from compare import OUT

parser = argparse.ArgumentParser()
parser.add_argument("--binary",type=Path,default=OUT/"barc-browser")
parser.add_argument("--rounds",type=int,default=20)
opt = parser.parse_args()
with tempfile.TemporaryDirectory(prefix="barc-probe-",dir="/private/tmp") as tmp:
    folder = Path(tmp)
    idx = folder/"Library/Caches/blood-browser/fonts.idx"
    idx.parent.mkdir(parents=True)
    shutil.copyfile(OUT/"fonts.idx",idx)
    b = Pipe(opt.binary,folder)
    try:
        t = b.call("Target.createTarget",{"url":"about:blank"})["targetId"]
        b.session = b.call("Target.attachToTarget",{"targetId":t,"flatten":True})["sessionId"]
        b.call("Page.enable")
        b.call("Emulation.setDeviceMetricsOverride",dict(width=986,height=740,deviceScaleFactor=2,mobile=False))
        b.call("Runtime.evaluate",dict(expression="""
           document.body.innerHTML=Array.from({length:240},(_,i)=>'<p style="margin:0;color:hsl('+
           (i*23%360)+'deg 90% 40%)">'+(i+1)+'. An ordinary paragraph displayed on the page.</p>').join('');
           document.body.offsetHeight
        """))
        observed = 0
        for i in range(opt.rounds):
            # Buffer a normal page-size stylesheet edit while a snapshot is in progress.
            rules = (".item-%d {color:#2768fa}" % i) * 980
            draw = b.send("Page.captureScreenshot",{"format":"png"})
            edit = b.send("Runtime.evaluate",dict(expression=f"""
                let element{i}=document.createElement('style');
                element{i}.textContent='{rules}';document.head.appendChild(element{i});
                element{i}.textContent.length
            """,returnByValue=True))
            need = {draw,edit}
            deadline = time.monotonic()+4
            while need:
                msg = b.receive(max(.01,deadline-time.monotonic()))
                if msg.get("id") not in need:
                    continue
                need.remove(msg["id"])
                if msg["id"] == draw:
                    image = msg["result"]["data"]
                    assert image.startswith("iVBOR") and len(image) > 65536
                else:
                    assert msg["result"]["result"]["value"] == len(rules), msg
            observed += 1
        print("PASS",observed,"simultaneous snapshot and stylesheet exchanges")
    except queue.Empty:
        print("FAIL transport did not deliver both replies at exchange",observed+1,flush=True)
        b.process.kill()
        raise SystemExit(1)
    finally:
        b.close()
