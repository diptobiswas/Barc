"""Check compatibility with pinned, Foundation-only Pi document codecs.

No application target, framework or browser code is built. Only the three
model files and three pure URL utilities below enter the temporary probe.
"""
import base64
import json
import re
import subprocess
import zlib
from tempfile import TemporaryDirectory
from pathlib import Path
from targets import PIN, git

MODELS={
    "Easel":"4130d3e9a52368e17eb6ccc9375b7323f515d7e7",
    "EaselObjects":"906e801d8b4edbc4816fee04e734406d23c094b6",
    "EaselShareLink":"d0d72765c3cd76292e9e692706be260d7ece6a33",
    "FolderShareLink":"582351393abd3c7a7df0c84b5fa576d8441ece8c",
}


def compile_probe(path):
    folder="Packages/CraCore/Sources/CraCore/"
    files=[]
    for name,blob in MODELS.items():
        key=f"{PIN}:{folder}{name}.swift"
        if git("rev-parse",key).decode().strip()!=blob:
            raise ValueError(f"Unreviewed reference {name}")
        source=git("show",key).decode()
        if name=="FolderShareLink":
            utilities=source.splitlines()
            source=("import Foundation\nenum FolderShareLink {\n"+
                    "\n".join(utilities[153:159]+utilities[166:])+"\n")
        assert re.findall(r"^import (.*)$",source,re.M)==["Foundation"]
        f=path/(name+".swift")
        f.write_text(source)
        files.append(f)
    main=path/"main.swift"
    main.write_text(r'''
import Foundation

public enum L10n { public static func tr(_ value:String)->String {value} }
enum Sharing { static let base="https://crabrowser.app" }
let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
func file(_ name:String)->URL {root.appendingPathComponent(name)}
if CommandLine.arguments.count==2 {
  var item=Easel.Item(kind:.text("Café",size:24),frame:.init(x:45,y:70,width:250,height:40))
  item.style = .serif
  item.shade = .purple
  item.fixedWidth=true
  let shape=Easel.Item(kind:.ellipse,frame:.init(x:64,y:223,width:142,height:114))
  let link=Easel.Item(kind:.link(.init(url:"https://example.test/page?key=private",title:"Example")),
                      frame:.init(x:309,y:200,width:300,height:150))
  var value=Easel(title:"Trip",items:[item,link,shape])
  value.palette = .chill
  value.titleStyle = .wide
  let url=EaselShareLink.link(for:value,picture:{ _ in nil })!.link
  try url.write(to:file("pi-input.txt"),atomically:true,encoding:.utf8)
  try JSONEncoder().encode(value).write(to:file("pi-input.json"))
} else {
  struct Archive:Decodable {
    struct Entry:Decodable {let easel:Easel,pictures:[String:Data]}
    let piDocumentFormat:Int,easels:[Entry]
  }
  let data=try JSONDecoder().decode(Archive.self,from:Data(contentsOf:file("barc-output.json")))
  precondition(data.piDocumentFormat==1 && data.easels.count==1)
  let reference=try JSONDecoder().decode(Easel.self,from:Data(contentsOf:file("pi-input.json")))
  let board=data.easels[0].easel
  precondition(board.id != reference.id && board.title==reference.title && board.palette==reference.palette)
  precondition(board.items.count==8 && board.items.map(\.frame).prefix(3).elementsEqual(reference.items.map(\.frame)))
  guard case .link=board.items[1].kind,case .image=board.items[3].kind,
        case .capture(let capture)=board.items[4].kind,capture.live==false,
        case .arrow=board.items[5].kind,case .freehand=board.items[6].kind,case .rectangle=board.items[7].kind
    else {fatalError("Broken stack order")}
  precondition(board.items.first?.style == .serif && board.items.first?.shade == .purple)
  precondition(board.items.last?.outlined==true && data.easels[0].pictures.count==1)
  print("PASS Pi’s Foundation Easel decoder accepted Barc’s archive with eight ordered object kinds")
  let url=try String(contentsOf:file("barc-output.txt"),encoding:.utf8)
  let decode=EaselShareLink.easel(from:url)!
  let rows=decode.easel.items
  precondition(rows.count==board.items.count && decode.easel.id != board.id)
  precondition(rows.map(\.frame)==board.items.map(\.frame))
  precondition(decode.pictures.count==1 && rows[3].altText==board.items[3].altText)
  precondition(rows[0].fixedWidth==true && rows[7].outlined==true && rows[7].shade == .lightBlue)
  print("PASS Pi’s Foundation decoder accepted Barc’s deflated link with pictures, frames and styles")
}
''')
    binary=path/"interop"
    subprocess.run(["swiftc","-module-name","BoardReference",*files,main,"-o",binary],check=True,timeout=60)
    deps=subprocess.check_output(["otool","-L",binary],text=True)
    assert not re.search(r"WebKit|Chromium|Cra Framework|Chrome|CEF\.framework",deps,re.I)
    return binary


def prepare(home):
    scope=TemporaryDirectory(prefix="barc-board-probe-")
    binary=compile_probe(Path(scope.name))
    subprocess.run([binary,home],check=True,timeout=5)
    source=json.loads((home/"pi-input.json").read_text())
    (home/"pi-archive.json").write_text(json.dumps(dict(piDocumentFormat=1,notes=[],boosts=[],
        easels=[dict(easel=source,pictures={})])))
    key=f"{PIN}:Tests/Scenarios/easel-share.scenario"
    assert git("rev-parse",key).decode().strip()=="20046f4c5344a245f8f183015302cc00cd0106a4"
    scenario=git("show",key).decode()
    links=re.findall(r"externalURL=(cra-easel:\S+)",scenario)
    assert len(links)==2 and "offers 5 items" in scenario
    (home/"pi-share.json").write_text(json.dumps(links))
    return scope,binary


def verify(home,probe):
    scope,binary=probe
    try:
        subprocess.run([binary,home,"read"],check=True,timeout=5)
        link=(home/"barc-output.txt").read_text()
        data=json.loads(zlib.decompress(base64.urlsafe_b64decode(link.split("#")[1]+"==="),-15))
        assert data["v"]==1 and len(data["i"])==8 and len(data["m"])==1
        assert all("profile" not in item and "space" not in item and "path" not in item for item in data["i"])
        assert data["i"][3]["m"]==data["i"][4]["m"]==0
        print("PASS Independent raw DEFLATE check finds a single embedded image and no local Space references")
    finally:
        scope.cleanup()


PATTERNS={
    "appearance":"7757993be516b51e0ae84a8da38760e0f595702c",
    "untitled":"dd0df49aa02fcc88cc621c1d41afb24f0ba02514",
    "text-colour":"7acb9a7b39f8f0fdec8b51e36014ba7cae13bb91",
    "pinch-centred":"f52ee7396fc03ff34ca36ef43eb1d5ea166907f3",
}


def prepare_canvas(home):
    scenarios={}
    for step,blob in PATTERNS.items():
        key=f"{PIN}:Tests/Scenarios/easel-{step}.scenario"
        assert git("rev-parse",key).decode().strip()==blob
        scenarios[step]=git("show",key).decode()
    values={}
    for step,action in zip(PATTERNS,("Look","Title","TextColor","Pinch")):
        values[step]=re.findall(r"debug\?easel"+action+r"=(\S+)",scenarios[step])
        assert len(values[step]) in (2,3)
    (home/"pi-canvas.json").write_text(json.dumps(values))
    return {k:re.findall(r"^expect-log (.+)$",s,re.M) for k,s in scenarios.items()}


def verify_canvas(home,patterns):
    seen=json.loads((home/"canvas-results.json").read_text())
    assert seen.keys()==patterns.keys()
    checks=0
    for name,expected in patterns.items():
        values=seen[name]
        assert len(values)==len(expected)>0
        for value,pattern in zip(values,expected):
            assert re.search(pattern,value),(pattern,value)
            checks+=1
    print(f"PASS {checks} observed canvas results match Pi’s appearance, active title caret, text colour and pinch predicates")
    expected=json.loads((home/"board-check.json").read_bytes())
    records=list((home/"Library/Application Support/Barc/Easels/Default").glob("*.json"))
    assert len(records)==1 and json.loads(records[0].read_bytes())["board"]==expected
    assert "Two lines" not in (home/"workspace.json").read_text()
    print("PASS Independent disk read verifies separate board contents and workspace after restart")
