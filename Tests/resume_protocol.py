"""Exercise park and resume over the actual Blood pipe with a loopback page."""
import base64
import http.server
import shutil
from pathlib import Path
import struct
import tempfile
import threading
from engine_probe import Pipe, now
from compare import OUT
from damage import Handler


def test(b,port):
    target=b.call("Target.createTarget",{"url":"about:blank"})["targetId"]
    def connect():
        b.session=None
        b.session=b.call("Target.attachToTarget",dict(targetId=target,flatten=True))["sessionId"]
        b.call("Page.enable")
        return b.session

    first=connect()
    def resize(width):
        b.call("Emulation.setDeviceMetricsOverride",dict(width=width,height=820,deviceScaleFactor=2,mobile=False))

    resize(978)
    b.send("Page.navigate",{"url":f"http://127.0.0.1:{port}/doc"})
    while not any(e[1]=="Page.loadEventFired" for e in b.events):
        b.receive()

    frames=[]
    b.frame=lambda stamp,p:frames.append((stamp,p))
    def next_frame(start,generation,kind,seq=1):
        while not frames:
            b.receive()
        at,frame=frames.pop(0)
        meta=frame["metadata"]
        assert meta["barcGeneration"]==generation and frame["sessionId"]==seq
        assert meta["barcSame"]==(kind=="same") and bool(frame["data"])==(kind!="same")
        assert meta["barcResume"]==(seq==1 and kind in ("same","strip","resize","image"))
        if frame["data"]:
            data=base64.b64decode(frame["data"],validate=True)
            width,height=struct.unpack(">II",data[16:24])
            assert width==meta["barcWidth"]
            assert height==meta["barcHeight"] if kind in ("full","resize","image") else height<meta["barcHeight"]
        print("PASS",generation,seq,kind,len(frame["data"]),"bytes",round((at-start)/1e6,2),"ms")

    def resume(generation,token,kind):
        t=now()
        b.send("Page.getLayoutMetrics")
        b.send("Page.startScreencast",dict(format="png",barcSurface=True,maxFramesInFlight=1,
                                         barcGeneration=generation,barcResume=token,barcResumeImage=kind in ("same","image")))
        next_frame(t,generation,kind)

    def end(keep=True):
        b.call("Page.stopScreencast",dict(barcRetain=keep))
        assert not frames

    def change(color):
        b.call("Runtime.evaluate",dict(expression=f"document.getElementById('block').style.background='{color}'"))

    resume(1,"","full")
    end()
    resume(2,"1:1","same")
    t=now()
    change("yellow")
    next_frame(t,2,"strip",2)
    end()
    change("blue")
    resume(3,"2:2","strip")
    end()
    resize(931)
    resume(4,"3:1","resize")
    end()
    resume(5,"4:2","full")
    end()
    resume(6,"4:1","full")
    end(False)
    resume(7,"6:1","full")
    end()
    second=connect()
    assert first!=second
    resume(8,"7:1","full")
    end()
    b.session=first
    resume(9,"8:1","full")
    end()
    change("pink")
    resume(10,"9:1","image")
    t=now()
    change("yellow")
    next_frame(t,10,"strip",2)
    end()
    resume(11,"10:2","same")
    end()
    for k in range(12,24):
        expected=["same","strip","full"][k%3]
        if expected=="strip":
            change("red" if k%2 else "green")
        resume(k,f"{k-1}:1" if expected!="full" else "",expected)
        end()


if __name__=="__main__":
    with tempfile.TemporaryDirectory(dir="/private/tmp") as tmp, \
        http.server.ThreadingHTTPServer(("127.0.0.1",0),Handler) as server:
        threading.Thread(target=server.serve_forever,daemon=True).start()
        home=Path(tmp)
        index=home/"Library/Caches/blood-browser/fonts.idx"
        index.parent.mkdir(parents=True)
        shutil.copyfile(OUT/"fonts.idx",index)
        pipe=Pipe(OUT/"barc-browser",home)
        try:
            test(pipe,server.server_port)
        finally:
            pipe.close()
            server.shutdown()
