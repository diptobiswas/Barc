"""Diagnostic only. The scored comparison uses the unmodified document."""
import argparse
import http.server
from pathlib import Path
import queue
import statistics
import threading
import compare
import compare_engines


def instrument(source):
    return (source.replace(b"const list=",b"const start=performance.now();const list=")
        .replace(b"let height=",b"let made=performance.now();let height=")
        .replace(b"for(let r=",b"let first=performance.now(),query=0,text=0,reflow=0,t;for(let r=")
        .replace(b"const links=",b"t=performance.now();const links=")
        .replace(b"for(let i=0;i<links",b"query+=performance.now()-t;t=performance.now();for(let i=0;i<links")
        .replace(b"list.children[r]",b"text+=performance.now()-t;t=performance.now();list.children[r]")
        .replace(b"btn.click();",b"btn.click();reflow+=performance.now()-t;")
        .replace(b"{width:innerWidth",b"{timings:{make:made-start,first:first-made,query,text,reflow,all:performance.now()-start},width:innerWidth"))


if __name__=="__main__":
    opt=argparse.ArgumentParser()
    opt.add_argument("--binary", type=Path, default=compare.OUT/"barc-browser")
    opt.add_argument("--count", type=int, default=14)
    opt.add_argument("--init",type=Path)
    args=opt.parse_args()
    raw=compare.page
    compare.starts={}
    compare.replies=queue.Queue()
    server=http.server.ThreadingHTTPServer(("127.0.0.1", 0), compare.Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    for light in [True,False]:
        compare.page=instrument(raw.replace(b"i<500",b"i<24").replace(b"r<12",b"r<2") if light else raw)
        rows=[]
        for i in range(args.count+1):
            row=compare_engines.trial(args.binary,server,i,light,args.init)
            rows.append(row)
        print(row["links"],{k:round(statistics.median(r[k] for r in rows[1:]),3)
                           for k in rows[0] if k!="links"})
