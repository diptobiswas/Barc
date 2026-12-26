import AppKit

enum NoteTool:Int,CaseIterable {
  case heading,bold,italic,code,bullets,numbers,link
  var title:String {["Heading","Bold","Italic","Code","Bulleted list","Numbered list","Link"][rawValue]}
  var symbol:String {["textformat.size","bold","italic","chevron.left.forwardslash.chevron.right","list.bullet","list.number","link"][rawValue]}
  func formatted(_ selection:String)->(String,NSRange) {
    let input=Array(selection.utf8)
    var output=[UInt8](repeating:0,count:input.count+48)
    var count=barc_note_mark(input,input.count,UInt32(rawValue),&output,output.count)
    if count>output.count {
      output=[UInt8](repeating:0,count:Int(count))
      count=barc_note_mark(input,input.count,UInt32(rawValue),&output,output.count)
    }
    let text=String(decoding:output.prefix(Int(count)),as:UTF8.self)
    let n=selection.isEmpty ? 4:selection.utf16.count
    switch self {
    case .link:return (text,NSRange(location:n+3,length:"https://example.com".utf16.count))
    case .numbers,.bullets:return (text,NSRange(location:self == .numbers ? 3:2,length:selection.isEmpty ? 4:0))
    default:return (text,NSRange(location:self == .italic || self == .code ? 1:2,length:n))
    }
  }
}

enum NoteMarkdown {
  static func link(_ attribute:Any)->URL? {
    let url=(attribute as? URL) ?? (attribute as? String).flatMap {URL(string:$0)}
    guard let url,["http","https"].contains(url.scheme?.lowercased() ?? ""),
      url.host?.isEmpty==false,url.user==nil,url.password==nil else {return nil}
    return url
  }
  static func source(_ input:NSAttributedString)->String {
    var result=""
    input.enumerateAttributes(in:NSRange(location:0,length:input.length)) { attrs,r,_ in
      var run=(input.string as NSString).substring(with:r).replacingOccurrences(of:"\u{fffc}",with:"[Attachment omitted]")
      if let f=attrs[.font] as? NSFont {
        let traits=f.fontDescriptor.symbolicTraits
        let style=(traits.contains(.bold) ? "**":"")+(traits.contains(.italic) ? "*":"")
        run=style+run+style
      }
      if let raw=attrs[.link],let url=link(raw) {run="["+run+"]("+url.absoluteString+")"}
      result+=run
    }
    return result
  }
  static func render(_ input:String)->NSAttributedString {
    let result=NSMutableAttributedString()
    let options=AttributedString.MarkdownParsingOptions(interpretedSyntax:.inlineOnlyPreservingWhitespace,
                                                         failurePolicy:.returnPartiallyParsedIfPossible)
    for (i,line) in input.components(separatedBy:"\n").enumerated() {
      if i>0 {result.append(NSAttributedString(string:"\n"))}
      let n=line.prefix(while:{$0=="#"}).count
      let title=(1...6).contains(n) && line.dropFirst(n).first==" "
      let text=title ? String(line.dropFirst(n+1)):line.hasPrefix("- ") ? "•  "+String(line.dropFirst(2)):line
      let pointSize=title ? max(17,26-2*CGFloat(n)):15
      let parsed=(try? AttributedString(markdown:text,options:options)) ?? AttributedString(text)
      for run in parsed.runs {
        let flags=run.inlinePresentationIntent ?? []
        let style:NSFont.Weight=(title || flags.contains(.stronglyEmphasized)) ? .bold:.regular
        var face=flags.contains(.code) ? NSFont.monospacedSystemFont(ofSize:pointSize-1,weight:style):
          NSFont.systemFont(ofSize:pointSize,weight:style)
        if flags.contains(.emphasized) {face=NSFontManager.shared.convert(face,toHaveTrait:.italicFontMask)}
        var attributes:[NSAttributedString.Key:Any]=[.font:face,.foregroundColor:NSColor.labelColor]
        if let url=run.link,let valid=link(url) {attributes[.link]=valid}
        // Never copy run attachments, image providers or HTML into the text system.
        let words=String(parsed[run.range].characters)
        result.append(NSAttributedString(string:words,attributes:attributes))
      }
    }
    return result
  }
}

final class MarkdownView:NSTextView {
  var notice:((String)->Void)?
  weak var owner:Store?
  // Keep menu actions independent even when Accessibility triggers two in
  // the same run loop. Let ordinary typing retain AppKit's own coalescing.
  func replaceAsOneEdit(_ string:String,at range:NSRange) {
    breakUndoCoalescing()
    let manager=undoManager
    let own=manager?.groupingLevel==0 && manager?.groupsByEvent==true
    if own {
      manager?.groupsByEvent=false
      manager?.beginUndoGrouping()
    }
    insertText(string,replacementRange:range)
    breakUndoCoalescing()
    if own {
      manager?.endUndoGrouping()
      manager?.groupsByEvent=true
    }
  }
  override func paste(_ sender:Any?) {
    guard let board=owner?.imageBoard else {return}
    if let bytes=board.data(forType:.rtf),bytes.count<8*1024*1024,let rtf=NSAttributedString(rtf:bytes,documentAttributes:nil) {
      replaceAsOneEdit(NoteMarkdown.source(rtf),at:selectedRange())
      notice?("Pasted text, emphasis and web links. Other styling and attachments are omitted.")
    } else if let words=board.string(forType:.string) {
      replaceAsOneEdit(words,at:selectedRange())
      if board.types?.contains(.html)==true {notice?("Pasted text only. HTML styling is omitted.")}
    } else {notice?("Paste text or Markdown. File attachments are unsupported.")}
  }
  func format(_ tool:NoteTool) {
    let range=selectedRange()
    guard range.location != NSNotFound,NSMaxRange(range)<=string.utf16.count else {return}
    let (replacement,select)=tool.formatted((string as NSString).substring(with:range))
    replaceAsOneEdit(replacement,at:range)
    setSelectedRange(NSRange(location:range.location+select.location,length:select.length))
    window?.makeFirstResponder(self)
  }
}
