"""Run pinned Pi gestures against isolated Barc sessions and check Pi log predicates."""
import json
import re
from pathlib import Path
from layout_contract import reviewed

scenarios={
    "history-twice":"c6cef9f45dac24f094754bae9780b37a4a9aecf3",
    "private-twice":"285097a987c701bc3748906d47282de4a502fa13",
    "private-restart":"3f7d104ec6e369f8d2013148785c79ea6a698f69",
    "history-audit":"5213ee0127f8b92b9f6a31516f9d3397b928b5d9",
}


def source(name):
    return reviewed("Tests/Scenarios/pi-"+name+".scenario",scenarios[name])


def prepare(home,port,group):
    if group=="session":
        code=source("history-twice")
        gestures=[json.loads(x)["expression"] for x in re.findall(r"Runtime.evaluate&params=(.+)",code)]
        assert len(gestures)==3 and code.count("\nrelaunch\n")==2
        (home/"gestures.json").write_text(json.dumps([
            x.replace("$"+"{PAGE}",f"http://127.0.0.1:{port}/page.html") for x in gestures]))
        return [code]
    if group=="privatehistory":
        return [source(n) for n in ("private-restart","private-twice","history-audit")]
    return []


def inspect(home,group,i):
    workspace=home/"workspace.json"
    record=home/"workspace.resume"
    for path in (workspace,record):
        assert path.is_file() and path.stat().st_mode & 0o777 == 0o600
    saved=json.loads(record.read_text())
    assert (len(saved["windows"])==1 if group!="restorewindows" or i==2 else len(saved["windows"])==2)
    if group=="privatehistory":
        assert b"n=main" in workspace.read_bytes()
        for path in home.rglob("*"):
            if not path.is_symlink() and path.is_file() and path.name not in ("output","session-events"):
                assert b"pi-incognito-47953" not in path.read_bytes(),path.relative_to(home)
    if group=="session" and i<2:
        visits=[v["history"] for v in saved["visits"] if v["history"]["index"]==1]
        assert len(visits)==1 and visits[0]["top"]==1500,visits
        assert b"do-not-restore" not in record.read_bytes()


def verify(home,group,contracts,requests):
    events=(home/"session-events").read_text().splitlines()
    hits=[]
    if group=="privatehistory":
        assert requests.count("n=pi-incognito-47953")==1,requests
    for code in contracts:
        for pattern in re.findall(r"^expect-log (.+)$",code,re.M):
            if not pattern.startswith(("back ","scroll ","opens with ","browser windows ","command bar rows ")):continue
            assert any(re.search(pattern,s) for s in events),(pattern,events)
            if pattern not in hits:hits.append(pattern)
    if group in ("session","privatehistory"):assert len(hits)>=7
    report={"events":events,"predicates":hits,"relaunches":2}
    (home/"session-result.json").write_text(json.dumps(report))
