"""Validate the rendering and memory measurements together before reporting."""
from argparse import ArgumentParser
import json
import math
from pathlib import Path
from statistics import median

from paint import expected

def compare_values(label,before,after):
    assert 0<len(before)==len(after)
    assert all(x>=0 and math.isfinite(x) for x in before+after)
    old=median(before)
    new=median(after)
    assert old>0
    print(f"{label} ({len(before)} per side) {old:.3f} -> {new:.3f}, {100*(new/old-1):+.2f}%")

def ordered(rows,key,role):
    def select(value):
        return [r for r in sorted(rows,key=lambda r:r["pair"]) if r[role]==value and r["pair"]]
    a,b=select("before"),select("after")
    assert [r["pair"] for r in a]==[r["pair"] for r in b]==list(range(1,len(a)+1))
    return [r[key] for r in a],[r[key] for r in b]

def report(prefix):
    def read(kind):
        return json.loads(Path(f"{prefix}-{kind}.json").read_text())
    canv=read("canvas")
    assert canv["builds"]["before"] != canv["builds"]["after"]
    canvas=canv["samples"]
    assert all(row["image_checks"]==3 and row["frames"]==len(row["delay_ms"])+2
               and row["idle_seconds"]>=1 for row in canvas)
    compare_values("Canvas % of one core",*ordered(canvas,"idle_percent","role"))
    times=ordered(canvas,"delay_ms","role")
    compare_values("JS change to pipe frame ms",*[sum(lists,[]) for lists in times])
    print("Canvas image comparisons",sum(row["image_checks"] for row in canvas))
    selection=read("selection")
    assert selection["builds"]["before"]!=selection["builds"]["after"]
    assert all(m["images"]==(20 if m["role"]=="after" else 9) and
               len(m["selection_ms"])==8 for m in selection["samples"])
    compare_values("Range change to pipe frame ms",*[sum(group,[]) for group in
                   ordered(selection["samples"],"selection_ms","role")])
    print("Field update ms",median(ms for m in selection["samples"] for ms in m["field_ms"]))
    print("Selection image comparisons",sum(m["images"] for m in selection["samples"]))
    tabs=read("tabs")
    rows=tabs["samples"]
    assert len({tuple(m["bitmap"]) for m in rows})==1
    assert all(m["count"]==8 and len(m["return_ms"])==7 and m["processes"]>=10 for m in rows)
    assert all(len(m["sharp_ms"])==7 and all(0<a<=b for a,b in zip(m["sharp_ms"],m["return_ms"]))
               for m in rows)
    assert {m["role"] for m in rows}=={"before","thumbnail","after"}
    for field in ["rss_mib","app_mib","bytes","return_ms","sharp_ms"]:
        groups=ordered(rows,field,"role")
        gray=[m[field] for m in rows if m["role"]=="thumbnail" and m["pair"]]
        assert len(gray)==len(groups[0])
        if field.endswith("_ms"):
            groups=[sum(sets,[]) for sets in groups]
            gray=sum(gray,[])
        compare_values(f"Eight tabs {field}",*groups)
        print("Thumbnail only",round(median(gray),3))
    runs=read("paint"),read("paint-reverse")
    assert not runs[0]["reverse"] and runs[1]["reverse"]
    assert runs[0]["builds"]==runs[1]["builds"]
    for mode in ["before","after"]:
        assert runs[0]["builds"][mode]["digest"]==tabs["sha"]
    for width,height in [(320,240),(720,540)]:
        proof=expected(width,height)
        series=[]
        for run in runs:
            batch=[r for r in run["samples"] if r["check"][0]==width]
            assert len(batch)==(run["pairs"]+1)*2
            assert all(r["check"]==proof and r["pixels"]==4*width*height and
                       0<r["after_canvas_ms"]<r["request_ms"]<r["launch_ms"] for r in batch)
            print("Discarded nonmatching frames",sum(r["skipped"] for r in batch))
            series.append(batch)
        for field in ["canvas_ms","after_canvas_ms","launch_ms"]:
            columns=zip(*(ordered(batch,field,"reader") for batch in series))
            compare_values(f"{width} x {height} {field}",*[sum(col,[]) for col in columns])

if __name__=="__main__":
    p=ArgumentParser()
    p.add_argument("prefix",type=Path)
    report(p.parse_args().prefix)
