"""Recompute the combined comparison from the two independent release runs."""

import json
import sys
from pathlib import Path
from statistics import median


def combine(first, second):
    for workload in ("light", "heavy"):
        runs = [x[workload] for x in (first, second)]
        print(workload)
        for app in ("Pi", "Barc"):
            a, b = [run[app] for run in runs]
            assert a["page"] == b["page"] and a["bundle_bytes"] == b["bundle_bytes"]
            assert len(a["page_ms"]) == len(b["page_ms"]) == 8
            print(f"  {app}  {a['bundle_bytes'] / 1048576:.2f} MiB on disk")
            for name in a:
                if isinstance(a[name], list):
                    values = a[name] + b[name]
                    assert len(values) == 16
                    print(
                        f"    {name}  {median(values):.2f}  ({min(values)}–{max(values)})"
                    )
            earlier, later = [], []
            for run in runs:
                for index, value in enumerate(run[app]["page_ms"]):
                    barc_first = (index % 2 == 0) == (run is runs[0])
                    (earlier if barc_first == (app == "Barc") else later).append(value)
            print(
                f"    page ms when first {median(earlier):.2f}, second {median(later):.2f}"
            )
        for metric in ("page_ms", "rss_mib"):
            pi, barc = (
                median(runs[0][app][metric] + runs[1][app][metric])
                for app in ("Pi", "Barc")
            )
            print(
                f"  {metric} Barc/Pi ratio {barc / pi:.3f}, difference {100 * (barc / pi - 1):+.1f}%"
            )


if __name__ == "__main__":
    inputs = sys.argv[1:] or [
        Path(__file__).with_name(name) for name in ("results.json", "repeat.json")
    ]
    combine(*(json.loads(Path(f).read_text()) for f in inputs))
