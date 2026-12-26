"""Compare the two Barc builds with the frozen, previously measured Pi release."""
import argparse
import json
import math
from pathlib import Path
from statistics import median

HERE = Path(__file__).resolve().parent


def read(file):
    return json.loads(file.read_text())


def samples(runs, app, workload):
    a, b = (run[workload][app] for run in runs)
    assert a["page"] == b["page"] and a["bundle_bytes"] == b["bundle_bytes"]
    expected = (24, 2, 316, 1584) if workload == "light" else (500, 12, 46680, 143000)
    keys = ("links", "clicks", "total", "height", "width", "heightCSS", "dpr")
    assert tuple(a["page"][key] for key in keys) == expected + (960, 700, 2)
    result = {k: a[k] + b[k] for k in a if isinstance(a[k], list)}
    assert all(len(arr) == 16 and all(math.isfinite(v) and v > 0 for v in arr)
               for arr in result.values())
    result["bundle"] = [a["bundle_bytes"] / 2**20]
    return result


def describe(data):
    return f"{median(data):.2f} ({min(data):.2f}–{max(data):.2f})"


def compare(current):
    historical = [read(HERE / name) for name in ("results.json", "repeat.json")]
    for workload in ("light", "heavy"):
        print(workload, "median (min–max), 16 samples per column")
        pi = samples(historical, "Pi", workload)
        before = samples(current, "Before", workload)
        now = samples(current, "Barc", workload)
        metrics = ["page_ms", "rss_mib", "first_frame_ms", "spawn_to_result_ms", "bundle"]
        if "ready_ms" in before and "ready_ms" in now:
            metrics.append("ready_ms")
        for k in metrics:
            previous, latest = median(before[k]), median(now[k])
            frozen = describe(pi[k]) if k in ("page_ms", "rss_mib", "bundle") else "incomparable"
            print(k, "Pi (prior)", frozen, "Before", describe(before[k]), "Barc", describe(now[k]),
                  "change", f"{100 * (latest / previous - 1):+.1f}%")
        for k in ("page_ms", "rss_mib"):
            ratios = [b / a for a, b in zip(before[k], now[k])]
            print(k, "Barc lower in", sum(r < 1 for r in ratios), "pairs of 16",
                  "median paired ratio", round(median(ratios), 3))
            print(k, "Barc divided by historical Pi median", round(median(now[k]) / median(pi[k]), 3))


def frames(rows):
    pairs = sorted(set(row["pair"] for row in rows))
    assert pairs == list(range(1, len(pairs) + 1))
    print("Frame comparison,", len(pairs), "pairs")
    for mode in ("full", "strips"):
        trials = [row for row in rows if row["mode"] == mode]
        assert sorted(row["pair"] for row in trials) == pairs
        assert all(row["checks"] == (6 if mode == "full" else 7) for row in trials)
        assert all(len(row["ms"]) == len(row["base64_bytes"]) > 0 for row in trials)
        ms = [x for row in trials for x in row["ms"]]
        size = [x for row in trials for x in row["base64_bytes"]]
        print(mode, len(ms), "updates, ms", describe(ms), "base64 bytes", describe(size),
              "image comparisons", sum(row["checks"] for row in trials))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("prefix", type=Path, help="Path preceding -first, -second and -frames.json")
    prefix = parser.parse_args().prefix
    compare([read(Path(f"{prefix}-{name}.json")) for name in ("first", "second")])
    frames(read(Path(f"{prefix}-frames.json")))
