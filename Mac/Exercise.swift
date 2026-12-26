import AppKit
import SwiftUI

// Isolated off-screen acceptance run. Requires the loopback fixture and a disposable home.
// Events are sent to this application's responder only. No global input or screen capture.
@MainActor func exercise(_ m: Store) {
  guard fixture else { return }
  Task { @MainActor in
    let folder = URL(fileURLWithPath: NSHomeDirectory())
    func check(_ ok: Bool, _ label: String) {
      fputs("\(ok ? "PASS":"FAIL") \(label)\n", stderr)
      if !ok {
        m.stop()
        exit(8)
      }
    }
    @MainActor func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
    @MainActor func until(_ label: String, _ f: () -> Bool) async {
      for _ in 0..<300 {
        if f() { break }
        await wait(50)
      }
      check(f(), label)
    }
    @MainActor func eval(_ page: Page, _ script: String) async -> Any? {
      await withCheckedContinuation { k in page.eval(script) { k.resume(returning: $0) } }
    }
    @MainActor func capture(_ name: String) {
      guard let view = m.window?.contentView else { return }
      view.layoutSubtreeIfNeeded()
      view.displayIfNeeded()
      if let p = m.pages.values.first(where: { $0.lastFrame != nil }), let img = p.lastFrame {
        let rep = NSBitmapImageRep(cgImage: img)
        fputs(
          "VIEW \(name) \(p.surface?.bounds.debugDescription ?? "nil") img \(img.width)x\(img.height)\n",
          stderr)
        try? rep.representation(using: .png, properties: [:])?.write(
          to: folder.appendingPathComponent(name + "-raw.png"))
      }
      guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
      view.cacheDisplay(in: view.bounds, to: rep)
      if let data = rep.representation(using: .png, properties: [:]) {
        try? data.write(to: folder.appendingPathComponent(name + ".png"))
      }
    }
    @MainActor func exerciseMedia(_ original: String) async {
      m.send("open",0,original+"&media")
      guard let p = m.page else { exit(8) }
      await until("Media page has a live main document") { p.title == "Barc fixture" && p.media.context != 0 && p.surface != nil }
      @MainActor func js(_ text:String) async -> Any? { await eval(p,text) }
      @MainActor func eventually(_ label:String, _ test:String) async {
        for _ in 0..<120 {
          if await js(test) as? Bool == true { check(true,label); return }
          await wait(50)
        }
        let details = await js("JSON.stringify([window.movieLog,window.movie?.error,window.movie?.duration,window.movie?.videoWidth,window.movie?.currentTime,window.silence?.error,window.silence?.currentTime])")
        fputs("MEDIA state \(String(describing:details))\n",stderr)
        check(false,label)
      }
      check(await js("typeof __barcStartMedia==='function' && typeof __barcMedia==='undefined'") as? Bool == true,"Empty documents defer the full media bridge")
      let current = p.media.context
      p.media.handle("Runtime.bindingCalled",["name":"__barcNative","executionContextId":current+1,
        "payload":"{\"op\":\"new\",\"id\":9}"])
      check(p.media.count == 0,"A different frame cannot create a main document player")
      _ = await js("""
        window.movieLog=[];
        window.movie=document.createElement('video');
        movie.width=320;movie.height=180;movie.muted=true;movie.controls=true;
        for(const event of ['loadedmetadata','playing','pause','seeked','ended','error']) {
          movie.addEventListener(event,()=>movieLog.push(event));
        }
        movie.src='/fixture.mp4';
        document.body.prepend(movie);
        movie.play().then(()=>movieLog.push('fulfilled'),e=>movieLog.push(e.name));
        true
        """)
      await eventually("H.264 metadata and play promise reflect actual AVPlayer state",
        "movieLog.includes('fulfilled') && movieLog.includes('loadedmetadata') && movie.videoWidth===160 && movie.videoHeight===90 && Math.abs(movie.duration-3)<0.1")
      check(p.isPlaying && p.media.attached && p.media.silent, "Muted video is attached at the page element")
      var pixels = CGSize.zero
      for _ in 0..<40 {
        pixels = p.media.decodedSize
        if pixels != .zero { break }
        await wait(40)
      }
      check(pixels == CGSize(width:160,height:90),"Decoded a nonuniform 160 by 90 video frame")
      await eventually("Playback time advances", "movie.currentTime > .2 && !movie.paused")
      _ = await js("movie.pause();movie.currentTime=1.6;true")
      await eventually("Seek and pause update the page", "movie.paused && movieLog.includes('seeked') && Math.abs(movie.currentTime-1.6)<.1")
      _ = await js("movie.muted=false; movie.play().catch(e=>movieLog.push(e.name));true")
      await eventually("Audible autoplay needs native user activation", "movieLog.includes('NotAllowedError')")
      m.send("mute",p.tabID)
      let movieMuted = await js("movie.muted") as? Bool
      check(p.media.tabMuted && p.media.silent && movieMuted == false,
        "Mute belongs to the tab and leaves the element's own preference intact")
      m.send("mute",p.tabID)
      _ = await js("movie.muted=true;movie.playbackRate=2;movie.play();true")
      await eventually("Playback reaches ended at the selected rate","movie.ended && movieLog.includes('ended') && !movie.seeking")
      _ = await js("movie.remove();true")
      await until("Removing a video releases its player") { p.media.count == 0 && !p.isPlaying }
      _ = await js("window.silence=new Audio('/silence.wav');silence.muted=true;silence.play().catch(e=>movieLog.push(e.name));true")
      await eventually("WAV playback crosses the chunk boundary and advances on the native clock","silence.readyState===4 && silence.currentTime>0.15 && Math.abs(silence.duration-1)<0.1")
      _ = await js("window.bad=new Audio('/not-a-movie');bad.muted=true;bad.play().catch(e=>movieLog.push(e.name));true")
      await eventually("Playlists are refused by the in-memory file loader","bad.error?.code===4")
      p.navigate(original+"&afterMedia")
      await until("Navigation releases all players and changes context") {
        p.media.context > 0 && p.media.context != current && p.media.count == 0 && !p.loading
      }
      await eventually("New document is ready for playback", "document.readyState==='complete'")
      p.media.activate()
      _ = await js("""
        window.movieLog=[];
        navigator.mediaSession.metadata = new MediaMetadata({title:"Silent Session",artist:"Barc"});
        window.movie=document.createElement("video");
        movie.width=320;movie.height=180;movie.controls=true;
        movie.src="/session.mp4";
        document.body.prepend(movie);
        movie.play().then(()=>movieLog.push('playing'),e=>movieLog.push(e.name));true
        """)
      await until("A silent audio track makes the playing video controllable") {
        p.media.video?.audible == true && p.isPlaying && p.media.video?.caption == "Silent Session"
      }
      guard let clip = p.media.video else { exit(8) }
      let floating = FloatingPlayer.shared
      check(clip.duration > 29 && clip.artist == "Barc" && m.players.isEmpty && p.media.silent,
            "Media Session metadata follows the active page and fixture audio stays silent")
      _ = await js("movie.requestPictureInPicture().then(()=>movieLog.push('pip'),e=>movieLog.push(e.name));true")
      await eventually("Page-requested video enters Picture in Picture","document.pictureInPictureElement === movie && movieLog.includes('pip')")
      check(floating.clip === clip && floating.panel?.canBecomeKey == false && floating.panel?.isVisible == false,
            "Floating player cannot become key and the test panel remains offscreen")
      _ = await js("document.exitPictureInPicture().then(()=>movieLog.push('left'));true")
      await eventually("Page can return video to the embedded player","document.pictureInPictureElement == null && movieLog.includes('left')")
      check(!clip.floating && p.media.attached && clip.playing,"Exit keeps playback on the same native player")
      let baseSpace = m.state.current
      m.send("newSpace",0,"Listening")
      let otherSpace = m.state.current
      check(baseSpace != otherSpace && !clip.floating && m.players.contains { $0 === clip },"Switching Spaces defaults to the sidebar player")
      m.send("space",baseSpace)
      m.send("flag",0,"spacePiP","",1)
      m.send("space",otherSpace)
      check(clip.floating && floating.clip === clip,"The optional Space setting floats the playing video")
      m.send("space",baseSpace)
      m.send("flag",0,"spacePiP")
      check(!clip.floating && m.page === p,"Returning to the Space docks the same video")
      m.send("open",0,original+"&other")
      let other = m.state.space.active
      await until("Leaving a playing tab presents Picture in Picture") { clip.floating && floating.clip === clip }
      check(m.players.isEmpty && clip.playing, "No duplicate sidebar card under a floating movie")
      check(floating.playbackKey(49) && !clip.playing && floating.playbackKey(124), "Panel keyboard controls pause then skip")
      await eventually("Floating seek is visible in the page","movie.paused && movie.currentTime > 14")
      check(floating.playbackKey(49),"Floating player resumes at the selected position")
      await until("Video resumes while its page is in the background") { clip.playing }
      floating.dismiss(clip)
      check(floating.panel == nil && !clip.floating && clip.playing && m.page !== p &&
            m.players.contains { $0 === clip },"Minimize keeps the front tab and restores the playing card")
      await wait(200)
      capture("player")
      clip.pause()
      check(m.players.contains { $0 === clip },"A card persists after pausing in the background")
      clip.returnHome()
      m.send("choose",other)
      check(!clip.floating && m.players.isEmpty,"Leaving a paused tab earns no player card")
      clip.userPlay()
      await until("Starting playback in the background earns a card") { m.players.contains { $0 === clip } }
      m.send("flag",0,"player")
      check(m.players.isEmpty && clip.playing,"Sidebar player preference never pauses the page")
      m.send("flag",0,"player","",1)
      m.send("flag",0,"artPlayer","",1)
      await wait(180)
      capture("artwork-player")
      floating.present(clip)
      clip.returnHome()
      check(floating.panel == nil && !clip.floating && m.page === p && clip.playing,"Back to Tab selects the playing page without restarting")
      for _ in 0..<6 { m.send("choose",other); m.send("choose",p.tabID) }
      check(!clip.floating && clip.playing && m.page === p,"Six rapid PiP handoffs retain the original playing tab")
      p.media.minimize(true)
      check(clip.floating,"Minimizing a video window hands its session to Picture in Picture")
      p.media.minimize(false)
      check(!clip.floating,"Restoring a video window returns its session")
      m.send("choose",other)
      floating.close()
      check(!clip.playing && !clip.floating && m.players.contains { $0 === clip },"Close pauses the floating video and keeps its card")
      let rect = FloatingPlayer.snapped(CGRect(x:700,y:30,width:240,height:140),CGRect(x:0,y:0,width:900,height:580))
      check(rect.origin == CGPoint(x:646,y:14),"Dragged movie snaps to the nearest display corner")
      m.send("choose",p.tabID)
      if let t = m.active { m.closeTab(t) }
      m.send("choose",other)
      if let t = m.active { m.closeTab(t) }
    }
    @MainActor func exerciseSites(_ original: String) async {
      // Use only the native host's synthetic directory and ephemeral test key.
      let sitePath = folder.appendingPathComponent("site-test.json")
      let saved = Store(fixturePath: sitePath)
      saved.send("start")
      saved.send("open", 0, original)
      await until("Opened a disposable persistent profile") { saved.page?.title == "Barc fixture" }
      guard let sp = saved.page else { exit(8) }
      check(sp.engine.sites?.restored == true, "Profile initialized before browsing")
      let committed = await eval(sp, """
        (async()=> {
          localStorage.setItem("remember","barc-synthetic-value");
          document.cookie="keep=barc-synthetic-long; max-age=3600; path=/";
          document.cookie="forget=barc-short; path=/";
          return new Promise(resolve=>{
            let r=indexedDB.open("barc-db",1);
            r.onupgradeneeded=()=>r.result.createObjectStore("entries");
            r.onerror=()=>resolve("open-error");
            r.onsuccess=()=>{
              let db=r.result, t=db.transaction("entries","readwrite");
              t.oncomplete=()=>{db.close();resolve("saved")};
              t.onerror=()=>resolve("write-error");
              t.objectStore("entries").put({value:"barc-committed-record"},"key")
            }
          })
        })()
        """)
      check(committed as? String == "saved", "Real IndexedDB transaction committed")
      let savedEngine = sp.engine
      let rootSnapshot: Object = await withCheckedContinuation { k in
        savedEngine.send("saveSites") { k.resume(returning: $0) }
      }
      check((rootSnapshot["cookies"] as? [Object])?.count == 1 &&
        (rootSnapshot["storage"] as? [Any])?.isEmpty == false &&
        (rootSnapshot["databases"] as? [Any])?.isEmpty == false,
        "Engine serializes persistent cookies, localStorage and IndexedDB")
      let forbidden: Object = await withCheckedContinuation { k in
        sp.command("saveSites") { k.resume(returning: $0) }
      }
      check(forbidden["error"] != nil, "Renderer session cannot request a profile export")
      let late: Object = await withCheckedContinuation { k in
        savedEngine.send("resumeSites", ["text": "{}"]) { k.resume(returning: $0) }
      }
      check(late["error"] != nil, "Live pages prevent profile replacement")
      let vault = folder.appendingPathComponent("Profiles/site-test-1.sealed")
      await until("Host checkpoints encrypted website data") { FileManager.default.fileExists(atPath: vault.path) }
      saved.stop()
      let stored = (try? Data(contentsOf: vault)) ?? Data()
      check(!stored.isEmpty && stored.range(of: Data("barc-synthetic".utf8)) == nil &&
        stored.range(of: Data("barc-committed-record".utf8)) == nil,
        "No plaintext fixture secrets in profile file")
      let resumed = Store(fixturePath: sitePath)
      await until("Restarted profile renderer") { resumed.page?.title == "Barc fixture" && resumed.page?.loading == false }
      guard let rp = resumed.page else { exit(8) }
      check(rp.engine !== savedEngine && rp.engine.sites?.restored == true, "New Blood process restores before navigation")
      let cookies = await eval(rp, "document.cookie") as? String ?? ""
      check(cookies.contains("keep=barc-synthetic-long") && !cookies.contains("forget="), "Persistent cookie restored without session cookie")
      check(await eval(rp, "localStorage.getItem('remember')") as? String == "barc-synthetic-value",
            "Local storage survives a profile restart")
      let record = await eval(rp, """
        new Promise(resolve=>{
          const r=indexedDB.open("barc-db",1)
          r.onerror=()=>resolve("error")
          r.onupgradeneeded=()=>resolve("missing")
          r.onsuccess=()=>{
            const db=r.result;
            const q=db.transaction("entries").objectStore("entries").get("key")
            q.onsuccess=()=>{resolve(q.result?.value || "empty"); db.close()}
            q.onerror=()=>resolve("read-error")
          }
        })
        """)
      check(record as? String == "barc-committed-record", "Read committed IndexedDB value after restart")
      let downloads = folder.appendingPathComponent("regular-downloads")
      resumed.setDownloadFolder(downloads)
      for n in 1...2 {
        _ = await eval(rp,"(()=>{let a=document.createElement('a');a.href='data:text/plain,hello'+\(n);a.download='barc.txt';document.body.appendChild(a);a.click();return true})()")
        await until("Ordinary window download \(n)") { resumed.downloads.count == n }
      }
      let files = resumed.downloads.map { (try? String(contentsOfFile: $0, encoding: .utf8)) ?? "" }
      check(files == ["hello2", "hello1"] && resumed.downloads[0].hasSuffix("barc (1).txt"),
            "Downloads preserve names without overwriting existing files")
      _ = await eval(rp,"(()=>{let i=document.createElement('input');i.id='ordinary-file';i.type='file';i.style.cssText='position:fixed;top:0;left:0;width:300px;height:44px;z-index:1000';document.body.appendChild(i);return true})()")
      for action in ["mousePressed", "mouseReleased"] {
        rp.command("mouse", ["text":action,"arg":"left","x":17,"y":17,"count":1])
      }
      await until("Ordinary page asks native host to choose a file") { rp.chooser != nil }
      if let grant = rp.chooser {
        let response: Object = await withCheckedContinuation { k in
          rp.provide(grant, urls: [URL(fileURLWithPath:resumed.downloads[1])]) { k.resume(returning: $0) }
        }
        check(response["error"] == nil, "Ordinary window accepts user-selected bytes")
        check(await eval(rp, "document.querySelector('#ordinary-file').files[0].text()") as? String == "hello1",
              "Page can read only the file supplied by the picker")
      }
      resumed.stop()
      let privatePath = folder.appendingPathComponent("secret.json")
      let hidden = Store(privateMode:true,fixturePath:privatePath)
      hidden.send("open",0,original)
      await until("Opened an isolated private window") { hidden.page?.title == "Barc fixture" }
      if let hp = hidden.page {
        check(hp.engine.sites == nil && hidden.file == nil, "Private profile has no vault or workspace writer")
        let value = await eval(hp, "localStorage.setItem('private','temporary');localStorage.getItem('remember') || 'none'")
        check(value as? String == "none", "Private page cannot see normal local storage")
      }
      hidden.stop()
      check(!FileManager.default.fileExists(atPath: privatePath.path) &&
          !FileManager.default.fileExists(atPath: folder.appendingPathComponent("Profiles/secret-1.sealed").path),
          "Private window leaves no persisted profile")
      var damaged = stored
      damaged[damaged.startIndex] ^= 1
      try? damaged.write(to: vault, options: .atomic)
      let unreadable = Store(fixturePath: sitePath)
      check(unreadable.page?.engine.sites?.failed == true, "Tampered website data is rejected")
      unreadable.stop()
      check((try? Data(contentsOf: vault)) == damaged, "An unreadable profile is preserved")
    }
    @MainActor func exerciseImports() async {
      func load(_ name:String) -> ImportPlan { ImportReader.read(folder.appendingPathComponent(name)) }
      let arc = load("Arc")
      check(arc.rows.count == 11 && arc.rows.filter { $0.archived>0 }.count == 2 &&
        !arc.rows.contains { ImportReader.web($0.url) == nil }, "Arc folder adds both supported archived tabs")
      check(arc.rows.filter { !$0.favicon.isEmpty }.count == 3 &&
        Set(arc.rows.compactMap { $0.favicon.isEmpty ? nil : $0.favicon }).count == 3,
        "Individual icons survive on the same host and in Archive")
      check(arc.details.routes.count == 3 && arc.details.width == 280 && arc.details.picks.count == 6 &&
        arc.details.flags.count == 4 && !arc.details.flags.contains { $0.name=="renameDownloads" },
        "Arc settings ignore numeric impostors and search queries")
      let stub = load("ArcStubContainer")
      check(stub.rows.count == 9 && Set(stub.rows.map(\.space)) == ["Home","Work"],
        "An empty old sidebar cannot hide the real Arc Spaces")
      let sunny = load("ArcThemes")
      check(sunny.rows.count==1 && sunny.rows[0].emptySpace==true && sunny.rows[0].space=="Sunny" &&
        sunny.rows[0].palette?.light.colors == [0xf8d558,0xa4f454] && sunny.rows[0].palette?.light.intensity==25 &&
        sunny.rows[0].palette?.light.noise==35 && sunny.rows[0].palette?.light.vibrant==true,
        "Empty Arc Space preserves both colors, intensity, grain and material")
      let blank = Store()
      blank.send("importSelection",rows:sunny.rows)
      check(blank.state.tabs.isEmpty && blank.pages.isEmpty && blank.state.spaces.last?.colors == sunny.rows[0].palette,
        "Import an empty themed Space without making a tab")
      blank.stop()
      let long = load("ArcLongSpace")
      check(long.rows.count == 35 && long.rows.filter { $0.rank==2 }.count == 10 &&
        long.rows.filter { $0.folder=="Reading" }.count == 3 && long.rows.first?.icon == "shapes",
        "Long Space keeps all favorites, folder children and Today tabs")
      let dia = load("Dia")
      check(dia.rows.count == 4 && dia.rows.filter { $0.rank==2 }.count == 1 &&
        dia.rows.filter { $0.archived>0 }.count == 1 && dia.rows.contains { $0.folder=="Reading" },
        "Dia exports reject non-web links and keep archived items")
      let html = load("BookmarksFile/bookmarks_11_28_26.html")
      check(html.rows.count == 4 && html.rows.first?.title == "News & Views" &&
        html.rows.first?.folder == "" && html.rows[1].folders == ["Work"] && html.rows.last?.folder == "Mobile bookmarks",
        "Netscape bookmarks preserve folder nesting, toolbar flag and HTML entities")
      let md = Imported.read(Data("# Topics\n## Reading\n### Tech\n[Tools](https://example.org)".utf8))
      check(md.first?.folders == ["Reading","Tech"] && md.first?.space == "Topics", "Markdown heading hierarchy")
      let fox = load("fox")
      check(fox.rows.count == 1 && fox.rows.first?.folder == "References" && fox.history.count == 1,
        "Firefox Places bookmark folder and history detected")
      m.startImport()
      await wait(150)
      capture("import-source")
      m.preparePreview(long,name:"Arc")
      m.importing.expanded.insert("long\u{1f}Reading")
      await wait(180)
      capture("import-space")
      m.selectImport(false)
      check(!m.reviewImport() && m.importing.step == .spaces, "Import review refuses an empty selection")
      m.selectImport(false,pinsOnly:true)
      check(m.importList.filter(\.included).count == 27 && !m.importing.includeHistory &&
        !m.importing.includeSettings && m.reviewImport(), "Pins Only selects Favorites and pinned links without history")
      await wait(150)
      capture("import-review")
      m.importing.step = .spaces
      check(m.importList.filter(\.included).count == 27, "Back keeps import selections")
      m.dismiss()
      let archivePath = folder.appendingPathComponent("arc-test.json")
      let test = Store(fixturePath:archivePath)
      test.send("start")
      test.preparePreview(arc,name:"Arc")
      test.selectImport(true)
      check(test.importing.includeHistory && test.reviewImport(), "Select All enables complete Arc review")
      test.commitImport()
      await until("Background history transaction committed") { !test.importBusy }
      check(test.state.tabs.count==11 && test.pages.isEmpty && test.state.prefs.width==280 &&
        test.state.prefs.sites.count==2 && !test.state.flag("peek",true) &&
        !test.state.flag("shiftPeek",true) && test.state.prefs.routes.count==3,
        "Imported settings, matched site profiles and links without navigation")
      guard let work = test.state.spaces.first(where: { $0.name=="Work" }),
        let home = test.state.spaces.first(where:{ $0.name=="Home" }) else { check(false,"Expected spaces");return }
      let workRoute = test.state.external(URL(string:"https://work.example.com/document")!)
      let homeRoute = test.state.external(URL(string:"https://example.com/standup?today")!)
      check(test.state.profileName(work.profile) == "Client" && workRoute.space==work.id && workRoute.little &&
        homeRoute.space==home.id && !homeRoute.little &&
        test.state.external(URL(string:"https://elsewhere.example.org")!).little,
        "Link routing retains Little Window, exact Space and fallback destinations")
      let records = test.importedHistory("")
      check(records.count == 3 && records.first(where:{ $0.title=="Example" })?.typed == 12 &&
        records.first(where:{ $0.title=="Example" })?.count == 40, "Profile history keeps visit and typed counts")
      test.handle("command")
      test.query = "example"
      check(CommandBar(m:test).results.first?.url=="https://example.com/",
        "Typed addresses outrank other matching links")
      test.query = "ma"
      check(CommandBar(m:test).results.first?.url=="https://example.com/mail",
        "Imported command choice outranks a search")
      test.query = "tr"
      check(!CommandBar(m:test).results.contains { $0.url.hasSuffix("/tracker") },
        "Custom profile command choices are isolated")
      let catalog = test.catalogs(test.state.space.profile).first
      check(catalog?.count==3, "History reference saved in workspace")
      let path = catalog.flatMap { HistoryFiles.file($0,workspace:archivePath) }
      test.undoImport()
      check(test.state.tabs.isEmpty && test.state.prefs.routes.isEmpty && test.state.prefs.width==328 &&
         test.importedHistory("").isEmpty && path != nil && !FileManager.default.fileExists(atPath:path!.path),
         "Import undo removes history catalog, preferences, archive and tabs")
      let many = load("Many")
      check(many.details.width == 0, "Ignore companion files replaced with symlinks")
      test.preparePreview(many,name:"Many")
      test.selectImport(true)
      test.commitImport()
      await until("Read 5,024 safe rows and skip a non-web visit") { !test.importBusy && test.catalogs(1).first?.count==5024 }
      check(test.importedHistory("Example 0").first?.typed == 1 &&
        test.importedHistory("Example 5023").first?.count == 5024, "History outside the in-memory visit limit is searchable")
      test.stop()
      let reopened = Store(fixturePath:archivePath)
      check(reopened.importedHistory("Example 5023").first?.count == 5024,
        "Imported history can be searched after reopening")
      reopened.send("clearHistory")
      check(reopened.importedHistory("").isEmpty && reopened.catalogs(1).isEmpty, "Clear History forgets the complete profile catalog")
      reopened.stop()
    }
    @MainActor func exerciseWindows(_ original: String) async {
      let desktop = Desktop.shared
      let first = m.state.space.active
      guard let page = m.page else { check(false,"Window fixture"); return }
      let address = m.state.current
      let _ = await eval(page,"localStorage.setItem('windows','same');document.querySelector('input').value='keep this'")
      m.send("newFolder", 0, "Personal folder")
      let folderID = m.state.serial
      m.toggleFolder(folderID)
      let second = desktop.newWindow(from: m)
      check(second.family === m.family && second.active == nil && second.file == nil &&
        second.state.tab(first) != nil && m.active?.id == first, "Normal windows share tabs and start with independent selections")
      check(second.folderFold.contains(folderID), "Opening a window inherits folder disclosure")
      second.toggleFolder(folderID)
      check(!second.folderFold.contains(folderID) && m.folderFold.contains(folderID),
        "Folding a folder stays local to its window")
      second.send("choose",first)
      check(second.page === page, "Second window attaches to the existing renderer")
      second.send("note")
      check(m.state.tab(second.state.space.active)?.kind == "note" && m.page === page &&
         m.state.space.active == first, "New shared tab keeps original window selection")
      second.send("newSpace",0,"Review")
      let work = second.state.current
      second.saveRoute(LinkRoute(pattern:"review", style:"contains", space:work))
      check(m.state.external(URL(string: original+"review")!).space == work &&
        LinkRoute(pattern:"Example.org/abc", style:"equals").matches("https://WWW.example.org/ABC/?draft#x") &&
        !LinkRoute(pattern:"example.org",style:"host").matches("https://example.org.test") &&
        LinkRoute(pattern:"example.org",style:"host").matches("http://www.example.org:9000/demo"),
        "Ordered link routes apply exact-page, substring and host matching")
      let routed = desktop.routeExternal(URL(string:original+"review")!)
      check(routed === second && m.state.current == address && m.page === page,
        "External link uses the open destination window")
      await until("Routed page loaded in its own profile") { second.page?.title == "Barc fixture" }
      let _ = await eval(second.page!, "localStorage.setItem('windows','work')")
      let blank = desktop.newWindow(from:second, blank:true)
      blank.send("open",0,original+"blank")
      await until("Blank window has a page") { blank.page?.title == "Barc fixture" }
      check(blank.state.visible.count == 1 && blank.state.space.name == "This Window" &&
        blank.page?.engine === second.page?.engine && blank.state.space.profile == second.state.space.profile &&
        blank.page?.engine !== page.engine, "Blank window has an isolated tab list in its opener profile")
      check((await eval(blank.page!, "localStorage.getItem('windows')") as? String) == "work", "Blank window shares the selected profile storage")
      blank.window?.close()
      second.window?.close()
      check(m.family.regular.count == 1 && m.page === page && m.active?.id == first,
        "Closing a sibling window keeps the shared page alive")
      m.send("rank",first,"","",0)
      let detached = desktop.newWindow(from:m, blank:true)
      check(m.moveLive(first, to: detached, space: detached.state.current) &&
        detached.page === page && m.state.tab(first) == nil && !m.state.tabs.contains { $0.id == first },
        "Move a Today tab to a Blank Window with no archived duplicate")
      check((await eval(page,"document.querySelector('input').value") as? String) == "keep this",
        "Tab draft survives tear-off")
      desktop.sendHome(detached, space: address)
      check(m.page === page && detached.window == nil, "Open in Space takes the same live tab back")
      m.send("rank",m.state.space.active,"","",1)
      let copy = desktop.newWindow(from:m,blank:true)
      check(m.moveLive(m.state.space.active,to:copy,space:copy.state.current) &&
        m.active?.rank == 1 && m.page === page && copy.page !== page && copy.active?.rank == 0,
        "Tearing off a pin opens a copy and preserves the pin")
      copy.window?.close()
      let card = desktop.newWindow(little:true, from:m)
      guard let frame = card.window?.frame else { check(false,"Little window frame"); return }
      check(card.card && frame.size == NSSize(width:490,height:329) && card.pane == .command &&
            card.pages.isEmpty, "Little Barc starts as a 490 by 329 command card")
      card.submit(original+"little")
      check(!card.card && card.window?.frame.maxX == frame.maxX && card.window?.frame.maxY == frame.maxY,
        "Little Barc grows from the same top-right corner")
      await until("Little window loads a page in its opener profile") {
        card.page?.title == "Barc fixture" && card.page?.engine === page.engine
      }
      let live = card.page!
      let _ = await eval(live,"document.querySelector('input').value='small';history.pushState({},'', '/bench?second')")
      await until("Little Barc records history") { card.page?.canBack == true }
      desktop.sendHome(card)
      check(m.page === live && m.page?.canBack == true && card.window == nil,
        "Little Barc Open in Space keeps page and history")
      check((await eval(live,"document.querySelector('input').value") as? String) == "small",
        "Little Barc draft survives promotion")
      m.handle("peek", original + "peek")
      await until("Peek for promotion loads") { m.peek?.title == "Barc fixture" }
      let peek = m.peek!
      let _ = await eval(peek, "document.querySelector('input').value='peek'")
      m.expandPeek()
      check(m.page === peek && m.peek == nil, "Expand Peek keeps the live renderer")
      check((await eval(peek, "document.querySelector('input').value") as? String) == "peek",
        "Peek draft survives expansion")
      check(m.family.members.count == 1 && desktop.models.count == 1,
        "All offscreen auxiliary windows released")
    }
    if CommandLine.arguments.contains(where:{["--session-only","--privatehistory-only","--restorewindows-only"].contains($0)}) {
      let suite=Checks(m)
      await suite.exerciseSession()
      suite.finish()
    }
    let start = m.state.space.active
    await until("Loaded page, decoded frame and attached native view") {
      m.active?.title == "Barc fixture" && m.page?.lastFrame != nil && m.page?.surface != nil
    }
    guard let p = m.page, let surface = p.surface, let window = m.window else { exit(9) }
    let original = p.url
    #if BARC_PAINT_TEST
    if CommandLine.arguments.contains("--surfaces") {
      let suite=Checks(m)
      await suite.exerciseSurfaces()
      suite.finish()
    }
    #endif
    if CommandLine.arguments.contains("--bindings-only") {
      let suite=Checks(m)
      await suite.exerciseBindings()
      suite.finish()
    }
    if CommandLine.arguments.contains("--chooser-only") {
      let suite=Checks(m)
      await suite.exerciseChooser()
      suite.finish()
    }
    if CommandLine.arguments.contains("--settings-only") {
      let suite=Checks(m)
      await suite.exerciseSettings()
      suite.finish()
    }
    if CommandLine.arguments.contains("--reference-only") {
      let suite=Checks(m)
      await suite.exerciseReference()
      suite.finish()
    }
    if CommandLine.arguments.contains("--favorites-only") {
      let suite=Checks(m)
      await suite.exerciseFavorites()
      suite.finish()
    }
    if CommandLine.arguments.contains("--boost-only") {
      let suite=Checks(m)
      await suite.exerciseBoost()
      suite.finish()
    }
    if CommandLine.arguments.contains("--capture-only") {
      let suite=Checks(m)
      await suite.exerciseCapture()
      suite.finish()
    }
    if CommandLine.arguments.contains("--markup-only") {
      let suite=Checks(m)
      await suite.exerciseMarkup()
      suite.finish()
    }
    if CommandLine.arguments.contains("--notes-only") {
      let suite=Checks(m)
      await suite.exerciseNotes()
      suite.finish()
    }
    if CommandLine.arguments.contains("--notefiles-only") {
      let suite=Checks(m)
      await suite.exerciseNotefiles()
      suite.finish()
    }
    if CommandLine.arguments.contains("--peer-only") {
      let suite=Checks(m)
      await suite.exercisePeer()
      suite.finish()
    }
    if CommandLine.arguments.contains("--audio-only") {
      let suite=Checks(m)
      await suite.exerciseAudio()
      suite.finish()
    }
    if CommandLine.arguments.contains("--handoff-only") {
      let suite=Checks(m)
      await suite.exerciseHandoff()
      suite.finish()
    }
    if CommandLine.arguments.contains("--elsewhere-only") {
      let suite=Checks(m)
      await suite.exerciseElsewhere()
      suite.finish()
    }
    if CommandLine.arguments.contains("--layout-only") {
      let suite=Checks(m)
      await suite.testWindowLayout()
      suite.finish()
    }
    if CommandLine.arguments.contains("--frameplay-only") {
      let suite=Checks(m)
      await suite.scriptFrames()
      suite.finish()
    }
    if CommandLine.arguments.contains("--scriptcontrols-only") {
      let suite=Checks(m)
      await suite.scriptControl()
      suite.finish()
    }
    if CommandLine.arguments.contains("--scriptmedia-only") {
      let suite=Checks(m)
      await suite.scriptMedia()
      suite.finish()
    }
    if let flag=CommandLine.arguments.first(where:{["--scriptapp-only","--scripttabs-only","--scriptproperties-only","--scripthistory-only","--scriptstop-only"].contains($0)}) {
      let suite=Checks(m)
      await suite.exerciseScripting(flag)
      suite.finish()
    }
    if CommandLine.arguments.contains("--boardlibrary-only") {
      let suite=Checks(m)
      await suite.exerciseBoardlibrary()
      suite.finish()
    }
    if CommandLine.arguments.contains("--boardcards-only") {
      let suite=Checks(m)
      await suite.exerciseBoardcards()
      suite.finish()
    }
    if CommandLine.arguments.contains("--boardfiles-only") {
      let suite=Checks(m)
      await suite.exerciseBoardfiles()
      suite.finish()
    }
    if CommandLine.arguments.contains("--easel-only") {
      let suite=Checks(m)
      await suite.exerciseEasel()
      suite.finish()
    }
    if CommandLine.arguments.contains("--notepanes-only") {
      let suite=Checks(m)
      await suite.exerciseNotepanes()
      suite.finish()
    }
    if CommandLine.arguments.contains("--portrait-only") {
      let suite=Checks(m)
      await suite.exercisePortrait()
      suite.finish()
    }
    if CommandLine.arguments.contains("--quotes-only") {
      let suite=Checks(m)
      await suite.exerciseQuotes()
      suite.finish()
    }
    if CommandLine.arguments.contains("--scraps-only") {
      let suite=Checks(m)
      await suite.exerciseScraps()
      suite.finish()
    }
    if CommandLine.arguments.contains("--cascade-only") {
      let suite=Checks(m)
      await suite.exerciseCascade()
      suite.finish()
    }
    if CommandLine.arguments.contains("--gallery-only") {
      let suite=Checks(m)
      await suite.exerciseGallery()
      suite.finish()
    }
    if CommandLine.arguments.contains("--zap-only") {
      let suite=Checks(m)
      await suite.exerciseZap()
      suite.finish()
    }
    if CommandLine.arguments.contains("--folders-only") {
      let suite=Checks(m)
      await suite.exerciseFolders()
      suite.finish()
    }
    if CommandLine.arguments.contains("--cards-only") {
      let suite=Checks(m)
      await suite.exerciseCards()
      suite.finish()
    }
    if CommandLine.arguments.contains("--shutdown-only") {
      let suite=Checks(m)
      await suite.exerciseShutdown()
      suite.finish()
    }
    if CommandLine.arguments.contains("--reader-only") {
      let suite=Checks(m)
      await suite.exerciseReader()
      suite.finish()
    }
    if CommandLine.arguments.contains("--popups-only") {
      let suite=Checks(m)
      await suite.exercisePopups()
      suite.finish()
    }
    if CommandLine.arguments.contains("--developer-only") {
      let suite=Checks(m)
      await suite.exerciseDeveloper()
      suite.finish()
    }
    if CommandLine.arguments.contains("--input-only") {
      let suite=Checks(m)
      await suite.exerciseInput()
      suite.finish()
    }
    if CommandLine.arguments.contains("--ask-only") {
      let suite=Checks(m)
      await suite.exerciseAsk()
      suite.finish()
    }
    if CommandLine.arguments.contains("--keyfiles-only") {
      let suite=Checks(m)
      await suite.exerciseKeyfiles()
      suite.finish()
    }
    if CommandLine.arguments.contains("--commands-only") {
      let suite=Checks(m)
      await suite.exerciseCommands()
      suite.finish()
    }
    if CommandLine.arguments.contains("--find-only") {
      let suite=Checks(m)
      await suite.exerciseFind()
      suite.finish()
    }
    if CommandLine.arguments.contains("--rest-only") {
      let suite=Checks(m)
      await suite.exerciseRest()
      suite.finish()
    }
    if CommandLine.arguments.contains("--peek-only") {
      let suite=Checks(m)
      await suite.exercisePeek()
      suite.finish()
    }
    if CommandLine.arguments.contains("--links-only") {
      let suite=Checks(m)
      await suite.exerciseLinks()
      suite.finish()
    }
    @MainActor func exerciseAppearance() async {
      let w = window.contentView!.bounds.size
      let t = m.state.space
      let pageX = p.surface?.convert(.zero as NSPoint,to:nil).x ?? -1
      check(t.icon == "🌱" && t.colors.light.colors == [0xdcebff,0xf2f7ff] &&
            t.colors.dark.colors == [0x1e1f24,0x2c2e36] && m.state.rowHeight==40 &&
            m.state.textSize==14 && m.state.prefs.width==328,"First Space, color variants and row defaults")
      check(abs(pageX-334)<1,"Initial page follows the docked sidebar")
      m.pane = .spaces
      await wait(300)
      capture("theme-editor")
      m.dismiss()
      var palette = t.colors
      palette.light.colors = [0xb5dbff,0x99cdf5,0xffd7c9]
      palette.mode = "light"
      palette.light.angle = 150
      palette.light.noise = 24
      m.changePalette(palette)
      m.send("tabSize",0,"","",32,peer:13)
      m.send("spaceIcon",0,"house.fill")
      m.send("flag",0,"toolbar","",1)
      m.send("flag",0,"sideRight","",1)
      m.send("flag",0,"buttonTop")
      m.send("width",0,"","",164)
      await wait(440)
      let atRight = p.surface?.convert(.zero as NSPoint,to:nil).x ?? -1
      check(m.state.rowHeight==32 && m.sideRight && m.usesToolbar && m.state.space.colors==palette &&
        m.state.space.icon=="house.fill" && abs(atRight-7)<1,"Right sidebar, minimum width, tab sizing and live toolbar")
      capture("right")
      m.send("flag",0,"hideToolbar","",1)
      m.send("sidebar")
      await wait(230)
      m.trackEdge(CGPoint(x:w.width-5,y:80),in:w)
      check(!m.edges.sidebar,"Brushing the edge does not immediately open a sidebar")
      m.trackEdge(CGPoint(x:230,y:80),in:w)
      await wait(150)
      check(!m.edges.sidebar,"Leaving early cancels a pending reveal")
      m.trackEdge(CGPoint(x:w.width-5,y:80),in:w)
      await until("Right edge dwell reveals the floating sidebar") { m.edges.sidebar }
      await wait(230)
      capture("floating")
      let rightWidth = p.surface?.bounds.width ?? 0
      m.trackEdge(CGPoint(x:w.width-205,y:80),in:w)
      check(m.edges.sidebar && rightWidth > w.width-20,"Floating sidebar preserves page width and leave tolerance")
      m.trackEdge(CGPoint(x:250,y:w.height-2),in:w)
      await until("Leaving the sidebar and touching the top reveals the compact toolbar") { m.edges.toolbar && !m.edges.sidebar }
      await wait(230)
      capture("floating-toolbar")
      if CommandLine.arguments.contains("--appearance-only") {
        palette.mode = "dark"
        m.changePalette(palette)
        _ = await eval(p,"document.body.style.background='#14171b';document.body.style.color='#fff';true")
        p.command("layout")
        await wait(250)
        capture("floating-toolbar-dark")
        _ = await eval(p,"document.body.style.removeProperty('background');document.body.style.removeProperty('color');true")
        p.command("layout")
      }
      m.trackEdge(CGPoint(x:300,y:20),in:w)
      check(!m.edges.toolbar,"Toolbar clears after leaving")
      m.send("flag",0,"sideRight")
      m.send("flag",0,"hideToolbar")
      m.send("flag",0,"toolbar")
      m.send("flag",0,"buttonTop","",1)
      m.send("tabSize",0,"","",40,peer:14)
      m.send("spaceIcon",0,t.icon ?? "")
      m.send("width",0,"","",328)
      m.send("theme",0,"","",0)
      m.send("sidebar")
      await wait(330)
      check(m.page === p && m.state.space.colors==t.colors && m.state.sidebar && !m.edges.sidebar,
        "Restoring default appearance keeps the original renderer")
    }
    if CommandLine.arguments.contains("--appearance-only") {
      await wait(350)
      await exerciseAppearance()
      m.stop()
      exit(0)
    }
    if CommandLine.arguments.contains("--media-only") {
      await exerciseMedia(original)
      m.stop()
      exit(0)
    }
    if CommandLine.arguments.contains("--intro-only") {
      window.setContentSize(CGSize(width:1280,height:800))
      let wm = Store()
      check(WelcomeCue.tour.reduce(0) { $0 + $1.milliseconds } == 18080, "Welcome cycle duration is 18.08 seconds")
      var observed = [Int](), last = Date()
      let startTime = Date()
      let opening = Welcome(m:wm,observe:{ value in
        observed.append(value)
        last = Date()
      })
      let host = NSHostingView(rootView:opening.environment(\.colorScheme,.light))
      window.contentView = host
      await wait(800)
      capture("welcome")
      if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        check(observed.isEmpty,"Reduced Motion stops all welcome cues")
      } else {
        for _ in 0..<210 {
          if observed.count >= 14 { break }
          await wait(100)
        }
        check(Array(observed.prefix(14)) == Array(0...12) + [0], "All thirteen welcome cues advance once, then loop")
        let elapsed = last.timeIntervalSince(startTime)
        fputs("WELCOME_SECONDS \(elapsed)\n",stderr)
        check((17.9...21.5).contains(elapsed), "Welcome cycle observed near target duration")
      }
      for i in [1,4,10,12] {
        window.contentView = NSHostingView(rootView:Welcome(m:wm,still:i).environment(\.colorScheme,.light))
        await wait(230)
        capture("welcome-\(i)")
      }
      let n = observed.count
      await wait(450)
      check(n == observed.count, "A removed welcome view stops advancing")
      wm.stop()
      m.stop()
      exit(0)
    }
    if CommandLine.arguments.contains("--imports-only") {
      await exerciseImports()
      m.stop()
      exit(0)
    }
    if CommandLine.arguments.contains("--windows-only") {
      await exerciseWindows(original)
      m.stop()
      exit(0)
    }
    if CommandLine.arguments.contains("--sites-only") {
      await exerciseSites(original)
      m.stop()
      exit(0)
    }
    await wait(300)
    check(surface.bounds.width > 600 && surface.bounds.height > 300, "Native viewport")
    capture("browser")
    let pref=Desktop.shared.settings(m,page:.general)
    await wait(240)
    Checks(m).capture("settings",in:pref)
    pref.close()

    @MainActor func click(_ x: Double, _ y: Double) {
      let point = surface.convert(NSPoint(x: x, y: y), to: nil)
      for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let e = NSEvent.mouseEvent(
          with: type, location: point, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime,
          windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1,
          pressure: 1)!
        if type == .leftMouseDown { surface.mouseDown(with: e) } else { surface.mouseUp(with: e) }
      }
    }
    let patches = p.frames.patches
    click(35, 30)
    let clicks = await eval(p, "document.querySelector('#label').textContent") as? String
    check(clicks == "Clicked 13", "Native pointer to DOM button")
    await until("Live click arrives as changed rows from the Blood fork") {
      p.frames.patches > patches && p.frames.errors == 0
    }
    click(96, 30)
    for type in [NSEvent.EventType.keyDown, .keyUp] {
      let e = NSEvent.keyEvent(
        with: type, location: .zero, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber, context: nil, characters: "a",
        charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!
      if type == .keyDown { surface.keyDown(with: e) } else { surface.keyUp(with: e) }
    }
    let input = await eval(p, "document.querySelector('input').value") as? String
    check(input == "a", "Native keyboard to input")
    p.command("mouse", ["text": "mouseWheel", "x": 50, "y": 80, "dy": 200])
    await wait(120)
    check((await eval(p, "scrollY") as? Int ?? 0) > 0, "Scroll")
    p.find("Item 123")
    await until("Find and select") { p.status == "1 / 1" }
    m.send("rank", start, "", "", 2)
    m.send("note")
    let note = m.state.space.active
    m.send("body", note, "Notes kept across Spaces")
    m.send("pair", start)
    await wait(250)
    check(m.state.space.other == start && m.pages[start] === p, "Split keeps live tab")
    let metrics = await eval(
      p,
      "JSON.stringify([scrollY,innerWidth,innerHeight,document.body.offsetHeight,document.elementFromPoint(50,35)?.textContent.slice(0,22)])"
    )
    fputs("METRICS \(metrics ?? "")\n", stderr)
    capture("split")
    await wait(300)
    if let img = p.lastFrame {
      let bitmap = NSBitmapImageRep(cgImage: img)
      var blue = 0
      for y in stride(from: 0, to: bitmap.pixelsHigh, by: 8) {
        for x in stride(from: 0, to: bitmap.pixelsWide / 2, by: 6) {
          if let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
            c.blueComponent - c.redComponent > 0.4
          {
            blue += 1
          }
        }
      }
      check(blue > 25, "Scrolled links visible after resizing")
    } else {
      check(false, "No split frame")
    }
    m.send("choose", start)
    check(
      m.state.space.second == start && m.state.space.active == start,
      "Split focus keeps panes stationary")
    m.send("choose", note)
    m.beginSplit()
    m.submit(original + "3")
    let third = m.state.space.active
    await until("Third tab attaches in a new live pane") {
      m.state.shown == [note, start, third] && m.page?.title == "Barc fixture" && m.page?.lastFrame != nil
    }
    m.send("previousPane")
    check(m.page === p, "Focus previous pane without replacing page")
    m.beginSplit("below")
    m.submit(original + "4")
    let fourth = m.state.space.active
    await until("Stacked fourth page renders") { m.page?.lastFrame != nil && m.page?.title == "Barc fixture" }
    check(m.state.shown == [note, start, fourth, third], "Stack appended beneath the focused page")
    check(m.state.visible.filter { $0.rank != 2 && m.state.listed($0) }.map(\.id) == [note],
          "One selectable row represents the split in the sidebar")
    if let group = m.state.activeGroup {
      let size = CGSize(width: 980, height: 700)
      let plan = SplitPlan(group, grid: false, size)
      check(plan.panes[1].frame.minX == plan.panes[2].frame.minX &&
        plan.panes[2].frame.minY == 355 && plan.panes[0].frame.height == 700,
        "Three columns with a divided middle lane")
      check(plan.dividers.count == 3 && plan.dividers[0].frame.width == 10,
        "Ten point gaps and three independently sized dividers")
    } else { check(false, "Missing active split") }
    m.send("paneDepth", start, "", "", 3600, peer: fourth)
    m.send("paneLength", note, "", "", 3800, peer: start)
    await wait(330)
    capture("stacks")
    m.send("swap", start, "", "", third)
    check(m.state.shown == [note, third, fourth, start] && m.pages[start] === p &&
      m.state.activeGroup?.slots[1].depth == 720, "Swap leaves saved pane sizes in place")
    m.send("balance")
    m.send("splitStacks", 0, "", "", 0)
    m.send("splitGrid", 0, "", "", 1)
    if let group = m.state.activeGroup {
      let grid = SplitPlan(group, grid: true, CGSize(width: 960, height: 700))
      check(grid.panes.map(\.id) == [note, fourth, third, start] &&
        grid.panes.last?.frame == CGRect(x: 485, y: 355, width: 475, height: 345),
        "Four-pane grid reflows with stable tab identities")
      m.send("flip")
      let rotated = SplitPlan(m.state.activeGroup!, grid: true, CGSize(width: 960, height: 700))
      check(rotated.panes[1].frame.minX == 485 && rotated.panes[1].frame.minY == 0,
        "Flip fills grid columns before rows")
    }
    await wait(350)
    capture("grid")
    m.send("choose", start)
    check((await eval(p, "document.querySelector('input').value") as? String) == "a",
      "Live input survives additional panes and rotation")
    m.send("expand", start)
    check(SplitPlan.lengths([0, 1000], 1200) == [220, 970], "Expanded neighbor keeps 220 pt")
    m.send("balance")
    m.send("detach", fourth)
    check(m.state.shown.count == 3 && m.state.tab(fourth) != nil, "Separate a pane without closing it")
    m.send("choose", note)
    m.send("unsplit")
    m.send("close", third)
    m.send("close", fourth)
    m.send("splitStacks", 0, "", "", 1)
    m.send("splitGrid", 0, "", "", 0)
    if CommandLine.arguments.contains("--splits-only") {
      m.stop()
      exit(0)
    }
    m.send("close", note)
    m.send("reopen")
    check(m.noteValue(m.active)?.body == "Notes kept across Spaces", "Archive and restore Note")
    m.send("easel")
    let easel = m.state.space.active
    check(m.board(m.active)?.board.items.isEmpty==true,"New Easel stores a native document")
    m.send("folder", easel, "Sketches")
    let parent = m.state.tab(easel)?.folderID ?? 0
    m.send("newFolder", parent, "Pen")
    let sub = m.state.serial
    m.send("fileTab", easel, "", "", sub)
    m.send("folderName", sub, "Charcoal")
    m.send("folderSymbol", sub, "pencil.tip")
    m.send("nestFolder", parent, "", "", sub)
    check(parent > 0 && m.state.breadcrumbs(sub) == "Sketches › Charcoal" &&
      m.state.contents(parent).map(\.id) == [easel], "Nested folders keep a stable identity and reject cycles")
    m.send("duplicateFolder", parent)
    let clone = m.state.children(0).last!
    let alias=m.state.contents(clone.id).first
    check(clone.id != parent && alias?.id != easel && alias?.url==m.state.tab(easel)?.url &&
      m.board(alias)?.board.items.isEmpty==true && m.board(alias)===m.board(m.state.tab(easel)) &&
      m.state.children(clone.id).first?.symbol == "pencil.tip", "Duplicate folder copies documents and symbols")
    m.toggleFolder(clone.id)
    m.send("folderCards", 0, "", "", 1)
    await wait(240)
    capture("folders")
    m.send("unfolder", sub)
    check(m.state.tab(easel)?.folderID == parent && m.state.tab(easel)?.folder == "Sketches",
          "Remove folder preserves documents one level up")
    m.send("choose", start)
    m.handle("command")
    await until("Reattached full-width stream") {
      (p.lastFrame?.width ?? 0) > 1800 && p.surface != nil
    }
    await wait(300)
    capture("command")
    m.dismiss()
    m.send("zoom", start, "", "", 125)
    await wait(250)
    check(
      (await eval(p, "innerWidth") as? Int ?? 0) == Int(surface.bounds.width * 0.8),
      "Zoom resizes layout")
    m.zoom(0)
    let _ = await eval(
      p, "localStorage.setItem('check','one');history.pushState({},'', '/second');'ok'")
    await until("Same-document navigation") { m.active?.url.hasSuffix("/second") == true }
    p.history(-1)
    await until("Back") { m.active?.url == original }
    p.history(1)
    await until("Forward") { m.active?.url.hasSuffix("/second") == true }
    m.send("newSpace", 0, "Work")
    check(m.state.visible.isEmpty, "Private profile hides unrelated Favorites")
    m.send("open", 0, original)
    await until("Second renderer loads") {
      m.active?.title == "Barc fixture" && m.page?.lastFrame != nil
    }
    check(
      (await eval(m.page!, "localStorage.getItem('check') || 'empty'") as? String) == "empty",
      "Separate profile storage")
    m.send("space", 1)
    check(
      (await eval(p, "localStorage.getItem('check')") as? String) == "one",
      "Original storage survives")
    let imported =
      (try? Data(contentsOf: folder.appendingPathComponent("arc.json"))).map(Imported.read) ?? []
    check(
      imported.count == 9 && imported.filter { $0.rank == 2 }.count == 2
        && imported.contains { $0.folder == "Reading" }, "Arc JSON preview")
    let testpath = folder.appendingPathComponent("roundtrip.json")
    let session = Store(fixturePath: testpath)
    check(session.state.welcome, "Welcome in fresh profile")
    session.send("start")
    session.importList = imported
    session.commitImport()
    check(
      session.state.tabs.count == 9 && session.pages.isEmpty,
      "Import selected without opening links")
    let work = session.state.spaces.first { $0.name == "Work" }
    check(
      work?.profile != 1 && session.state.tab(work?.active ?? 0)?.url.hasSuffix("/tracker") == true
        && session.state.tab(work?.first ?? 0)?.url.hasSuffix("/docs") == true,
      "Arc custom profile and focused split restored")
    check(session.state.groups?.first?.slots.map(\.length) == [3835,6165] &&
      work?.icon == "💼" && session.state.spaces.first(where: { $0.name == "Home" })?.icon == "🏠",
      "Arc split proportions and both Space icon formats")
    check(session.state.folders?.first?.name == "Reading" &&
      session.state.tabs.filter { ($0.folderID ?? 0) > 0 }.count == 2,
      "Arc folder identity survives import")
    session.undoImport()
    check(session.state.tabs.isEmpty, "Sidebar undo")
    session.send("note")
    session.send("body", session.state.space.active, "round trip")
    session.stop()
    let revived = Store(fixturePath: testpath)
    check(
      !revived.state.welcome && revived.noteValue(revived.active)?.body == "round trip",
      "Saved document and welcome dismissal survive reload")
    revived.stop()
    let html = Imported.read(Data("<a href=\"https://example.org\">Example</a>".utf8))
    let md = Imported.read(Data("[Example](https://example.org)".utf8))
    check(html.count == 1 && md.count == 1, "Bookmarks HTML and Markdown")
    let shot: Object = await withCheckedContinuation { k in
      p.command("shot") { k.resume(returning: $0) }
    }
    check(
      (shot["data"] as? String).flatMap { Data(base64Encoded: $0) }?.starts(with: [137, 80, 78, 71])
        == true, "PNG capture")
    let pdf: Object = await withCheckedContinuation { k in
      p.command("pdf") { k.resume(returning: $0) }
    }
    check(
      (pdf["data"] as? String).flatMap { Data(base64Encoded: $0) }?.starts(with: [37, 80, 68, 70])
        == true, "PDF print")
    m.send("sidebar")
    await wait(250)
    capture("collapsed")
    check(!m.state.sidebar, "Sidebar collapse")
    let local = Store(localFiles: true)
    local.setDownloadFolder(folder.appendingPathComponent("downloads"))
    local.loadAddon(folder.appendingPathComponent("extension"))
    await until("Unpacked MV3 extension loaded") { local.addons.count == 1 }
    local.send("open", 0, original)
    await until("Local profile page") { local.active?.title == "Barc fixture" }
    if let lp = local.page {
      let result = await eval(lp, "document.documentElement.getAttribute('data-barc')")
      check(result as? String == "verified", "Extension content script changed intended page")
      let _ = await eval(
        lp,
        "(()=>{const a=document.createElement('a');a.href='data:text/plain,fixture';a.download='barc.txt';document.body.appendChild(a);a.click();return 'sent'})()"
      )
      await until("Download completion event") { !local.downloads.isEmpty }
      let contents = try? String(contentsOfFile: local.downloads[0], encoding: .utf8)
      check(contents == "fixture", "Download file bytes")
      _ = await eval(
        lp,
        "(()=>{const el=document.createElement('input');el.id='chosen';el.type='file';el.style.cssText='position:fixed;left:10px;top:10px;z-index:1000;width:300px;height:50px';document.body.appendChild(el);return true})()"
      )
      for event in ["mousePressed", "mouseReleased"] {
        lp.command("mouse", ["text": event, "arg": "left", "x": 30, "y": 20, "count": 1])
      }
      await until("File request reached the native chooser") { lp.chooser != nil }
      if let request = lp.chooser {
        let file = URL(fileURLWithPath: local.downloads[0])
        let response: Object = await withCheckedContinuation { k in
          lp.provide(request, urls: [file]) { k.resume(returning: $0) }
        }
        check(response["error"] == nil, "Local chooser submits only selected file")
        check(
          (await eval(lp, "document.querySelector('#chosen').files[0].size") as? Int) == 7,
          "File input sees synthetic seven-byte document")
        let stale: Object = await withCheckedContinuation { k in
          lp.provide(request, urls: [file]) { k.resume(returning: $0) }
        }
        check(stale["error"] != nil, "Chooser cannot submit the same request twice")
      }
      let probe = "fetch('/barc-filter').then(r=>r.status).catch(()=>-1)"
      check((await eval(lp, probe) as? Int) == 404, "Unfiltered request reaches test server")
      local.send("block", 0, "*/barc-filter", "*/barc-filter")
      check((await eval(lp, probe) as? Int) == -1, "Request pattern blocked in current profile")
      local.send("block", 0, "*/barc-filter")
      check((await eval(lp, probe) as? Int) == 404, "Removing a rule unblocks the next request")
      local.send("alias", 0, "fast", original)
      local.handle("command")
      local.query = "FAST"
      check(
        CommandBar(m: local).results.first?.kind == "alias"
          && CommandBar(m: local).results.first?.url == original,
        "Exact Quick Action resolves before search")
      local.dismiss()
    } else {
      check(false, "No page in local window")
    }
    local.unload(local.addons[0].id)
    await until("Extension unloaded") { local.addons.isEmpty }
    local.stop()
    m.send("choose", start)
    m.handle("command")
    m.query = "Barc fi"
    check(CommandBar(m: m).results.contains { $0.id == start }, "Command palette returns live tab")
    m.handle("reader")
    await until("Reader window") {m.reading?.document?.lastFrame != nil}
    check(await eval(m.reading!.document!,"document.body.innerText.includes('Item 123')") as? Bool==true,"Reader text")
    m.dismiss()
    m.send("boost", 0, "127.0.0.1", "body {color:rgb(13,22,31)}")
    m.applyBoost(p)
    let color = await eval(p, "getComputedStyle(document.body).color")
    check(
      (color as? String)?.replacingOccurrences(of: " ", with: "") == "rgb(13,22,31)",
      "CSS Boost changed page")
    m.handle("peek", original)
    await until("Peek loaded independently") {
      m.peek?.title == "Barc fixture" && m.peek?.lastFrame != nil
    }
    m.dismiss()
    check(m.page === p && m.peek == nil, "Peek dismissal preserves page")
    m.handle("command")
    m.query = "new note"
    check(CommandBar(m: m).results.first?.kind == "action", "Command bar finds menu actions")
    if let action = CommandBar(m: m).results.first {
      CommandBar(m: m).pick(action)
      check(
        m.active?.kind == "note" && m.pane == .none, "New Note action executed through app menu")
      m.send("choose", start)
    }
    m.send("newSpace", 0, "Shared", "", 1)
    m.send("note")
    let scratch = m.state.space.active
    m.cycle(1)
    check(m.switcher[m.selection] == start, "Control Tab preview follows recency across Spaces")
    await wait(210)
    capture("tabs")
    m.finishCycle()
    check(m.state.current == 1 && m.active?.id == start, "Control Tab commits the selected Space")
    m.cycle(1)
    m.finishCycle()
    check(m.active?.id == scratch, "Control Tab returns to previous tab")
    m.send("space", 1)
    if let t = m.active { m.closeTab(t) }
    check(
      m.pages[start] === p && m.state.tab(start)?.url == original && m.deselected.contains(start),
      "Favorite resets to pinned URL in background")
    await until("Favorite has its original page ready") {
      !p.loading && p.title == "Barc fixture" && p.url == original
        && m.state.tab(start)?.url == original
    }
    m.send("choose", start)
    check(
      (await eval(p, "location.href") as? String) == original,
      "Favorite finished navigation before editing")
    check(
      (await eval(
        p, "document.querySelector('input').value='unsent';document.querySelector('input').value")
        as? String) == "unsent", "Draft typed into Favorite")
    if let t = m.active { m.closeTab(t) }
    m.send("choose", start)
    check(
      (await eval(p, "document.querySelector('input').value") as? String) == "unsent",
      "Closing and revisiting a Favorite at home keeps its page alive")
    m.send("rank", start, "", "", 1)
    if let t = m.active { m.closeTab(t) }
    check(
      m.pages[start] == nil && m.state.tab(start)?.url == original,
      "Close pinned tab releases renderer")
    m.send("choose", start)
    await until("Closed pin reloads from its original page") {
      m.page !== p && m.page?.title == "Barc fixture"
    }
    if CommandLine.arguments.contains("--public-smoke") {
      let web = Page(Engine(publicOnly: true), "https://example.com/")
      web.setVisible(true)
      await until("Default network mode loads HTTPS Example Domain with a rendered frame") {
        web.title == "Example Domain" && web.lastFrame != nil
      }
      check(
        (await eval(web, "document.body.textContent") as? String)?.contains(
          "documentation examples") == true, "Read HTTPS DOM text")
      check(web.media.peers.ticket?.site=="example.com" && !web.media.peers.granted &&
              web.media.peers.launched==0,"A live HTTPS origin is identified without launching a peer or granting network access")
      web.close()
      web.engine.stop()
    }
    await exerciseMedia(original)
    await exerciseImports()
    await exerciseWindows(original)
    await exerciseSites(original)
    let wm = Store()
    let host = NSHostingView(rootView: Welcome(m: wm))
    host.frame = NSRect(x: 0, y: 0, width: 1280, height: 800)
    window.contentView = host
    await wait(300)
    capture("welcome")
    m.stop()
    exit(0)
  }
}
