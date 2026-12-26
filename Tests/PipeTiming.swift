import Foundation

@main
struct PipeTiming {
  static func old(_ chunks:[Data]) -> Int {
    var ret=0, partial=Data()
    for part in chunks {
      partial.append(part)
      while let end=partial.firstIndex(of:0) {
        let raw=partial[..<end]
        ret += raw.count
        partial.removeSubrange(...end)
      }
    }
    return ret
  }
  static func candidate(_ chunks:[Data]) -> Int {
    var ret=0, stream=PipeMessages()
    for part in chunks {
      precondition(stream.consume(part) {bytes in ret += bytes.count})
    }
    return ret
  }
  static func main() {
    let msg=Data("start\0🌱\0\0end\0".utf8)
    for length in 1...msg.count {
      var parts=[Data](), stream=PipeMessages()
      for i in stride(from:0,to:msg.count,by:length) {
        stream.consume(msg[i..<min(i+length,msg.count)]) {parts.append($0)}
      }
      precondition(parts.map{String(decoding:$0,as:UTF8.self)}==["start","🌱","end"])
    }
    var stream=PipeMessages(limit:7), accepted=0
    precondition(stream.consume(Data("short\0abcd".utf8)){_ in accepted+=1})
    precondition(!stream.consume(Data("efgh\0".utf8)){_ in accepted+=1})
    precondition(!stream.consume(Data("a\0".utf8)){_ in accepted+=1} && accepted==1)
    for size in [18476,239972,2*1024*1024] {
      var rows=[[Double](),[Double]()]
      var packet=Data(repeating:88,count:size)
      packet.append(0)
      let chunks=stride(from:0,to:packet.count,by:8192).map { Data(packet[$0..<min($0+8192,packet.count)]) }
      for trial in 0..<13 {
        for j in 0..<2 {
          let run=(j+trial)%2
          let start=DispatchTime.now().uptimeNanoseconds
          let result=run==0 ? old(chunks):candidate(chunks)
          let end=DispatchTime.now().uptimeNanoseconds
          precondition(result==size)
          if trial>0 {rows[run].append(Double(end-start)/1e6)}
        }
      }
      print(size,"median ms",rows.map{ v in let a=v.sorted();return (a[5]+a[6])/2 })
    }
  }
}
