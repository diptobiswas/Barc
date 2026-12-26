<p align="center"><img src="Docs/Barc.png" width="108" alt=""></p>
<h1 align="center">Barc</h1>
<p align="center"><strong>A Mac browser built with Blood. No Chromium.</strong><br>
Pre-alpha developer preview · Apple silicon · MIT · PRs welcome</p>

[**Download Barc for Mac**](https://github.com/diptobiswas/Barc/releases/download/v0.1.7-prealpha.1/Barc-0.1.7-prealpha.1-macOS-arm64.dmg) · Apple silicon · macOS 15+ · 24.4 MiB · [SHA-256](https://github.com/diptobiswas/Barc/releases/download/v0.1.7-prealpha.1/Barc-0.1.7-prealpha.1-macOS-arm64.dmg.sha256)

Open the DMG, drag Barc to Applications and eject the disk image. This preview is ad hoc signed and **not notarized by Apple**. macOS may block the first launch. See [installation and checksum instructions](Docs/Guide.md#install-the-developer-preview).

![Barc showing two local print studies in Split View](Docs/Split.jpg)

[Watch the 22-second trailer](https://github.com/diptobiswas/Barc/releases/download/v0.1.7-prealpha.1/Barc.mp4) · [Developer guide](Docs/Guide.md) · [Open gaps](Parity.md)

**For developers testing trusted pages in a disposable account.** The renderer lacks a security sandbox. Keep passwords, signed-in sessions and personal profiles out of Barc. Read the [engine’s security notes](https://github.com/context-dot-dev/blood-browser/blob/v0.1.1/SECURITY.md) before running it.

## Why another browser?

I wanted the sidebar, Spaces and Peek from [Pi for Mac](https://github.com/ChrisCoder9000/pi-for-mac). I also wanted to know how much of that experience I could build without shipping Chromium. [Blood](https://github.com/anomalyco/blood) and [Blood Browser](https://github.com/context-dot-dev/blood-browser) made it possible to work on both sides of the window, from ranking a tab in the command bar to choosing which pixels cross the renderer pipe.

Barc is an independent implementation inspired by Pi Preview 15. The workspace logic runs in Blood. SwiftUI and AppKit draw the Mac interface. A [fork of Blood Browser](Engine/README.md) renders the pages. The source here includes its patches and new packages. There’s no fallback to another engine.

## What works

- Organize tabs in Spaces and folders, pin a site, open a link in Peek and move it into Split View.
- Search across tabs and actions, open Reader, take a page capture, write a note or collect pages on an Easel.
- Try per-site styles with Boosts. Inspect the [tests](Tests/) for concrete examples of session restoration, media, site storage, scripting and input.

The fork can send just changed rows of a frame, resume a paused view and avoid loading audio and peer code until a page asks for it. It includes Blood audio processing and a separate Go helper using Pion and Opus for WebRTC. The default peer mode is limited to loopback in the same document.

## One local benchmark

On a 16 GiB M1 Pro, each run opened one synthetic page, built a list of links, read the text, changed styles, forced layout and clicked a button. These are **medians of 16 runs per browser per workload**. Pi’s numbers come from an earlier run of its Chromium build.

| Workload | Barc build 17 | Pi Preview 15 · Chromium |
| --- | ---: | ---: |
| 24 links · page work | 5.29 ms | 13.38 ms |
| 24 links · summed process RSS | 182.72 MiB | 890.08 MiB |
| 500 links · page work | 15.19 ms | 22.62 ms |
| 500 links · summed process RSS | 187.05 MiB | 896.16 MiB |
| App bundle | 56.99 MiB | 459.47 MiB |

Page work runs from the local frame request to receipt of its JavaScript result. It excludes launch and does not measure when the page became visible. RSS sums processes 1.25 seconds after the result and can double-count shared memory. The browsers have very different feature coverage. These measurements used a local build with a precomputed system font index. The DMG builds the index locally. In a separate [check of the download](https://github.com/diptobiswas/Barc/releases/tag/v0.1.7-prealpha.1), the 24-link page measured 628 MiB median summed RSS with an empty font cache and 184 MiB with a populated one. These figures cannot predict everyday browsing speed or RAM savings.

[Method and results](Benchmark.md) · [Raw Barc runs](Tests/r17-first.json) · [Reverse order](Tests/r17-second.json) · [Historical Pi runs](Tests/results.json) · [Repeat](Tests/repeat.json)

## What’s missing

**Barc does not have full Pi parity.** Gestures, menus, import and recovery flows, extension support and visual details still differ. Modern sites can break. WebGPU, camera and microphone support are missing. The WebRTC tests cover local data and audio, and leave external calls unverified. This build has no auto-updater.

The [coverage table](Parity.md) documents gaps feature by feature. Build 17 passed 78 Blood core tests, seven audio DSP tests, three Go tests and [1,972 checks in 54 offscreen app runs](Tests/r17-verification.json). Those checks use synthetic data and include model-driven actions.

## Build on Apple silicon

Use macOS 15 or later, full Xcode, Python 3.10+, Go 1.25.6+ and libopus with headers and a static library. See the [developer guide](Docs/Guide.md) for versions, shortcuts, test fixtures and benchmarking.

```sh
git clone https://github.com/diptobiswas/Barc.git
cd Barc
./prepare.sh
./build.sh
```

The scripts verify the pinned inputs, compile the engine and print a locally signed app path. For the DMG packaging steps, see [Tools/DMG](Tools/DMG/README.md).

## Help build it

[PRs welcome](CONTRIBUTING.md). A small reproduction of a broken page, a missing shortcut or a mismatched split layout is a great place to start.

[Barc MIT license](LICENSE) · [Pi notice](Pi-LICENSE) · [Blood Browser notice](Engine/LICENSE) · [Peer dependencies](Peer/go.mod)
