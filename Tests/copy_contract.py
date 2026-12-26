"""Convert Pi's five copy tests to native events and verify the observed
clipboard values in a separate process. Do not run reference code.
"""
import json
import re
from urllib.parse import parse_qsl,urlsplit

from targets import PIN,commands,sources

CASES={"pi-copy-current","pi-copy-key","pi-copy-little","pi-copy-peek-toolbar","pi-copy-peek-sidebar"}


def popup(expression,page):
    # Accept the fixture's specific concatenation without executing JavaScript.
    m=re.fullmatch(r"String\(!!window\.open\((.+)\)\)",expression)
    assert m
    def piece(item):
        if item=="String.fromCharCode(38)": return "&"
        if item=="String.fromCharCode(35)": return "#"
        assert re.fullmatch(r"'[a-zA-Z0-9?=${}_ -]+'",item)
        return item[1:-1]
    url="".join(piece(token) for token in m[1].split("+")).replace("${PAGE}",page)
    assert url.startswith(page+"?")
    return url


def collect(port):
    page=f"http://127.0.0.1:{port}/page.html"
    out={}
    for name,sha,body in sources():
        if name not in CASES: continue
        opts={}
        steps=[]
        checks=[]
        for line in commands(body):
            if line.startswith("seed settings.json "):
                opts=json.loads(line.split(" ",2)[2])
            elif line.startswith("cra://"):
                link=urlsplit(line)
                args=dict(parse_qsl(link.query,keep_blank_values=True))
                if link.netloc=="open" or "externalURL" in args:
                    url=(args.get("url") or args["externalURL"]).replace("${PAGE}",page)
                    assert url.startswith(page+"?")
                    steps.append(dict(action="open" if link.netloc=="open" else "external",value=url))
                elif link.netloc=="action":
                    assert link.path=="/copyURL"
                    steps.append(dict(action="copy"))
                elif "key" in args:
                    ch,code,flags=args["key"].split(",")
                    assert (ch,code,flags) in (("C","8","1179648"),("\x1b","53","0"))
                    steps.append(dict(action="key",value=ch,code=int(code),flags=int(flags),target=args.get("target","main")))
                elif "cdp" in args:
                    payload=json.loads(line.split("&params=",1)[1])
                    assert args["cdp"]=="Runtime.evaluate" and payload["userGesture"] is True
                    steps.append(dict(action="popup",value=popup(payload["expression"],page)))
                elif "pasteboard" in args:
                    steps.append(dict(action="read",value=args["pasteboard"]))
                elif "peeks" in args:
                    steps.append(dict(action="peek",value=args["peeks"]))
                elif "littleShown" in args:
                    steps.append(dict(action="little",value=args["littleShown"]))
                else:
                    raise ValueError((name,line))
            elif match:=re.match(r"(expect|reject)-log (pasteboard|Cra peeks|little shown) (\w+): (.*)$",line):
                checks.append(dict(reject=match[1]=="reject",key=match[3],pattern=match[4]))
            elif line.startswith(("expect-log ","reject-log ")):
                assert line in (r"expect-log loaded 127\.0\.0\.1 \(HTTP 200\)","expect-log peek: from"),line
            else:
                assert line.startswith(("env CRA_TEST_PASTEBOARD","wait ","budget ")),line
        out[name]=dict(sha=sha,toolbar=opts.get("showToolbar",False),peek=opts.get("peekInEveryTab",False),
                       little="littleWindow" in opts.get("defaultLinkDestination",{}),
                       steps=steps,checks=checks)
    assert set(out)==CASES
    return out


def prepare(folder,port):
    cases=collect(port)
    actions=[dict(name=k,toolbar=v["toolbar"],peek=v["peek"],little=v["little"],steps=v["steps"]) for k,v in cases.items()]
    (folder/"reference-actions.json").write_text(json.dumps(actions))
    return cases


def verify(folder,cases,requests):
    results=json.loads((folder/"reference-values.json").read_text())
    assert results.keys()==cases.keys()
    report={}
    for name,spec in cases.items():
        values=results[name]
        checks=[]
        for test in spec["checks"]:
            observed=values[test["key"]]
            found=bool(re.search(test["pattern"],observed))
            assert found!=test["reject"],(name,test,observed)
            checks.append(test["key"])
        report[name]=dict(sha=spec["sha"],checks=checks,observed=values)
        print("PASS",name,"independent readback",", ".join(checks))
    all_queries=sorted(urlsplit(step["value"]).query for row in cases.values()
                    for step in row["steps"] if step["action"] in ("popup","open","external"))
    assert sorted(requests)==all_queries,(requests,all_queries)
    print("PASS Every reference page and popup loaded exactly once")
    evidence=dict(source=PIN,cases=report,request_count=len(requests))
    (folder/"reference-report.json").write_text(json.dumps(evidence,indent=2)+"\n")


if __name__=="__main__":
    for name,spec in collect(47837).items():
        print(name,len(spec["steps"]),len(spec["checks"]))
