import json
import base64
import subprocess
import threading
import queue
import pathlib
import re
import sys
import time
import math
import struct

def run(path):
    p=subprocess.Popen([str(path),"--document"],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
    lines=queue.Queue()
    def reader():
        for line in p.stdout:lines.put(json.loads(line))
        lines.put({"EOF":True})
    threading.Thread(target=reader,daemon=True).start()
    events=[]
    seq=0
    def receive():
        r=lines.get(timeout=7)
        if r.get("EOF"):raise RuntimeError(p.stderr.read().decode()[:300])
        if "event" in r:events.append(r)
        return r
    def command(pc,action,expected=None,**kwargs):
        nonlocal seq
        seq+=1
        p.stdin.write(json.dumps(dict(id=pc,seq=seq,action=action,**kwargs)).encode()+b"\n")
        p.stdin.flush()
        while True:
            r=receive()
            if r.get("seq")==seq:
                assert r.get("error")==expected,(r.get("error"),expected,pc,action)
                return r.get("value")
    def take(pc,event,condition=lambda x:True):
        while True:
            for i,r in enumerate(events):
                if r.get("id")==pc and r.get("event")==event and condition(r.get("value")):
                    events.pop(i);return r["value"]
            receive()
    try:
        command(1,"open",iceServers=[{"urls":["stun:stun.invalid"]}],expected="NotAllowedError")
        command(1,"open")
        command(2,"open")
        command(1,"track",handle=1,track="audio",stream="left")
        command(1,"channel",label="link",handle=2,options={"ordered":True,"protocol":"barc-data"})
        offer=command(1,"offer")
        assert offer["type"]=="offer" and "m=audio" in offer["sdp"] and "m=application" in offer["sdp"]
        command(1,"local",description=offer)
        command(2,"remote",description=offer)
        answer=command(2,"answer")
        command(2,"local",description=answer)
        command(1,"remote",description=answer)
        aliases=[]
        for pc in (1,2):
            c=take(pc,"candidate")
            assert c and re.search(r" [0-9a-f-]+\.local \d+ typ host",c["candidate"]),type(c)
            assert not re.search(r"(\d{1,3}\.){3}\d{1,3}",c["candidate"])
            alias=c["candidate"].split()[4]
            assert alias not in aliases
            aliases.append(alias)
            for not_issued in ("127.0.0.1","forbidden.local"):
                bad=dict(c,candidate=c["candidate"].replace(alias,not_issued))
                command(3-pc,"candidate",candidate=bad,expected="NotAllowedError")
            command(3-pc,"candidate",candidate=c)
            assert take(pc,"candidate")==None
        print("PASS offer, answer, scoped names, address restrictions and ICE completion",flush=True)
        for pc in (1,2):take(pc,"connection",lambda s:s=="connected")
        incoming=take(2,"channel")
        assert incoming["protocol"]=="barc-data"
        other=incoming["handle"]
        for pc in (1,2):take(pc,"channelopen")
        print("PASS ICE and DTLS connected and SCTP data channels open",flush=True)
        for pc,handle,payload,text in [(1,2,"Héllø 👋".encode(),True),(2,other,bytes(range(256))*80,False)]:
            command(pc,"send",handle=handle,data=base64.b64encode(payload).decode(),text=text)
            msg=take(3-pc,"message")
            assert base64.b64decode(msg["data"])==payload and msg["text"]==text
        stats=command(1,"stats")
        assert any(s["type"]=="data-channel" and s["bytesReceived"]==20480 for s in stats)
        print("PASS exchanged Unicode and 20 KiB binary data and measured the received bytes",flush=True)
        pcm=struct.pack("<1920h",*(round(8191*math.sin(math.pi*(i//2)/48)) for i in range(1920)))
        for _ in range(14):
            command(1,"samples",handle=1,data=base64.b64encode(pcm).decode())
            time.sleep(.020)
        t=take(2,"track")
        assert t["stream"]=="left" and t["track"]=="audio" and t["kind"]=="audio"
        samples=[]
        for i in range(12):
            packet=take(2,"samples")
            assert packet["handle"]==t["handle"]
            samples.extend(struct.unpack("<1920h",base64.b64decode(packet["data"]))[::2])
        crossings=[i for i in range(1921,len(samples)) if samples[i-1]<=0<samples[i]]
        tone=48000*(len(crossings)-1)/(crossings[-1]-crossings[0])
        assert abs(tone-500)<2 and 6900<max(samples)<11500,(tone,max(samples))
        print("PASS",len(samples),"Opus frames over SRTP at",round(tone,2),"Hz",flush=True)
        command(1,"removeTrack",handle=1)
        command(1,"closeChannel",handle=2)
        take(2,"channelclose")
        command(1,"close")
        command(2,"close")
        print("PASS peer and channel cleanup",flush=True)
    except:
        print([(e.get("id"),e.get("event"),str(e.get("value"))[:27]) for e in events][-12:])
        raise
    finally:
        p.stdin.close()
        try:p.wait(timeout=3)
        except subprocess.TimeoutExpired:p.kill();p.wait()
        assert p.returncode==0,p.returncode

if __name__=="__main__":
    run(pathlib.Path(sys.argv[1]).resolve())
