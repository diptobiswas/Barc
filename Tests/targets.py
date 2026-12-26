"""Index Pi Preview 15's source-only reference scenarios. Never run its harness."""
from collections import Counter
from pathlib import Path
import argparse
import json
import re
import subprocess

from compare import OUT

PIN="c2606bd139523a2afeec5efd4eca70b65cf21f53"
REF=OUT.parent/"barc-ref"
FOLDER="Tests/Scenarios"
HEADERS={"expect-log","reject-log","expect-file","reject-file","until-log"}


def git(*args,**opts):
    return subprocess.check_output(["git","-C",REF,*args],**opts)


def sources():
    # Read exactly the target's Git objects. Worktree files may be absent,
    # modified or include generated fixtures and third-party executables.
    blobs={}
    for record in git("ls-tree","-r",PIN,"--",FOLDER).decode().splitlines():
        metadata,path=record.split("\t",1)
        if not path.endswith(".scenario"):
            continue
        kind,obj,sha=metadata.split(" ")
        assert kind=="100644" and obj=="blob"
        name=path[len(FOLDER)+1:-len(".scenario")]
        assert name not in blobs
        blobs[name]=sha
    assert len(blobs)==1882
    raw=git("cat-file","--batch",input=("".join(sha+"\n" for sha in blobs.values())).encode())
    offset=0
    for name,sha in blobs.items():
        end=raw.index(b"\n",offset)
        obj,kind,size=raw[offset:end].split()
        assert obj.decode()==sha and kind==b"blob"
        offset=end+1
        yield name,sha,raw[offset:offset+int(size)].decode()
        offset+=int(size)+1
    assert offset==len(raw)


def priority(name):
    return bool(re.match(r"pi(?:[0-9]+)?-",name))


def commands(body):
    for line in body.splitlines():
        line=line.strip()
        if line and not line.startswith("#"):
            yield line


def summarize(entries):
    lines=[line for _,_,body in entries for line in commands(body)]
    checks=Counter(line.split()[0] for line in lines if line.split()[0] in HEADERS)
    actions=Counter(key for line in lines for key in re.findall(r"cra://action/([\w-]+)",line))
    probes=Counter(key for line in lines for key in re.findall(r"cra://debug\?(\w+)",line))
    return dict(files=len(entries),expectations=dict(checks),action_count=len(actions),
                actions=dict(actions.most_common()),probes=dict(probes.most_common()))


def inventory():
    entries=list(sources())
    focus=[row for row in entries if priority(row[0])]
    return dict(pi=PIN,tree=git("rev-parse",PIN+":"+FOLDER).decode().strip(),
                all=summarize(entries),pi_named=summarize(focus))


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cases",nargs="*")
    parser.add_argument("--save",type=Path)
    parser.add_argument("--match",type=str)
    opts=parser.parse_args()
    if opts.match:
        for name,_,body in sources():
            if re.search(opts.match,name): print(name)
    elif opts.cases:
        rows={name:body for name,_,body in sources() if name in opts.cases}
        for name in opts.cases:
            print(name)
            for line in commands(rows[name]): print(" ",line)
    else:
        data=inventory()
        for key in ["all","pi_named"]:
            values=data[key]
            print(key,values["files"],"scenarios,",sum(values["expectations"].values()),
                  "expectation directives,",values["action_count"],"different action names")
        if opts.save:
            opts.save.write_text(json.dumps(data,indent=2,ensure_ascii=False)+"\n")
