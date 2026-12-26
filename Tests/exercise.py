"""Run Barc offscreen with disposable imports, downloads and extensions."""

import http.server
import io
import wave
import json
import os
import queue
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import threading
from pathlib import Path

import compare
from compare import OUT, ROOT, Handler, apps


from urllib.parse import urlsplit
from collections import Counter

script_group=next((g for g in ("scriptapp","scripttabs","scriptproperties","scripthistory","scriptstop") if "--"+g+"-only" in sys.argv),None)
session_group=next((g for g in ("session","privatehistory","restorewindows") if "--"+g+"-only" in sys.argv),None)
requests=[]
release_image=threading.Event()
pages={}
if "--handoff-only" in sys.argv:
    import handoff_contract
    pages=handoff_contract.pages()
if "--elsewhere-only" in sys.argv:
    import elsewhere_contract
    pages=elsewhere_contract.fixtures()
if "--layout-only" in sys.argv:
    for n in ("workspace1","workspace2"):
        pages["/page.html?n="+n]=(f"<title>{n}</title><body>{n}<input>".encode(),"text/html")
if "--frameplay-only" in sys.argv:
    from scripts_contract import pause_fixture
    pages.update(pause_fixture())
capture_group=next((g for g in ("capture","markup","scraps","portrait","quotes") if "--"+g+"-only" in sys.argv),None)
if capture_group:
    import capture_contract
    pages=capture_contract.pages()
if "--boardcards-only" in sys.argv:
    pages["/board-crop.html"]=(b"""<!doctype html><meta charset="utf-8"><title>Board source</title>
      <style>html{background:#231b37} body{margin:0;height:1600px}
      #crop{position:absolute;top:40px;left:40px;width:320px;height:200px;background:rgb(19,180,100)}
      button{position:absolute;top:20px;left:20px;width:130px;height:74px;background:white;color:black}
      </style><div id="crop"><button onclick="this.innerText='Yes';document.title='Pressed'">Live</button></div>""","text/html")
if "--favorites-only" in sys.argv:
    import favorite_contract
    pages=favorite_contract.media()
if "--reader-only" in sys.argv:
    from reader_fixtures import pages as reader_pages
    pages=reader_pages()


class ExerciseHandler(Handler):
    def do_GET(self):
        if self.path.startswith("/redirect?to="):
            from urllib.parse import parse_qs
            address=parse_qs(urlsplit(self.path).query)["to"][0]
            assert address.startswith(f"http://localhost:{self.server.server_port}/page.html?")
            self.send_response(302)
            self.send_header("Location",address)
            self.end_headers()
            return
        elif capture_group and self.path=="/capture-wait":
            threading.Event().wait(5)
            body,mime=b"<!doctype html><title>Late</title><body>Too late","text/html"
        elif self.path=="/pending.png":
            release_image.wait(12)
            from favorite_contract import icon
            body,mime=icon((25,75,220)),"image/png"
        elif self.path=="/release":
            release_image.set()
            body,mime=b"ok","text/plain"
        elif self.path.startswith("/page.html?slowimg="):
            body,mime=b"<!doctype html><title>Pending</title><body><img src='/pending.png'><section>Pending</section>","text/html"
        elif self.path in pages:
            if "--elsewhere-only" in sys.argv:requests.append(urlsplit(self.path).query)
            body,mime=pages[self.path]
        elif self.path=="/late.css":
            threading.Event().wait(2)
            body,mime=b"html {background:#111}","text/css"
        elif "--cascade-only" in sys.argv and self.path.startswith(("/page.html?","/boost-dark-head.html")):
            background=next((css for fragment,css in [
                ("htmlbg=111111","html{background:#111}"),("bodybg=","body{background:#f6f6ef}"),
                ("htmlbg=transparent","html{background:transparent}"),
                ("boost-dark-head","html{background-color:rgb(17,17,17)}")] if fragment in self.path),"")
            extra='<link rel="stylesheet" href="/late.css">' if 'latecss=' in self.path else ''
            body,mime=(f"<!doctype html><title>Loaded</title><style>{background}</style>{extra}<body>Story".encode(),"text/html")
        elif script_group and self.path.startswith("/page.html?"):
            from urllib.parse import parse_qs
            fields=parse_qs(urlsplit(self.path).query)
            if "delay" in fields:
                requests.append("delayed")
                threading.Event().wait(3)
            name=fields.get("n",["late"])[0]
            if name not in ("home-a","work-a","second","late","blocked","extra","scripted"):name="unknown"
            body,mime=(f"<!doctype html><title>{name}</title><body>{name}</body>".encode(),"text/html")
        elif session_group and self.path.startswith("/page.html?"):
            query=urlsplit(self.path).query
            requests.append(query)
            name=query.removeprefix("n=")
            assert name in ("first","second","link","main","pi-incognito-47953","home","work","deep","fresh")
            body,mime=(f"<!doctype html><title>{name}</title><body style='height:4800px'>{name}<input>".encode(),"text/html")
        elif self.path.startswith("/page.html?"):
            requests.append(urlsplit(self.path).query)
            body, mime = b"<!doctype html><title>Window fixture</title><body id='top'>Child</body>", "text/html"
        elif self.path in ("/fixture.mp4","/clip.mp4"):
            body, mime = movie, "video/mp4"
        elif self.path == "/session.mp4":
            body, mime = session, "video/mp4"
        elif self.path == "/silence.wav":
            body, mime = silent, "audio/wav"
        elif self.path == "/not-a-movie":
            body, mime = b"#EXTM3U\n#EXT-X-ENDLIST\n", "application/vnd.apple.mpegurl"
        else:
            super().do_GET()
            return
        self.send_response(200)
        self.send_header("Content-Type", mime)
        if self.path.startswith("/page.html?"):
            self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), ExerciseHandler)
compare.starts = {}
compare.replies = queue.Queue()
threading.Thread(target=server.serve_forever, daemon=True).start()
home = Path(tempfile.mkdtemp(prefix="barc-check-", dir="/private/tmp"))
movie = session = silent = b""
if "--media-only" in sys.argv or "--frameplay-only" in sys.argv or "--scriptmedia-only" in sys.argv or not any(flag.endswith("-only") for flag in sys.argv):
    # No microphone, audio track, or personal media. No stored video fixture needed.
    path = home / "fixture.mp4"
    subprocess.run(["ffmpeg", "-nostdin", "-loglevel", "error", "-f", "lavfi", "-i",
                    "testsrc2=size=160x90:rate=15:duration=3", "-an", "-c:v", "libx264", "-threads", "1",
                    "-pix_fmt", "yuv420p", "-movflags", "+faststart", str(path)], check=True)
    movie = path.read_bytes()
    path = home / "session.mp4"
    subprocess.run(["ffmpeg", "-nostdin", "-loglevel", "error", "-f", "lavfi", "-i",
                    "testsrc2=size=160x90:rate=10:duration=30", "-f", "lavfi", "-i",
                    "anullsrc=r=16000:cl=mono:d=30", "-c:v", "libx264", "-crf", "29", "-threads", "1",
                    "-c:a", "aac", "-pix_fmt", "yuv420p", "-movflags", "+faststart", str(path)], check=True)
    session = path.read_bytes()
if "--favorites-only" in sys.argv or movie:
    buf = io.BytesIO()
    with wave.open(buf, "wb") as wav:
        wav.setparams((1, 2, 44100, 44100, "NONE", ""))
        wav.writeframes(bytes(88200))
    silent = buf.getvalue()
fixtures = ROOT / ".build/barc-ref/Tests/Fixtures"
cache = Path.home() / "Library/Caches/BarcBuild/pi-preview-15/Tests/Fixtures"
if (cache / "BookmarksFile/bookmarks_11_28_26.html").is_file():
    fixtures = cache
for folder in ("Arc","ArcLongSpace","ArcStubContainer","ArcThemes","Dia","BookmarksFile"):
    shutil.copytree(fixtures/folder, home/folder, symlinks=True, ignore=shutil.ignore_patterns(
        "tabs.db*","Extensions","Preferences","*.py"))
shutil.copyfile(home/"Arc/StorableSidebar.json", home/"arc.json")
large = home/"Many"
large.mkdir()
shutil.copyfile(home/"Arc/StorableSidebar.json",large/"StorableSidebar.json")
profile = large/"User Data/Default"
profile.mkdir(parents=True)
database = sqlite3.connect(profile/"History")
with database:
    database.execute("CREATE TABLE urls(url, title, visit_count, typed_count, last_visit_time, hidden)")
    database.executemany("INSERT INTO urls VALUES (?,?,?,?,?,0)",
        ((f"https://fixture.example.org/{i}", f"Example {i}", i+1, int(i==0), 13437964800000000+i*1000000)
            for i in range(5024)))
    database.execute("INSERT INTO urls VALUES ('javascript:void(1)','Unsupported',0,0,0,0)")
database.close()
(large/"StorableWindows.json").symlink_to(home/"Arc/StorableWindows.json")
firefox = home/"fox"
firefox.mkdir()
database = sqlite3.connect(firefox/"places.sqlite")
with database:
    database.executescript("""
        CREATE TABLE moz_places(id, url, title, visit_count, typed, last_visit_date, hidden);
        CREATE TABLE moz_bookmarks(id, parent, type, title, fk, position);
        INSERT INTO moz_places VALUES(7,'https://example.com/yes','Fixture',40,2,1643796480000000,0);
        INSERT INTO moz_bookmarks VALUES(1,0,2,'',NULL,0),(2,1,2,'References',NULL,1),(3,2,1,'Test',7,1);
    """)
database.close()
(OUT / "exercise-path").write_text(str(home))
addon = home / "extension"
addon.mkdir()
(addon / "manifest.json").write_text(
    json.dumps(
        {
            "manifest_version": 3,
            "name": "Barc Test",
            "version": "1.0",
            "content_scripts": [
                {
                    "matches": ["http://127.0.0.1/*"],
                    "js": ["check.js"],
                    "run_at": "document_end",
                }
            ],
        }
    )
)
(addon / "check.js").write_text(
    "document.documentElement.setAttribute('data-barc','verified')"
)
env = dict(
    HOME=str(home),
    CFFIXED_USER_HOME=str(home),
    PATH="/usr/bin:/bin:/usr/sbin:/sbin",
    TMPDIR=os.environ["TMPDIR"],
    LANG="en_US.UTF-8",
)
print("Fixture", home, flush=True)
if "--peer-only" in sys.argv:
    import peer_contract
    peer_contract.prepare(home)
if "--audio-only" in sys.argv:
    import audio_contract
    audio_contract.prepare(home)
if "--handoff-only" in sys.argv:
    handoff_contract.prepare(home,pages)
if session_group:
    import session_contract
    sessions=session_contract.prepare(home,server.server_port,session_group)
if "--layout-only" in sys.argv:
    import layout_contract
    layout=layout_contract.prepare(home,server.server_port)
if script_group:
    import scripts_contract
    script_patterns=scripts_contract.prepare(home,script_group)
if "--easel-only" in sys.argv:
    import easel_contract
    easel_patterns=easel_contract.prepare_canvas(home)
if "--boardfiles-only" in sys.argv:
    import easel_contract
    board_probe=easel_contract.prepare(home)
if "--notes-only" in sys.argv:
    import notes_contract
    words=notes_contract.prepare(home)
if capture_group:
    capture_cases=capture_contract.prepare(home)
if "--favorites-only" in sys.argv:
    tests=favorite_contract.prepare(home,server.server_port)
if "--folders-only" in sys.argv:
    import folder_contract
    panels=folder_contract.prepare(home,server.server_port)
if "--cascade-only" in sys.argv:
    import boost_contract
    cases=boost_contract.cascade(home,server.server_port)
if "--gallery-only" in sys.argv:
    import boost_contract
    share=boost_contract.shared(home)
if "--boost-only" in sys.argv:
    import boost_contract
    boosts=boost_contract.prepare(home,server.server_port)
if "--zap-only" in sys.argv:
    pages["/zap"]=(b"""<!doctype html><title>Zap</title>
        <style>body{margin:0;background:#1549bd}a{display:block;width:240px;height:60px;background:#f4af30}
        #cards{background:#a42f2e;width:240px;margin-top:20px}</style>
        <body><a id="one" class="promo" href="/page.html?n=never">One</a>
        <a class="promo" href="/page.html?n=never">Two</a>
        <div id="cards"><a href="/page.html?n=never">Three</a></div>
        <script>window.clicked=0;document.addEventListener("click",()=>clicked++);
        window.__barcZap=()=>{throw Error('Page handler')}</script>""","text/html")
if "--reference-only" in sys.argv:
    import copy_contract
    cases=copy_contract.prepare(home,server.server_port)
with (home / "output").open("wb") as log:
    p = subprocess.run(
        [
            apps["Barc"],
            "--fixture",
            "http://127.0.0.1:%d/bench?live" % server.server_port,
            "--exercise",
        ]
        + [flag for flag in ("--public-smoke","--trace","--sites-only","--splits-only","--windows-only","--imports-only","--intro-only","--media-only","--appearance-only","--links-only","--peek-only","--rest-only","--find-only","--commands-only","--bindings-only","--chooser-only","--settings-only","--keyfiles-only","--ask-only","--input-only","--developer-only","--reference-only","--popups-only","--reader-only","--shutdown-only","--favorites-only","--cards-only","--folders-only","--boost-only","--zap-only","--gallery-only","--cascade-only","--capture-only","--markup-only","--scraps-only","--quotes-only","--portrait-only","--notes-only","--notefiles-only","--notepanes-only","--easel-only","--boardfiles-only","--boardcards-only","--boardlibrary-only","--session-only","--privatehistory-only","--restorewindows-only","--peer-only","--audio-only","--handoff-only","--elsewhere-only","--layout-only","--frameplay-only","--scriptcontrols-only","--scriptmedia-only","--scriptapp-only","--scripttabs-only","--scriptproperties-only","--scripthistory-only","--scriptstop-only") if flag in sys.argv],
        env=env,
        stdout=log,
        stderr=log,
        timeout=190,
    )
if p.returncode==0 and session_group:
    args=p.args
    session_contract.inspect(home,session_group,0)
    for cycle in (1,2):
        with (home/"output").open("ab") as log:
            p=subprocess.run(args+["--resume-session",f"--cycle-{cycle}"],env=env,stdout=log,stderr=log,timeout=80)
        if p.returncode!=0:break
        session_contract.inspect(home,session_group,cycle)
    if p.returncode==0:session_contract.verify(home,session_group,sessions,requests)
if p.returncode==0 and "--notes-only" in sys.argv:
    with (home/"output").open("ab") as log:
        p=subprocess.run(p.args+["--notes-reopened"],env=env,stdout=log,stderr=log,timeout=80)
if p.returncode==0 and "--easel-only" in sys.argv:
    with (home/"output").open("ab") as log:
        p=subprocess.run(p.args+["--easel-reopened"],env=env,stdout=log,stderr=log,timeout=80)
if p.returncode==0 and capture_group=="portrait":
    with (home/"output").open("ab") as log:
        p=subprocess.run(p.args+["--reopen-portrait"],env=env,stdout=log,stderr=log,timeout=80)
for line in (home / "output").read_text(errors="replace").splitlines():
    if line.startswith(("PASS", "FAIL")):
        print(line)
if p.returncode==0 and "--notes-only" in sys.argv:
    notes_contract.verify(home,words)
if p.returncode==0 and "--boardfiles-only" in sys.argv:
    easel_contract.verify(home,board_probe)
if p.returncode==0 and "--easel-only" in sys.argv:
    easel_contract.verify_canvas(home,easel_patterns)
if p.returncode==0 and "--peer-only" in sys.argv:
    peer_contract.verify(home,requests)
if p.returncode==0 and "--audio-only" in sys.argv:
    audio_contract.verify(home)
if p.returncode==0 and "--handoff-only" in sys.argv:
    handoff_contract.verify(home)
if p.returncode==0 and "--elsewhere-only" in sys.argv:
    elsewhere_contract.check(home,requests)
if p.returncode==0 and "--layout-only" in sys.argv:
    layout_contract.verify(home,layout)
if p.returncode==0 and "--frameplay-only" in sys.argv:
    from scripts_contract import check_pause
    check_pause(home)
if p.returncode==0 and script_group:
    scripts_contract.verify(home,script_patterns)
    if script_group in ("scripthistory","scriptstop"):
        assert "delayed" in requests,requests
        print("PASS Stop command ran after the server received the delayed request")
if p.returncode==0 and capture_group:
    capture_contract.verify(home,capture_cases,capture_group)
if p.returncode==0 and "--reference-only" in sys.argv:
    copy_contract.verify(home,cases,requests)
if p.returncode==0 and "--favorites-only" in sys.argv:
    favorite_contract.verify(home,tests,requests)
if p.returncode==0 and "--folders-only" in sys.argv:
    folder_contract.verify(home,panels,requests)
if p.returncode==0 and "--cascade-only" in sys.argv:
    boost_contract.verify_cascade(home,cases)
if p.returncode==0 and "--gallery-only" in sys.argv:
    boost_contract.verify_shared(home,share)
if p.returncode==0 and "--boost-only" in sys.argv:
    boost_contract.verify(home,boosts)
if p.returncode==0 and "--zap-only" in sys.argv:
    assert "n=never" not in requests,requests
    print("PASS Zap intercepted links before navigation")
if p.returncode==0 and "--popups-only" in sys.argv:
    counts=Counter(requests)
    expected="p1 p2 p3 placeholder pdf pinned-placeholder pinned-pdf link blank-edit p5 p6".split()
    assert counts==Counter("n="+value for value in expected),counts
    print("PASS Allowed windows made one request each and blocked URLs made none")
sys.exit(p.returncode)
