"""Observe media-style binding lifetimes across normal iframe removal."""
import argparse
import http.server
import queue
import shutil
import tempfile
import threading
from pathlib import Path

from compare import OUT
from damage import Handler
from engine_probe import Pipe


def exercise(pipe, port):
    receive=pipe.receive
    events=[]
    dead=set()

    def track(*args,**kwargs):
        message=receive(*args,**kwargs)
        params=message.get("params",{})
        if message.get("method")=="Runtime.executionContextDestroyed":
            dead.add(params["executionContextId"])
        if message.get("method")=="Runtime.bindingCalled":
            who=params["executionContextId"]
            assert who not in dead, "Event arrived after disposal"
            events.append((who,params["payload"]))
        return message

    def settle():
        for _ in range(250):
            try:
                track(timeout=.15)
            except queue.Empty:
                return
        raise AssertionError("Frame did not settle")

    def send(source):
        response=pipe.call("Runtime.evaluate",dict(expression=source,returnByValue=True))
        assert "exceptionDetails" not in response,response
        settle()

    pipe.receive=track
    page=pipe.call("Target.createTarget",dict(url="about:blank"))["targetId"]
    pipe.session=pipe.call("Target.attachToTarget",dict(targetId=page,flatten=True))["sessionId"]
    pipe.call("Page.enable")
    pipe.call("Runtime.enable")
    pipe.call("Runtime.addBinding",dict(name="barcFixtureSignal"))
    pipe.call("Page.addScriptToEvaluateOnNewDocument",dict(source="""
        if (window!==top && location.pathname==="/movie") {
          barcFixtureSignal('movie');
          addEventListener('pagehide',()=>barcFixtureSignal('release'));
        }
    """))
    pipe.call("Page.navigate",dict(url=f"http://127.0.0.1:{port}/parent"))
    settle()
    send("barcFixtureSignal('parent')")
    main=events[-1][0]
    assert events==[(main,"parent")]
    for host in ("127.0.0.1","localhost")*2:
        events.clear()
        send(f"window.child=document.createElement('iframe');child.src='http://{host}:{port}/movie';document.body.append(child);true")
        source=events[-1][0]
        assert (source,"movie") in events and source!=main,(events,main)
        send("child.remove();true")
        send("barcFixtureSignal('still playing')")
        assert source in dead and events[-1]==(main,"still playing")
        assert all(key!=main for key,label in events if label!="still playing"),events
    print("PASS Parent retained its own media in four child removals on two loopback origins")


if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("--binary",type=Path,default=OUT/"barc-browser")
    args=parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="barc-frames-",dir="/private/tmp") as directory, \
            http.server.ThreadingHTTPServer(("127.0.0.1",0),Handler) as server:
        threading.Thread(target=server.serve_forever,daemon=True).start()
        home=Path(directory)
        fonts=home/"Library/Caches/blood-browser/fonts.idx"
        fonts.parent.mkdir(parents=True)
        shutil.copyfile(OUT/"fonts.idx",fonts)
        pipe=Pipe(args.binary,home)
        try:
            exercise(pipe,server.server_port)
        finally:
            pipe.close()
            server.shutdown()
