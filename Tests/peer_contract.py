"""Evaluate the two source-pinned Pi predicates. Start no Pi process."""
import hashlib
import json
import re
import shutil
from pathlib import Path
from targets import git,PIN,FOLDER


def prepare(home):
    raw=git("show",PIN+":"+FOLDER+"/webrtc-candidates-without-stun.scenario")
    assert hashlib.sha256(raw).hexdigest()=="9e296b60bb752913c1623b36c570f4e6105a3746701624867fd22371bcca0d7b"
    probes=dict(re.findall(r"^cra://debug\?pageEval=(\w+)&js=(.+)$",raw.decode(),re.M))
    assert set(probes)=={"gather","candidates"}
    for key,js in probes.items():(home/("pi-"+key+".js")).write_text(js)
    shutil.copyfile(Path(__file__).with_name("peer_probe.js"),home/"peer_probe.js")


def verify(home,requests):
    report=json.loads((home/"peer-report.json").read_text())
    assert requests.count("n=webrtc")==1,requests
    assert report["gather"]=="gathering"
    assert report["candidates"]=="candidates some local-name no-private-ip"
    assert report["network"] is False
    result=report["peer"]
    assert result["bytes"]==8192 and result["text"]=="Hi, café ⚓"
    assert result["stats"] and result["masked"] and result["sdpMasked"]
    assert result["frames"]>=4800 and abs(result["hz"]-500)<3
    assert result["states"]==["connected","connected","stable","stable"]
    assert report["launched"]==report["released"] and report["released"]>=3
    print("PASS Pi’s no-STUN checks and a single request for the reference path")
    print("PASS joined data and audio checks through two connections in the same document")
