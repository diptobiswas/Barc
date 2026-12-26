"""Run two builds of the Blood Browser fork in balanced, isolated order."""
import argparse
import hashlib
import http.server
import json
from pathlib import Path
import queue
import shutil
import statistics
import tempfile
import threading
from time import perf_counter_ns as now

import compare
from engine_probe import Pipe


def trial(binary, server, seq, light, init=None):
    with tempfile.TemporaryDirectory(prefix="barc-probe-", dir="/private/tmp") as tmp:
        folder = Path(tmp)
        idx = folder / "Library/Caches/blood-browser/fonts.idx"
        idx.parent.mkdir(parents=True)
        shutil.copyfile(compare.OUT / "fonts.idx", idx)
        key = f"opt{seq}"
        b = Pipe(binary, folder)
        try:
            t = b.call("Target.createTarget", {"url": "about:blank"})["targetId"]
            b.session = b.call("Target.attachToTarget", {"targetId": t, "flatten": True})["sessionId"]
            b.call("Page.enable")
            if init:
                b.call("Runtime.enable")
                b.call("Runtime.addBinding", {"name":"__barcNative"})
                b.call("Page.addScriptToEvaluateOnNewDocument", {"source":init.read_text()})
            b.call("Emulation.setDeviceMetricsOverride",
                   dict(width=1062, height=820, deviceScaleFactor=2, mobile=False))
            start = now()
            b.send("Page.navigate", {"url": f"http://127.0.0.1:{server.server_port}/shell?{key}"})
            k, done, r = compare.replies.get(timeout=20)
            assert k == key and (r["clicks"], r["total"], r["links"], r["height"]) == (
                (2, 316, 24, 1584) if light else (12, 46680, 500, 143000)), r
            assert (r["width"], r["heightCSS"], r["dpr"]) == (960, 700, 2)
            frame = b.call("Page.captureScreenshot", {"format": "png"})
            paint = now()
            assert frame["data"].startswith("iVBOR") and len(frame["data"]) > 4000
            return dict(links=r["links"], page=round((done-compare.starts[k])/1e6, 3),
                        load=round((done-start)/1e6, 3), screenshot=round((paint-done)/1e6, 3),
                        total=round((paint-b.start)/1e6, 3), **r.get("timings", {}))
        finally:
            b.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("before", type=Path)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("--pairs", type=int, default=16)
    parser.add_argument("--save", type=Path, required=True)
    parser.add_argument("--before-script", type=Path)
    parser.add_argument("--candidate-script", type=Path)
    opt = parser.parse_args()
    compare.starts = {}
    compare.replies = queue.Queue()
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), compare.Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    binaries = {"before": opt.before, "candidate": opt.candidate}
    results = {"hashes": {n: hashlib.sha256(p.read_bytes()).hexdigest() for n, p in binaries.items()},
               "trials": []}
    full = compare.page
    for light in [True, False]:
        compare.page = full.replace(b"i<500", b"i<24").replace(b"r<12", b"r<2") if light else full
        for i in range(opt.pairs + 1):
            for name in (binaries if i % 2 == 0 else reversed(binaries)):
                row = trial(binaries[name], server, len(results["trials"]), light,
                            opt.candidate_script if name == "candidate" else opt.before_script)
                results["trials"].append(dict(name=name, pair=i, **row))
        for name in binaries:
            these = [r for r in results["trials"] if r["links"] == row["links"] and r["name"] == name and r["pair"] > 0]
            print(name, row["links"], {k:round(statistics.median(r[k] for r in these), 3)
                                       for k in ("page", "load", "screenshot", "total")}, flush=True)
    opt.save.write_text(json.dumps(results, indent=2) + "\n")
