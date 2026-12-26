(async()=>{
  const out={};
  try{
    const offline=new OfflineAudioContext({numberOfChannels:2,length:4096,sampleRate:8000});
    const input=offline.createBuffer(1,8,8000);
    input.copyToChannel(Float32Array.of(0,.25,.5,.75,0,-.25,-.5,-.75),0);
    const src=offline.createBufferSource();src.buffer=input;src.loop=true;
    const pan=offline.createStereoPanner();pan.pan.value=-1;
    const filter=offline.createBiquadFilter();filter.type="peaking";filter.frequency.value=500;filter.gain.value=0;
    const mag=new Float32Array(3),phase=new Float32Array(3);
    filter.getFrequencyResponse(Float32Array.of(125,500,2200),mag,phase);
    out.response=Array.from(mag);
    const d=offline.createDelay();d.delayTime.value=1/8000;
    src.connect(pan).connect(filter).connect(d).connect(offline.destination);
    src.start();src.stop(.25);
    let ended=false;src.addEventListener("ended",()=>{ended=true});
    const pause=offline.suspend(0.125);
    const result=offline.startRendering();
    await pause;
    out.suspended=offline.state==="suspended";
    await offline.resume();
    const value=await result;
    const left=value.getChannelData(0),right=value.getChannelData(1);
    let mismatch=0;
    for(let i=0;i<4096;i++){
      const want=i&&i<=2000?input.getChannelData(0)[(i-1)%8]:0;
      if(Math.abs(left[i]-want)>1e-5||Math.abs(right[i])>1e-5)mismatch++;
    }
    out.mismatch=mismatch;out.ended=ended;
    const ctx=new AudioContext({sampleRate:16000});
    const gain=ctx.createGain();
    try{src.connect(gain)}catch(e){out.cross=e.name}
    await ctx.suspend();out.before=ctx.state;
    await ctx.resume();out.after=ctx.state;
    await ctx.close();out.closed=ctx.state;
    if(!ended || mismatch || out.cross!=="InvalidAccessError" || !out.suspended ||
      out.before!=="suspended" || out.after!=="running" || out.closed!=="closed" || out.response.some(x=>Math.abs(x-1)>1e-5))throw Error("Graph check");
    return out;
  }catch(e){return {error:String(e),stack:String(e.stack).slice(0,700),out}}
})()
