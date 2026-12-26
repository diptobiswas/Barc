"""Interchange disposable window layouts with Pi's isolated data type."""
import hashlib
import json
import re
import subprocess
import uuid
from targets import PIN, git


def reviewed(name,sha):
    path=PIN+":"+name
    if git("rev-parse",path).decode().strip()!=sha:
        raise ValueError("Unreviewed Pi layout input")
    return git("show",path).decode()


def prepare(home,port):
    source=reviewed("Sources/Cra/App/PiWindowRecovery.swift","d5798e2033131b33eadb99d08f3a26603f134a77")
    cases=reviewed("Tests/Scenarios/pi-workspace-open.scenario","1ed60eb7c9f67659f80ff5f15d7c6f57fad07408")
    data=json.loads(reviewed("Tests/Fixtures/TwoProfiles/sidebar.json","ebbc80fcfc2e5b9b86d92f4c98d2401ccf6fca95"))
    spaces=data["spaces"]
    profiles={p["id"]:p["name"] for p in data["profiles"]}
    paths=re.findall(r"cra://open\?url=\$\{PAGE\}([^&]*)&space=([A-F0-9-]+)",cases)
    assert [k for q,k in paths]==data["spaceOrder"]
    items=[]
    for (query,key),space in zip(paths,spaces):
        assert key==space["id"]
        url="http://127.0.0.1:%d/page.html%s"%(port,query)
        items.append(dict(space=key,name=space["title"],profile=profiles.get(space.get("profileID")),
                          tab=str(uuid.uuid4()),url=url))
    (home/"destinations.json").write_text(json.dumps(items))
    # Build just the reviewed value type and the following local test. No
    # reference windows, app delegate, crash reporter or renderer are linked.
    code=source.split("struct PiWorkspaceFile: Codable {",1)[1].split("@MainActor",1)[0]
    model="import Foundation\nimport CryptoKit\nstruct PiWorkspaceFile: Codable {"+code
    harness=r"""
struct Destination:Decodable {
  let space:UUID,name:String,profile:String?,tab:UUID,url:String
}
typealias Layout=PiWorkspaceFile
let entries=try JSONDecoder().decode([Destination].self,from:Data(contentsOf:URL(fileURLWithPath:"destinations.json")))
let targets=entries.map{entry in
  Layout.Destination(id:entry.space,name:entry.name,profile:entry.profile,
     pages:[Layout.Page(id:entry.tab,title:entry.name,key:Layout.matchKey(entry.url))])
}
func inspect(_ bytes:Data)throws->String {
  try Layout.decode(bytes).preview(targets).map{String(describing:$0.status)}.joined(separator:",")
}
if CommandLine.arguments[1]=="generate" {
  var sample=entries.map{Layout.Record(spaceID:$0.space,tabID:$0.tab)}
  sample += [Layout.Record(spaceID:UUID()),Layout.Record(kind:"private"),Layout.Record(kind:"blank")]
  let encoded=try JSONEncoder().encode(Layout(windows:sample))
  try encoded.write(to:URL(fileURLWithPath:"source-layout.json"))
  print(try inspect(encoded))
} else {
  print(try inspect(Data(contentsOf:URL(fileURLWithPath:"recovered-layout.json"))))
}
"""
    (home/"main.swift").write_text(model+harness)
    subprocess.run(["swiftc","main.swift","-o","layout-check"],check=True,cwd=home,timeout=80)
    oracle=subprocess.check_output(["./layout-check","generate"],cwd=home,text=True).strip()
    pattern=re.search(r"^expect-log (workspace fixture: .+)$",cases,re.M)[1]
    return items,oracle,pattern


def verify(home,contract):
    entries,reference,pattern=contract
    result=json.loads((home/"layout-result.json").read_text())
    assert result["statuses"]==reference
    line="workspace fixture: {statuses} opened={opened} new={new} selected={selected}".format(**result)
    assert re.fullmatch(pattern,line),line
    print("PASS",line)
    raw=(home/"recovered-layout.json").read_text()
    assert "http" not in raw and "127.0.0.1" not in raw and "PrivateProbe" not in raw
    pages=json.loads(raw)["windows"]
    assert len(pages)==2 and all(row["kind"]=="regular" for row in pages)
    assert {row["tabMatch"] for row in pages}=={hashlib.sha256(i["url"].encode()).hexdigest() for i in entries}
    status=subprocess.check_output(["./layout-check","inspect"],cwd=home,text=True).strip()
    assert status=="ready,ready",status
    print("PASS Pi's workspace decoder recognized both Barc selections without prompting")
