import AVFoundation
import Foundation

// A bounded player per document audio destination. The fixture exercises
// AVAudioEngine's actual mix graph in manual rendering mode, never the device.
private final class GraphPlayer {
  let rate:Int
  let engine=AVAudioEngine(),node=AVAudioPlayerNode()
  let format:AVAudioFormat
  private var pending=0
  private var epoch=UUID()
  private(set) var frames=0,blocks=0,dropped=0
  private(set) var peak:Float=0
  private(set) var active=false
  var changed:(()->Void)?
  var output=false {didSet{node.volume=output ? 1:0}}
  var draining=false
  init?(_ rate:Int) {
    self.rate=rate
    guard let format=AVAudioFormat(standardFormatWithSampleRate:Double(rate),channels:2) else {return nil}
    self.format=format
    engine.attach(node)
    engine.connect(node,to:engine.mainMixerNode,format:format)
    node.volume=0
    do {
      if fixture {
        try engine.enableManualRenderingMode(.offline,format:format,maximumFrameCount:8192)
      }
      engine.prepare()
      try engine.start()
      node.play()
    } catch {return nil}
  }
  func enqueue(_ bytes:Data) {
    let count=bytes.count/4
    guard count>0,count<=8192,bytes.count%4==0 else {return}
    if pending+count>max(rate/3,8192) {dropped+=1;return}
    let n=AVAudioFrameCount(count)
    guard let buffer=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:n),let channels=buffer.floatChannelData else {return}
    buffer.frameLength=n
    var plays=false
    bytes.withUnsafeBytes { data in
      for i in 0..<count {
        let l=Int16(littleEndian:data.loadUnaligned(fromByteOffset:4*i,as:Int16.self))
        let r=Int16(littleEndian:data.loadUnaligned(fromByteOffset:4*i+2,as:Int16.self))
        channels[0][i]=Float(l)/32768.0
        channels[1][i]=Float(r)/32768.0
        if l != 0 || r != 0 {plays=true}
      }
    }
    if active != plays {active=plays;changed?()}
    frames+=count;blocks+=1
    draining=false
    let stamp=epoch
    pending+=count
    node.scheduleBuffer(buffer,completionCallbackType:.dataPlayedBack) { [weak self] _ in
      DispatchQueue.main.async {
        guard let self,self.epoch==stamp,!fixture else {return}
        self.pending=max(0,self.pending-count)
        if self.draining && self.pending==0 {self.changed?()}
      }
    }
    if fixture,let out=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:n) {
      pending-=count
      guard (try? engine.renderOffline(n,to:out)) == .success,let samples=out.floatChannelData else {return}
      for i in 0..<Int(out.frameLength) {peak=max(peak,abs(samples[0][i]),abs(samples[1][i]))}
    }
  }
  var done:Bool {draining && pending==0}
  func stop() {
    epoch=UUID()
    node.stop()
    engine.stop()
    changed=nil
  }
}
private final class DecodeTicket {
  let size:Int
  var data=Data()
  var computing=false
  init(_ n:Int) {size=n}
}

final class AudioGraph {
  private static func source(_ name:String)->String {
    guard let url=Bundle.main.url(forResource:name,withExtension:"js") else {return ""}
    return (try? String(contentsOf:url,encoding:.utf8)) ?? ""
  }
  static let entry=source("AudioEntry")
  private static let queue=DispatchQueue(label:"Barc.compressed-audio",qos:.userInitiated)
  private weak var deck:MediaDeck?
  private var players=[Int:GraphPlayer]()
  private var jobs=[Int:DecodeTicket]()
  private(set) var maxRendered:Float=0
  private(set) var totalBlocks=0,removed=0
  var count:Int {players.count}
  var decoding:Int {jobs.count}
  init(_ deck:MediaDeck) { self.deck=deck }
  var playing:Bool {players.values.contains{$0.active}}
  var audible:Bool {players.values.contains{$0.active && $0.output}}
  func sync() {
    guard let deck else {return}
    for (id,player) in players {player.output=deck.authorized(id) && !deck.tabMuted}
    deck.soundChanged()
  }
  private func retire(_ id:Int) {
    guard let p=players.removeValue(forKey:id) else {return}
    p.stop();removed+=1;deck?.changed()
  }
  func stop(_ source:Int?=nil) {
    for key in Array(players.keys) where source==nil || key>>32==source {retire(key)}
    for key in Array(jobs.keys) where source==nil || key>>32==source {jobs[key]=nil}
  }
  func pauseAll() {
    guard let deck else {return}
    for realm in Set(players.keys.map{deck.frameMap.realm($0,root:deck.context)}) where realm>0 {
      deck.page?.command("signal",["x":realm,"text":"window.__barcAudioEvent?.('pause')"])
    }
    for key in Array(players.keys) {retire(key)}
  }
  func handle(_ message:Object,id:Int) {
    guard let deck else {return}
    switch message["event"] as? String {
    case "pcm":
      guard let rate=message["rate"] as? Int,(8000...192000).contains(rate),
            let encoded=message["bytes"] as? String,encoded.utf8.count<=43692,
            let bytes=Data(base64Encoded:encoded),bytes.count%4==0,(4...32768).contains(bytes.count) else {return}
      if id>>32>0 {deck.measure(id)}
      guard deck.authorized(id) else {return}
      if players[id]==nil {
        guard players.count<8,let player=GraphPlayer(rate) else {return}
        players[id]=player
        player.changed={ [weak self,weak player] in
          guard let self,let player,self.players[id]===player else {return}
          if player.done {self.retire(id)}
          else {self.deck?.changed()}
        }
        sync()
      }
      guard let player=players[id],player.rate==rate else {return}
      player.enqueue(bytes)
      if fixture {totalBlocks+=1;maxRendered=max(maxRendered,player.peak)}
    case "drain":
      players[id]?.draining=true
      if players[id]?.done==true {retire(id)}
    case "drop": retire(id)
    case "decode":
      guard let size=message["size"] as? Int,(12...(8<<20)).contains(size),
            jobs[id]==nil,jobs.count<4,jobs.values.reduce(0,{$0+$1.size})+size<=12<<20 else {
        signal(id,"error");return
      }
      let ticket=DecodeTicket(size)
      jobs[id]=ticket
      DispatchQueue.main.asyncAfter(deadline:.now()+30) { [weak self,weak ticket] in
        if let self,let ticket,self.jobs[id]===ticket {self.fail(id)}
      }
    case "bytes":
      guard let job=jobs[id],!job.computing,let raw=message["bytes"] as? String,
            let chunk=Data(base64Encoded:raw),!chunk.isEmpty,chunk.count<=32768,
            job.data.count+chunk.count<=job.size else {fail(id);return}
      job.data.append(chunk)
    case "finish":
      guard let job=jobs[id],!job.computing,job.data.count==job.size else {fail(id);return}
      job.computing=true
      Self.queue.async { [weak self,weak job] in
        guard let job else {return}
        let wave=AudioDecode.wave(job.data)
        DispatchQueue.main.async { [weak self] in
          guard let self,self.jobs[id]===job else {return}
          guard let wave else {self.fail(id);return}
          self.reply(wave,to:id,at:0,job:job)
        }
      }
    default:break
    }
  }
  private func fail(_ id:Int) {jobs[id]=nil;signal(id,"error")}
  private func reply(_ wave:Data,to id:Int,at:Int,job:DecodeTicket) {
    guard jobs[id]===job else {return}
    if at>=wave.count {jobs[id]=nil;signal(id,"done");return}
    let end=min(at+32768,wave.count)
    signal(id,"bytes",wave[at..<end].base64EncodedString()) { [weak self,weak job] _ in
      if let job {self?.reply(wave,to:id,at:end,job:job)}
    }
  }
  private func signal(_ id:Int,_ type:String,_ data:String="",done:Callback?=nil) {
    guard let deck else {return}
    let realm=deck.frameMap.realm(id,root:deck.context)
    guard realm>0,realm==deck.context || deck.frameMap.children[realm] != nil,
          let payload=try? JSONSerialization.data(withJSONObject:[type,deck.frameMap.local(id),data]) else {return}
    deck.page?.command("signal",["x":realm,"text":"window.__barcAudioEvent?.(...\(String(decoding:payload,as:UTF8.self)))"],done:done)
  }
  deinit {for p in players.values {p.stop()}}
}
