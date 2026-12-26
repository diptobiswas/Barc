(async()=>{
  const out={};
  try {
    const rate=16000,length=4608,period=32;
    const ctx=new OfflineAudioContext(2,length,rate);
    out.interface=ctx instanceof OfflineAudioContext && ctx instanceof BaseAudioContext;
    const oscillator=ctx.createOscillator(),gain=ctx.createGain(),analyser=ctx.createAnalyser();
    oscillator.frequency.value=500;
    analyser.fftSize=1024;analyser.smoothingTimeConstant=0;
    oscillator.connect(gain).connect(analyser).connect(ctx.destination);
    gain.gain.setValueAtTime(.5,0).linearRampToValueAtTime(.25,.125).setValueAtTime(.25,.125);
    let ended=0,complete=0;
    oscillator.onended=()=>ended++;
    ctx.addEventListener("complete",e=>{if(e.renderedBuffer.length===length)complete++});
    oscillator.start();
    const rendering=ctx.startRendering();
    const rendered=await rendering;
    await Promise.resolve();
    const spectrum=new Float32Array(analyser.frequencyBinCount);
    analyser.getFloatFrequencyData(spectrum);
    const a=rendered.getChannelData(0),b=rendered.getChannelData(1);
    let max=0;
    for(let i=0;i<a.length;i++) {
      if(a[i]!==b[i]) throw Error("Channel mismatch");
      const value=Math.sin(i*2*Math.PI/period)*(.5-.25*Math.min(i/2000,1));
      max=Math.max(max,Math.abs(value-a[i]));
    }
    out.events=[ended,complete];out.errorMax=max;
    out.peakBin=spectrum.indexOf(Math.max(...spectrum));
    out.dimensions=[rendered.length,rendered.sampleRate,rendered.numberOfChannels];
    out.closed=ctx.state==="closed";
    if(!out.interface||max>0.00001||out.peakBin!==32||!out.closed||complete!==1||ended!==0)
      throw Error("Offline check "+JSON.stringify(out));
    return out;
  } catch(e){return {error:String(e),stack:String(e.stack).slice(0,700),out}}
})()
