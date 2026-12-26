"""Extract the Notes acceptance sample strings from a reviewed text-only fixture."""
import json
import re
import unicodedata
from targets import git, PIN

HASHES={
    "PiAcceptance/notes-roundtrip/Probe.swift":"0190eae35ccba661b981da7e74195ef12235d699",
    "PiAcceptance/notes-roundtrip/Split.swift":"9da434c552384befe6ef037cb7a1894e96bde544",
    "Scenarios/pi-note-keys.scenario":"a6779c452d39d0821de036c8237613816b1bf2d2",
    "Scenarios/pi-notes-split.scenario":"6dd07a7a55b34c9f3e8ad49d76b883a7e8348bec",
    "Scenarios/pi-notes.scenario":"0f14cba37cb0c5234038ec11d252333709fed331",
}


def prepare(home):
    for path,wanted in HASHES.items():
        key=PIN+":Tests/"+path
        assert git("rev-parse",key).decode().strip()==wanted
        if path.endswith("Probe.swift"):
            source=git("show",key).decode()
    values=re.search(r"static let samples = (\[.*?\])",source)[1]
    words=json.loads(values.replace(r"\u{301}","\u0301"))
    assert len(words)==2 and "👩" in words[0] and "שלום" in words[1]
    (home/"note-input.json").write_text(json.dumps(words))
    return words


def verify(home,words):
    files=list((home/"Library/Application Support/Barc/Notes/Default").glob("*.json"))
    notes=[json.loads(f.read_bytes()) for f in files]
    assert len([r for r in notes if r["title"]=="Same title"])==len(words)
    for i,text in enumerate(words):
        url=f"https://fixture.invalid/docs?part={i}&keep=yes#source"
        source=f"**{unicodedata.normalize('NFC',text)}**\n\n- {text}\n- [{text}]({url})\n\n1. {text}\n2. ✓"
        assert any(x["body"].encode()==source.encode() for x in notes),source
        assert text.encode() not in (home/"workspace.json").read_bytes()
    print("PASS Two Markdown files retain the reference bytes separately from their tab rows")
