import Foundation

extension Checks {
  func exercisePeer() async {
    let service=p.media.peers
    func source(_ name:String)->String {
      (try! String(contentsOf:folder.appendingPathComponent(name+".js"),encoding:.utf8))
        .trimmingCharacters(in:.whitespacesAndNewlines)
    }
    func run(_ expression:String) async ->Object {
      let launch="""
      (()=>{
        window.__peerResult=null;
        Promise.resolve().then(()=>\(expression)).then(r=>window.__peerResult=r,
          e=>window.__peerResult={error:String(e),stack:String(e.stack).slice(0,500)});
        return true;
      })()
      """
      check(await eval(p,launch) as? Bool==true,"Started a peer operation in the active Blood document")
      for _ in 0..<480 {
        if let result=await eval(p,"window.__peerResult") as? Object {
          if result["error"] != nil {fputs("WebRTC \(String(describing:result).prefix(1500))\n",stderr)}
          check(result["error"]==nil,"The JavaScript operation completed without error")
          return result
        }
        await wait(40)
      }
      check(false,"Timed out on a peer operation")
      return [:]
    }
    let base=URL(string:original)!
    let url=URL(string:"/page.html?n=webrtc",relativeTo:base)!.absoluteString
    m.send("navigate",p.tabID,url)
    await until("Navigated to Pi’s peer scenario page"){self.p.url==url && !self.p.loading && self.p.media.context>0}
    check(service.launched==0 && service.count==0 && service.ticket==nil && !service.granted,"There is no running peer process or external network permission")
    check(await eval(p,"typeof RTCPeerConnection+','+typeof __barcPeerEvent") as? String=="function,undefined",
          "Testing for RTCPeerConnection does not initialize a peer")
    let gather=await eval(p,source("pi-gather")) as? String
    check(gather=="gathering","Pi’s unmodified audio transceiver probe entered gathering")
    await until("A single document owns the live peer") {service.count==1 && service.peerCount==1}
    var candidates=""
    for _ in 0..<100 {
      candidates=await eval(p,source("pi-candidates")) as? String ?? ""
      if candidates.contains("some") {break}
      await wait(40)
    }
    check(candidates=="candidates some local-name no-private-ip","The page saw a named host and no private IP address")
    _=await eval(p,"__pc.close();true")
    await until("Closing the last peer retires its helper"){service.count==0}
    let denied=await run("""
      (async()=>{
        const denied=new RTCPeerConnection({iceServers:[{urls:"stun:stun.invalid"}]});
        try{await denied.createOffer();return {blocked:false}}
        catch(e){return {blocked:e.name==="NotAllowedError"}}
        finally{denied.close()}
      })()
      """)
    check(denied["blocked"] as? Bool==true,"An outside ICE server is refused without network permission")
    let result=await run(source("peer_probe"))
    check(result["types"] as? Bool==true && result["stats"] as? Bool==true,"Peer, channel, descriptions and counters agreed")
    check(result["bytes"] as? Int==8192 && result["text"] as? String=="Hi, café ⚓","Text and binary bytes survived the two-way data channel")
    check(abs((result["hz"] as? Double ?? 0)-500)<3,"The other peer recorded and measured the Opus signal")
    check(p.media.graph.count==0 && !p.media.audible,"Transfer and recording used no audio device")
    await until("Both peers closed and the native process was retired") {service.count==0 && service.peerCount==0}
    check(await eval(p,source("pi-gather")) as? String=="gathering","Opened another connection before navigating away")
    await until("That document owns a fresh process"){service.peerCount==1}
    let site="https://peer.invalid"
    let page=URL(string:site+"/index.html")
    let generation=UUID()
    let ticket=PeerTicket(page,displayed:site,source:p.media.context,generation:generation)!
    check(ticket==PeerTicket(page,displayed:site+"/watch",source:ticket.source,generation:generation),
          "A path change keeps the document’s site and permission scope")
    check(PeerTicket(page,displayed:"https://other.invalid",source:ticket.source,generation:generation)==nil &&
          PeerTicket(page,displayed:site+":444",source:ticket.source,generation:generation)==nil,
          "An unrelated host or port cannot use a permission sheet")
    check(ticket != PeerTicket(page,displayed:site,source:ticket.source,generation:UUID()),
          "A recycled execution context cannot reuse a document permission")
    m.send("navigate",p.tabID,original+"&after=peer")
    await until("Navigation removed the old document’s connection") {
      !self.p.loading && self.p.url.hasSuffix("after=peer") && service.count==0 && service.launched==service.released
    }
    await until("Every launched peer process exited at the OS level"){service.liveChildren==0}
    check(!service.grant(true,ticket:ticket),"A stale page cannot grant network access")
    let report:Object=["gather":gather ?? "","candidates":candidates,"peer":result,
      "network":service.granted,"launched":service.launched,"released":service.released,"replies":service.received]
    try! JSONSerialization.data(withJSONObject:report).write(to:folder.appendingPathComponent("peer-report.json"))
  }
}
