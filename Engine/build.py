"""Build the local Blood Browser fork. Never edit the source checkout or PATH."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
OUT = ROOT / ".build/barc"
REF = OUT.parent / "barc-engine"
# Files in Documents may be evicted to iCloud while compilation is in
# progress. Keep the regenerated tree and compiler database outside Documents.
CACHE = Path.home() / "Library/Caches/BarcBuild"
FORK = CACHE / "engine-0.1.1"
REV = "e10f75252b1e7b4317a4c102a86fdd6ffe5cbeb2"
SDK_SHA = "b63916a706b804d85dfa66f17904ecd581747d8e4ccf19b5f2de89813626609d"
SDK = CACHE / "engine-sdk/blood"
RECEIPT = OUT / "engine-build.json"
MODULES = {"audio": HERE.parent / "Resources/Audio.js",
           "peer": HERE.parent / "Resources/Peer.js"}
FLAGS = ["--release", "--opt", "3", "--lto", "thin"]


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def inputs():
    return {
        "base": REV,
        "compiler": SDK_SHA,
        "flags": FLAGS,
        "modules": {name: digest(path) for name, path in MODULES.items()},
        "changes": {
            f.relative_to(HERE).as_posix(): digest(f)
            for top in ("local", "patches")
            for f in sorted((HERE / top).rglob("*"))
            if f.suffix in (".patch", ".blood")
        },
    }


def check():
    if not RECEIPT.is_file():
        return False
    manifest = json.loads(RECEIPT.read_text())
    return (manifest["inputs"] == inputs()
            and set(manifest["outputs"]) == {"barc-browser", "fonts.idx"}
            and all((OUT / f).is_file() and digest(OUT / f) == sha
                    for f, sha in manifest["outputs"].items()))


def stage():
    if subprocess.check_output(["git", "-C", REF, "rev-parse", "HEAD"], text=True).strip() != REV:
        raise SystemExit("Unexpected Blood Browser revision")
    # The generated tree doubles as an incremental build directory. Recreate
    # from pinned tracked files. Keep caches and reject unknown file changes.
    with tempfile.TemporaryDirectory(prefix="barc-engine-") as tmp:
        root = Path(tmp)
        with subprocess.Popen(["git", "-C", REF, "archive", "--format=tar", REV],
                              stdout=subprocess.PIPE) as git:
            subprocess.run(["tar", "-xf", "-", "-C", root], stdin=git.stdout, check=True)
            if git.wait():
                raise SystemExit("Could not archive the reference")
        for patch in sorted((HERE / "patches").glob("*.patch")):
            subprocess.run(["git", "apply", "--no-index", "--whitespace=error", patch],
                           cwd=root, check=True)
        for src in (HERE / "local").rglob("*.blood"):
            dest = root / src.relative_to(HERE / "local")
            if dest.exists():
                raise SystemExit(f"Overlay would replace {dest}")
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(src, dest)
        # Link the fixed modules on demand. The source never travels
        # through the page control pipe, even when there are many tabs.
        for name, path in MODULES.items():
            source = path.read_text()
            dest = root / f"pkg/engine/web/barc_{name}_bundle.blood"
            if '"#' in source or dest.exists():
                raise SystemExit(f"Invalid embedded {name} module")
            dest.write_text(f'namespace web\n\npriv const BARC_{name.upper()}_SOURCE: str = r#"' + source + '"#\n')
        if not FORK.exists():
            shutil.copytree(root, FORK, symlinks=True)
            return
        old = {f.relative_to(FORK) for f in FORK.rglob("*.blood")
               if ".blood" not in f.relative_to(FORK).parts}
        new = {f.relative_to(root) for f in root.rglob("*.blood")}
        if old - new:
            raise SystemExit(f"Unrecognized files in generated tree {old - new}. Move it aside first.")
        for rel in sorted(new | {Path("package.lock")}):
            src, dest = root / rel, FORK / rel
            if dest.is_symlink() or not dest.resolve().is_relative_to(FORK.resolve()):
                raise SystemExit(f"Unexpected symlink at {dest}")
            if not dest.is_file() or digest(dest) != digest(src):
                dest.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(src, dest)


def compile_blood(*args, cwd=FORK):
    env = os.environ.copy()
    env.update(BLOOD_THREADS="2", BLOOD_JOBS="2", PATH=str(SDK.parent) + ":" + env["PATH"])
    print("blood", *args, flush=True)
    with subprocess.Popen(["nice", "-n", "15", SDK, *args], env=env, cwd=cwd) as task:
        while True:
            try:
                if task.wait(timeout=4) != 0:
                    raise SystemExit(f"Blood failed with status {task.returncode}")
                break
            except subprocess.TimeoutExpired:
                if shutil.disk_usage(OUT).free < 4.5 * 2**30:
                    task.terminate()
                    raise SystemExit("Engine build needs more local free disk space")


def build():
    if digest(SDK) != SDK_SHA:
        raise SystemExit("Unexpected engine compiler")
    before = inputs()
    stage()
    compile_blood("pkg", "fetch")
    # The engine has thousands of integration tests. Give the changed-row
    # library its actual upstream raster dependency in a narrow test workspace.
    with tempfile.TemporaryDirectory(dir=CACHE) as small:
        test = Path(small)
        (test / "workspace.blood").write_text('Workspace {members:["pkg/*"],toolchain:"0.0.21"}\n')
        for package in ("base", "raster", "barcbands", "barcdsp"):
            src = FORK / "pkg" / package
            dst = test / "pkg" / package
            dst.mkdir(parents=True)
            for f in src.glob("*.blood"):
                shutil.copyfile(f, dst / f.name)
        compile_blood("test", "barcbands", cwd=test)
        compile_blood("test", "barcdsp", cwd=test)
    compile_blood("build", "barcfonts.main", "-o", OUT / "barcfonts")
    with tempfile.TemporaryDirectory(dir=OUT) as temp:
        path = Path(temp)
        subprocess.run([OUT / "barcfonts", path / "fonts.idx"], check=True)
        compile_blood("build", "app.main", *FLAGS, "-o", path / "barc-browser")
        if before != inputs():
            raise SystemExit("Fork changed during build, run again")
        outputs = {name: digest(path / name) for name in ("barc-browser", "fonts.idx")}
        for name in outputs:
            os.replace(path / name, OUT / name)
        receipt = path / "engine-build.json"
        receipt.write_text(json.dumps({"inputs": before, "outputs": outputs}, indent=2) + "\n")
        os.replace(receipt, RECEIPT)
    if not check():
        raise SystemExit("Engine build did not validate")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--verify", action="store_true")
    parser.add_argument("--rebuild", action="store_true")
    args = parser.parse_args()
    if args.verify:
        if not check():
            raise SystemExit("Run ./prepare.sh to build this revision of the Blood Browser fork")
    elif args.rebuild or not check():
        build()
    print("Verified Blood Browser fork", digest(OUT / "barc-browser"))
