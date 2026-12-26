"""Check the reviewed draft-and-scroll probes from Pi's Favorite scenario."""
import json
import re
import struct
import zlib
from targets import PIN,commands,sources


def prepare(home,port):
    _,sha,body=next(item for item in sources() if item[0]=="pi-favorite-live")
    assert sha=="7ea9fe8fa4e01133ccc39fcffb1b3006d927a56d"
    page=f"http://127.0.0.1:{port}/page.html"
    values={}
    predicates=[]
    questions=[]
    for line in commands(body):
        if line.startswith("cra://open?url="):
            values["home"]=line.split("=",1)[1].replace("${PAGE}",page)
        if "Page.navigate&params=" in line:
            values["away"]=json.loads(line.split("&params=",1)[1])["url"].replace("${PAGE}",page)
        if "Runtime.evaluate&params=" in line:
            obj,_=json.JSONDecoder().raw_decode(line.split("&params=",1)[1])
            questions.append(obj["expression"])
        if '"value":' in line:
            predicates.append('"value":'+line.split('"value":',1)[1])
        if line.startswith("cra://debug?clickAt="):
            values["mask"]=int(line.split("mods=")[1])
            values["xy"]=list(map(int,line.split("clickAt=")[1].split("&")[0].split(",")))
        if line.startswith("reject-log GET"):
            values["avoid"]=line.split("reject-log ",1)[1]
    assert len(questions)==len(predicates)==5 and values["mask"]==1048576
    (home/"favorite-input.json").write_text(json.dumps(dict(home=values["home"],away=values["away"],
                                                       mask=values["mask"],xy=values["xy"],probes=questions)))
    return predicates,values["avoid"]


def verify(home,tests,requests):
    patterns,rejected=tests
    result=json.loads((home/"favorite-result.json").read_text())
    assert len(result)==len(patterns)
    for pattern,answer in zip(patterns,result,strict=True):
        assert re.fullmatch(pattern,'"value":'+json.dumps(answer)),(pattern,answer)
    assert not any(re.search(rejected,"GET /page.html?"+item) for item in requests),requests
    assert requests.count("n=away")==1,requests
    print("PASS Five Pi Favorite probes, no second away request or pushed URL fetch",PIN[:9])


def icon(rgb):
    def part(name,data):
        return struct.pack(">I",len(data))+name+data+struct.pack(">I",zlib.crc32(name+data))
    return (b"\x89PNG\r\n\x1a\n"+part(b"IHDR",struct.pack(">IIBBBBB",32,32,8,2,0,0,0))+
            part(b"IDAT",zlib.compress((b"\0"+bytes(rgb)*32)*32))+part(b"IEND",b""))


def media():
    return {"/tab-icon.png":(icon((45,104,229)),"image/png"),
            "/tab-icon.html":(b'<!doctype html><title>Inbox</title><link rel="icon" href="/tab-icon.png"><p>Mail</p>',"text/html")}
