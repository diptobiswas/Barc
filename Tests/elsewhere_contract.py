"""Check simultaneous windows against the source-only Pi snapshot scenarios."""
from layout_contract import reviewed
import json
import re

cases={
    "pi-finish-two-windows":"1ea9a7d74fcfc73a3e15fd6a110a484ef88f42b6",
    "tab-elsewhere-dims":"9b87f24e2f4d380b0b0b76d26263ec55aed15de1",
    "tab-elsewhere-unblurs":"7dd4c92c335d0190dee0e3885416fb86d2e38222",
    "tab-elsewhere-click-brings-page":"6f25ca08d3d6a16985cf832f6e552d6c52c06a33",
}


def fixtures():
    raw=reviewed("Tests/Fixtures/Pages/whole-page-link.html","85558b48b56eb7c005fc9a858aaf80a1016b895b").encode()
    return {"/whole-page-link.html?n="+name:(raw,"text/html") for name in ("one","link")}


def check(home,requests):
    events=(home/"elsewhere-events").read_text().splitlines()
    assert requests.count("n=one")==requests.count("n=link")==1 and "n=followed" not in requests,requests
    hits=[]
    for name,digest in cases.items():
        raw=reviewed("Tests/Scenarios/"+name+".scenario",digest)
        for line in raw.splitlines():
            if not line.startswith(("until-log ","expect-log ")):continue
            pattern=re.search(r"(?:pages elsewhere |elsewhere look |active window ).+",line)
            if pattern is None:continue
            test=pattern.group(0)
            assert any(re.fullmatch(test,item) for item in events),test
            if test not in hits:hits.append(test)
    assert len(hits)>=12
    result={"events":events,"predicates":hits,"requests":requests}
    (home/"elsewhere-result.json").write_text(json.dumps(result))
    print("PASS",len(hits),"window predicates, zero accidental link requests")
