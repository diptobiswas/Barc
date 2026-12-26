"""Pi's synthetic document and Handoff expectations. Never publish a system activity."""
from layout_contract import reviewed
import re
import json


def pages():
    body=reviewed("Tests/Fixtures/Pages/page.html","262b122055b05fa06271cfcbf7982d7cb715f6c4").encode()
    return {"/page.html?n=pi-"+name:(body,"text/html") for name in ("inbound","regular","private","resume")}


def prepare(home,pages):
    folder=home/"Pages"
    folder.mkdir()
    (folder/"page.html").write_bytes(pages["/page.html?n=pi-inbound"][0])


def verify(home):
    scenario=reviewed("Tests/Scenarios/pi-handoff.scenario","b281a9d47b1a84828ac70a530610860cf0717795")
    tests=re.findall(r"^until-log \S+ (.+)",scenario,re.M)
    lines=re.sub(r"file://.*?/Pages/page\.html","file://<fixture>/Pages/page.html",
                 (home/"handoff-events").read_text()).splitlines()
    assert len(tests)==6
    for test in tests:
        assert any(re.match(test,s) for s in lines),test
    for path in (home/"workspace.json",home/"workspace.resume"):
        raw=path.read_bytes()
        assert b"pi-private" not in raw and b"Pages/page.html" not in raw
    (home/"handoff-result.json").write_text(json.dumps({"events":lines,"predicates":tests,"published":False}))
    print("PASS",len(tests),"Pi Handoff checks in a local-only session")
