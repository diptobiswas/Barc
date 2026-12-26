"""Exercise only Blood-based Barc builds in fresh disposable profiles."""

import argparse
import http.server
import json
import os
import queue
import statistics
import subprocess
import tempfile
import threading
import time
import shutil
from pathlib import Path
from time import perf_counter_ns as now

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / ".build/barc"
def build(name):
    path = OUT / name
    root = Path(path.read_text().strip()) if path.is_file() else OUT / "missing"
    return root / "Barc.app/Contents/MacOS/Barc"


apps = {"Barc": build("app-path"), "Before": build("first-build")}
page = b"""<!doctype html><meta charset=utf-8><title>Barc fixture</title>
<style>body{font:14px system-ui;margin:20px}li{height:22px} .hot{background:#dbf}</style>
<button id=next>Next</button><input id=input><span id=label>Ready</span><ul id=list></ul>
<script>
const list=document.querySelector('ul'), btn=document.querySelector('button');
let clicks=0;btn.onclick=()=>{clicks++;document.getElementById('label').textContent='Clicked '+clicks};
for(let i=0;i<500;i++){
 let li=document.createElement('li'); li.innerHTML='<a href="/item/'+i+'">Item '+i+'</a>';list.appendChild(li)
}
let height=list.offsetHeight, total=0;
for(let r=0;r<12;r++){
 const links=list.querySelectorAll('li a');
 for(let i=0;i<links.length;i++) total+=links[i].textContent.length;
 list.children[r].className='hot'; height+=list.offsetHeight; btn.click();
}
const message={width:innerWidth,heightCSS:innerHeight,dpr:devicePixelRatio,total,height,links:list.querySelectorAll('a').length,clicks,
 audio:typeof AudioContext,recorder:typeof MediaRecorder,rtc:typeof RTCPeerConnection,
 webgpu:!!navigator.gpu,worker:typeof Worker,wasm:typeof WebAssembly};
fetch('/result'+location.search,{method:'POST',body:JSON.stringify(message)}).catch(()=>{});
</script>"""


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def do_GET(self):
        if self.path.startswith("/bench?"):
            key = self.path.split("?")[1]
            starts[key] = now()
            content = page
        elif self.path.startswith("/shell?"):
            key = self.path.split("?")[1]
            if not key.isalnum():
                self.send_error(400)
                return
            content = (
                f"<!doctype html><style>body,iframe{{border:0;margin:0}}</style>"
                f'<iframe width="960" height="700" src="/bench?{key}"></iframe>'
            ).encode()
        else:
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(content)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(content)

    def do_POST(self):
        done = now()
        if self.path.startswith("/result?"):
            key = self.path.split("?")[1]
            data = json.loads(
                self.rfile.read(min(4096, int(self.headers["Content-Length"])))
            )
            replies.put((key, done, data))
        self.send_response(204)
        self.end_headers()


class LaunchHandler(Handler):
    requests = []
    def do_GET(self):
        self.requests.append(self.path)
        super().do_GET()

    def do_POST(self):
        self.requests.append(self.path)
        super().do_POST()


def rss(pid):
    ps = subprocess.check_output(["ps", "-axo", "pid=,ppid=,rss="], text=True)
    tree = [tuple(map(int, x.split())) for x in ps.splitlines() if x.strip()]
    group = {pid}
    while True:
        more = group.union({a for a, b, c in tree if b in group})
        if more == group:
            break
        group = more
    return round(sum(c for a, b, c in tree if a in group) / 1024, 2), len(group)


def trial(name, seq, profile=False):
    home = Path(tempfile.mkdtemp(prefix="barc-check-", dir="/private/tmp")).resolve()
    env = dict(
        HOME=str(home),
        CFFIXED_USER_HOME=str(home),
        PATH="/usr/bin:/bin:/usr/sbin:/sbin",
        TMPDIR=os.environ["TMPDIR"],
        LANG="en_US.UTF-8",
    )
    key = str(seq) + name
    url = "http://127.0.0.1:%d/shell?%s" % (server.server_port, key)
    args = [str(apps[name]), "--fixture", url]
    if profile:
        args.append("--time-start")
    log = home / "ready"
    start = now()
    with (home / "output").open("wb") as f:
        p = subprocess.Popen(args, env=env, stdout=f, stderr=f)
        try:
            while not (
                log.exists() and ("reads commands" in log.read_text(errors="replace"))
            ):
                if p.poll() is not None or now() - start > 20e9:
                    raise RuntimeError("Missing ready signal in " + str(home))
                time.sleep(0.005)
            ready = now()
            try:
                while True:
                    k, done, result = replies.get(timeout=18)
                    if k == key:
                        break
            except queue.Empty:
                raise RuntimeError(f"No page result. GET {key in starts} at {home}")
            assert (
                result["clicks"],
                result["total"],
                result["links"],
                result["height"],
            ) == ((2, 316, 24, 1584) if opt.light else (12, 46680, 500, 143000)), result
            assert (result["width"], result["heightCSS"], result["dpr"]) == (
                960,
                700,
                2,
            ), result
            time.sleep(1.25)
            mem, count = rss(p.pid)
            for route in ("shell","bench","result"):
                address = f"/{route}?{key}"
                assert LaunchHandler.requests.count(address) == 1, address
            timing = {}
            # perf_counter_ns and DispatchTime both use mach_absolute_time on macOS.
            frame = home / "frame"
            for _ in range(500):
                if frame.exists() and frame.stat().st_size:
                    break
                time.sleep(0.01)
            assert frame.exists(), "No live Blood frame"
            timing["first_frame_ms"] = round(
                (int(frame.read_text()) - start) / 1e6, 2
            )
            assert 0 < timing["first_frame_ms"] < 30000
            result_row = dict(
                **timing,
                app=name,
                pair=seq,
                ready_ms=round((ready - start) / 1e6, 2),
                spawn_to_result_ms=round((done - start) / 1e6, 2),
                page_ms=round((done - starts[key]) / 1e6, 2),
                rss_mib=mem,
                processes=count,
                check=result,
            )
        finally:
            if p.poll() is None:
                p.terminate()
                try:
                    p.wait(5)
                except subprocess.TimeoutExpired:
                    p.kill()
                    p.wait()
    if profile:
        stamps={}
        for line in (home/"output").read_text(errors="replace").splitlines():
            if line.startswith("START "):
                _, stamp, key = line.split()
                stamps.setdefault(key,round((int(stamp)-start)/1e6,3))
        assert "begin" in stamps and "decoded" in stamps, stamps
        result_row["milestones"]=stamps
    shutil.rmtree(home)
    return result_row


if __name__ == "__main__":
    arg = argparse.ArgumentParser()
    arg.add_argument("--pairs", type=int, default=8)
    arg.add_argument("--only", choices=apps)
    arg.add_argument("--save", type=Path)
    arg.add_argument("--before", type=Path, help="Directory containing the prior Barc.app")
    arg.add_argument("--light", action="store_true")
    arg.add_argument("--profile", action="store_true", help="Requires BARC_LAUNCH_TEST=1 build")
    arg.add_argument(
        "--reverse",
        action="store_true",
        help="Reverse warm-up and trial order for an independent repeat.",
    )
    opt = arg.parse_args()
    if opt.before:
        apps["Before"] = opt.before / "Barc.app/Contents/MacOS/Barc"
    if not opt.only and not apps["Before"].is_file():
        opt.only = "Barc"
    for name in ([opt.only] if opt.only else apps):
        if not apps[name].is_file():
            arg.error("Build Barc first")
    if opt.light:
        page = page.replace(b"i<500", b"i<24").replace(b"r<12", b"r<2")
    starts = {}
    replies = queue.Queue()
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), LaunchHandler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    records = []
    for n in range(opt.pairs + 1):
        order = (
            [opt.only]
            if opt.only
            else (["Before", "Barc"] if n % 2 == 0 else ["Barc", "Before"])
        )
        if opt.reverse:
            order.reverse()
        for name in order:
            row = trial(name, n, profile=opt.profile)
            print(row, flush=True)
            if n:
                records.append(row)
    if records:
        prefix = "repeat-" if opt.reverse else ""
        path = opt.save or OUT / ("blood-" + prefix + ("light.json" if opt.light else "pairs.json"))
        path.write_text(json.dumps(records, indent=2) + "\n")
    for name in apps:
        for key in ["spawn_to_result_ms", "page_ms", "rss_mib"]:
            values = [r[key] for r in records if r["app"] == name]
            if values:
                print(
                    name,
                    key,
                    "median",
                    round(statistics.median(values), 2),
                    "range",
                    min(values),
                    max(values),
                )
