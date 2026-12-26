"""Paired native runs. Both arms use the same lossless cache, one forces a full cast."""
from argparse import ArgumentParser
from pathlib import Path
import hashlib
import http.server
import json
from statistics import median
import queue
import threading

import compare
from surfaces import trial


def inspect(samples, count):
    variants=sorted({row.get("view","layer") for row in samples})
    assert len(samples)==2*(count+1)*len(variants)*len({s["role"] for s in samples})
    for name in variants:
        print(name)
        inspect_view([s for s in samples if s.get("view","layer")==name],count)


def inspect_view(samples,count):
    assert len({tuple(s["bitmap"]) for s in samples})==1
    for edit in [False,True]:
        active=[s for s in samples if s["edit"]==edit]
        for mode in sorted({s["role"] for s in active}):
            selected=[s for s in active if s["role"]==mode]
            assert sorted(s["pair"] for s in selected)==list(range(count+1))
            for t in selected:
                assert t["count"]==8 and t["matches"]==(7 if t["pair"]==0 else 0)
                assert len(t["response"])==len(t["wire"])==len(t["return_ms"])==7
                assert all((r=="same")==(n==0) for r,n in zip(t["response"],t["wire"]))
                if mode=="cold": assert set(t["response"])=={"full"}
                if edit: assert "same" not in t["response"]
            measured=[r for r in selected if r["pair"]]
            replies=[kind for r in measured for kind in r["response"]]
            kinds={kind:replies.count(kind) for kind in ["full","same","strip"]}
            if mode=="auto": assert kinds["full" if edit else "same"]>=count*5, kinds
            if mode=="resume": assert kinds["strip" if edit else "same"]>=count*5, kinds
            def mid(name):
                return round(median(v for sample in measured for v in sample[name]),3)
            print("changed" if edit else "unchanged",mode,kinds,
                  "sharp",mid("sharp_ms"),"fresh",mid("return_ms"),"wire",mid("wire"),
                  "MiB",round(median(r["rss_mib"] for r in measured),2))


def main():
    parser=ArgumentParser()
    parser.add_argument("--pairs",type=int,default=6)
    parser.add_argument("--save",type=Path)
    parser.add_argument("--read",type=Path)
    parser.add_argument("--auto",action="store_true",help="Also run the adaptive return policy")
    parser.add_argument("--views",action="store_true",help="Include the prior AppKit drawing path")
    opt=parser.parse_args()
    if opt.read:
        result=json.loads(opt.read.read_text())
        inspect(result["samples"],result["pairs"])
        return
    assert opt.save and 1<=opt.pairs<=30
    exe=compare.build("paint-path")
    compare.starts={}
    compare.replies=queue.Queue()
    runs=[]
    with http.server.ThreadingHTTPServer(("127.0.0.1",0),compare.Handler) as server:
        threading.Thread(target=server.serve_forever,daemon=True).start()
        for pair in range(opt.pairs+1):
            for edit in (False,True) if pair%2==0 else (True,False):
                modes=["cold","resume"]
                if opt.auto:
                    modes.append("auto")
                    offset=pair%3
                    modes=modes[offset:]+modes[:offset]
                if pair%2==int(edit): modes.reverse()
                for role in modes:
                    views=[True,False] if opt.views else [False]
                    if (pair+int(edit)+int(role=="cold"))%2: views.reverse()
                    for draw in views:
                        value=trial(exe,server.server_port,pair,role,edit,draw=draw)
                        value["view"]="draw" if draw else "layer"
                        runs.append(value)
        server.shutdown()
    output=dict(sha=hashlib.sha256(exe.read_bytes()).hexdigest(),pairs=opt.pairs,samples=runs)
    opt.save.write_text(json.dumps(output,indent=2)+"\n")
    inspect(runs,opt.pairs)


if __name__=="__main__":
    main()
