"""Build the isolated Pion adapter and collect notices for the linked packages."""
import json
import os
import shlex
from pathlib import Path
import subprocess
import sys

HERE=Path(__file__).resolve().parent


def main(directory):
    opus=Path(os.environ.get("OPUS_ROOT","/opt/homebrew/opt/opus"))
    if not (opus/"lib/libopus.a").is_file():
        raise SystemExit("Provide OPUS_ROOT containing the libopus headers, static archive and COPYING")
    env=dict(os.environ, GOTOOLCHAIN="local", GOWORK="off", GOFLAGS="-mod=readonly",
             GOMAXPROCS="2", CGO_ENABLED="1", CGO_CFLAGS=shlex.join(["-O2","-I"+str(opus/"include")]),
             CGO_LDFLAGS="")
    flags="-extldflags "+shlex.quote(shlex.join([str(opus/"lib/libopus.a"),"-lm"]))
    def go(*args,read=False):
        result=subprocess.run(["nice","-n","15","go",*args],cwd=HERE,env=env,check=True,
                              text=True,stdout=subprocess.PIPE if read else None)
        return result.stdout.strip() if read else ""
    directory.mkdir(exist_ok=True,parents=True)
    output=directory/"Helpers/barc-peer"
    output.parent.mkdir(exist_ok=True)
    legal=directory/"Resources/Licenses"
    legal.mkdir(exist_ok=True,parents=True)
    modules=go("list","-deps","-f","{{if .Module}}{{if not .Module.Main}}{{.Module.Path}}|{{.Module.Version}}|{{.Module.Dir}}{{end}}{{end}}",".",read=True)
    go("mod","verify")
    go("test","-trimpath","-buildvcs=false","-ldflags="+flags,".")
    go("build","-buildvcs=false","-trimpath","-ldflags=-s -w "+flags,"-o",str(output),".")
    linked={}
    texts=[]
    def notice(name,root):
        files=[root/k for k in ("LICENSE","PATENTS","COPYING","NOTICE")]
        files.extend(sorted((root/"LICENSES").glob("*.txt")))
        content=[f.read_text() for f in files if f.is_file()]
        if not content:raise RuntimeError("Missing license for "+name)
        texts.append(name+"\n\n"+"\n\n".join(content))
    compiler=go("env","GOVERSION",read=True)
    notice(compiler,Path(go("env","GOROOT",read=True)))
    version=next(x.split(": ",1)[1] for x in (opus/"lib/pkgconfig/opus.pc").read_text().splitlines() if x.startswith("Version: "))
    notice("Opus "+version,opus)
    for row in sorted(set(modules.splitlines())):
        if not row:continue
        name,revision,location=row.split("|",2)
        if not revision or not location:raise RuntimeError("Unpinned dependency")
        if any(x in name.lower() for x in ("chromium","chrome/","webkit","cef.framework")):
            raise RuntimeError("Unexpected browser dependency")
        notice(name+" "+revision,Path(location))
        linked[name]=revision
    (legal/"BarcPeer.txt").write_text("\n\n----------------\n\n".join(texts))
    (directory/"Resources/Peer.json").write_text(json.dumps(dict(compiler=compiler,opus=version,modules=linked),indent=2)+"\n")


if __name__=="__main__":
    main(Path(sys.argv[1]).resolve())
