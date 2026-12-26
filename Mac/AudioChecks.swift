import Foundation

extension Checks {
  func exerciseAudio() async {
    var report=Object()
    func run(_ name:String,_ source:String) async {
      let launch="""
      (()=>{
        window.__audioResult=null;
        Promise.resolve().then(()=>\(source)).then(r=>window.__audioResult=r,e=>window.__audioResult={error:String(e)});
        return true;
      })()
      """
      let started=await eval(p,launch)
      check(started as? Bool==true,"Started \(name) on the Blood page")
      for _ in 0..<300 {
        if let result=await eval(p,"window.__audioResult") as? Object {
          if result["error"] != nil {fputs("Audio \(name) \(String(describing:result).prefix(1100))\n",stderr)}
          check(result["error"]==nil,"Completed \(name) without a script error")
          report[name]=result
          return
        }
        await wait(30)
      }
      check(false,"Timed out waiting for \(name)")
    }
    check(await eval(p,"typeof AudioContext+','+typeof MediaRecorder+','+typeof __barcAudioEvent") as? String=="function,function,undefined",
          "Standard constructors are present before linking the audio module")
    for name in ["offline","audio","record"] {
      let js=(try! String(contentsOf:folder.appendingPathComponent(name+"_probe.js"),encoding:.utf8)).trimmingCharacters(in:.whitespacesAndNewlines)
      await run(name,js)
    }
    for ext in ["wav","mp3","m4a"] {
      let data=try! Data(contentsOf:folder.appendingPathComponent("sample."+ext))
      await run(ext,"""
        (async()=>{
          const c=new AudioContext({sampleRate:16000});
          const bytes=Uint8Array.fromBase64('\(data.base64EncodedString())');
          const buffer=await c.decodeAudioData(bytes.buffer);
          const a=buffer.getChannelData(0);
          let peak=0,first=0,last=0,count=0;
          for(let i=1600;i<7200;i++){
            peak=Math.max(peak,Math.abs(a[i]));
            if(a[i-1]<=0&&a[i]>0){if(count===0)first=i;last=i;count++}
          }
          await c.close();
          return {peak,channels:buffer.numberOfChannels,sampleRate:buffer.sampleRate,length:a.length,frequency:16000*(count-1)/(last-first)};
        })()
        """)
    }
    let graph=p.media.graph
    check(graph.decoding==0 && graph.count==0,"Decoding and recording do not start an output device")
    let base="""
      window.ac=new AudioContext({sampleRate:48000});
      window.testTone=ac.createOscillator();
      window.testGain=ac.createGain();testGain.gain.value=.25;
      testTone.frequency.value=500;testTone.connect(testGain).connect(ac.destination);
      testTone.start();true
      """
    check(await eval(p,base) as? Bool==true,"Connected a real-time graph to the output")
    await wait(150)
    check(!p.media.activated && graph.totalBlocks==0 && !p.media.audible,"An unactivated page cannot send audio to the output")
    click(p,35,30)
    await until("AVAudioEngine rendered a calibrated signal in device-free mode") {
      graph.maxRendered>0.22 && graph.count==1 && graph.totalBlocks>=4 && self.p.media.audible
    }
    let peak=graph.maxRendered
    let blocks=graph.totalBlocks
    m.send("mute",p.tabID,"","",1)
    check(!p.media.audible && p.media.active,"Muting a tab keeps the graph clock running")
    m.send("mute",p.tabID,"","",0)
    check(p.media.audible,"Unmuting the tab restores output")
    let count=await withCheckedContinuation { done in
      ScriptPause.perform(Desktop.shared,parameters:[:]) {done.resume(returning:$0.paused)}
    }
    check(count==1 && !p.media.requested && graph.count==0,"Pause All Media suspends the active audio context")
    check(await eval(p,"ac.state") as? String=="suspended","Page sees the suspended context")
    _=await eval(p,"ac.resume();true")
    await until("Playback can restart after Pause All Media") {graph.count==1 && graph.totalBlocks>blocks}
    m.send("navigate",p.tabID,original+"&audio=after")
    await until("Navigating away drops the graph and its resources") {
      self.p.url.hasSuffix("audio=after") && !self.p.loading && graph.count==0 && !self.p.media.requested
    }
    check(graph.removed>=2,"Both output lifetimes ended")
    report["native"]=["peak":peak,"rendered":blocks,"mode":"offline","removed":graph.removed] as Object
    try! JSONSerialization.data(withJSONObject:report).write(to:folder.appendingPathComponent("audio-result.json"))
  }
}
