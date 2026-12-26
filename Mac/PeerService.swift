import AppKit
import Foundation

// One short-lived Pion helper per active document. No URL, profile data,
// STUN credentials, ports or postMessage endpoints go on the command line.
// Only this class selects the transport. Pages may request peer operations.
private final class PeerWorker {
  let process=Process()
  private let input=Pipe(),output=Pipe()
  private let writer=DispatchQueue(label:"Barc.peer.sender")
  private let reader=DispatchQueue(label:"Barc.peer.receiver")
  private let budget=DispatchSemaphore(value:48)
  private var bytes=0
  private(set) var stopped=false
  var clients=Set<Int>()
  var event:((Object,@escaping ()->Void)->Void)?
  var lost:(()->Void)?
  init?(network:Bool){
    process.executableURL=Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/barc-peer")
    process.arguments=[network && !fixture ? "--network":"--document"]
    process.environment=["PATH":"/usr/bin:/bin","GOMAXPROCS":"2","GOMEMLIMIT":"48MiB"]
    process.standardInput=input
    process.standardOutput=output
    process.standardError=FileHandle.nullDevice
    do {try process.run()} catch {return nil}
    let pipe=output.fileHandleForReading
    let limit=budget
    reader.async { [weak self] in
      var buffer=Data()
      read:while true {
        let data=pipe.availableData
        if data.isEmpty {break}
        buffer.append(data)
        while let end=buffer.firstIndex(of:10) {
          let line=buffer[..<end]
          guard line.count<=98304,let obj=try? JSONSerialization.jsonObject(with:line) as? Object else {break read}
          buffer=Data(buffer[buffer.index(after:end)...])
          guard limit.wait(timeout:.now()+7) == .success else {break read}
          DispatchQueue.main.async { [weak self] in
            guard let self,!self.stopped,let event=self.event else {limit.signal();return}
            event(obj) {limit.signal()}
          }
        }
        if buffer.count>98304 {break}
      }
      DispatchQueue.main.async { [weak self] in
        if self?.stopped==false {self?.lost?()}
      }
    }
  }
  func send(_ raw:String)->Bool {
    guard !stopped,!raw.contains("\n"),bytes+raw.utf8.count<=1<<20 else {return false}
    let command=Data((raw+"\n").utf8)
    bytes+=command.count
    let dest=input.fileHandleForWriting
    writer.async { [weak self] in
      do {try dest.write(contentsOf:command)}
      catch {
        DispatchQueue.main.async { [weak self] in if self?.stopped==false {self?.lost?()} }
      }
      DispatchQueue.main.async { [weak self] in self?.bytes-=command.count }
    }
    return true
  }
  func stop(){
    if stopped {return}
    stopped=true
    let dest=input.fileHandleForWriting
    writer.async {try? dest.close()}
    if process.isRunning {process.terminate()}
    clients.removeAll()
  }
  deinit {stop()}
}

// Realm ids can be reused after navigation. The alert returns a ticket
// for the exact initiating document, including a fresh generation.
struct PeerTicket:Equatable {
  let source:Int
  let site:String
  let generation:UUID
  init?(_ document:URL?,displayed:String,source:Int,generation:UUID) {
    guard source>0,let doc=document,doc.scheme=="https",let host=doc.host,!host.isEmpty,
          doc.user==nil,doc.password==nil,let current=URL(string:displayed),
          doc.scheme==current.scheme,host==current.host,doc.port==current.port else {return nil}
    self.source=source
    self.generation=generation
    site=host+(doc.port.map{":\($0)"} ?? "")
  }
}

final class PeerService {
  private weak var deck:MediaDeck?
  private var workers=[Int:PeerWorker]()
  private var authorized:PeerTicket?
  private var generation=UUID()
  private var document:URL?
  private(set) var launched=0
  private(set) var released=0
  private(set) var received=0
  private var testProcesses=[Process]()
  var liveChildren:Int {testProcesses.filter(\.isRunning).count}
  var count:Int {workers.count}
  var peerCount:Int {workers.values.reduce(0){$0+$1.clients.count}}
  init(_ deck:MediaDeck){self.deck=deck}
  func navigate(_ raw:String){document=URL(string:raw)}
  var ticket:PeerTicket? {
    guard let deck,let page=deck.page,!page.hasClosed else {return nil}
    return PeerTicket(document,displayed:page.url,source:deck.context,generation:generation)
  }
  var granted:Bool {authorized != nil && authorized==ticket}
  @discardableResult func grant(_ allowed:Bool,ticket request:PeerTicket)->Bool {
    guard request==ticket,!fixture else {return false}
    authorized=allowed ? request:nil
    disconnect(request.source)
    deck?.page?.objectWillChange.send()
    return true
  }
  private func disconnect(_ source:Int){
    guard let worker=workers[source] else {return}
    for id in worker.clients {reply(["id":id,"event":"lost"],source)}
    stop(source)
  }
  func stop(_ source:Int?=nil) {
    if source==nil {authorized=nil;document=nil;generation=UUID()}
    for id in Array(workers.keys) where source==nil||source==id {
      workers.removeValue(forKey:id)?.stop();released+=1
    }
  }
  func handle(_ raw:String,_ message:Object,source:Int,id:Int) {
    guard let deck,let action=message["action"] as? String,let page=deck.page,!page.hasClosed else {return}
    func reject(_ kind:String){
      if let seq=message["seq"] as? Int,seq>0 {
        reply(["seq":seq,"id":id,"error":kind],source)
      }
    }
    if action=="open" {
      guard workers[source]?.clients.contains(id) != true,peerCount<8 else {reject("OperationError");return}
      if workers[source]==nil {
        guard workers.count<4,let worker=PeerWorker(network:source==deck.context && granted) else {reject("OperationError");return}
        workers[source]=worker;launched+=1
        if fixture {testProcesses.append(worker.process)}
        worker.lost={ [weak self,weak worker] in
          if let self,let worker,self.workers[source]===worker {self.disconnect(source)}
        }
        worker.event={ [weak self,weak worker] obj,done in
          guard let self,let worker,self.workers[source]===worker,let key=obj["id"] as? Int,worker.clients.contains(key) else {done();return}
          self.received+=1
          self.reply(obj,source,done:done)
        }
      }
      workers[source]?.clients.insert(id)
    }
    guard let worker=workers[source],worker.clients.contains(id) else {reject("InvalidStateError");return}
    if !worker.send(raw) {reject("OperationError");disconnect(source);return}
    if action=="close" {
      worker.clients.remove(id)
      if worker.clients.isEmpty {stop(source)}
    }
  }
  private func reply(_ obj:Object,_ source:Int,done:(()->Void)?=nil) {
    guard let deck,let p=deck.page,!p.hasClosed,source>0,source==deck.context || deck.frameMap.children[source] != nil,
          let data=try? JSONSerialization.data(withJSONObject:obj) else {done?();return}
    let text="window.__barcPeerEvent?.("+String(decoding:data,as:UTF8.self)+")"
    p.command("signal",["x":source,"text":text]) {_ in done?()}
  }
}
