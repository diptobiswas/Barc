// Keep the DSP module cold until a page constructs or inspects an interface.
;(() => {
  if (typeof __barcNative!=="function" || typeof __barcAudio!=="function" ||
      typeof globalThis.AudioContext==="function") return;
  const dsp=__barcAudio,post=__barcNative;
  const names=("BaseAudioContext AudioContext OfflineAudioContext AudioBuffer AudioParam "+
    "AudioNode AudioDestinationNode AudioScheduledSourceNode OscillatorNode AudioBufferSourceNode "+
    "GainNode ConstantSourceNode AnalyserNode WaveShaperNode StereoPannerNode BiquadFilterNode "+
    "ChannelSplitterNode ChannelMergerNode MediaStreamAudioDestinationNode MediaStreamAudioSourceNode "+
    "MediaStream MediaStreamTrack MediaRecorder BlobEvent PeriodicWave DelayNode "+
    "RTCPeerConnection RTCIceCandidate RTCSessionDescription RTCDataChannel RTCStatsReport "+
    "RTCPeerConnectionIceEvent RTCDataChannelEvent RTCRtpTransceiver RTCRtpSender RTCRtpReceiver RTCTrackEvent").split(" ");
  let kit,rtc;
  function resolve(name) {
    if(name.startsWith("RTC")){
      if(!rtc)rtc=dsp(-2)(dsp,post,id=>resolve("_incomingAudio")(id));
      return rtc[name];
    }
    if (!kit) kit=dsp(-1)(dsp,post);
    return kit[name];
  }
  function create(name){
    const placeholder=function(){};
    Object.defineProperty(placeholder,"name",{value:name});
    const ctor=new Proxy(placeholder,{
      construct(_,args,target){const actual=resolve(name);return Reflect.construct(actual,args,target===ctor?actual:target)},
      apply(_,self,args){return Reflect.apply(resolve(name),self,args)},
      get(_,key){if(key==="name")return name;return Reflect.get(resolve(name),key)}
    });
    return ctor;
  }
  for(const name of names) {
    if (name in globalThis&&name!=="MediaStream"&&name!=="MediaStreamTrack")continue;
    const put=value=>Object.defineProperty(globalThis,name,{value,writable:true,configurable:true});
    Object.defineProperty(globalThis,name,{configurable:true,set:put,get(){
      const ctor=create(name);put(ctor);return ctor;
    }});
  }
})();
