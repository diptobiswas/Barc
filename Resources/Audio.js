// The audio graph and Web IDL-facing objects live in the originating realm.
// The factory is parsed lazily by Blood. DSP is performed on native spans,
// with no JS callback or alias of a view retained after a block completes.
((kernel, post) => {
  "use strict";
  const no = new Float32Array(0), blockSize=2048, maximum=8192;
  const bad=(name,reason)=>{throw new DOMException(reason,name)};
  const number=x=>{x=Number(x);if(!Number.isFinite(x))throw new TypeError("Expected a finite number");return x};
  const integer=(v,min,max,kind="NotSupportedError")=>{
    v=Math.trunc(number(v));
    if (v<min||v>max) bad(kind,"Value out of range");
    return v;
  };
  const time=t=>{t=number(t);if (t<0)throw new RangeError("Negative time");return t};
  const clamp=(x,m,M)=>Math.max(m,Math.min(M,x));
  const signal=(op,a,b,c,n,...fields)=>new Float32Array(kernel(op,a??no,b??no,c??no,n,...fields));
  const scalar=value=>Float32Array.of(value);
  const scale=(a,b,n)=>signal(2,a,b,null,n);
  const sum=(a,b,n)=>signal(0,a,b,null,n);
  const silence=n=>new Float32Array(n);
  const zeros=(count,n)=>Array.from({length:count},()=>silence(n));
  const zero=scalar(0),one=scalar(1);
  const active=new Set(),pendingDecode=new Map();
  let nextID=0;
  function fire(node,type,event) {
    const e=event||new Event(type);
    node.dispatchEvent(e);
    const fn=node["on"+type];
    if(typeof fn==="function"){try{fn.call(node,e)}catch(ex){console.error(ex)}}
  }
  function send(type,id,fields={}){post(JSON.stringify({op:"audio",event:type,id,...fields}))}
  function tag(obj,cls){Object.defineProperty(obj,Symbol.toStringTag,{value:cls})}

  class AudioBuffer {
    constructor(options) {
      const o=options||{},count=integer(o.numberOfChannels??1,1,32);
      this._rate=integer(o.sampleRate,8000,192000);
      this._length=integer(o.length,1,Math.floor(16777216/count));
      this._data=zeros(count,this._length);
    }
    get sampleRate(){return this._rate}
    get numberOfChannels(){return this._data.length}
    get length(){return this._length}
    get duration(){return this._length/this._rate}
    getChannelData(index){return this._data[integer(index,0,this.numberOfChannels-1,"IndexSizeError")]}
    copyFromChannel(dst,index,start=0){
      if (!(dst instanceof Float32Array)) throw new TypeError("Expected Float32Array");
      const source=this.getChannelData(index);
      start=integer(start,0,0xffffffff,"IndexSizeError");
      if(start<this.length)dst.set(source.subarray(start,start+dst.length));
    }
    copyToChannel(src,index,start=0){
      if (!(src instanceof Float32Array)) throw new TypeError("Expected Float32Array");
      const dst=this.getChannelData(index);
      start=integer(start,0,0xffffffff,"IndexSizeError");
      if(start<this.length)dst.set(src.subarray(0,this.length-start),start);
    }
  }

  function validContext(ctx){if(!(ctx instanceof BaseAudioContext))throw new TypeError("Expected a BaseAudioContext")}
  const only={};
  class AudioParam {
    constructor(key,ctx,value,lo=-3.40282346e38,hi=3.40282346e38,rate="a-rate") {
      if(key!==only)throw new TypeError("Illegal constructor");
      this._ctx=ctx;this.defaultValue=value;this.minValue=lo;this.maxValue=hi;
      this.automationRate=rate;this._base=Math.fround(value);this._events=[];this._inputs=[];
    }
    set value(v){this._base=clamp(Math.fround(number(v)),this.minValue,this.maxValue)}
    get value(){return this._events.length?this._at(this._ctx.currentTime):this._base}
    _insert(mode,v,t,duration=0,curve=null) {
      if(this._events.length>=8192)bad("NotSupportedError","Too many automation events");
      const event={mode,v:clamp(number(v),this.minValue,this.maxValue),t:time(t),duration,curve};
      if((mode===1||mode===2)&&!this._events.length)
        this._events.push({mode:0,v:this._base,t:Math.min(event.t,this._ctx.currentTime)});
      this._events=this._events.filter(e=>e.t!==event.t||e.mode!==mode);
      this._events.push(event);this._events.sort((a,b)=>a.t-b.t);return this;
    }
    setValueAtTime(v,t){return this._insert(0,v,t)}
    linearRampToValueAtTime(v,t){return this._insert(1,v,t)}
    exponentialRampToValueAtTime(v,t){
      if(number(v)===0)throw new RangeError("A ramp cannot end at zero");
      return this._insert(2,v,t);
    }
    setTargetAtTime(v,t,constant){
      const tau=time(constant);return tau===0?this.setValueAtTime(v,t):this._insert(3,v,t,tau);
    }
    setValueCurveAtTime(values,t,duration){
      const c=Float32Array.from(values,number);
      if(c.length<2)bad("InvalidStateError","At least two values are required");
      if(time(duration)===0)throw new RangeError("Zero duration");
      return this._insert(4,c[c.length-1],t,duration,c);
    }
    cancelScheduledValues(t){t=time(t);this._events=this._events.filter(e=>e.t<t);return this}
    cancelAndHoldAtTime(t){
      const v=this._at(time(t)),next=this._events.find(e=>e.t>=t);
      this.cancelScheduledValues(t);
      return this._insert(next && [1,2].includes(next.mode)?next.mode:0,v,t);
    }
    _at(t){
      let value=this._base,from=0,target=null;
      for(const e of this._events) {
        if(e.t>t) {
          if ((e.mode===1||e.mode===2)&&e.t>from) {
            const f=clamp((t-from)/(e.t-from),0,1);
            return e.mode===2&&value*e.v>0?value*Math.pow(e.v/value,f):value+(e.v-value)*f;
          }
          break;
        }
        if(target)value=target.v+(value-target.v)*Math.exp((target.t-e.t)/target.duration);
        from=e.t;
        if(e.mode===3){target=e;continue}
        target=null;
        if(e.mode===4){
          if(t<from+e.duration) {
            const i=(t-from)/e.duration*(e.curve.length-1),j=Math.floor(i);
            return e.curve[j]+(i-j)*(e.curve[Math.min(j+1,e.curve.length-1)]-e.curve[j]);
          }
          from+=e.duration;
        }
        value=e.v;
      }
      return target ? target.v+(value-target.v)*Math.exp((target.t-t)/target.duration) : value;
    }
    _block(q,start=0,n=q.n) {
      const rate=this._ctx.sampleRate,begin=(q.index+start)/rate,end=begin+n/rate;
      let a;
      if(!this._events.length||this.automationRate==="k-rate")a=scalar(this._events.length?this._at(begin):this._base);
      else {
        const list=this._events,prev=list.filter(e=>e.t<=begin).pop(),next=list.find(e=>e.t>begin);
        if(prev && (!next || next.t>=end) && (prev.mode!==4 || prev.t+prev.duration<=begin)) {
          const offset=(begin-prev.t)*rate;
          if(next&&(next.mode===1||next.mode===2)&&prev.mode!==4)
            a=signal(10,null,null,null,n,prev.v,next.v,(next.t-prev.t)*rate,offset,next.mode-1);
          else if(prev.mode===3)
            a=signal(10,null,null,null,n,this._at(prev.t),prev.v,prev.duration*rate,offset,2);
          else a=scalar(this._at(begin));
        } else {
          a=silence(n);
          for(let i=0;i<n;i++)a[i]=this._at(begin+i/rate);
        }
      }
      for(const edge of this._inputs) {
        const z=channels(edge.node._pull(q)[edge.out]||[],1,q.n)[0];
        a=sum(a,z.subarray(start,start+n),n);
      }
      return a;
    }
  }
  function parameter(node,name,initial,opts,lo,hi,rate) {
    const p=new AudioParam(only,node.context,initial,lo,hi,rate);
    if(opts && opts[name]!==undefined)p.value=opts[name];
    Object.defineProperty(node,name,{value:p,enumerable:true});
  }

  function channels(list,count,n,discrete=false) {
    if(!list.length)return zeros(count,n);
    if(!discrete && count===1 && list.length>=2)return [scale(sum(list[0],list[1],n),scalar(0.5),n)];
    if(!discrete && count===2 && list.length===1)return [list[0],list[0]];
    return Array.from({length:count},(_,i)=>list[i]||silence(n));
  }
  class AudioNode extends EventTarget {
    constructor(ctx,inputs,outputs,opts={}) {
      super();validContext(ctx);
      if(new.target===AudioNode)throw new TypeError("Illegal constructor");
      this.context=ctx;this.numberOfInputs=inputs;this.numberOfOutputs=outputs;
      this._incoming=[];this._outgoing=[];
      this.channelCount=integer(opts.channelCount??2,1,32);
      this.channelCountMode=opts.channelCountMode||"max";
      this.channelInterpretation=opts.channelInterpretation||"speakers";
    }
    connect(target,output=0,input=0) {
      const isParam=target instanceof AudioParam;
      if(!isParam && !(target instanceof AudioNode))throw new TypeError("Invalid destination");
      if ((isParam?target._ctx:target.context)!==this.context)bad("InvalidAccessError","Contexts must match");
      const out=integer(output,0,this.numberOfOutputs-1,"IndexSizeError");
      const slot=integer(input,0,isParam?0:target.numberOfInputs-1,"IndexSizeError");
      const inlet=isParam?target._inputs:target._incoming;
      if(!inlet.some(e=>e.node===this && e.out===out && e.slot===slot)){
        if(inlet.length>=512)bad("NotSupportedError","Too many inputs");
        const edge={node:this,target,out,slot,inlet};
        this._outgoing.push(edge);inlet.push(edge);
        this.context._wake();
      }
      return isParam?undefined:target;
    }
    disconnect(target,output,input){
      if(typeof target==="number"){output=target;target=undefined}
      if(output!==undefined)integer(output,0,this.numberOfOutputs-1,"IndexSizeError");
      let found=false;
      for(const e of this._outgoing.slice()) {
        if(target!==undefined&&target!==e.target||output!==undefined&&e.out!==output||input!==undefined&&input!==e.slot)continue;
        e.inlet.splice(e.inlet.indexOf(e),1);this._outgoing.splice(this._outgoing.indexOf(e),1);found=true;
      }
      if(!found&&target!==undefined)bad("InvalidAccessError","No such connection");
    }
    _mix(q,slot=0,force=0) {
      const list=[];
      let max=1;
      for(const e of this._incoming)if(e.slot===slot){
        const value=e.node._pull(q)[e.out];
        if(value){max=Math.max(max,value.length);list.push(value)}
      }
      const count=force||(this.channelCountMode==="explicit"?this.channelCount:
        this.channelCountMode==="clamped-max"?Math.min(max,this.channelCount):max);
      integer(count,1,32);
      let mixed;
      for(const value of list){
        const data=channels(value,count,q.n,this.channelInterpretation==="discrete");
        mixed=mixed ? data.map((a,i)=>sum(mixed[i],a,q.n)):data;
      }
      return mixed||zeros(count,q.n);
    }
    _pull(q) {
      if(q.computed.has(this))return q.computed.get(this);
      if(q.computed.size>=1024)bad("NotSupportedError","Graph limit");
      q.computed.set(this,[]);
      const result=this._process(q);
      q.computed.set(this,result);
      return result;
    }
    _process(q){return [this._mix(q)]}
  }
  class AudioDestinationNode extends AudioNode {
    constructor(ctx,n){super(ctx,1,0,{channelCount:n,channelCountMode:"explicit"});this.maxChannelCount=n}
  }
  class GainNode extends AudioNode {
    constructor(ctx,o={}){super(ctx,1,1,o);parameter(this,"gain",1,o)}
    _process(q){const g=this.gain._block(q);return [this._mix(q).map(a=>scale(a,g,q.n))]}
  }
  class AudioScheduledSourceNode extends AudioNode {
    constructor(ctx,o){
      super(ctx,0,1,o);
      this._start=null;this._stop=Infinity;this._ended=false;this.onended=null;
    }
    start(when=0) {
      if(this._start!==null)bad("InvalidStateError","Cannot start twice");
      this._start=time(when);this.context._sources.add(this);this.context._wake();
    }
    stop(when=0) {
      if(this._start===null)bad("InvalidStateError","Start first");
      this._stop=time(when);
    }
    _end(){
      if(this._ended)return;
      this._ended=true;
      this.context._sources.delete(this);
      queueMicrotask(()=>fire(this,"ended"));
    }
    _process(q){
      const n=q.n,rate=this.context.sampleRate;
      if(this._start===null||this._ended)return [zeros(this._count||1,n)];
      const first=clamp(Math.round(this._start*rate)-q.index,0,n);
      const last=clamp(Math.round(this._stop*rate)-q.index,0,n);
      let data;
      if(last>first){
        data=this._source(q,first,last-first);
        if(first>0||last<n)data=data.map(x=>{const y=silence(n);y.set(x,first);return y});
      }
      if(q.index+n>=this._stop*rate)this._end();
      return [data||zeros(this._count||1,n)];
    }
  }
  class ConstantSourceNode extends AudioScheduledSourceNode {
    constructor(ctx,o={}){super(ctx,o);parameter(this,"offset",1,o)}
    _source(q,s,n){
      const a=this.offset._block(q,s,n);
      return [a.length<n?silence(n).fill(a[0]):a];
    }
  }
  const types=["sine","square","sawtooth","triangle","custom"];
  class PeriodicWave {
    constructor(ctx,options={}){
      validContext(ctx);
      const {real,imag,disableNormalization}=options;
      const count=integer(real?.length??imag?.length??2,2,4096,"IndexSizeError");
      if(real&&imag&&real.length!==imag.length)bad("IndexSizeError","Harmonics must match");
      const table=this._table=silence(2048);
      let norm=0;
      for(let k=1;k<count;k++) {
        const re=number(real?.[k]??0),im=number(imag?.[k]??(!real&&!imag?1:0));
        if(!re&&!im)continue;
        const hz=scalar(8000*k/2048);
        if(k>=1024)break;
        const a=re?signal(1,hz,null,null,2048,0.25,8000,0):null;
        const b=im?signal(1,hz,null,null,2048,0,8000,0):null;
        for(let i=0;i<2048;i++)table[i]+=re*(a?.[i]??0)+im*(b?.[i]??0);
      }
      if(!disableNormalization){
        for(const x of table)norm=Math.max(norm,Math.abs(x));
        if(norm>0)for(let i=0;i<table.length;i++)table[i]/=norm;
      }
    }
  }
  class OscillatorNode extends AudioScheduledSourceNode {
    constructor(ctx,o={}) {
      super(ctx,o);this._phase=0;
      parameter(this,"frequency",440,o,-ctx.sampleRate/2,ctx.sampleRate/2);
      parameter(this,"detune",0,o,-153600,153600);
      if(o.periodicWave)this.setPeriodicWave(o.periodicWave);
      else this.type=o.type||"sine";
    }
    set type(t){
      if(t==="custom")bad("InvalidStateError","Use setPeriodicWave");
      if(types.includes(t))this._type=t;
    }
    get type(){return this._type}
    setPeriodicWave(wave){
      if(!(wave instanceof PeriodicWave))throw new TypeError("Expected a PeriodicWave");
      this._wave=wave;this._type="custom";
    }
    _source(q,s,n){
      const y=signal(1,this.frequency._block(q,s,n),this.detune._block(q,s,n),this._wave?._table,
        n,this._phase,this.context.sampleRate,types.indexOf(this.type));
      this._phase=y[n];
      return [y.subarray(0,n)];
    }
  }

  class AudioBufferSourceNode extends AudioScheduledSourceNode {
    constructor(ctx,o={}) {
      super(ctx,o);
      parameter(this,"playbackRate",1,o,-3.4e38,3.4e38,"k-rate");
      parameter(this,"detune",0,o,-153600,153600,"k-rate");
      this.loop=!!o.loop;this.loopStart=o.loopStart??0;this.loopEnd=o.loopEnd??0;
      this.buffer=o.buffer??null;
    }
    set buffer(buffer){
      if(buffer!==null&&!(buffer instanceof AudioBuffer))throw new TypeError("Expected an AudioBuffer");
      if(buffer&&this._set)bad("InvalidStateError","Buffer already supplied");
      if(buffer)this._set=true;
      this._buffer=buffer;this._count=buffer?.numberOfChannels??1;
    }
    get buffer(){return this._buffer}
    start(when=0,offset=0,duration) {
      const position=time(offset)*(this.buffer?.sampleRate??this.context.sampleRate);
      if(duration!==undefined)time(duration);
      super.start(when);
      this._position=position;
      if(duration!==undefined)this.stop(Math.max(this.context.currentTime,this._start)+number(duration));
    }
    _source(q,s,n){
      if(!this.buffer)return zeros(1,n);
      const rate=this.buffer.sampleRate;
      const a=this.playbackRate._block(q,s,n),b=this.detune._block(q,s,n);
      let first=this.loopStart*rate,last=this.loopEnd*rate;
      if(last<=0||last>this.buffer.length)last=this.buffer.length;
      if(first<0||first>=last)first=0;
      const out=this.buffer._data.map(d=>signal(3,d,a,b,n,this._position,rate/this.context.sampleRate,first,last,this.loop?1:0));
      this._position=out[0][n];
      if(!this.loop&&this._position>=this.buffer.length)this._end();
      return out.map(a=>a.subarray(0,n));
    }
  }
  class StereoPannerNode extends AudioNode {
    constructor(ctx,o={}){super(ctx,1,1,o);parameter(this,"pan",0,o,-1,1)}
    _process(q){
      const list=this._mix(q),p=this.pan._block(q);
      return [[0,1].map(ch=>signal(5,list[0],list[1],p,q.n,ch))];
    }
  }
  class ChannelSplitterNode extends AudioNode {
    constructor(ctx,o={}){const n=integer(o.numberOfOutputs??6,1,32);super(ctx,1,n,{...o,channelCount:n,channelCountMode:"explicit",channelInterpretation:"discrete"})}
    _process(q){return this._mix(q).map(a=>[a])}
  }
  class ChannelMergerNode extends AudioNode {
    constructor(ctx,o={}){super(ctx,integer(o.numberOfInputs??6,1,32),1,{...o,channelCount:1,channelCountMode:"explicit"})}
    _process(q){return [Array.from({length:this.numberOfInputs},(_,i)=>this._mix(q,i,1)[0])]}
  }
  class WaveShaperNode extends AudioNode {
    constructor(ctx,o={}){super(ctx,1,1,o);this.curve=o.curve??null;this.oversample=o.oversample||"none"}
    get curve(){return this._curve}
    set curve(value){
      if(value!==null&&value.length<2)bad("InvalidStateError","Incomplete curve");
      this._curve=value===null?null:new Float32Array(value);
    }
    _process(q){const inputs=this._mix(q);return [this.curve?inputs.map(a=>signal(6,a,this.curve,null,q.n)):inputs]}
  }
  class DelayNode extends AudioNode {
    constructor(ctx,o={}){
      super(ctx,1,1,o);
      this._max=number(o.maxDelayTime??1);
      if(this._max<=0||this._max>180)bad("NotSupportedError","Delay out of range");
      parameter(this,"delayTime",0,o,0,this._max);
      this._lines=[];this._at=0;
    }
    _process(q){
      const inputs=this._mix(q),d=this.delayTime._block(q);
      const length=Math.ceil(this._max*this.context.sampleRate)+1;
      if(length*inputs.length>16777216)bad("NotSupportedError","Delay line limit");
      const answer=inputs.map((a,index)=>{
        const line=this._lines[index]??(this._lines[index]=silence(length));
        const result=silence(q.n);
        for(let i=0;i<q.n;i++){
          const at=(this._at+i)%length;
          line[at]=a[i];
          const offset=clamp(Math.round(d[d.length===1?0:i]*this.context.sampleRate),0,length-1);
          result[i]=line[(at+length-offset)%length];
        }
        return result;
      });
      this._at=(this._at+q.n)%length;
      return [answer];
    }
  }

  class BiquadFilterNode extends AudioNode {
    constructor(ctx,o={}){
      super(ctx,1,1,o);
      parameter(this,"frequency",350,o,0,ctx.sampleRate/2);
      parameter(this,"detune",0,o);
      parameter(this,"Q",1,o);
      parameter(this,"gain",0,o);
      this.type=o.type||"lowpass";this._history=[];
    }
    set type(x){
      if(["lowpass","highpass","bandpass","lowshelf","highshelf","peaking","notch","allpass"].includes(x))this._type=x;
    }
    get type(){return this._type||"lowpass"}
    _coeff(f,d,q,g) {
      const w=2*Math.PI*clamp(f*2**(d/1200)/this.context.sampleRate,0,0.5);
      const c=Math.cos(w),s=Math.sin(w),A=10**(clamp(g,-300,300)/40);
      const alpha=s/(2*Math.max(1e-9,Math.abs(q))),a=s/(2*10**(clamp(q,-300,300)/20));
      const root=Math.sqrt(2*A)*s,plus=A+1,minus=A-1;
      let v;
      switch(this.type){
      case "lowpass":v=[(1-c)/2,1-c,(1-c)/2,1+a,-2*c,1-a];break;
      case "highpass":v=[(1+c)/2,-(1+c),(1+c)/2,1+a,-2*c,1-a];break;
      case "notch":v=[1,-2*c,1,1+alpha,-2*c,1-alpha];break;
      case "allpass":v=[1-alpha,-2*c,1+alpha,1+alpha,-2*c,1-alpha];break;
      case "bandpass":v=[alpha,0,-alpha,1+alpha,-2*c,1-alpha];break;
      case "peaking":v=[1+alpha*A,-2*c,1-alpha*A,1+alpha/A,-2*c,1-alpha/A];break;
      case "lowshelf":
        v=[A*(plus-minus*c+root),2*A*(minus-plus*c),A*(plus-minus*c-root),
          plus+minus*c+root,-2*(minus+plus*c),plus+minus*c-root];break;
      case "highshelf":
        v=[A*(plus+minus*c+root),-2*A*(minus+plus*c),A*(plus+minus*c-root),
          plus-minus*c+root,2*(minus-plus*c),plus-minus*c-root];break;
      }
      return [0,1,2,4,5].map(i=>v[i]/v[3]);
    }
    getFrequencyResponse(freq,mag,phase) {
      if([freq,mag,phase].some(a=>!(a instanceof Float32Array)))throw new TypeError("Expected float arrays");
      if(freq.length!==mag.length||mag.length!==phase.length)bad("InvalidAccessError","Different lengths");
      const [b0,b1,b2,a1,a2]=this._coeff(this.frequency.value,this.detune.value,this.Q.value,this.gain.value);
      for(let i=0;i<freq.length;i++){
        const w=freq[i]*2*Math.PI/this.context.sampleRate;
        if(!(w>=0&&w<=Math.PI)){mag[i]=phase[i]=NaN;continue}
        const c=Math.cos(w),s=-Math.sin(w),c2=Math.cos(2*w),s2=-Math.sin(2*w);
        const x=b0+b1*c+b2*c2,y=b1*s+b2*s2,u=1+a1*c+a2*c2,v=a1*s+a2*s2;
        mag[i]=Math.hypot(x,y)/Math.hypot(u,v);phase[i]=Math.atan2(y*u-x*v,x*u+y*v);
      }
    }
    _process(q) {
      const params=[this.frequency,this.detune,this.Q,this.gain].map(p=>p._block(q));
      const step=params.some(p=>p.length>1)?128:q.n;
      const src=this._mix(q);
      const out=zeros(src.length,q.n);
      for(let at=0;at<q.n;at+=step){
        const coeff=this._coeff(...params.map(a=>a.length===1?a[0]:a[at]));
        const n=Math.min(q.n-at,step);
        for(let i=0;i<src.length;i++){
          const z=this._history[i]||[0,0];
          const result=signal(4,src[i].subarray(at,at+n),null,null,n,...coeff,...z);
          out[i].set(result.subarray(0,n),at);this._history[i]=[result[n],result[n+1]];
        }
      }
      return [out];
    }
  }
  class AnalyserNode extends AudioNode {
    constructor(ctx,o={}){
      super(ctx,1,1,o);this.fftSize=o.fftSize??2048;
      this.minDecibels=o.minDecibels??-100;this.maxDecibels=o.maxDecibels??-30;
      this.smoothingTimeConstant=o.smoothingTimeConstant??0.8;
      ctx._analysers.add(this);
    }
    get fftSize(){return this._size}
    set fftSize(v){
      const n=integer(v,32,maximum,"IndexSizeError");
      if((n&(n-1))!==0)bad("IndexSizeError","Expected a power of two");
      this._size=n;this._wave=silence(n);this._smooth=no;this._spectrum=null;
    }
    get frequencyBinCount(){return this._size>>1}
    set smoothingTimeConstant(x){
      if(number(x)<0||x>1)bad("IndexSizeError","Invalid smoothing");
      this._factor=Number(x);
    }
    get smoothingTimeConstant(){return this._factor}
    _process(q){
      const data=this._mix(q);
      const mono=channels(data,1,q.n)[0];
      const n=Math.min(this.fftSize,q.n);
      this._wave.copyWithin(0,n);
      this._wave.set(mono.subarray(q.n-n),this.fftSize-n);
      this._spectrum=null;
      return [data];
    }
    _bins(){
      if(!this._spectrum) {
        const y=signal(9,this._wave,this._smooth,null,this.fftSize,this.smoothingTimeConstant);
        this._smooth=y.subarray(this.frequencyBinCount);
        this._spectrum=y.subarray(0,this.frequencyBinCount);
      }
      return this._spectrum;
    }
    getFloatTimeDomainData(a){a.set(this._wave.subarray(0,a.length))}
    getByteTimeDomainData(a){for(let i=0;i<Math.min(a.length,this._size);i++)a[i]=clamp(Math.floor(128*(1+this._wave[i])),0,255)}
    getFloatFrequencyData(a){a.set(this._bins().subarray(0,a.length))}
    getByteFrequencyData(a){
      const v=this._bins();
      for(let i=0;i<Math.min(a.length,v.length);i++)a[i]=clamp(Math.floor(255*(v[i]-this.minDecibels)/(this.maxDecibels-this.minDecibels)),0,255);
    }
  }

  class MediaStreamTrack extends EventTarget {
    constructor(key,node,settings={}){
      super();if(key!==only)throw new TypeError("Illegal constructor");
      this._source=node;this._listeners=new Set();this._settings=settings;
      this.id="barc-sound-"+(++nextID);this.enabled=true;this.kind="audio";
      this.label="Web Audio";this.readyState="live";this.muted=false;
    }
    getSettings(){return {...this._settings}}
    getCapabilities(){return {channelCount:{min:1,max:2},sampleRate:{min:8000,max:192000}}}
    getConstraints(){return {}}
    async applyConstraints(o={}){
      if(o.sampleRate?.exact && o.sampleRate.exact!==this._settings.sampleRate)bad("OverconstrainedError","Fixed sample rate");
    }
    clone(){
      const track=new MediaStreamTrack(only,this._source,this._settings);
      track.enabled=this.enabled;track.readyState=this.readyState;
      this._source._tracks.add(track);return track;
    }
    stop(){
      if(this.readyState==="ended")return;
      this.readyState="ended";this._source._tracks.delete(this);
      for(const fn of Array.from(this._listeners))fn(null);
      this._listeners.clear();this._latest=null;
    }
    _supply(data){
      if(this.readyState!=="live")return;
      this._latest=this.enabled?data:zeros(data.length,data[0].length);
      for(const fn of this._listeners)fn(this._latest);
    }
  }
  // A remote Opus receiver produces PCM. All consumers share a track but
  // keep their own playback queues. An overrun drops old audio, never grows
  // a queue for the lifetime of a background tab.
  function incomingAudio(id){
    const source={_tracks:new Set(),context:{_wake(){}},remote:true};
    const track=new MediaStreamTrack(only,source,{channelCount:2,sampleRate:48000,sampleSize:16});
    track.label="Remote audio";track.id=id;source._tracks.add(track);
    return {track,write(bytes){
      if(bytes.length%4||bytes.length>23040)return;
      const count=bytes.length/4;
      const samples=[0,1].map(ch=>signal(8,bytes,null,null,count,2,ch,2,0));
      for(const t of source._tracks)t._supply(samples);
    },end(){
      for(const t of Array.from(source._tracks)){t.stop();fire(t,"ended")}
    }};
  }
  class MediaStream extends EventTarget {
    constructor(input=[]){
      super();this.id="barc-stream-"+(++nextID);this._tracks=[];
      for(const t of input instanceof MediaStream?input.getTracks():input)this.addTrack(t);
    }
    get active(){return this._tracks.some(t=>t.readyState==="live")}
    getTracks(){return this._tracks.slice()}
    getAudioTracks(){return this._tracks.filter(t=>t.kind==="audio")}
    getVideoTracks(){return []}
    getTrackById(id){return this._tracks.find(t=>t.id===id)??null}
    clone(){return new MediaStream(this._tracks.map(t=>t.clone()))}
    addTrack(t){if(!(t instanceof MediaStreamTrack))throw new TypeError("Expected a MediaStreamTrack");if(!this._tracks.includes(t))this._tracks.push(t)}
    removeTrack(t){this._tracks=this._tracks.filter(x=>x!==t)}
  }
  class MediaStreamAudioDestinationNode extends AudioNode {
    constructor(ctx,o={}){
      super(ctx,1,0,{channelCountMode:"explicit",...o});
      const track=new MediaStreamTrack(only,this,{channelCount:2,sampleRate:ctx.sampleRate,sampleSize:16});
      this.stream=new MediaStream([track]);this._tracks=new Set([track]);ctx._streams.add(this);
    }
    _process(q){
      const data=this._mix(q,0,2);
      for(const t of this._tracks)t._supply(data);
      return [data];
    }
  }
  class MediaStreamAudioSourceNode extends AudioNode {
    constructor(ctx,o={}){
      super(ctx,0,1,o);this.mediaStream=o.mediaStream;
      this._track=this.mediaStream.getAudioTracks().find(t=>t.readyState==="live");
      if(!this._track)bad("InvalidStateError","A live audio track is required");
      if(this._track._source.remote){
        this._queue=[];this._cursor=0;
        this._receive=block=>{
          if(!block){this._ended=true;return}
          if(ctx.state==="closed"){this._track._listeners.delete(this._receive);return}
          if(!this._outgoing.length)return;
          if(this._queue.length>=12){this._queue.shift();this._cursor=0}
          this._queue.push(block);
          ctx._wake();
        };
        this._track._listeners.add(this._receive);
        ctx._external.add(this);
      }
    }
    _process(q){
      const track=this._track,src=track._source;
      if(src.remote){
        const data=zeros(2,q.n),rate=48000/this.context.sampleRate;
        let filled=0;
        while(this._queue.length && filled<q.n){
          const chunk=this._queue[0],frames=chunk[0].length;
          const n=Math.min(q.n-filled,Math.ceil((frames-this._cursor)/rate));
          if(n>0){
            for(let i=0;i<2;i++)data[i].set(signal(3,chunk[i],one,null,n,this._cursor,rate,0,frames,0).subarray(0,n),filled);
            filled+=n;this._cursor+=n*rate;
          }
          if(this._cursor>=frames||n<=0){this._cursor=Math.max(0,this._cursor-frames);this._queue.shift()}
        }
        return [data];
      }
      if(src.context===this.context)src._pull(q);
      const list=track._latest;
      if(!list)return [zeros(2,q.n)];
      return [list.map(a=>{
        if(a.length===q.n)return a;
        const b=silence(q.n);b.set(a.subarray(0,q.n));return b;
      })];
    }
  }
  class BlobEvent extends Event {
    constructor(name,options){super(name,options);this.data=options.data;this.timecode=options.timecode??0}
  }
  function stereo(data,n){
    return new Uint8Array(kernel(7,data[0],data[1]??no,no,n));
  }
  function wav(rate,length){
    const head=new Uint8Array(44),v=new DataView(head.buffer);
    const text=(at,s)=>{for(let i=0;i<s.length;i++)head[at+i]=s.charCodeAt(i)};
    text(0,"RIFF");v.setUint32(4,length===-1?0xffffffff:36+length,true);text(8,"WAVEfmt ");
    v.setUint32(16,16,true);v.setUint16(20,1,true);v.setUint16(22,2,true);
    v.setUint32(24,rate,true);v.setUint32(28,rate*4,true);
    v.setUint16(32,4,true);v.setUint16(34,16,true);
    text(36,"data");v.setUint32(40,length,true);
    return head;
  }
  class MediaRecorder extends EventTarget {
    static isTypeSupported(mime){
      const s=String(mime).toLowerCase().trim();
      return !s || /^audio\/(x-)?wav(\s*;\s*codecs\s*=\s*"?pcm"?)?$/.test(s);
    }
    constructor(stream,o={}){
      super();
      if(!(stream instanceof MediaStream))throw new TypeError("Expected a MediaStream");
      if(!MediaRecorder.isTypeSupported(o.mimeType||""))bad("NotSupportedError","Unsupported recording format");
      this.mimeType=o.mimeType||"audio/wav";
      this.state="inactive";this.stream=stream;this.videoBitsPerSecond=0;
      this.audioBitsPerSecond=32*(stream.getAudioTracks()[0]?.getSettings().sampleRate||48000);
      this.audioBitrateMode="constant";this._parts=[];this._bytes=0;
    }
    start(timeslice){
      if(this.state!=="inactive")bad("InvalidStateError","Already recording");
      const live=this.stream.getAudioTracks().filter(t=>t.readyState==="live");
      if(live.length!==1)bad("NotSupportedError","One live audio track is required");
      const track=this._track=live[0];this._rate=track.getSettings().sampleRate;
      this._slice=timeslice===undefined?Infinity:Math.max(1,number(timeslice));
      this._sent=0;this._header=false;this._bytes=0;this._parts=[];this.state="recording";
      this._receive=data=>{
        if(!data){if(this.state!=="inactive")this.stop();return}
        if(this.state!=="recording")return;
        if(this._bytes>=32*1024*1024){
          queueMicrotask(()=>fire(this,"error"));this.stop();return;
        }
        const pcm=stereo(data,data[0].length);
        this._parts.push(pcm);this._bytes+=pcm.length;
        if(this._bytes*1000>=this._slice*this._rate*4)this._emit();
      };
      track._listeners.add(this._receive);
      track._source.context._wake();
      queueMicrotask(()=>fire(this,"start"));
    }
    _emit(){
      const raw=this._bytes,stamp=this._sent*1000/(this._rate*4);
      // Joined chunks must be a single playable resource. Once a partial
      // delivery is requested, use the unseekable WAV convention and send
      // just PCM from then on. Single-blob recordings keep exact lengths.
      if(!this._header){
        this._parts.unshift(wav(this._rate,this.state==="inactive"?raw:-1));
        this._header=true;
      }
      const blob=new Blob(this._parts,{type:this.mimeType});
      this._sent+=raw;this._bytes=0;this._parts=[];
      queueMicrotask(()=>fire(this,"dataavailable",new BlobEvent("dataavailable",{data:blob,timecode:stamp})));
    }
    _ready(){if(this.state==="inactive")bad("InvalidStateError","Inactive recorder")}
    requestData(){this._ready();this._emit()}
    pause(){this._ready();if(this.state!=="paused"){this.state="paused";queueMicrotask(()=>fire(this,"pause"))}}
    resume(){this._ready();if(this.state!=="recording"){this.state="recording";queueMicrotask(()=>fire(this,"resume"))}}
    stop(){
      if(this.state==="inactive")return;
      this._track._listeners.delete(this._receive);
      this.state="inactive";this._emit();queueMicrotask(()=>fire(this,"stop"));
    }
  }

  const binaryText=(a,t)=>String.fromCharCode(...a.subarray(t,t+4));
  async function readWave(bytes,rate) {
    if(bytes.length<44||binaryText(bytes,0)!=="RIFF"||binaryText(bytes,8)!=="WAVE")
      return await readCompressed(bytes,rate);
    const v=new DataView(bytes.buffer,bytes.byteOffset,bytes.byteLength);
    let format=0,count=0,hz=0,bits=0,pcm;
    for(let at=12;at+8<=bytes.length;){
      const id=binaryText(bytes,at),declared=v.getUint32(at+4,true);at+=8;
      const size=id==="data"&&declared===0xffffffff?bytes.length-at:declared;
      if(at+size>bytes.length)bad("EncodingError","Incomplete chunk");
      if(id==="fmt "&&size>=16){
        format=v.getUint16(at,true);count=v.getUint16(at+2,true);
        hz=v.getUint32(at+4,true);bits=v.getUint16(at+14,true);
        if(format===65534&&size>=40)format=v.getUint16(at+24,true);
      } else if(id==="data")pcm=bytes.subarray(at,at+size);
      at+=size+(size&1);
    }
    if(!pcm || !hz || count<1 || count>32 || !(format===1&&[8,16,24,32].includes(bits)||format===3&&bits===32))
      bad("EncodingError","Unsupported PCM format");
    const width=bits/8,step=width*count,total=Math.floor(pcm.length/step);
    const length=Math.floor(total*rate/hz);
    if(!total||length<1||Math.max(total,length)*count>16777216)bad("EncodingError","Invalid decoded size");
    const result=new AudioBuffer({length,numberOfChannels:count,sampleRate:rate});
    for(let ch=0;ch<count;ch++){
      const out=result.getChannelData(ch),decoded=hz===rate?out:silence(total);
      for(let i=0;i<total;i+=maximum){
        const n=Math.min(maximum,total-i);
        const data=signal(8,pcm.subarray(i*step,(i+n)*step),null,null,n,count,ch,width,format===3?1:0);
        decoded.set(data,i);
      }
      if(rate!==hz)for(let i=0;i<length;i+=maximum){
        const n=Math.min(maximum,length-i);
        out.set(signal(3,decoded,one,null,n,i*hz/rate,hz/rate,0,total,0).subarray(0,n),i);
      }
    }
    return result;
  }
  function readCompressed(bytes,rate) {
    if(bytes.length<12 || bytes.length>8388608 || pendingDecode.size>=4)bad("EncodingError","Unsupported audio input");
    const id=++nextID;
    return new Promise((resolve,reject)=>{
      const timer=setTimeout(()=>{
        pendingDecode.delete(id);
        reject(new DOMException("Audio decode timed out","EncodingError"));
      },30000);
      pendingDecode.set(id,{resolve,reject,timer,rate,parts:[],total:0});
      send("decode",id,{size:bytes.length});
      for(let i=0;i<bytes.length;i+=32768)send("bytes",id,{bytes:bytes.subarray(i,i+32768).toBase64()});
      send("finish",id);
    });
  }
  function decoded(id,kind,data) {
    const job=pendingDecode.get(id);
    if(!job)return;
    if(kind==="bytes"&&typeof data==="string"&&data.length<=65536&&job.total<=33554432){
      const bytes=Uint8Array.fromBase64(data);
      job.total+=bytes.length;job.parts.push(bytes);return;
    }
    clearTimeout(job.timer);pendingDecode.delete(id);
    if(kind!=="done"||!job.total){job.reject(new DOMException("Invalid audio data","EncodingError"));return}
    const bytes=new Uint8Array(job.total);
    let at=0;for(const part of job.parts){bytes.set(part,at);at+=part.length}
    if(binaryText(bytes,0)!=="RIFF"){job.reject(new DOMException("Invalid PCM","EncodingError"));return}
    readWave(bytes,job.rate).then(job.resolve,job.reject);
  }
  class BaseAudioContext extends EventTarget {
    constructor(rate,n){
      super();
      if(new.target===BaseAudioContext)throw new TypeError("Illegal constructor");
      this.sampleRate=integer(rate,8000,192000);
      this._n=integer(n,1,32);
      this.state="suspended";this._index=0;this._id=++nextID;
      this._sources=new Set();this._external=new Set();this._streams=new Set();this._analysers=new Set();
      this.destination=new AudioDestinationNode(this,this._n);
      this.onstatechange=null;
    }
    get currentTime(){return this._index/this.sampleRate}
    createBuffer(numberOfChannels,length,sampleRate){return new AudioBuffer({numberOfChannels,length,sampleRate})}
    createBufferSource(){return new AudioBufferSourceNode(this)}
    createGain(){return new GainNode(this)}
    createAnalyser(){return new AnalyserNode(this)}
    createOscillator(){return new OscillatorNode(this)}
    createConstantSource(){return new ConstantSourceNode(this)}
    createChannelSplitter(numberOfOutputs){return new ChannelSplitterNode(this,{numberOfOutputs})}
    createChannelMerger(numberOfInputs){return new ChannelMergerNode(this,{numberOfInputs})}
    createWaveShaper(){return new WaveShaperNode(this)}
    createStereoPanner(){return new StereoPannerNode(this)}
    createDelay(maxDelayTime){return new DelayNode(this,{maxDelayTime})}
    createBiquadFilter(){return new BiquadFilterNode(this)}
    createPeriodicWave(real,imag,o={}){return new PeriodicWave(this,{...o,real,imag})}
    decodeAudioData(data,success,failure){
      const reply=Promise.resolve().then(()=>{
        if(!(data instanceof ArrayBuffer))throw new TypeError("Expected an ArrayBuffer");
        return readWave(new Uint8Array(data),this.sampleRate);
      });
      if(success||failure)reply.then(success||(()=>{}),failure||(()=>{}));
      return reply;
    }
    _set(next){if(this.state!==next){this.state=next;queueMicrotask(()=>fire(this,"statechange"))}}
    _wake(){}
    _render(n){
      const q={index:this._index,n,computed:new Map()};
      const output=this.destination._mix(q,0,this._n);
      for(const node of this._streams)node._pull(q);
      for(const node of this._analysers)node._pull(q);
      for(const source of this._sources)source._pull(q);
      this._index+=n;
      return output;
    }
  }
  class OfflineAudioContext extends BaseAudioContext {
    constructor(n,length,rate) {
      if(n && typeof n==="object"){rate=n.sampleRate;length=n.length;n=n.numberOfChannels??1}
      super(rate,n);this.length=integer(length,1,Math.floor(16777216/n));
      this.oncomplete=null;this._pauses=new Map();
    }
    async suspend(when) {
      const frame=Math.ceil(time(when)*this.sampleRate/128)*128;
      if(frame<this._index||frame>=this.length||this._pauses.has(frame)||this.state==="closed")
        bad("InvalidStateError","Cannot suspend at this time");
      return new Promise(ok=>this._pauses.set(frame,ok));
    }
    async resume(){
      if(!this._begun||this.state==="closed")bad("InvalidStateError","Rendering is not active");
      if(this._resume){this._set("running");this._resume();this._resume=null}
    }
    async startRendering(){
      if(this._begun)bad("InvalidStateError","Cannot start rendering twice");
      this._begun=true;this._set("running");
      const result=this.createBuffer(this._n,this.length,this.sampleRate);
      let rounds=0;
      while(this._index<this.length){
        const at=this._index;
        if(this._pauses.has(at)){
          this._set("suspended");
          await new Promise(ok=>{this._resume=ok;this._pauses.get(at)();this._pauses.delete(at)});
        }
        let n=Math.min(blockSize,this.length-at);
        for(const next of this._pauses.keys())if(next>at)n=Math.min(n,next-at);
        const data=this._render(n);
        for(let i=0;i<this._n;i++)result.getChannelData(i).set(data[i],at);
        if(++rounds%16===0)await new Promise(r=>setTimeout(r,0));
      }
      this._set("closed");
      const event=new Event("complete");
      Object.defineProperty(event,"renderedBuffer",{value:result});
      queueMicrotask(()=>fire(this,"complete",event));
      return result;
    }
  }

  class AudioContext extends BaseAudioContext {
    constructor(o={}){
      super(o.sampleRate??48000,2);
      this._quantum=o.latencyHint==="interactive"?512:1024;
      this.baseLatency=this._quantum/this.sampleRate;
      this.outputLatency=this.baseLatency*2;
      this._time=0;this._epoch=performance.now();this._timer=null;
      this._set("running");
    }
    get currentTime(){
      const elapsed=this.state==="running"?(performance.now()-this._epoch)/1000:0;
      return Math.max(0,this._time+elapsed);
    }
    getOutputTimestamp(){return {contextTime:Math.max(0,this.currentTime-this.outputLatency),performanceTime:performance.now()}}
    createMediaStreamDestination(){return new MediaStreamAudioDestinationNode(this)}
    createMediaStreamSource(mediaStream){return new MediaStreamAudioSourceNode(this,{mediaStream})}
    _wake() {
      if(this.state!=="running" || this._timer!==null)return;
      active.add(this);
      this._timer=setTimeout(()=>this._tick(),0);
    }
    _tick(){
      if(this.state!=="running"){this._timer=null;return}
      const rate=this.sampleRate,n=this._quantum;
      const now=Math.floor(this.currentTime*rate);
      if(this._index+rate/2<now)this._index=now;
      try{
        let quota=4;
        while(this._index<now+n*2 && quota-->0) {
          const out=this._render(n);
          if(this.destination._incoming.length){
            const bytes=stereo(out,n);
            send("pcm",this._id,{rate,bytes:bytes.toBase64()});
            this._sending=true;
          }
        }
      }catch(ex){
        console.error(ex);
        this.suspend();return;
      }
      const recording=Array.from(this._streams).some(n=>Array.from(n._tracks).some(t=>t._listeners.size>0));
      const external=Array.from(this._external).some(s=>s._outgoing.length&&s._queue.length);
      if(!this._sources.size && !recording && !external) {
        if(!this._tail)this._tail=performance.now()+100;
        if(performance.now()>=this._tail){
          if(this._sending)send("drain",this._id);
          active.delete(this);
          this._sending=false;this._tail=0;this._timer=null;
          return;
        }
      } else this._tail=0;
      const delay=clamp((this._index/rate-this.currentTime)*1000-this.baseLatency*1000,1,100);
      this._timer=setTimeout(()=>this._tick(),delay);
    }
    _pause(){
      this._time=this.currentTime;
      if(this._timer!==null)clearTimeout(this._timer);
      this._timer=null;this._sending=false;
      send("drop",this._id);active.delete(this);
    }
    async suspend(){
      if(this.state==="closed")bad("InvalidStateError","Context closed");
      if(this.state==="running"){this._pause();this._set("suspended")}
    }
    async resume(){
      if(this.state==="closed")bad("InvalidStateError","Context closed");
      if(this.state==="suspended"){
        this._epoch=performance.now();this._set("running");this._wake();
      }
    }
    async close(){
      if(this.state==="closed")bad("InvalidStateError","Context closed");
      this._pause();this._set("closed");
      for(const stream of this._streams)for(const track of stream._tracks)track.stop();
      for(const src of this._external)src._track._listeners.delete(src._receive);
      this._external.clear();
      this._sources.clear();this._streams.clear();this._analysers.clear();
    }
  }
  Object.defineProperty(window,"__barcAudioEvent",{value:(op,id,data)=>{
    if(op==="pause"){for(const ctx of Array.from(active))ctx.suspend()}
    else decoded(id,op,data);
  }});
  addEventListener("pagehide",()=>{for(const ctx of Array.from(active))ctx.close()});
  const api={AudioContext,OfflineAudioContext,BaseAudioContext,AudioNode,AudioParam,
    AudioBuffer,AudioDestinationNode,AudioScheduledSourceNode,AudioBufferSourceNode,OscillatorNode,
    GainNode,ConstantSourceNode,AnalyserNode,StereoPannerNode,WaveShaperNode,BiquadFilterNode,
    DelayNode,ChannelSplitterNode,ChannelMergerNode,MediaStream,MediaStreamTrack,MediaStreamAudioDestinationNode,
    MediaStreamAudioSourceNode,MediaRecorder,BlobEvent,PeriodicWave};
  for (const [name,ctor] of Object.entries(api))tag(ctor.prototype,name);
  Object.defineProperty(api,"_incomingAudio",{value:incomingAudio});
  return api;
})
