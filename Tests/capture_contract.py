"""Use Pi's pinned pages, pointer inputs and output predicates without running its harness."""
import json
import re
from targets import git, PIN

PAGES={
    "capture-pick":"7811daa0e484451ffbdbe15ffbba8717f5a3d4d7",
    "portrait-capture":"8c6a8176bb507d135869d60a6a4b791697277538",
}
SCENARIOS={
    "pi8-capture-editor-text":"c4e876eae6b144ed25c93badc60e91378ad757a6",
    "pi8-capture-keeps-sidebar-in":"e28ba4f1fe0ba562f41daf2b6514efbdc7c7614e",
    "pi8-capture-menu-stays":"f295ee9db2314977f9c54d69f8e214a28d325415",
    "pi8-capture-pick":"c1064e90fff4cccf5456b7e4aa99d576df651542",
    "pi8-capture-save-to-library":"81813e0ae8e64cd862a864478047e3b16823d38b",
    "pi8-capture-while-waiting":"fe279eb09d2cdf95b9bf3f034c60a2338c4bf721",
    "pi8-portrait-capture":"75a5a80a97a30ba3e7695c76509ce58d5a029267",
    "pi-quote-preview":"6f06343f49d8134bc1a8f59661217cacc1df8378",
}


def blob(path,sha):
    spec=PIN+":Tests/"+path
    assert git("rev-parse",spec).decode().strip()==sha
    return git("show",spec)


def pages():
    return {"/"+x+".html":(blob("Fixtures/Pages/"+x+".html",sha),"text/html; charset=utf-8")
            for x,sha in PAGES.items()}


def prepare(home):
    cases={key:blob("Scenarios/"+key+".scenario",sha).decode() for key,sha in SCENARIOS.items()}
    inputs=[dict(x=int(x),y=int(y),option=bool(flag)) for x,y,flag in
            re.findall(r"capturePick=(\d+),(\d+)(&deeper=1)?",cases["pi8-capture-pick"])]
    assert len(inputs)==8
    words=re.findall(r"captureEditor=type:([^\n]+)",cases["pi8-capture-editor-text"])
    assert len(words)==2
    quote=re.search(r'&params=(.*)',cases["pi-quote-preview"])
    expression=json.loads(quote[1])["expression"]
    assert expression=="document.body.textContent='Testing a Pi quotation';getSelection().selectAllChildren(document.body)"
    (home/"capture-input.json").write_text(json.dumps(dict(points=inputs,words=words,quote=expression)))
    return cases


def verify(home,cases,group):
    names={"capture":("pi8-capture-pick","capture pick: "),
           "markup":("pi8-capture-editor-text","capture editor "),
           "portrait":("pi8-portrait-capture","portrait capture ")}
    if group not in names:return
    name,prefix=names[group]
    expected=[x.removeprefix("expect-log ") for x in cases[name].splitlines()
              if x.startswith("expect-log "+prefix)]
    actual=json.loads((home/"capture-results.json").read_text())
    assert len(actual)==len(expected)>0,(actual,expected)
    for result,pattern in zip(actual,expected):
        assert re.search(pattern,result),(result,pattern)
    print(f"PASS {len(actual)} measured {group} results satisfy Pi's pinned patterns")
