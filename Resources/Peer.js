// WebRTC lives in the initiating document. Only fixed operations and
// bounded messages cross the native bridge to the peer service.
((kernel,post,incomingAudio)=>{
  "use strict";
  let nonce=0;
  const peers=new Map(),only={};
  const problem=(kind,what)=>new DOMException(what,kind);
  const bad=(kind,what)=>{throw problem(kind,what)};
  const detail=(name,o={})=>{
    const event=new Event(name);
    for(const [k,v] of Object.entries(o))Object.defineProperty(event,k,{value:v});
    return event;
  };
  function fire(obj,event){
    if(typeof event==="string")event=new Event(event);
    obj.dispatchEvent(event);
    const f=obj["on"+event.type];
    if(typeof f==="function")try{f.call(obj,event)}catch(e){console.error(e)}
  }
  function transmit(obj){
    const line=JSON.stringify({...obj,op:"peer"});
    if(line.length>65000)bad("OperationError","Oversized peer message");
    post(line);
  }
  class RTCSessionDescription {
    constructor(init={}){
      if(!["offer","answer","pranswer","rollback"].includes(init.type))throw new TypeError("Invalid SDP type");
      this.type=init.type;this.sdp=String(init.sdp||"");
    }
    toJSON(){return {type:this.type,sdp:this.sdp}}
  }
  class RTCIceCandidate {
    constructor(init={}){
      this.candidate=String(init.candidate||"");
      this.sdpMid=init.sdpMid??null;this.sdpMLineIndex=init.sdpMLineIndex??null;
      if(this.sdpMid===null&&this.sdpMLineIndex===null)throw new TypeError("Expected sdpMid or sdpMLineIndex");
      const parts=this.candidate.trim().split(/\s+/);
      const ok=parts.length>=8&&parts[6]==="typ";
      this.foundation=ok?parts[0].replace(/^candidate:/,""):null;
      this.component=ok?(parts[1]==="1"?"rtp":"rtcp"):null;
      this.protocol=ok?parts[2].toLowerCase():null;
      this.priority=ok?Number(parts[3]):null;
      this.address=ok?parts[4]:null;this.port=ok?Number(parts[5]):null;
      this.type=ok?parts[7]:null;
      const field=name=>parts.includes(name)?parts[parts.indexOf(name)+1]:null;
      this.usernameFragment=init.usernameFragment??field("ufrag");
      this.relatedAddress=field("raddr");this.relatedPort=Number(field("rport"))||null;
      this.tcpType=field("tcptype");
    }
    toJSON(){
      const {candidate,sdpMid,sdpMLineIndex,usernameFragment}=this;
      return {candidate,sdpMid,sdpMLineIndex,usernameFragment};
    }
  }
  class RTCPeerConnectionIceEvent extends Event {
    constructor(type,opts={}){super(type,opts);this.candidate=opts.candidate??null}
  }
  class RTCDataChannelEvent extends Event {
    constructor(type,opts){super(type,opts);this.channel=opts.channel}
  }
  class RTCTrackEvent extends Event {
    constructor(type,opts){super(type,opts);Object.assign(this,opts)}
  }
  class RTCStatsReport extends Map {}
  class RTCDataChannel extends EventTarget {
    constructor(key,pc,handle,label,o={}){
      super();if(key!==only)throw new TypeError("Illegal constructor");
      this._pc=pc;this._handle=handle;
      this.label=String(label);this.id=o.id??null;
      this.protocol=String(o.protocol??"");this.ordered=o.ordered??true;
      this.negotiated=!!o.negotiated;this.readyState="connecting";
      this.maxPacketLifeTime=o.maxPacketLifeTime??null;
      this.maxRetransmits=o.maxRetransmits??null;
      this.binaryType="arraybuffer";this.bufferedAmount=0;this.bufferedAmountLowThreshold=0;
      this._tail=Promise.resolve();
      this.onmessage=null;this.onopen=null;this.onclose=null;this.onerror=null;
      pc._channels.set(handle,this);
    }
    send(value){
      if(this.readyState!=="open")bad("InvalidStateError","Channel is not open");
      const text=typeof value==="string",blob=value instanceof Blob;
      let bytes;
      if(text)bytes=new TextEncoder().encode(value);
      else if(value instanceof ArrayBuffer)bytes=new Uint8Array(value.slice(0));
      else if(ArrayBuffer.isView(value))bytes=new Uint8Array(value.buffer,value.byteOffset,value.byteLength).slice();
      else if(!blob)throw new TypeError("Expected text, buffer or Blob");
      const size=blob?value.size:bytes.length;
      if(size>32768)throw new TypeError("Maximum message size is 32768 bytes");
      if(this.bufferedAmount+size>1048576)bad("OperationError","Send queue is full");
      this.bufferedAmount+=size;
      this._tail=this._tail.then(async()=>{
        try{
          if(blob)bytes=new Uint8Array(await value.arrayBuffer());
          await this._pc._call("send",{handle:this._handle,text,data:bytes.toBase64()});
        }catch(e){if(this.readyState==="open")fire(this,"error")}
        const before=this.bufferedAmount;
        this.bufferedAmount-=size;
        if(before>this.bufferedAmountLowThreshold&&this.bufferedAmount<=this.bufferedAmountLowThreshold)
          fire(this,"bufferedamountlow");
      });
    }
    close(){
      if(["closed","closing"].includes(this.readyState))return;
      this.readyState="closing";fire(this,"closing");
      this._tail.then(()=>this._pc._call("closeChannel",{handle:this._handle})).catch(()=>this._end());
    }
    _end(){
      if(this.readyState==="closed")return;
      this.readyState="closed";this._pc._channels.delete(this._handle);fire(this,"close");
    }
    _receive(op,v){
      if(op==="channelopen"&&this.readyState==="connecting"){
        this.id=v.id;this.readyState="open";fire(this,"open");
      }else if(op==="channelclose")this._end();
      else if(op==="channelerror")fire(this,"error");
      else if(op==="message"&&this.readyState!=="closed"){
        const b=Uint8Array.fromBase64(v.data??"");
        const data=v.text?new TextDecoder().decode(b):this.binaryType==="blob"?new Blob([b]):b.buffer;
        fire(this,new MessageEvent("message",{data}));
      }
    }
  }

  const codecs=kind=>kind==="audio"?[{mimeType:"audio/opus",clockRate:48000,channels:2,sdpFmtpLine:"minptime=10;useinbandfec=1"}]:[];
  class RTCRtpSender {
    constructor(key,pc,track=null){
      if(key!==only)throw new TypeError("Illegal constructor");
      this._pc=pc;this.track=track;this.transport=null;
    }
    getStats(){return this._pc.getStats()}
    static getCapabilities(kind){return {codecs:codecs(kind),headerExtensions:[]}}
    getParameters(){return {encodings:[{active:true}],codecs:codecs("audio"),headerExtensions:[],rtcp:{}}}
    _listen(track){
      this._stop();
      this.track=track;
      if(!track)return;
      const rate=track.getSettings().sampleRate;
      let offset=0;
      this._listener=data=>{
        if(!data||this._pc.connectionState!=="connected")return;
        const frames=data[0].length,step=rate/48000;
        const n=Math.ceil((frames-offset)/step);
        if(n<1||n>8192)return;
        const empty=new Float32Array(0);
        const convert=a=>step===1?a:new Float32Array(kernel(3,a,Float32Array.of(1),empty,n,offset,step,0,frames,0)).subarray(0,n);
        const left=convert(data[0]),right=data[1]?convert(data[1]):left;
        const pcm=new Uint8Array(kernel(7,left,right,empty,n));
        transmit({id:this._pc._id,action:"samples",handle:this._handle,data:pcm.toBase64()});
        offset+=n*step-frames;
      };
      track._listeners.add(this._listener);track._source.context._wake();
    }
    _stop(){
      if(this.track&&this._listener)this.track._listeners.delete(this._listener);
      this._listener=null;this.track=null;
    }
    async replaceTrack(track){
      if(this._pc._closed||!this._handle)bad("InvalidStateError","Inactive sender");
      if(track&&(!(track instanceof MediaStreamTrack)||track.kind!=="audio"))throw new TypeError("Expected audio");
      this._listen(track);
    }
  }
  class RTCRtpReceiver {
    constructor(key,pc){
      if(key!==only)throw new TypeError("Illegal constructor");
      this._pc=pc;this.track=null;this.transport=null;
    }
    getStats(){return this._pc.getStats()}
    static getCapabilities(kind){return RTCRtpSender.getCapabilities(kind)}
    getParameters(){return {codecs:codecs("audio"),headerExtensions:[],rtcp:{}}}
  }
  class RTCRtpTransceiver {
    constructor(key,pc,kind,direction){
      if(key!==only)throw new TypeError("Illegal constructor");
      this._pc=pc;this._kind=kind;this.direction=direction;
      this.sender=new RTCRtpSender(key,pc);this.receiver=new RTCRtpReceiver(key,pc);
      this.mid=null;this.currentDirection=null;
    }
  }
  function configuration(c) {
    const iceServers=(c.iceServers||[]).map(s=>{
      const urls=Array.isArray(s.urls)?s.urls.map(String):[String(s.urls)];
      if(!urls.length||urls.some(u=>!/^(stun|stuns|turn|turns):[^\s]+$/i.test(u)))bad("SyntaxError","Invalid ICE server");
      return {urls,username:String(s.username||""),credential:String(s.credential||"")};
    });
    return {iceServers,iceTransportPolicy:c.iceTransportPolicy==="relay"?"relay":"all",
      bundlePolicy:"balanced",rtcpMuxPolicy:"require",iceCandidatePoolSize:0};
  }
  class RTCPeerConnection extends EventTarget {
    constructor(config={}){
      super();
      if(peers.size>=8)bad("OperationError","Peer connection limit");
      this._id=++nonce;this._config=configuration(config);
      this._pending=new Map();this._channels=new Map();this._transceivers=[];this._tracks=new Map();
      this._remoteStreams=new Map();this._candidates=[];this._closed=false;
      this.connectionState="new";this.signalingState="stable";
      this.iceConnectionState="new";this.iceGatheringState="new";
      this.localDescription=this.remoteDescription=this.currentLocalDescription=this.currentRemoteDescription=null;
      this.pendingLocalDescription=this.pendingRemoteDescription=this.canTrickleIceCandidates=null;
      peers.set(this._id,this);
      this._open=this._call("open",this._config);
      this._open.catch(()=>{this._transition("connectionState","failed")});
      this._tail=this._open;
    }
    getConfiguration(){return JSON.parse(JSON.stringify(this._config))}
    _ok(){if(this._closed)bad("InvalidStateError","Connection closed")}
    _call(action,o={}) {
      if(this._closed)return Promise.reject(problem("InvalidStateError","Connection closed"));
      const seq=++nonce;
      return new Promise((resolve,reject)=>{
        if(this._pending.size>=128)bad("OperationError","Too many pending operations");
        const timer=setTimeout(()=>{
          this._pending.delete(seq);reject(problem("OperationError","Peer operation timed out"));
        },15000);
        this._pending.set(seq,{resolve,reject,timer});
        try{transmit({...o,action,seq,id:this._id})}
        catch(e){clearTimeout(timer);this._pending.delete(seq);reject(e)}
      });
    }
    _ordered(action,o={}){
      const result=this._tail.then(()=>this._open).then(()=>this._call(action,o));
      this._tail=result.catch(()=>{});
      return result;
    }
    _transition(key,next){
      if(this._closed||this[key]===next)return;
      this[key]=next;
      fire(this,key.toLowerCase()+"change");
    }
    _align(entries){
      for(const [i,e] of entries.entries()){
        let t=this._transceivers[i];
        if(!t){t=new RTCRtpTransceiver(only,this,e.kind,e.direction);this._transceivers.push(t)}
        t.mid=e.mid||null;
        if(this.signalingState==="stable"&&e.mid)t.currentDirection=e.direction;
      }
    }
    async createOffer(opts={}){
      const iceRestart=!!opts.iceRestart||!!this._restart;
      this._restart=false;
      if(opts.offerToReceiveAudio&&!this._transceivers.some(t=>t._kind==="audio"))
        this.addTransceiver("audio",{direction:"recvonly"});
      return await this._ordered("offer",{iceRestart});
    }
    async createAnswer(){return await this._ordered("answer")}
    async setLocalDescription(value){
      this._ok();
      if(!value?.type)value=this.signalingState==="have-remote-offer"?await this.createAnswer():await this.createOffer();
      const desc=new RTCSessionDescription(value);
      this._waitingLocal=true;
      try{
        const r=await this._ordered("local",{description:desc.toJSON()});
        this.localDescription=desc;
        this._apply(desc,true,r);
      }finally{this._waitingLocal=false}
      for(const c of this._candidates.splice(0))this._candidate(c);
    }
    async setRemoteDescription(value){
      const desc=new RTCSessionDescription(value);
      const r=await this._ordered("remote",{description:desc.toJSON()});
      this.remoteDescription=desc;
      this.canTrickleIceCandidates=/a=ice-options:[^\r\n]*trickle/.test(desc.sdp);
      this._apply(desc,false,r);
    }
    _apply(desc,local,r){
      if(r.state==="stable"){
        this.currentLocalDescription=this.localDescription;
        this.currentRemoteDescription=this.remoteDescription;
        this.pendingLocalDescription=this.pendingRemoteDescription=null;
      }else if(local)this.pendingLocalDescription=desc;
      else this.pendingRemoteDescription=desc;
      this._transition("signalingState",r.state);
      this._align(r.transceivers);
    }
    _candidate(value){
      if(!this.localDescription||this._waitingLocal){this._candidates.push(value);return}
      const candidate=value?new RTCIceCandidate(value):null;
      const sdp=this.localDescription.sdp;
      const line=candidate?"a="+candidate.candidate:"a=end-of-candidates";
      const index=candidate?.sdpMLineIndex??0;
      if(!sdp.includes(line)){
        const blocks=sdp.split("\r\nm=");
        if(blocks[index+1])blocks[index+1]=blocks[index+1].trimEnd()+"\r\n"+line+(index+2===blocks.length?"\r\n":"");
        this.localDescription.sdp=blocks.join("\r\nm=");
      }
      fire(this,new RTCPeerConnectionIceEvent("icecandidate",{candidate}));
    }
    async addIceCandidate(c){
      const candidate=c?.candidate?new RTCIceCandidate(c).toJSON():{candidate:""};
      await this._ordered("candidate",{candidate});
    }
    restartIce(){this._ok();this._restart=true;fire(this,"negotiationneeded")}
    createDataChannel(label,opts={}){
      this._ok();
      if(opts.maxPacketLifeTime!=null&&opts.maxRetransmits!=null)throw new TypeError("Choose one limit");
      if(opts.negotiated&&opts.id==null)throw new TypeError("Missing channel ID");
      if(opts.id!=null&&(!Number.isInteger(opts.id)||opts.id<0||opts.id>=65535))throw new TypeError("Invalid channel ID");
      const handle=++nonce;
      const channel=new RTCDataChannel(only,this,handle,label,opts);
      const {ordered,maxPacketLifeTime,maxRetransmits,protocol,negotiated,id}=channel;
      this._ordered("channel",{handle,label:channel.label,options:{ordered,maxPacketLifeTime,maxRetransmits,protocol,negotiated,id}})
        .catch(()=>{fire(channel,"error");channel._end()});
      return channel;
    }
    addTransceiver(source,opts={}){
      this._ok();
      const kind=typeof source==="string"?source:source?.kind;
      const direction=opts.direction??"sendrecv";
      if(!["audio","video"].includes(kind)||!["sendrecv","recvonly","sendonly","inactive"].includes(direction))
        throw new TypeError("Invalid transceiver");
      if(typeof source!=="string"){
        const sender=this.addTrack(source,...(opts.streams||[]));
        return this._transceivers.find(t=>t.sender===sender);
      }
      const t=new RTCRtpTransceiver(only,this,kind,direction);
      this._transceivers.push(t);
      this._ordered("transceiver",{kind,direction}).then(rows=>this._align(rows)).catch(()=>fire(this,"icecandidateerror"));
      return t;
    }
    getTransceivers(){return this._transceivers.slice()}
    getSenders(){return this._transceivers.map(t=>t.sender)}
    getReceivers(){return this._transceivers.map(t=>t.receiver)}
    addTrack(track,...streams){
      this._ok();
      if(!(track instanceof MediaStreamTrack)||track.kind!=="audio")bad("NotSupportedError","Expected an audio track");
      if(this.getSenders().some(s=>s.track===track))bad("InvalidAccessError","Duplicate track");
      const t=new RTCRtpTransceiver(only,this,"audio","sendrecv");
      this._transceivers.push(t);
      const handle=t.sender._handle=++nonce;
      t.sender.track=track;
      this._ordered("track",{handle,track:track.id,stream:streams[0]?.id||"barc-"+handle}).then(()=>{
        if(t.sender.track===track)t.sender._listen(track);
      }).catch(()=>{t.sender._stop();fire(this,"icecandidateerror")});
      return t.sender;
    }
    removeTrack(sender){
      this._ok();
      if(!this.getSenders().includes(sender))bad("InvalidAccessError","Unknown sender");
      if(!sender._handle)return;
      this._ordered("removeTrack",{handle:sender._handle}).catch(()=>fire(this,"icecandidateerror"));
      sender._stop();sender._handle=0;
    }
    async getStats(){
      const rows=await this._call("stats");
      const out=new RTCStatsReport();
      for(const r of rows)out.set(r.id,r);
      return out;
    }
    _receive({seq,event,value:v,error}){
      if(this._closed)return;
      if(seq){
        const task=this._pending.get(seq);
        if(!task)return;
        this._pending.delete(seq);clearTimeout(task.timer);
        if(error)task.reject(problem(error,"Peer operation failed"));
        else task.resolve(v);
        return;
      }
      switch(event){
        case "negotiation":fire(this,"negotiationneeded");break;
        case "candidate":this._candidate(v);break;
        case "gathering":this._transition("iceGatheringState",v);break;
        case "ice":this._transition("iceConnectionState",v);break;
        case "connection":this._transition("connectionState",v);break;
        case "channel":{
          const ch=new RTCDataChannel(only,this,v.handle,v.label,v);
          fire(this,new RTCDataChannelEvent("datachannel",{channel:ch}));
          break;
        }
        case "message":case "channelopen":case "channelclose":case "channelerror":
          this._channels.get(v.handle)?._receive(event,v);break;
        case "track":{
          const audio=incomingAudio(v.track);
          this._tracks.set(v.handle,audio);
          const t=this._transceivers.find(t=>t._kind===v.kind&&!t.receiver.track)||
                  new RTCRtpTransceiver(only,this,v.kind,"recvonly");
          if(!this._transceivers.includes(t))this._transceivers.push(t);
          t.receiver.track=audio.track;
          let stream=this._remoteStreams.get(v.stream);
          if(!stream){
            stream=new MediaStream();stream.id=v.stream;this._remoteStreams.set(v.stream,stream);
          }
          stream.addTrack(audio.track);
          fire(this,new RTCTrackEvent("track",{track:audio.track,receiver:t.receiver,streams:[stream],transceiver:t}));
          break;
        }
        case "samples":this._tracks.get(v.handle)?.write(Uint8Array.fromBase64(v.data));break;
        case "ended":this._tracks.get(v.handle)?.end();this._tracks.delete(v.handle);break;
        case "lost":
          this._transition("connectionState","failed");
          this.close();break;
      }
    }
    close(){
      if(this._closed)return;
      this._closed=true;
      this.connectionState=this.signalingState=this.iceConnectionState="closed";
      peers.delete(this._id);
      for(const job of this._pending.values()){
        clearTimeout(job.timer);job.reject(problem("InvalidStateError","Connection closed"));
      }
      this._pending.clear();
      for(const sender of this.getSenders())sender._stop();
      for(const ch of this._channels.values())ch._end();
      for(const track of this._tracks.values())track.end();
      this._remoteStreams.clear();this._tracks.clear();
      transmit({id:this._id,action:"close"});
    }
  }
  Object.defineProperty(window,"__barcPeerEvent",{value:m=>peers.get(m.id)?._receive(m)});
  addEventListener("pagehide",()=>{for(const pc of Array.from(peers.values()))pc.close()});
  const api={RTCPeerConnection,RTCIceCandidate,RTCSessionDescription,RTCDataChannel,
    RTCPeerConnectionIceEvent,RTCDataChannelEvent,RTCRtpTransceiver,RTCRtpSender,
    RTCRtpReceiver,RTCStatsReport,RTCTrackEvent};
  for (const [name,ctor] of Object.entries(api))
    Object.defineProperty(ctor.prototype,Symbol.toStringTag,{value:name});
  return api;
})
