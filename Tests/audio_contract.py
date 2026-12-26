"""Short calibration signals only. No device input, system audio or site requests."""
import json
import math
import shutil
import struct
import subprocess
import wave
from pathlib import Path

from audio_protocol import verify_pcm, verify_joined, HERE


def prepare(home):
    for test in ("offline","audio","record"):
        shutil.copyfile(HERE/(test+"_probe.js"),home/(test+"_probe.js"))
    with wave.open(str(home/"sample.wav"),"wb") as writer:
        writer.setparams((1,2,24000,12000,"NONE",""))
        writer.writeframes(struct.pack("<12000h",*(round(8191*math.sin(math.pi*i/24)) for i in range(12000))))
    for suffix,codec in (("m4a","aac"),("mp3","libmp3lame")):
        subprocess.run(["ffmpeg","-nostdin","-hide_banner","-loglevel","error","-f","wav","-i",str(home/"sample.wav"),
            "-c:a",codec,"-b:a","96k",str(home/("sample."+suffix))],check=True)


def verify(home):
    report=json.loads((home/"audio-result.json").read_bytes())
    record=report["record"]
    pcm=verify_pcm(record.pop("base64"))
    verify_joined(record.pop("joined"),record["joinedFrames"])
    assert pcm["samples"]==record["frames"]
    assert report["offline"]["peakBin"]==32 and report["audio"]["mismatch"]==0
    assert 0.22<report["native"]["peak"]<0.28
    for ext in ("mp3","m4a","wav"):
        item=report[ext]
        assert item["sampleRate"]==16000 and item["channels"]==1 and 7300<=item["length"]<=9400,(ext,item)
        assert 0.20<item["peak"]<0.34 and abs(item["frequency"]-500)<2,(ext,item)
    record["wave"]=pcm
    (home/"audio-report.json").write_text(json.dumps(report))
    print("PASS",pcm["samples"],"stereo frames verified by an independent WAV parser",pcm["hz"],"Hz")
    print("PASS",record["slices"],"chunks joined into",record["joinedFrames"],"frames and decoded in full by FFmpeg")
    print("PASS measured the tone after WAV, MP3 and AAC decoding and rate conversion")
