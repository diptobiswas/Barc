"""Check actual Blood screenshots against an independent sRGB HLS calculation."""
import base64
import colorsys
import http.server
import json
import math
import queue
import shutil
import subprocess
import tempfile
import threading
from pathlib import Path
from compare import OUT
from engine_probe import Pipe
from favorite_contract import icon

colors=[(255,255,255),(0,0,0),(255,0,0),(12,255,70),(18,21,217),(128,128,128)]
colors.extend(((i*71)%256,(i*31)%256,(i*109)%256) for i in range(1,41))
photos=[(10,75,221),(251,40,112)]
page=("""<!doctype html><title>Test</title><style>*{margin:0}body{display:grid;grid-template-columns:repeat(12,32px)}
div,img,canvas{height:32px;width:32px}</style><body>"""+
      "".join(f'<div style="background:rgb{c}"></div>' for c in colors)+"""
      <img src="/photo.png"><canvas id="drawing" width="32" height="32"></canvas>
      <script>let p=document.getElementById('drawing').getContext('2d');p.fillStyle='rgb(251,40,112)';p.fillRect(0,0,32,32)</script>""").encode()


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self,*args):pass
    def do_GET(self):
        image=self.path=="/photo.png"
        data=icon(photos[0]) if image else page
        self.send_response(200)
        self.send_header("Content-Type","image/png" if image else "text/html")
        self.send_header("Content-Length",str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def expected(color,tint):
    if not tint:return color
    hue,offset,added,keep,low,scale=tint
    _,l,s=colorsys.rgb_to_hls(*(x/255 for x in color))
    rgb=colorsys.hls_to_rgb((hue+offset*(1-l))%1,min(1,max(0,low+l*scale)),min(1,added+s*keep))
    return [round(v*255) for v in rgb]


def check(b,home,port):
    tool=home/"tint-samples"
    subprocess.run(["swiftc",Path(__file__).with_name("TintSamples.swift"),"-o",tool],check=True)
    t=b.call("Target.createTarget",{"url":"about:blank"})["targetId"]
    b.session=b.call("Target.attachToTarget",{"targetId":t,"flatten":True})["sessionId"]
    b.call("Page.enable")
    b.call("Emulation.setDeviceMetricsOverride",dict(width=384,height=128,deviceScaleFactor=1,mobile=False))
    b.call("Page.navigate",dict(url=f"http://127.0.0.1:{port}/pixel"))
    while True:
        try:b.receive(.14)
        except queue.Empty:break
    tests=[[]]
    for i in range(18):
        strength=(i+1)/18
        gain=strength**1.2
        preserve=(i*3%8)/7
        d=gain*(1-(i*5%10)/10)
        tests.append([i/18,(.125+i/16)%1,gain*(1-preserve),preserve,.4*d+(i-9)/50,1-.6*d])
    tests.extend([[0,0,1,0,0,1],[.5,.25,0,1,-.2,.4],[]])
    images=[]
    for i,tint in enumerate(tests):
        call=dict(styles=["127.0.0.1","/* test */"],tints=[tint]) if tint else dict(styles=[])
        b.call("Page.barcBoosts",call)
        shot=b.call("Page.captureScreenshot",dict(format="png"))
        path=home/f"sample-{i}.png"
        path.write_bytes(base64.b64decode(shot["data"]))
        images.append(path)
    errors=[]
    observed=subprocess.check_output([tool,*images],text=True).splitlines()
    for i,(row,tint) in enumerate(zip(observed,tests,strict=True)):
        actual=json.loads(row)
        for j,(found,rgb) in enumerate(zip(actual,colors+photos,strict=True)):
            reference=expected(rgb,tint if j<len(colors) else [])
            error=max(abs(got-target) for got,target in zip(found,reference,strict=True))
            assert error<=(1 if j<len(colors) else 0),(i,j,rgb,found,reference)
            errors.append(error)
    print(f"PASS {len(tests)} screenshots, {len(errors)} samples, max channel error {max(errors)}, raster images and canvases unchanged")


if __name__=="__main__":
    with tempfile.TemporaryDirectory(prefix="barc-tint-",dir="/private/tmp") as tmp, \
            http.server.ThreadingHTTPServer(("127.0.0.1",0),Handler) as server:
        threading.Thread(target=server.serve_forever,daemon=True).start()
        home=Path(tmp)
        idx=home/"Library/Caches/blood-browser/fonts.idx"
        idx.parent.mkdir(parents=True)
        shutil.copyfile(OUT/"fonts.idx",idx)
        pipe=Pipe(OUT/"barc-browser",home,["--barc-popup-policy"])
        try:check(pipe,home,server.server_port)
        finally:
            pipe.close()
            server.shutdown()
