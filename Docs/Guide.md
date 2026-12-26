# Barc developer guide

[Overview](../README.md) · [Measurements](../Benchmark.md) · [Compatibility](../Parity.md)

**Use trusted test pages and synthetic data in a disposable account.** The engine is pre-alpha. Its processes lack a security sandbox, and its TLS code has no independent audit. Keep passwords, personal workspaces and authenticated sessions out of this build. See [Blood Browser security](https://github.com/context-dot-dev/blood-browser/blob/v0.1.1/SECURITY.md) and [current engine limits](https://github.com/context-dot-dev/blood-browser/blob/v0.1.1/docs/SUPPORT.md).

## Install the developer preview

[**Download Barc for Mac**](https://github.com/diptobiswas/Barc/releases/download/v0.1.7-prealpha.1/Barc-0.1.7-prealpha.1-macOS-arm64.dmg) · [SHA-256](https://github.com/diptobiswas/Barc/releases/download/v0.1.7-prealpha.1/Barc-0.1.7-prealpha.1-macOS-arm64.dmg.sha256) · Apple silicon, macOS 15 or later. You do not need Xcode or a compiler.

1. Compare the disk image with the checksum below.
2. Open the DMG and drag Barc to Applications. Eject the image, then open Barc from Applications.
3. Choose **Start Empty**. Use trusted test pages only. Avoid importing real profiles or signing in.

This preview is ad hoc signed and **not notarized by Apple**. macOS may block the first launch. If macOS can’t verify the developer, first check the SHA-256 below. Only if it matches and you trust this preview, follow [Apple’s instructions](https://support.apple.com/en-us/102445) for **System Settings → Privacy & Security → Open Anyway**. Do not proceed if the checksum differs or macOS reports malware or damage.

```sh
cd ~/Downloads
shasum -a 256 Barc-0.1.7-prealpha.1-macOS-arm64.dmg
```

Expected SHA-256 for build 17 is `ca1690fc7543fb01ffd28c2029d05c126c9977818ffeced96b3df3c12d810131`.

## Build from source

Run the two commands below from the root of this checkout with macOS 15 or later, full Xcode, Go 1.25.6 or later and libopus with a static archive. The default Opus prefix is `/opt/homebrew/opt/opus`. Set `OPUS_ROOT` for another location. Tested on macOS 27.2.1 with Xcode 27.3 and Opus 1.6.1.

```sh
./prepare.sh
./build.sh
```

Open the printed `Barc.app` path in Finder. Each release build has a new directory under `~/Library/Developer/Barc/Builds`. The last directory is recorded in `.build/barc/app-path`. Neither script installs the app, replaces an older build, or changes the default browser. The bundle is signed ad hoc for local use. Barc has no updater.

## Try it

- Launch the executable with `--url https://example.com` to start with a page. Barc applies saved Space and Little Window rules to incoming links.
- Choose **Start Empty** and press ⌘T to search, activate another tab, run a menu action or open an address. ⌘L edits the current address. ⌘S hides the sidebar, and hovering the left edge reveals it. Control-Tab previews recent tabs. Release Control to switch.
- The Command Bar starts with five recent results. Use ↑ and ↓ to wrap the list, % for Tabs and a colon for Actions. Configure the recent and typed limits in Settings. A custom search keyword takes a URL with a `%s` query placeholder.
- ⌘F finds a phrase, including across inline formatting. Step with ⌘G and ⇧⌘G. Each tab and Peek has its own Find bar. Escape dismisses Find before closing a Peek. When a site handles Escape, press Escape again to confirm leaving the Peek.
- ⌥⌘R opens Reader over the page and Escape returns to the point you were reading. Use Aa to set type, width and theme. Settings → Address Bar can display a Reader button for articles. The View menu also works on short pages.
- Press ⇧⌘2 to capture. Click a card, hold Option for a smaller target or drag a rectangle. Search **Send To…** or use ⌘C and ⌘S. Copy and Save leave the menu open. Escape closes it. **Edit** opens the seven drawing tools. Click the dim area to finish. Use **File → Capture Full Page** for content below the fold.
- **Window → View Media** shows images saved to the Library. Saved captures and Easel images are separate local PNGs in profile-specific directories under Barc’s Application Support folder. In private and local windows they stay in memory. Copy and explicit file exports still leave the app.
- **File → Capture in Portrait Mode** frames the desktop layout and copies a 5,088-pixel-wide PNG. Choose the site color, the slider or your desktop picture. Use the circle in the preview to toggle the Barc watermark. **Share Selected Quote** previews the selected passage and both links before copying, sharing or saving a self-contained HTML page. Original query strings and fragments are off by default.
- Select **New Boost** from a site menu. Drag the large handle to tint light colors and the small one to set dark hues. Use Zap to choose one element or scrub across its related matches. Click a shelf item to restore it. The Code panel has an eyedropper and per-site CSS. JavaScript requires an explicit switch after each change. Use only scripts you understand. Disabling a script prevents future execution. Reload to discard its earlier changes.
- Find saved styles under Library → Boosts. The title menu can rename, reset or share a Boost. Paste a shared link in the command bar to review it before installation. The link carries appearance settings and no scripts. Local links use `barc-boost:`. Settings → Extensions includes a global switch.
- A site can open one window per gesture. Use the pop-up count next to the address to open a blocked page or grant permission to a site. Revoke from the address menu. A pinned page’s popup stays connected to its opener inside Peek.
- WebRTC starts with two-way access confined to peers inside a single document. On an HTTPS page, open the address bar’s site menu and choose **Allow WebRTC Network Access…** to allow new connections for that page. It can contact outside services and devices on your local network. The grant ends on reload or navigation. The tests never activate this mode.
- Pages can schedule Web Audio sources, route audio through gain, filters and analysis, render offline, and record a Web Audio destination to a stereo WAV. Click in the document to enable speaker output. This is a subset. See [coverage and limits](../Parity.md) before using audio sites.
- Choose **Pause All Media** in the command bar or View menu. It pauses loaded players, including those in Peeks, Little Windows and embedded documents. A page can start playing again. Check the report for titles that kept playing.
- The AppleScript dictionary includes windows, Spaces, tabs, navigation and media controls. Use **View → Allow JavaScript from Apple Events** only for trusted callers. It is disabled by default. Enabling it permits authorized apps to read and change loaded pages.
- Use Control-D for Developer Mode on the current site. Localhost, subdomains of localhost and 127.0.0.1 start with the developer bar. Open Developer Tools with ⌥⌘I, pick an element with ⌥⌘C and open the JavaScript Console with ⌥⌘J. The inspector can dock at the bottom or either side or open in a separate window. Its console runs what you type on the current page. Only run code you understand. Network lists omit query strings and credentials. Closing the panel clears both logs.
- Use Settings → Privacy to turn off website access to Space colors. When enabled, Blood’s CSS cascade exposes the twelve `--arc-palette-*` values and the Space background. Private windows omit this sheet. Zoom presets range from 25% to 500% independently for each page.
- Use **Keep Tab Active** or a site exception for pages that should stay awake. Automatic release checks other windows, media and edits before freeing hidden pages. A sleeping tab keeps its URL history for the session. A critical memory event can override a tab or site exemption. Configure automatic archiving per profile.
- Command-click a Favorite to put its live document in Today and return the tile to its saved address. Double-click an away Favorite to dismiss its Peek and go home. Command-W retains silent Favorites. The context menu’s **Close Tab** and middle-click unload a Favorite. A playing tab has its own mute control.
- In Settings → Sidebar, adjust Favorites per row, stretch the last row, change unloaded-tab fading and toggle hover cards. Document previews draw on same-profile history. Gmail previews use the open account’s Atom feed. Other mail and calendar previews depend on links already visible in the matching document. Turn these previews off globally or per service. Test only with synthetic content.
- Folders live in Pinned or Today. Hover a closed folder to filter its tabs. Type to match in any order, use the arrows to wrap, then press Return to open the selected item. With cards enabled, use the last row to add a tab to that folder.
- Use **New Note** or **New Note in Split View** to edit Markdown. Use **Notes** in the Window menu for search, import and export. The checkmark saves immediately. The eye toggles the formatted preview. The toolbar handles headings, bold, italic, code, bullets, numbering and links. Enable Note shortcuts in Settings to bind the two creation commands.
- Notes are local to a regular profile. The files in `~/Library/Application Support/Barc/Notes/` are plain JSON with owner-only access and one previous revision. A stale edit produces a separate recovered copy. Archive closes a tab. The file stays in Notes. Import opens a preview and leaves the originals in place. Export writes Markdown and any stored image resources.
- Press ⌃⇧E to create an Easel. Draw with R, O, A or P and switch to V to select. T inserts text, I inserts an image. Drag a marquee, hold Shift to extend it, or right-click to arrange, stack and style objects. Pinch to zoom. Option temporarily skips snapping.
- Use **Window → View Easels** to search by title, text, alt text or link. Return opens a Peek. Expand to reuse the tab. A Library duplicate is a separate document. Duplicating a sidebar folder creates another reference. Deleting an Easel closes its references across windows. The Library offers undo for the last removal in this profile.
- Send a region to an Easel from Capture. Hover the screenshot and click Play to show the original region from the live website. Confirm on first use. Click Pause to return to the snapshot. Drag a tab onto the canvas to keep its source Space. **Refresh Preview** uses Blood and makes a network request to that site.
- Right-click blank canvas to export PNG, PDF or a private editable JSON backup. View-only offline exports omit the editable file. The Library can restore one Easel from a Pi v1 backup. A missing tab reconnects only to a backup with the same identifier. The Easels and Easel Images directories hold unencrypted local files and backups. Removed boards are retained outside the index. Private windows hold them in memory.
- **Share Easel** copies a self-contained link after confirmation. Anyone with the link can decode its contents. Paste it into the Command Bar to review a new local copy. Captures from shared links are still images. Restored local-source links require a new source choice.
- Use the sidebar’s plus menu for a Space, profile, Note or Easel. Right-click a tab to pin, favorite, organize, peek or split it. Shift-click a link to peek, Option-click to split and Command-click to put it in the background. Drag a divider to resize, drop a tab at a pane edge to add it, and use Settings to enable a four-pane grid or up to eight panes. Folders can be nested, renamed, duplicated or moved across Spaces.
- Ordinary windows share a workspace. Each window has its own selection. If two windows select the same tab, the active one owns the live page and the other shows a dimmed snapshot. Click once to take the page without following a link. A Blank Window has its own tab list. Open a Little Barc card with ⌥⌘N. Choosing a Space in a Little Window brings its page and draft to that Space. Use **Spaces → Edit Theme** to choose light and dark colors, angle, grain, transparency and a symbol. Settings includes sidebar position, tab sizing and hover behavior.
- **File → Restore Window Layout** exports a Pi-compatible description of the open windows or reviews a saved file. A changed profile or a match by name needs manual confirmation. Ambiguous rows are excluded. Private, Blank and Little Windows are excluded. Matching keys are hashed web addresses. Keep the layout private.
- **Settings → General** controls restoring windows and resetting pinned tabs at launch. The last active regular window and its companions save their Space, tab, sidebar visibility and position on quit. Handoff offers a regular web address only. File → Open File can open a selected UTF-8 HTML, SVG or text document up to 4 MiB. The local path stays out of the saved tab. Local pages get the selected contents only, so sibling resources and automatic reopening from disk are unavailable.
- The active regular window saves tabs, history, CSS, links to Notes and Easels to `~/Library/Application Support/Barc/Workspace.json` in plain JSON. A companion `Workspace.resume` file saves the window layout, web addresses and titles for up to six visits on either side of the current page and scroll positions of at least 100 pixels vertically. It is tied to the exact workspace bytes. The browser opens the current document again. Form values and page scripts are never replayed from the file. An unreadable workspace opens in memory to preserve the original. Each saved profile can restore expiring cookies, localStorage and committed IndexedDB from an encrypted file. The key goes in this Mac’s Keychain. Session cookies expire when the engine exits. Private windows use temporary storage.
- **File → Import from Another Browser** reads a file you choose. Choose a synthetic Arc folder for Spaces, archive, settings, site routes and profile histories. The reader also accepts a single `StorableSidebar.json`, selected Dia export formats, a Firefox Places database, Safari bookmarks and Netscape HTML or Markdown bookmarks. Preview what the reader found, adjust the selection and apply once. Imported history uses local SQLite files in plain text. Only use synthetic data. Imported pages stay unloaded until selected. **File → Undo Sidebar Import** is available in the same session until the workspace changes.
- Hold the pointer over a link to expand its address. Shift-Command-click focuses the new tab. Option-Command-click opens a Little Window. A Peek stays with its source tab and keeps its live document when you switch away. Its side controls close, expand and split it. ⇧⌘T reopens a closed Peek with its URL history. ⇧⌘C drops common link trackers. The Edit menu also copies Markdown and text-fragment quotes.
- A page can play self-contained video or audio through AVFoundation. Switch tabs to see the sidebar player. Choose a floating video from the address menu or use automatic Picture in Picture. Settings includes artwork and Space-switch preferences. The bridge currently buffers limited-size files with a 32 MiB cap. Adaptive and protected streams are unsupported.
- Press ⌘, for Settings. In the eight-section layout, use **Pages** for child pages, or use ⌘F to find a control. Choose **Layout** for the expanded ten-section view. **General** includes search and downloads. **Advanced → Pages → Privacy** has profile-specific URL shortcuts and blocked requests.
- In **Shortcuts**, click a key chip to record, press Delete to clear or Escape to cancel. You can change which app gets a shortcut first, assign keys to pins, review a Pi or Arc shortcut file and undo the last import. The optional Little Window shortcut affects other apps only after you opt in. The classic New Window chooser has four reorderable choices.
- The first Settings tab holds a local member card and the bookmark and Markdown exports. Exported links can contain private query parameters. Choose a trusted location and review addresses before sharing.
- Type **Ask Barc** or **Ask Pi** and a question in the command bar. This opens a separate review window. It starts on Apple Intelligence. You can explicitly add selected, non-editable text. Switching tabs or navigating clears the draft. A cloud request requires enabling one provider, specifying its model and API key, reviewing the outgoing text and pressing **Send Once**. The provider may bill for it. Keychain access is optional and depends on the build’s signing entitlements.
- **File → New Local Window** opts a temporary window into local network and file access. File inputs require explicit selection. Ordinary windows also support downloads and chosen file uploads. In a Local Window you can load a trusted unpacked Manifest V3 extension. Keep this mode on test content. Ordinary windows use Blood’s restricted token mode.

## Source and build inputs

`Core/` contains the Blood 0.0.23 state transitions, command ranking, Arc importer, URL handling and pipe protocol. `Mac/` provides the native SwiftUI and AppKit interface, OS services, input forwarding, storage and transport. `build.sh` links a native Blood static library and bundles [Barc’s source-built fork of Blood Browser 0.1.1](../Engine/README.md) with its notices. The app uses inherited descriptors 3 and 4 and no listening control port. It renders live Blood frames in an NSView and forwards interactions back to the engine. There is no embedded system web view, Chromium fallback or Pi runtime dependency.

`prepare.sh` pins the [Blood compiler](https://github.com/anomalyco/blood/releases/tag/v0.0.23) and [Blood Browser](https://github.com/context-dot-dev/blood-browser/releases/tag/v0.1.1). Download checksums are in the script. The build verifies the fork’s source and artifact hashes and the license checkout, runs Blood tests, checks the local signature and inspects linked libraries.

[The peer adapter](../Peer/) links [Pion WebRTC](https://github.com/pion/webrtc) and libopus. Go module versions and checksums are in `Peer/go.mod` and `Peer/go.sum`. The build runs the peer adapter tests, writes dependency versions and notices into the app and signs the helper separately. Only a document using WebRTC starts it. Use `python3 Tests/exercise.py --peer-only` to repeat the local two-peer test.

## Repeat the checks

The separate reference checkout supplies Pi’s synthetic fixtures. The media exercise uses `ffmpeg` to generate a silent test movie. The workflow checks do not require a Pi binary. To reproduce from this directory, create a fresh checkout only if absent.

```sh
ref=.build/barc-ref
test -d "$ref" || git clone --depth 1 --branch v0.1.0-pi.15 https://github.com/ChrisCoder9000/pi-for-mac.git "$ref"
test "$(git -C "$ref" rev-parse HEAD)" = c2606bd139523a2afeec5efd4eca70b65cf21f53
python3 Tests/targets.py
python3 Tests/exercise.py
```

`--public-smoke` additionally loads `https://example.com/` in an engine with ordinary network restrictions. Run `python3 Tests/verify.py --https` to check the release signature, engine identity, linked libraries and separate workflows. For focused tests, use one of `--boost-only`, `--zap-only`, `--gallery-only`, `--cascade-only`, `--favorites-only`, `--cards-only`, `--folders-only`, `--shutdown-only`, `--reference-only`, `--popups-only`, `--reader-only`, `--developer-only`, `--input-only`, `--settings-only`, `--keyfiles-only`, `--bindings-only`, `--chooser-only`, `--ask-only`, `--commands-only`, `--rest-only`, `--find-only`, `--windows-only`, `--imports-only`, `--media-only`, `--links-only`, `--peek-only`, `--appearance-only`, `--intro-only`, `--sites-only` and `--splits-only`. Run `python3 Tests/duplex.py --rounds 30` to stress the renderer connection. The loopback tests use a temporary home and an offscreen AppKit window. They deliver synthetic responder events and use the app model for some actions. They leave synthetic evidence under the path printed by the harness.

Run `python3 Tests/verify.py --groups scriptapp scripttabs scriptproperties scripthistory scriptstop scriptcontrols scriptmedia frameplay` to exercise the AppleScript dictionary, media and frame lifecycle. The first five groups read pinned Pi scripts that target the test app itself. The last group uses the Pi page with shadow audio and an embedded movie and substitutes a generated silent video. Also run `python3 Tests/frame_protocol.py` to isolate the renderer from AppKit.

The Boost suites read ten reviewed Pi scenarios and compare 39 page results, including disabled previews in shared windows and a late stylesheet. The harness substitutes localhost for the second test hostname, models the first two profile ids, reopens a copy of the fixture workspace and sends the hidden panel only its own events. Run `python3 Tests/boost_protocol.py` for window and frame isolation. Run `python3 Tests/tint.py` to compare 1,056 rendered samples with an independent sRGB calculation. The latter includes raster and canvas controls.

Use `--easel-only`, `--boardfiles-only`, `--boardcards-only` and `--boardlibrary-only` for canvas, export, live-card and Library checks. `Tests/easel_contract.py` verifies the blob hashes before compiling just the reference Foundation data models and URL helpers in a temporary directory. Pi’s own data decoders check all eight object types, stack order and picture linkage. This test never builds the upstream application or its engine.

The Notes suite checks the reference file hashes, loads both Unicode samples, and compares the exact Markdown saved by Barc after a second process reads it. On this Mac AppKit composes the accented character when making RTF. Plain text keeps the supplied decomposed form. The native tests also exercise selections, undo, redo, link activation, file recovery, profile changes, imports and a split with a live Blood page.

The copy suite reads the five Pi scenarios at `c2606bd` from `.build/barc-ref`. It translates supported inputs, exercises Barc, then checks the observed board and page values in Python. The Reader suite uses that checkout’s article fixtures. It redirects the lighthouse illustration to a loopback PNG. Neither test executes the upstream harness. Use `python3 Tests/window_protocol.py` for direct popup and CSS checks. The shutdown suite closes 24 synthetic browser sessions, some with active targets, while large requests are queued. It requires one callback for every operation.

Run `python3 Tests/initial_frame.py` to compare initial images against complete screenshots for a brief blocking script, a longer streaming load and a slow main response. To inspect launch phases, run `BARC_LAUNCH_TEST=1 ./build.sh`, then `python3 Tests/compare.py --only Barc --profile --light --pairs 5 --save .build/barc/start.json` and `python3 Tests/launch_profile.py .build/barc/start.json`. The clock is absent from ordinary builds.

The Favorite test replays the reviewed, hash-pinned draft probes and click data from Pi's live Favorite scenario in a disposable window. The folder test uses three Pi seeds and the original filter keystrokes. It serves synthetic pages locally and checks the order of requests. If Tesseract is installed, it also reads the displayed result from the offscreen screenshot. This caught a mismatch between the selected row and rendered label.

### Benchmarking without Chromium

Only the Blood-based Barc binaries run here. `Tests/results.json` and `Tests/repeat.json` hold the earlier measurements of Pi Preview 15 and Barc build 1. Recompute those historical statistics with `python3 Tests/combine.py`. For a paired benchmark, put the parent directory of the previous Barc.app in `.build/barc/first-build`. With no previous executable available, `Tests/compare.py --only Barc` can still time the current app on its own.

```sh
out=.build/barc
python3 Tests/compare.py --pairs 8
python3 Tests/compare.py --pairs 8 --light
python3 Tests/report.py --save "$out/fresh-first.json"
python3 Tests/compare.py --pairs 8 --reverse --light
python3 Tests/compare.py --pairs 8 --reverse
python3 Tests/report.py --reverse --save "$out/fresh-second.json"
python3 Tests/damage.py --pairs 6 --count 16 --save "$out/fresh-frames.json"
python3 Tests/compare_runs.py "$out/fresh"
```

To compare against a different previous Barc release, pass `--before "/path/to/previous/directory"` to **each** invocation of `compare.py` and `report.py`. To time just the pipe reader, compile `swiftc -O Mac/InputBuffer.swift Tests/PipeTiming.swift -o "$out/reader-test"` and run `"$out/reader-test"`.

The tests use synthetic homes, offscreen windows and loopback HTTP. They verify dimensions, link counts, text totals, click counts and layout before accepting a timing. Frame comparisons also decode and compare images. The benchmark uses no global keyboard events or logged-in browser profiles.

### Full-colour rendering and tab memory

Use the optional instrumented build to compare the previous reader, full-size background images, thumbnails and compressed snapshots. It has a separate `paint-path` and does not replace the selected app. `Tests/paint.py` times the frame before comparing every pixel. For two matched instrumented builds, add `--before-app "/path/to/older/build-directory"` to both paint commands. The eight-tab warm-up compares all seven cached background images with their source, and the measured runs check every restored form value and fresh frame. The scripts report RSS across processes, which can count shared pages more than once.

```sh
out=.build/barc
BARC_PAINT_TEST=1 ./build.sh
python3 Tests/paint.py --pairs 6 --save "$out/fresh-paint.json"
python3 Tests/paint.py --pairs 6 --reverse --save "$out/fresh-paint-reverse.json"
python3 Tests/resume_protocol.py
python3 Tests/resume.py --views --auto --pairs 6 --save "$out/fresh-returns.json"
python3 Tests/surfaces.py --pairs 6 --save "$out/fresh-tabs.json"
python3 Tests/selection.py --pairs 4 --save "$out/fresh-selection.json"
python3 Tests/canvas.py --pairs 6 --save "$out/fresh-canvas.json"
```

The last two commands run just the current engine unless you supply `--before` with a compatible earlier Barc helper. Use `python3 Tests/check_rendering.py Tests/r5` to check the recorded paired experiments. The measurements cover separate parts of the app. Page work, first decoded image, first exact canvas and cached tab return measure different things.
