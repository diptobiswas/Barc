"""Validate alternating pairs of Barc builds. Pi results are read-only history."""

import argparse
import json
import statistics
from pathlib import Path

from compare import OUT, apps


def bundle_bytes(binary):
    root = binary.parents[2]
    return sum(
        f.stat().st_size for f in root.rglob("*") if not f.is_symlink() and f.is_file()
    )


def summarize(rows, light, reverse):
    workload = "24 links" if light else "500 links"
    assert rows and len(rows) % 2 == 0
    n = len(rows) // 2
    expected = (24, 2, 316, 1584) if light else (500, 12, 46680, 143000)
    for i, row in enumerate(rows):
        pair = i // 2 + 1
        assert row["pair"] == pair
        assert row["app"] == ("Before" if (i + pair + int(reverse)) % 2 == 0 else "Barc")
        page = row["check"]
        assert (page["width"], page["heightCSS"], page["dpr"]) == (960, 700, 2)
        assert (
            tuple(page[k] for k in ("links", "clicks", "total", "height")) == expected
        )
        assert row["page_ms"] > 0 and row["rss_mib"] > 0 and row["processes"] >= 2
    compact = {}
    for app, path in apps.items():
        trials = [row for row in rows if row["app"] == app]
        assert len(trials) == n
        assert all(t["check"] == trials[0]["check"] for t in trials)
        result = {"page": trials[0]["check"], "bundle_bytes": bundle_bytes(path)}
        metrics = ["page_ms", "rss_mib", "processes", "spawn_to_result_ms"]
        metrics += ["first_frame_ms", "ready_ms"]
        for k in metrics:
            values = [row[k] for row in trials]
            result[k] = values
            print(
                f"{workload} {app} {k} median {statistics.median(values):.2f}"
                f"  range {min(values)}–{max(values)}"
            )
        compact[app] = result
    return compact


def main():
    arg = argparse.ArgumentParser()
    arg.add_argument("--save", type=Path)
    arg.add_argument("--reverse", action="store_true")
    arg.add_argument("--before", type=Path, help="Directory used with compare.py --before")
    options = arg.parse_args()
    if options.before:
        apps["Before"] = options.before / "Barc.app/Contents/MacOS/Barc"
        if not apps["Before"].is_file():
            raise SystemExit("Previous Barc bundle missing")
    data = {}
    for light, source in ((True, "light.json"), (False, "pairs.json")):
        prefix = "repeat-" if options.reverse else ""
        rows = json.loads((OUT / ("blood-" + prefix + source)).read_text())
        data["light" if light else "heavy"] = summarize(rows, light, options.reverse)
    for name in apps:
        print(
            name, "bundle MiB", round(data["heavy"][name]["bundle_bytes"] / (2**20), 2)
        )
    if options.save:
        options.save.write_text(json.dumps(data, indent=2) + "\n")


if __name__ == "__main__":
    main()
