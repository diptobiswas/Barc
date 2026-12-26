"""Read Pi’s folder seeds and keystrokes. No control URLs are opened."""
import json
import re
import shutil
import subprocess
from urllib.parse import unquote,urlsplit
from targets import commands,sources

NAMES={"pi-folder-filter","pi-folder-4","pi-folder-11"}


def prepare(home,port):
    cases={}
    for name,sha,body in sources():
        if name not in NAMES:continue
        raw=list(commands(body))
        seeds={line.split(" ",2)[1]:json.loads(line.split(" ",2)[2])
               for line in raw if line.startswith("seed ")}
        sidebar=seeds["sidebar.json"]
        items={v["id"]:v for v in sidebar["items"]}
        current=sidebar["spaces"][0]

        def parse(key):
            record=items[key]["data"]["tab"]["_0"]
            addr=urlsplit(record["url"])
            assert addr.hostname in ("127.0.0.1","example.test")
            url=f"http://127.0.0.1:{port}/page.html?"+(addr.query or key[-4:])
            return dict(title=record["savedTitle"],url=url)

        panels=[]
        ordinary=[]
        for area in ("pinned","today"):
            for item_id in items[current[area+"ContainerID"]]["children"]:
                group=items[item_id]
                if "folder" in group["data"]:
                    panels.append(dict(title=group["title"],area=area,children=[parse(key) for key in group["children"]]))
                else:
                    ordinary.append(dict(area=area,**parse(item_id)))
        keys=[]
        for line in raw:
            if key:=re.fullmatch(r"cra://debug\?key=([^,]+),(\d+),(\d+)&target=folderPreview",line):
                keys.append(dict(text=unquote(key[1]),code=int(key[2]),flags=int(key[3])))
        cases[name]=dict(panels=panels,today=ordinary,keys=keys,source=sha,
                         settings=seeds.get("settings.json",{}))
    assert set(cases)==NAMES
    (home/"folder-input.json").write_text(json.dumps(cases))
    return cases


def verify(home,cases,requests):
    result=json.loads((home/"folder-result.json").read_text())
    fixture=cases["pi-folder-filter"]["panels"][0]
    assert result["before"]==[c["title"] for c in fixture["children"]]
    assert result["filtered"]==["Fixture mock"] and result["index"]==0
    assert result["target"]=="folder-target=?n=mock"
    assert result["folder"]=="Project" and result["closed"] and result["same"]
    assert requests==["n=loose","n=mock","n=added"],requests
    print("PASS Pi folder input, filter, Return target and server request sequence")
    # A recycled SwiftUI row once displayed the first result even after the
    # search model selected the second one. Read the final visible label too.
    if not shutil.which("tesseract"):
        print("SKIP optional Tesseract label check")
        return
    crop=home/"folder-reading.png"
    subprocess.run(["sips","--cropToHeightWidth","284","476","--cropOffset","250","666",
                    home/"folder-search.png","-o",crop],check=True,stdout=subprocess.DEVNULL)
    label=subprocess.check_output(["tesseract",crop,"stdout","--psm","6"],text=True,timeout=12)
    assert "Fixture mock" in label and "overview" not in label.lower(),label
    print("PASS The rendered search result reads Fixture mock")
