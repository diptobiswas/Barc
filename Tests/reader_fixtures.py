"""Serve the pinned Reader scenarios over loopback. Redirect the one
external illustration to a local PNG and keep authored article content.
"""
from targets import PIN,git

NAMES=("pi-flags.html","pi-short.html","reader-article.html","icon-blue.png","icon-orange.png")


def pages():
    data={}
    for name in NAMES:
        raw=git("show",f"{PIN}:Tests/Fixtures/Pages/{name}")
        if name=="reader-article.html":
            assert raw.count(b'https://example.com/lighthouse.jpg')==1
            raw=raw.replace(b'https://example.com/lighthouse.jpg',b'/icon-blue.png')
        mime="image/png" if name.endswith(".png") else "text/html; charset=utf-8"
        data["/"+name]=(raw,mime)
    return data
