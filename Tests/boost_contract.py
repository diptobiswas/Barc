"""Translate the reviewed Boost checks from the pinned source into loopback input."""
import json
import re
from targets import PIN, commands, sources

CASES={
    "canvas-switched-off":"f8abd2d0aed398c5a1ead945cae0ed3def8753f4",
    "editor-return":"0c4f5efdea427c62c6d343a1cf6bf04c6eedeb3c",
    "focus":"884658085a97732a4f04b918c060321b0ee67ad2",
    "peek":"2b2d33d29379090fa9c86d496ad1a615e501424e",
    "profiles":"1a19d9e6743dfe9602961301188ade2fa6c27a72",
}


def prepare(home,port):
    probes={}
    expected={}
    result={}
    page=f"http://127.0.0.1:{port}/page.html"
    for name,sha,body in sources():
        if not name.startswith("pi-boost-"):continue
        key=name[9:]
        if key not in CASES:continue
        assert sha==CASES[key],(name,sha)
        probes[key]=[]
        expected[key]=[]
        if key=="profiles": result["seeds"]=[]
        if key=="focus":result["points"]=[]
        for row in commands(body):
            if key=="profiles" and row.startswith("seed boosts"):
                result["seeds"].extend(json.loads(row.split(" ",2)[2]))
            if key=="focus" and "boostDrag=" in row:
                result["points"].append(list(map(int,row.split("boostDrag=")[1].split(","))))
            if "Runtime.evaluate&params=" in row:
                expr=json.JSONDecoder().raw_decode(row.split("&params=",1)[1])[0]["expression"]
                expr=expr.replace("${PAGE}",page).replace("nas.local","localhost")
                if "window.open(" in expr:
                    result["popup"]=expr
                elif expr.startswith("(location.href="):
                    result.setdefault("navigation",[]).append(expr)
                else:
                    probes[key].append(expr)
            if '"value":' in row:
                expected[key].append(row.split('"value":')[1].replace(r"nas\.local","localhost"))
        assert len(probes[key])==len(expected[key]),(key,probes[key],expected[key])
    assert set(probes)==set(CASES) and len(result["seeds"])==2
    assert sum(map(len,expected.values()))==17 and len(result["navigation"])==4
    (home/"boost-input.json").write_text(json.dumps(dict(result,page=page,probes=probes)))
    return expected


def verify(home,expected):
    actual=json.loads((home/"boost-result.json").read_text())
    for key,checks in expected.items():
        entries=actual.get(key,[])
        for pattern,value in zip(checks,entries,strict=True):
            assert re.fullmatch(pattern,json.dumps(value)),(key,value,pattern)
    print("PASS All 17 Pi Boost page probes, five scenario inputs",PIN[:9])


def shared(home):
    _,blob,body=next(row for row in sources() if row[0]=="boost-install")
    assert blob=="8ab2927ebc317a3b7c515427b04e3b72b784bd62"
    links=[line.split("externalURL=",1)[1] for line in commands(body) if "externalURL=" in line]
    assert len(links)==4 and links[0]==links[1] and all(s.startswith("cra-boost:") for s in links)
    js=next(json.JSONDecoder().raw_decode(line.split("&params=",1)[1])[0]["expression"]
            for line in commands(body) if 'Runtime.evaluate&params=' in line and 'zapme' in line)
    (home/"share-input.json").write_text(json.dumps(dict(links=links,js=js)))
    return next(line.split('"value":',1)[1] for line in commands(body) if 'nojs' in line and '"value":' in line)


def verify_shared(home,pattern):
    actual=(home/"share-output.json").read_text()
    assert re.fullmatch(pattern,actual),(pattern,actual)
    print("PASS Pi shared style, Zap and script exclusion",PIN[:9])


def cascade(home,port):
    reviewed={
        "canvas-background":"8ca272450c23230377feac76e7a105624deb34b4",
        "linked-pages":"aba9a59ad25165b8a8905de742239ddef4ad55a5",
        "preview-off":"2f3d20d711f6a8aad11dab1b75d7f852e99b6d31",
        "script-next-site":"a09a1427929b3fbb26ce4382b6015171b5f8b823",
    }
    root=f"http://127.0.0.1:{port}"
    cases={}
    checks={}
    for name,sha,body in sources():
        key=name.removeprefix("boost-")
        if not name.startswith("boost-") or key not in reviewed:continue
        assert reviewed[key]==sha
        cases[key]=case=dict(queries=[],pages=[],steps=[])
        checks[key]=[]
        for row in commands(body):
            row=row.replace("${PAGE}",root+"/page.html").replace("${ORIGIN}",root)
            row=row.replace("${LOCALNET}",root.replace("127.0.0.1","localhost"))
            row=row.replace("nas.local","localhost").replace(r"nas\.local","localhost")
            if row.startswith("seed boosts.json "):
                case["seed"]=json.loads(row.split(" ",2)[2])
            if row.startswith("cra://open?url="):
                case["pages"].append(row.split("=",1)[1].replace("%26","&"))
            if "Runtime.evaluate&params=" in row:
                args=json.JSONDecoder().raw_decode(row.split("&params=",1)[1])[0]
                case["steps" if args.get("userGesture") else "queries"].append(args["expression"])
            if '"value":' in row and '"followed' not in row:
                checks[key].append(row.split('"value":',1)[1])
        assert len(case["queries"])==len(checks[key]),(name,checks[key])
    assert len(cases)==4
    (home/"cascade-input.json").write_text(json.dumps(cases))
    return checks


def verify_cascade(home,checks):
    actual=json.loads((home/"cascade-output.json").read_text())
    for key,tests in checks.items():
        for pattern,value in zip(tests,actual[key],strict=True):
            assert re.fullmatch(pattern,json.dumps(value)),(key,value,pattern)
    print("PASS",sum(map(len,checks.values())),"Pi background, reference navigation and preview probes",PIN[:9])
