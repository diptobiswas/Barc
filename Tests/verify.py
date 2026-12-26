"""Exercise Barc in fresh offscreen homes and retain a reproducible assertion log."""
import argparse
import hashlib
import json
import plistlib
import re
import subprocess
import sys
from pathlib import Path

from compare import OUT, build


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def identity():
    binary=build("app-path")
    app=binary.parents[2]
    assert app.name=="Barc.app" and binary.is_file()
    info=plistlib.loads((app/"Contents/Info.plist").read_bytes())
    assert info["CFBundleIdentifier"]=="com.dipto.studio.barc"
    helper=app/"Contents/Helpers/blood-browser"
    peer=app/"Contents/Helpers/barc-peer"
    manifest=json.loads((app/"Contents/Resources/Engine.json").read_text())
    subprocess.run(["codesign","--verify","--deep","--strict",app],check=True)
    links=subprocess.check_output(["otool","-L",binary,helper,peer],text=True)
    assert not re.search(r"WebKit|Chromium|Cra Framework|Chrome|CEF\.framework",links,re.I)
    return dict(build=info["CFBundleVersion"],app=sha(binary),engine=sha(helper),peer=sha(peer),
                upstream=manifest["inputs"]["base"],engine_unsigned=manifest["outputs"]["barc-browser"])


def run(group,opt,where):
    flags=[] if group=="main" else [f"--{group}-only"]
    if opt.https and group=="main": flags.append("--public-smoke")
    log=where/(group+".log")
    with log.open("w") as f:
        p=subprocess.run([sys.executable,Path(__file__).with_name("exercise.py"),*flags],
            text=True,stdout=f,stderr=subprocess.STDOUT)
    output=log.read_text(errors="replace").splitlines()
    home=next((Path(x[8:]) for x in output if x.startswith("Fixture ")),None)
    if not home or not (home/"output").is_file():
        raise RuntimeError(log.read_text()[-512:])
    (where/(group+".path")).write_text(str(home))
    passed=[s[5:] for s in output if s.startswith("PASS ")]
    failed=[s[5:] for s in output if s.startswith("FAIL ")]
    if p.returncode or not passed or failed:
        tail=(home/"output").read_text(errors="replace").splitlines()[-9:]
        raise RuntimeError(f"{group} exit {p.returncode}\n"+"\n".join(tail))
    print(group,len(passed),"assertions",home,flush=True)
    result=dict(assertions=passed,captures=sorted(x.name for x in home.glob("*.png")))
    if group in ("cascade","gallery","boost"):
        probes={"cascade":"cascade-output","gallery":"share-output","boost":"boost-result"}
        result["pi_boosts"]=json.loads((home/(probes[group]+".json")).read_text())
    if group in ("session","privatehistory","restorewindows"):
        result["session"]=json.loads((home/"session-result.json").read_text())
    if group=="peer":
        result["rtc"]=json.loads((home/"peer-report.json").read_text())
        peer=build("app-path").parents[2]/"Contents/Helpers/barc-peer"
        tests=subprocess.check_output([sys.executable,Path(__file__).with_name("peer_transport.py"),peer],text=True)
        result["assertions"].extend(x[5:] for x in tests.splitlines() if x.startswith("PASS "))
    if group=="audio":
        result["audio"]=json.loads((home/"audio-report.json").read_text())
    if group=="handoff":
        result["pi_handoff"]=json.loads((home/"handoff-result.json").read_text())
    if group=="elsewhere":
        result["pi_windows"]=json.loads((home/"elsewhere-result.json").read_text())
    if group=="layout":
        result["pi_layout"]=json.loads((home/"layout-result.json").read_text())
    if group=="frameplay":
        result["pi_media"]=json.loads((home/"pause-results.json").read_text())
        binary=build("app-path").parents[2]/"Contents/Helpers/blood-browser"
        reply=subprocess.check_output([sys.executable,Path(__file__).with_name("frame_protocol.py"),
                                       "--binary",binary],text=True).strip()
        assert reply.startswith("PASS "),reply
        result["pipe"]=reply[5:]
    if group=="favorites":
        result["pi_live"]=json.loads((home/"favorite-result.json").read_text())
    if group=="folders":
        result["pi_filter"]=json.loads((home/"folder-result.json").read_text())
    if group=="reference":
        result["reference"]=json.loads((home/"reference-report.json").read_text())
    return result


# main covers splits, media, site storage, windows, imports and navigation.
groups=["peer","audio","handoff","elsewhere","session","privatehistory","restorewindows","layout","frameplay","scriptmedia","scriptcontrols","scriptapp","scripttabs","scriptproperties","scripthistory","scriptstop","boardlibrary","boardcards","boardfiles","easel","notes","notefiles","notepanes","portrait","quotes","capture","markup","scraps","cascade","gallery","boost","zap","folders","favorites","cards","shutdown","reader","reference","popups","developer","input","ask","settings","keyfiles","bindings","chooser","commands","rest","find","links","peek","appearance","intro","main"]
focused=["sites","splits","windows","imports","media"]
if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("--https",action="store_true",help="Include a request to Example Domain in main.")
    parser.add_argument("--save",type=Path,default=OUT/"verification.json")
    parser.add_argument("--groups",nargs="+",choices=groups+focused,default=groups)
    opt=parser.parse_args()
    assert len(set(opt.groups))==len(opt.groups)
    testdir=OUT/(opt.save.stem+"-checks")
    testdir.mkdir(exist_ok=True,parents=True)
    report=identity()
    report["tests"]={}
    for group in opt.groups:
        report["tests"][group]=run(group,opt,testdir)
        check=identity()
        assert {k:report[k] for k in check}==check,"Application changed during verification"
    report["total"]=sum(len(row["assertions"]) for row in report["tests"].values())
    print("PASS",report["total"],"assertions in",len(report["tests"]),"runs")
    opt.save.write_text(json.dumps(report,indent=2,ensure_ascii=False)+"\n")
