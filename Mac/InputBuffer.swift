import Foundation

// Cut the native browser pipe into zero-delimited messages. Search only
// freshly arrived bytes. A screenshot can span hundreds of pipe reads.
struct PipeMessages {
  private var partial = Data()
  private(set) var status = true
  let limit: Int
  init(limit: Int = 64 * 1024 * 1024) { self.limit = limit }
  @discardableResult
  mutating func consume(_ chunk:Data, receive:(Data)->Void) -> Bool {
    guard status else {return false}
    var offset=chunk.startIndex
    while offset < chunk.endIndex {
      let next=chunk.withUnsafeBytes { raw -> Int in
        guard let base=raw.baseAddress,
              let zero=memchr(base.advanced(by:offset-chunk.startIndex),0,chunk.endIndex-offset)
        else {return chunk.endIndex}
        return chunk.startIndex+base.distance(to:UnsafeRawPointer(zero))
      }
      guard next-offset <= limit-partial.count else {
        partial.removeAll()
        status=false
        return false
      }
      if next == chunk.endIndex {
        partial.append(contentsOf:chunk[offset..<next])
        break
      }
      if partial.isEmpty {
        if offset<next {receive(chunk[offset..<next])}
      } else {
        partial.append(contentsOf:chunk[offset..<next])
        receive(partial)
        if partial.count > 2*1024*1024 {partial=Data()}
        else {partial.removeAll(keepingCapacity:true)}
      }
      offset=next+1
    }
    return true
  }
}
