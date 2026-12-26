import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct Quotation {
  let passage:String,page:String,jump:String,details:Bool
  init?(_ text:String,address:String) {
    guard text.utf8.count<=100_000,let parts=URLComponents(string:address),
          ["https","http"].contains(parts.scheme?.lowercased() ?? ""),
          parts.host?.isEmpty==false,parts.user==nil,parts.password==nil,
          let block=SharedLink.quote(address,selection:text),let target=block.split(separator:"\n").last else {return nil}
    passage=text
    page=address
    jump=String(target)
    details=parts.percentEncodedQuery != nil || parts.percentEncodedFragment != nil
  }
  func reviewed(_ original:Bool)->Quotation? {
    if !details || original {return self}
    guard var url=URLComponents(string:page) else {return nil}
    url.percentEncodedQuery=nil
    url.percentEncodedFragment=nil
    return url.string.flatMap {Quotation(passage,address:$0)}
  }
  var plain:String {"“\(passage)”\n\(jump)\n\(page)"}
  var html:String {
    func safe(_ value:String)->String {
      value.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;")
        .replacingOccurrences(of:">",with:"&gt;").replacingOccurrences(of:"\"",with:"&quot;")
    }
    return """
    <!doctype html>
    <html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'">
    <title>Barc • Quote</title>
    <style>
    body { margin:10vh auto; padding:2rem; max-width:42rem; color-scheme:light dark; font:16px system-ui; overflow-wrap:anywhere }
    blockquote { margin:2rem 0; font:1.75rem/1.48 Georgia,serif; white-space:pre-wrap }
    b { font:bold 2rem Georgia }
    a { color:inherit; display:block; margin-top:1rem }
    </style></head><body><b>B</b><blockquote>\(safe(passage))</blockquote>
    <a href="\(safe(jump))" rel="noreferrer">Find the quote on the page</a>
    <a href="\(safe(page))" rel="noreferrer">\(safe(page))</a></body></html>
    """
  }
}

@MainActor final class QuoteReview:ObservableObject {
  let quote:Quotation
  weak var owner:Store?
  weak var panel:QuotePanel?
  @Published var original=false
  @Published var error=false
  var reviewed:Quotation? {quote.reviewed(original)}
  init(_ quote:Quotation,owner:Store) {self.quote=quote;self.owner=owner}
  func close() {
    if let panel {
      if let parent=panel.sheetParent {parent.endSheet(panel)}
      else {panel.orderOut(nil)}
    }
    if owner?.quoteReview===self {owner?.quoteReview=nil}
  }
  func copy() {
    guard let reviewed,let board=owner?.imageBoard else {return}
    SharedLink.write(reviewed.plain,to:board)
    close()
  }
  func export() {
    guard let panel,let value=reviewed,!fixture else {return}
    let save=NSSavePanel()
    save.allowedContentTypes=[.html]
    save.nameFieldStringValue="Barc Quote.html"
    save.beginSheetModal(for:panel) { [weak self] response in
      guard response == .OK,let file=save.url else {return}
      do {
        try Data(value.html.utf8).write(to:file,options:.atomic)
        self?.close()
      } catch {self?.error=true}
    }
  }
}
final class QuotePanel:NSPanel {
  weak var review:QuoteReview?
  override func cancelOperation(_ sender:Any?) {review?.close()}
  override func keyDown(with event:NSEvent) {
    if event.keyCode==53 {review?.close()}
    else if [36,76].contains(event.keyCode) {review?.copy()}
    else {super.keyDown(with:event)}
  }
}

extension Store {
  @MainActor func shareQuote() {
    guard quoteReview==nil,let page=capturePage,let address=frontPage?.url,
      let window,window.attachedSheet==nil else {return}
    let revision=page.documentRevision
    page.readExcerpt(limit:100000) { [weak page,weak self,weak window] text in
      guard let self,let page,let window,self.window===window,self.capturePage===page,
        page.documentRevision==revision,self.frontPage?.url==address,window.attachedSheet==nil,self.quoteReview==nil else {return}
      guard let text,let quote=Quotation(text,address:address) else {
        self.notice="Select a shorter passage on a web page to share."
        return
      }
      let review=QuoteReview(quote,owner:self)
      var style:NSWindow.StyleMask=[.titled]
      if fixture {style.insert(.nonactivatingPanel)}
      let sheet=QuotePanel(contentRect:CGRect(x:0,y:0,width:540,height:470),styleMask:style,backing:.buffered,defer:false)
      sheet.isReleasedWhenClosed=false
      sheet.title="Share Selected Quote"
      if fixture {sheet.alphaValue=0;sheet.ignoresMouseEvents=true}
      sheet.contentView=NSHostingView(rootView:QuoteSheet(review:review))
      review.panel=sheet
      sheet.review=review
      self.quoteReview=review
      window.beginSheet(sheet) { [weak self,weak review] _ in
        if self?.quoteReview===review {self?.quoteReview=nil}
      }
    }
  }
}

struct QuoteSheet:View {
  @ObservedObject var review:QuoteReview
  var body:some View {
    VStack(alignment:.leading,spacing:14) {
      ScrollView {
        Text(verbatim:review.quote.passage).font(.system(size:19,design:.serif)).textSelection(.enabled)
          .frame(maxWidth:.infinity,alignment:.leading).padding(16)
      }.background(.background,in:RoundedRectangle(cornerRadius:12))
      if review.quote.details {
        Toggle("Include the original query and fragment",isOn:$review.original)
        Text("These can reveal search terms or private access links. Removing them may change the destination.")
          .fixedSize(horizontal:false,vertical:true).foregroundStyle(.secondary).font(.caption)
      }
      ScrollView {
        if let item=review.reviewed {
          VStack(alignment:.leading,spacing:5) {
            Text(verbatim:item.page)
            Text(verbatim:item.jump)
          }.frame(maxWidth:.infinity,alignment:.leading)
        } else {Text("Barc couldn’t prepare these links.")}
      }.frame(height:76).font(.callout).textSelection(.enabled)
      Text("Anyone with a copy can read this quote and both links. Review the text and addresses before sharing.")
        .fixedSize(horizontal:false,vertical:true).foregroundStyle(.secondary).font(.caption)
      HStack {
        Button("Cancel") {review.close()}.keyboardShortcut(.cancelAction)
        Spacer()
        if let item=review.reviewed {
          Button("Save HTML…") {review.export()}
          ShareLink(item:item.plain)
          Button("Copy") {review.copy()}.keyboardShortcut(.defaultAction)
        }
      }
    }.padding(24).frame(width:540,height:470)
      .alert("Barc couldn’t save this quote.",isPresented:$review.error) {Button("OK") {}}
  }
}
