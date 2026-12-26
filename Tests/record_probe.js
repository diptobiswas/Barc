(async()=>{
  const out={};
  try{
    const ctx=new AudioContext({sampleRate:16000});
    const target=ctx.createMediaStreamDestination();
    const track=target.stream.getAudioTracks()[0];
    out.types=MediaRecorder.isTypeSupported("audio/wav")&&!MediaRecorder.isTypeSupported("video/webm");
    out.active=target.stream.active&&track.kind==="audio";
    const osc=ctx.createOscillator(),gain=ctx.createGain();
    osc.frequency.value=500;gain.gain.value=.25;
    osc.connect(gain).connect(target);
    const rec=new MediaRecorder(target.stream,{mimeType:"audio/wav"});
    const events=[];
    let chunk;
    const done=new Promise(resolve=>rec.onstop=()=>{events.push("stop");resolve()});
    rec.addEventListener("dataavailable",e=>{events.push("data");chunk=e.data});
    for(const type of ["start","pause","resume"])rec.addEventListener(type,()=>events.push(type));
    rec.start();osc.start();
    await new Promise(r=>setTimeout(r,140));
    rec.pause();
    await new Promise(r=>setTimeout(r,60));rec.resume();
    await new Promise(r=>setTimeout(r,70));
    rec.stop();await done;
    const firstBytes=await chunk.arrayBuffer();
    out.events=events.slice();
    // A second capture uses both periodic delivery and requestData().
    const parts=[],stamps=[];
    const saved=new Promise(resolve=>rec.onstop=resolve);
    rec.ondataavailable=e=>{parts.push(e.data);stamps.push(e.timecode)};
    rec.start(50);
    await new Promise(r=>setTimeout(r,165));
    rec.requestData();track.stop();
    await saved;
    osc.stop();
    const joined=await new Blob(parts,{type:rec.mimeType}).arrayBuffer();
    const sliced=await ctx.decodeAudioData(joined.slice(0));
    if(parts.length<3||stamps[0]!==0||stamps.some((x,i)=>i&&x<stamps[i-1])||
       sliced.length*4+44!==joined.byteLength)throw Error("Invalid recording slices "+[parts.length,sliced.length,joined.byteLength]);
    out.slices=parts.length;out.joinedFrames=sliced.length;
    out.joined=new Uint8Array(joined).toBase64();
    const bytes=firstBytes;
    out.bytes=bytes.byteLength;
    const data=await ctx.decodeAudioData(bytes.slice(0));
    out.frames=data.length;out.rate=data.sampleRate;
    out.peak=Math.max(...data.getChannelData(0).subarray(0,1024));
    await ctx.close();
    if(rec.state!=="inactive"||target.stream.active||data.length<512||Math.abs(out.peak-.25)>.001||
        !out.active||!out.types||out.events.join()!=="start,pause,resume,data,stop")throw Error("Record check");
    out.base64=new Uint8Array(bytes).toBase64();
    return out;
  }catch(e){return {error:String(e),stack:String(e.stack).slice(0,700),out}}
})()
