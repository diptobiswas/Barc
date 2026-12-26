(async()=>{
  const out={};
  const later=ms=>new Promise(r=>setTimeout(r,ms));
  const until=async(f,name)=>{for(let n=0;n<250;n++){if(f())return;await later(20)}throw Error("Timed out "+name)};
  const check=(v,s)=>{if(!v)throw Error(s)};
  let a,b,context,track;
  try{
    a=new RTCPeerConnection();b=new RTCPeerConnection();
    const ac=[],bc=[];
    a.onicecandidate=e=>ac.push(e.candidate);
    b.onicecandidate=e=>bc.push(e.candidate);
    let remote,received;
    b.ondatachannel=e=>{remote=e.channel};
    b.ontrack=e=>{received=e};
    const local=a.createDataChannel("echo",{protocol:"barc-data"});
    context=new AudioContext({sampleRate:48000});
    const osc=context.createOscillator(),gain=context.createGain(),dest=context.createMediaStreamDestination();
    osc.frequency.value=500;gain.gain.value=.25;osc.connect(gain).connect(dest);
    track=dest.stream.getAudioTracks()[0];
    const sender=a.addTrack(track,dest.stream);
    const offer=await a.createOffer();
    out.offer=offer.type==="offer"&&offer.sdp.includes("m=audio")&&offer.sdp.includes("m=application");
    await a.setLocalDescription(offer);
    await b.setRemoteDescription(offer);
    const answer=await b.createAnswer();
    await b.setLocalDescription(answer);
    await a.setRemoteDescription(answer);
    await until(()=>ac.includes(null)&&bc.includes(null),"gathering");
    const candidates=[...ac,...bc].filter(Boolean);
    out.masked=candidates.length>=2&&candidates.every(c=>c instanceof RTCIceCandidate&&c.address.endsWith(".local")&&c.type==="host");
    out.sdpMasked=[a,b].every(p=>!p.localDescription.sdp.includes("127.0.0.1")&&p.localDescription.sdp.includes(".local "));
    out.candidates=candidates.length;
    check(out.masked&&out.sdpMasked&&out.offer,"Offer or candidate privacy");
    for(const c of ac)await b.addIceCandidate(c);
    for(const c of bc)await a.addIceCandidate(c);
    await until(()=>remote&&remote.readyState==="open"&&local.readyState==="open","channels");
    out.states=[a.connectionState,b.connectionState,a.signalingState,b.signalingState];
    out.types=local instanceof RTCDataChannel && remote.protocol==="barc-data" &&
      sender instanceof RTCRtpSender && a.localDescription instanceof RTCSessionDescription;
    let text,bytes;
    remote.onmessage=e=>{text=e.data;remote.send(Uint8Array.from({length:8192},(_,i)=>i%241))};
    local.onmessage=e=>{bytes=new Uint8Array(e.data)};
    local.send("Hi, café ⚓");
    await until(()=>bytes,"bytes");
    out.text=text;out.bytes=bytes.length;
    check(text==="Hi, café ⚓"&&bytes.length===8192&&bytes.every((b,i)=>b===i%241),"Data transfer");
    const stats=await a.getStats();
    out.stats=Array.from(stats.values()).some(r=>r.type==="data-channel"&&r.bytesReceived===8192);
    osc.start();
    await until(()=>received,"remote track");
    const stream=received.streams[0];
    check(received.track instanceof MediaStreamTrack && stream.active,"Audio track");
    const rec=new MediaRecorder(stream),parts=[];
    const stopped=new Promise(ok=>rec.onstop=ok);
    rec.ondataavailable=e=>parts.push(e.data);
    rec.start();
    await later(425);rec.stop();await stopped;
    const wav=await new Blob(parts).arrayBuffer();
    const sound=await context.decodeAudioData(wav.slice(0));
    const left=sound.getChannelData(0);
    let first=0,last=0,count=0,peak=0;
    for(let i=2000;i<left.length;i++){
      if(left[i]>0&&left[i-1]<=0){if(!count)first=i;last=i;count++}
      peak=Math.max(peak,Math.abs(left[i]));
    }
    out.hz=48000*(count-1)/(last-first);out.peak=peak;out.frames=left.length;
    check(out.stats&&out.types&&out.states.join()==="connected,connected,stable,stable","State or stats");
    check(left.length>=4800&&peak>.18&&peak<.4&&Math.abs(out.hz-500)<3,"Audio measurement");
    a.removeTrack(sender);
    local.close();await until(()=>remote.readyState==="closed","remote close");
    osc.stop();
    return out;
  }catch(e){return {error:String(e),stack:String(e.stack).slice(0,700),out}}
  finally{track?.stop();a?.close();b?.close();if(context)await context.close()}
})()
