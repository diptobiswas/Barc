"""Exercise the Blood audio primitives inside an actual JS realm and decode recorded bytes independently."""
import argparse
import base64
import io
import json
import math
import struct
import subprocess
import tempfile
import wave
from pathlib import Path

from compare import OUT
from engine_probe import Pipe

HERE=Path(__file__).resolve().parent
ASSETS=HERE.parent/"Resources"


def read(b,expr):
    r=b.call("Runtime.evaluate",{"expression":expr,"returnByValue":True,"awaitPromise":True})
    if "exceptionDetails" in r:raise RuntimeError(str(r["exceptionDetails"])[:600])
    return r["result"].get("value")


def verify_pcm(encoded):
    data=base64.b64decode(encoded,validate=True)
    with wave.open(io.BytesIO(data)) as audio:
        assert audio.getnchannels()==2 and audio.getsampwidth()==2 and audio.getframerate()==16000
        count=audio.getnframes()
        assert 512<=count<=48000,count
        pcm=struct.unpack("<%dh"%(2*count),audio.readframes(count))
        assert pcm[::2]==pcm[1::2]
        peak=max(map(abs,pcm))
        rms=math.sqrt(sum(v*v for v in pcm)/len(pcm))
        assert 8160<=peak<=8200 and 5000<rms<6000,(peak,rms)
        crossings=[i for i in range(1,count) if pcm[2*i]>0>=pcm[2*i-2]]
        frequency=16000*(len(crossings)-1)/(crossings[-1]-crossings[0])
        assert abs(frequency-500)<1,frequency
        return dict(samples=count,peak=peak,rms=round(rms,2),hz=round(frequency,2),channels=2)


def verify_joined(encoded,frames):
    stream=base64.b64decode(encoded,validate=True)
    assert len(stream)==44+frames*4 and stream.count(b"RIFF")==1
    assert stream[4:8]==stream[40:44]==b"\xff"*4
    data=subprocess.run(["ffmpeg","-hide_banner","-loglevel","error","-f","wav","-i","pipe:0",
                         "-f","s16le","pipe:1"],input=stream,check=True,capture_output=True)
    assert data.stdout==stream[44:],"Another decoder could not read all time slices"


def run(binary):
    with tempfile.TemporaryDirectory() as scratch:
        b=Pipe(binary,Path(scratch))
        try:
            target=b.call("Target.createTarget",{"url":"about:blank"})["targetId"]
            b.session=b.call("Target.attachToTarget",{"targetId":target,"flatten":True})["sessionId"]
            b.call("Page.enable")
            b.call("Runtime.enable")
            assert read(b,"typeof __barcAudio")=="undefined","The native must be restricted to Barc"
            b.call("Runtime.addBinding",{"name":"__barcNative"})
            b.call("Page.addScriptToEvaluateOnNewDocument",{"source":(ASSETS/"AudioEntry.js").read_text(),"runImmediately":True})
            names=read(b,"[typeof AudioContext,typeof OfflineAudioContext,typeof MediaRecorder,typeof __barcAudioEvent]")
            assert names==["function","function","function","undefined"],names
            bad=read(b,"""
                (()=>{
                  let failures=0;
                  for(const args of [[1,[],[],[],30],[30],[2,new ArrayBuffer(8),new ArrayBuffer(2),new ArrayBuffer(1),1e12]])
                    try {__barcAudio(...args)} catch(e){failures++}
                  return failures
                })()
            """)
            assert bad==3,bad
            print("PASS restricted native, deferred installation and invalid input",flush=True)
            for stage in ("offline","audio","record"):
                js=(HERE/f"{stage}_probe.js").read_text()
                result=read(b,js)
                assert isinstance(result,dict) and "error" not in result,result
                if stage=="record":
                    result["wav"]=verify_pcm(result.pop("base64"))
                    verify_joined(result.pop("joined"),result["joinedFrames"])
                print("PASS",stage,json.dumps(result,ensure_ascii=False)[:600],flush=True)
        finally:b.close()


if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("--binary",type=Path,default=OUT/"barc-browser")
    run(parser.parse_args().binary.resolve())
