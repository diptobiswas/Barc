"""Replay the pinned self-addressed AppleScript scenarios with loopback pages."""
import json
import hashlib
import re
from collections import Counter
from pathlib import Path
import xml.etree.ElementTree as ET
from urllib.parse import unquote
from targets import PIN, git

SOURCES={
    "app":"ab51db67cb7619e518526b0ab3bafb0f17cadafb",
    "tabs":"92fdbb8e48ca9c992ea07e1d3f353e4f010c0e3f",
    "properties":"11afc77ae154ed8a7ea2c262f85f07650958643b",
    "history":"306b3ad14228fdda4bd174afa4b6842bba48d9a3",
    "stop":"be86b8616874c44504eb14a2949c7f712cd6a565",
}


def read(name):
    blob=SOURCES[name]
    file={"app":"applescript","tabs":"applescript-every-space"}.get(name,"pi-script-"+name)
    key=f"{PIN}:Tests/Scenarios/{file}.scenario"
    if git("rev-parse",key).decode().strip()!=blob:
        raise ValueError("Unreviewed scripting scenario")
    raw=git("show",key).decode()
    seed=json.loads(re.search(r"^seed sidebar.json (.*)$",raw,re.M)[1]) if name!="app" else {"spaces":[]}
    spaces=[dict(name=x["title"],uid=x["id"]) for x in seed["spaces"]]
    scripts=[unquote(x) for x in re.findall(r"debug\?applescript=([^\r\n]+)",raw)]
    assert all(t.startswith("tell current application") and "tell application " not in t for t in scripts)
    expressions=[json.loads(x)["expression"].replace("%26","&") for x in
                 re.findall(r"Runtime.evaluate&params=(.*)",raw)]
    inputs=dict(scripts=scripts,expressions=expressions,spaces=spaces)
    expected=re.findall(r"^expect-log (?:Cra )?applescript → (.*)$",raw,re.M)
    pages=re.findall(r'^expect-log "value":"(.*)"$',raw,re.M)
    data=json.dumps(inputs,sort_keys=True,separators=(",",":")).encode("ascii")
    return data,expected,pages


def compare_terms():
    def entries(data):
        root=ET.fromstring(data)
        return Counter((owner.get("name") if owner.tag!="suite" else "",child.tag,child.get("name"),child.get("code"))
                       for owner in root.iter() for child in owner if child.get("code") and child.tag!="suite")
    pi=entries(git("show",PIN+":resources/Cra.sdef"))
    local=entries((Path(__file__).resolve().parents[1]/"Resources/Barc.sdef").read_bytes())
    assert not pi-local,pi-local
    print("PASS",sum(pi.values()),"AppleScript names and event codes agree within their Pi dictionary owners")


def prepare(home,group):
    if group=="scriptapp":
        compare_terms()
    name=group.removeprefix("script")
    payload,expected,probes=read(name)
    (home/"script-input.json").write_bytes(payload)
    return expected,probes


def verify(home,patterns):
    actual=json.loads((home/"script-results.json").read_text())
    total=0
    for key,checks in zip(("answers","pages"),patterns):
        found=actual[key]
        assert len(checks)==len(found),(key,found,checks)
        # Some scripts return the last pair of lines in the opposite order.
        # Consume each answer exactly once. Match broad patterns last.
        unseen=list(found)
        for pattern in sorted(checks,key=lambda x:".*" in x):
            value=next((x for x in unseen if re.fullmatch(pattern,x)),None)
            assert value is not None,(key,pattern,found)
            unseen.remove(value)
            total+=1
    print(f"PASS {total} Pi predicates matched actual Apple event replies and Blood page results")


def pause_fixture():
    path=PIN+":Tests/Fixtures/Pages/pause-media.html"
    assert git("rev-parse",path).decode().strip()=="18fe7064f49d6ba9e07310c4265f1b4b1b3dcc37"
    content=git("show",path)
    return {"/pause-media.html?"+name:(content,"text/html") for name in ("tab=one","tab=four","child=1")}


def check_pause(home):
    path=PIN+":Tests/Scenarios/pause-all-media.scenario"
    assert git("rev-parse",path).decode().strip()=="fbdcf9d484b73e4582ca80d93501f994acbecf59"
    patterns=set(re.findall(r'^expect-log ("value":"(?:started|one |four |resumed).*)$',git("show",path).decode(),re.M))
    values=json.loads((home/"pause-results.json").read_text())
    assert len(patterns)==len(values)==5
    for check in patterns:
        assert any(re.search(check,json.dumps({"value":v},separators=(",",":"))) for v in values),(check,values)
    print("PASS Verified five media-state checks from Pi’s pause scenario")


if __name__=="__main__":
    for name in SOURCES:
        payload,expected,pages=read(name)
        data=json.loads(payload)
        print(name,hashlib.sha256(payload).hexdigest(),len(data["scripts"]),len(data["expressions"]),len(expected),len(pages))
        print(data["spaces"],expected)
