"""Summarize first appearances in instrumented offscreen launches."""
import argparse
import json
from pathlib import Path
from statistics import median


def costs(row):
    events=row["milestones"]
    keys=["begin","appkit","launched","menu","store","window","hosting","installed",
          "windowReady","create","created","attached","navigate","loaded","raster","decoded"]
    assert all(key in events for key in keys)
    return dict(appkit=events["appkit"]-events["begin"],
                window=events["windowReady"]-events["window"],
                requested=events["create"],available=events.get("available"),
                handled=events["created"],navigate=events["navigate"],
                loaded=events["loaded"],decode=events["decoded"]-events["raster"],
                total=row["first_frame_ms"])


if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("files",nargs="+",type=Path)
    parser.add_argument("--save",type=Path)
    options=parser.parse_args()
    runs={}
    for path in options.files:
        samples=json.loads(path.read_text())
        assert all(s["check"]["links"]==24 and s["app"]=="Barc" and s["pair"]>0 for s in samples)
        rows=[costs(row) for row in samples]
        values={k:round(median(r[k] for r in rows),2) for k in rows[0] if rows[0][k] is not None}
        print(path.name,len(rows),values)
        runs[path.stem]=dict(medians_ms=values,samples=samples)
    if options.save: options.save.write_text(json.dumps(runs,indent=2)+"\n")
