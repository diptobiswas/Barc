import Foundation
import AudioToolbox

// Read audio from memory only. Do not hand off a website URL, open a file,
// or resolve a playlist. Each decode is capped in both bytes and frames.
private final class EncodedInput {
  let data:Data
  init(_ bytes:Data) {data=bytes}
}
private let readAudio:AudioFile_ReadProc = { raw,offset,count,output,actual in
  guard offset>=0 else {return kAudio_ParamError}
  let data=Unmanaged<EncodedInput>.fromOpaque(raw).takeUnretainedValue().data
  let at=min(data.count,Int(offset))
  let n=min(Int(count),data.count-at)
  if n>0 {
    data.withUnsafeBytes { src in
      output.copyMemory(from:src.baseAddress!.advanced(by:at),byteCount:n)
    }
  }
  actual.pointee=UInt32(n)
  return noErr
}
private let sizeAudio:AudioFile_GetSizeProc = { raw in
  return Int64(Unmanaged<EncodedInput>.fromOpaque(raw).takeUnretainedValue().data.count)
}
enum AudioDecode {
  static func wave(_ bytes:Data)->Data? {
    guard (12...(8<<20)).contains(bytes.count) else {return nil}
    let encoded=EncodedInput(bytes)
    defer {withExtendedLifetime(encoded){}}
    var file:AudioFileID?
    guard AudioFileOpenWithCallbacks(Unmanaged.passUnretained(encoded).toOpaque(),readAudio,nil,sizeAudio,nil,0,&file)==noErr,
          let file else {return nil}
    defer {AudioFileClose(file)}
    var decoder:ExtAudioFileRef?
    guard ExtAudioFileWrapAudioFileID(file,false,&decoder)==noErr,let decoder else {return nil}
    defer {ExtAudioFileDispose(decoder)}
    var original=AudioStreamBasicDescription()
    var size=UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
    guard ExtAudioFileGetProperty(decoder,kExtAudioFileProperty_FileDataFormat,&size,&original)==noErr,
          original.mSampleRate.isFinite,(8000...192000).contains(original.mSampleRate),
          (1...2).contains(original.mChannelsPerFrame) else {return nil}
    let rate=UInt32(original.mSampleRate.rounded()),channels=original.mChannelsPerFrame
    let stride=channels*4
    var format=AudioStreamBasicDescription(mSampleRate:Double(rate),mFormatID:kAudioFormatLinearPCM,
      mFormatFlags:kAudioFormatFlagIsFloat|kAudioFormatFlagIsPacked,mBytesPerPacket:stride,
      mFramesPerPacket:1,mBytesPerFrame:stride,mChannelsPerFrame:channels,mBitsPerChannel:32,mReserved:0)
    guard ExtAudioFileSetProperty(decoder,kExtAudioFileProperty_ClientDataFormat,size,&format)==noErr else {return nil}
    var data=Data(),block=Data(count:Int(stride)*4096)
    let start=ProcessInfo.processInfo.systemUptime
    while true {
      var count:UInt32=4096
      let status=block.withUnsafeMutableBytes { memory->OSStatus in
        var list=AudioBufferList(mNumberBuffers:1,mBuffers:AudioBuffer(mNumberChannels:channels,
          mDataByteSize:UInt32(memory.count),mData:memory.baseAddress))
        return ExtAudioFileRead(decoder,&count,&list)
      }
      guard status==noErr,count<=4096,ProcessInfo.processInfo.systemUptime-start<8 else {return nil}
      if count==0 {break}
      guard data.count+Int(count*stride)<=(32<<20)-44 else {return nil}
      data.append(block.prefix(Int(count*stride)))
    }
    guard !data.isEmpty else {return nil}
    var output=Data("RIFF".utf8)
    func append<T:FixedWidthInteger>(_ n:T){withUnsafeBytes(of:n.littleEndian){output.append(contentsOf:$0)}}
    append(UInt32(data.count+36))
    output.append(contentsOf:"WAVEfmt ".utf8)
    append(UInt32(16));append(UInt16(3));append(UInt16(channels))
    append(rate);append(rate*stride);append(UInt16(stride));append(UInt16(32))
    output.append(contentsOf:"data".utf8)
    append(UInt32(data.count));output.append(data)
    return output
  }
}
