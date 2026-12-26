import SwiftUI

struct ReadingStyle:Equatable {
  static let stops=[14,15,17,19,21,23,26,29,32]
  let font:String,theme:String,width:String,size:Int
  init(_ settings:BrowserSettings) {
    font=settings.readerFont=="sans" ? "sans":"serif"
    width=settings.readerWidth ?? "medium"
    theme=settings.readerTheme ?? "automatic"
    size=settings.readerSize.flatMap {Self.stops.contains($0) ? $0:nil} ?? 19
  }
  var widthInPixels:Int {width=="narrow" ? 560:width=="wide" ? 840:680}
  func adjacent(_ step:Int)->Int {
    let position=Self.stops.firstIndex(of:size) ?? 3
    return Self.stops[min(max(0,position+step),Self.stops.count-1)]
  }
  func css(dark:Bool)->String {
    let colors:[String]
    switch theme {
    case "sepia":colors=["#f5ecd9","#433422","#8c7a62","#9a5410","#d6c5a3","#eee2c9"]
    case "dark":colors=["#1c1c1e","#ececee","#98989e","#7f9dff","#48484c","#27272b"]
    default:
      if dark && theme=="automatic" {colors=["#1c1c1e","#ececee","#98989e","#7f9dff","#48484c","#27272b"]}
      else {colors=["#fbfaf8","#1c1c1e","#8a8a8e","#3f6df5","#c9c6cf","#f0eef3"]}
    }
    let family=font=="sans" ? "-apple-system,system-ui,sans-serif":"ui-serif,Georgia,serif"
    return """
      html,body {background-color:\(colors[0]);color:\(colors[1])}
      body {font-size:\(size)px;font-family:\(family)}
      main {max-width:\(widthInPixels)px}
      .by,figcaption {color:\(colors[2])}
      a {color:\(colors[3])}
      blockquote,td,th {border-color:\(colors[4])}
      pre {background:\(colors[5])}
      """
  }
}

struct ReadingArticle {
  let title:String
  let byline:String
  let site:String
  let html:String
  init?(_ result:Object) {
    title=result.textAt("title")
    site=result.textAt("site")
    byline=result.textAt("byline")
    html=result.textAt("html")
    if html.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || html.utf8.count>8_388_608 {return nil}
  }
  private func escape(_ value:String)->String {
    value.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;")
      .replacingOccurrences(of:">",with:"&gt;").replacingOccurrences(of:"\"",with:"&quot;")
  }
  func document(_ css:String)->String {
    let credit=escape([site,byline].filter {!$0.isEmpty}.joined(separator:" · "))
    return """
    <!doctype html><html><head><meta charset=utf-8>
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data: http: https:; base-uri 'none'; form-action 'none'">
    <meta name="referrer" content="no-referrer">
    <title>\(escape(title))</title>
    <style>
    body {margin:0; padding:50px 22px 120px; line-height:1.62}
    main {margin:0 auto; overflow-wrap:break-word}
    h1,h2,h3,h4,h5,h6 {line-height:1.25; margin:1.5em 0 .5em; text-wrap:balance}
    .title {font-size:clamp(1.45em,5vw,1.9em); line-height:1.2; letter-spacing:-.025em; margin:0 0 .45em}
    .by,figcaption {font: .78em/1.45 system-ui,sans-serif}
    .by {margin:0 0 1.8em}
    h2 {font-size:1.21em} h3 {font-size:1.05em}
    p {margin:0 0 1.05em}
    a {text-underline-offset:.16em; text-decoration-thickness:.06em}
    a:hover {text-decoration-thickness:.12em}
    img {max-width:100%;height:auto;border-radius:10px;margin:.4em 0}
    figure {margin:1.2em 0}
    ul,ol {padding-inline-start:1.5em}
    li+li {margin-top:.35em}
    blockquote {padding-left:16px;border-left:3px solid;margin:1.2em 0}
    pre {overflow-x:auto;font:.74em Menlo,monospace;border-radius:10px;padding:12px}
    table {display:block;border-collapse:collapse;overflow-x:auto}
    td,th {padding:6px 9px;border:1px solid}
    </style><style id="reading-style">\(css)</style>
    </head><body><main><h1 class="title">\(escape(title))</h1>
    \(credit.isEmpty ? "":"<p class=\"by\">\(credit)</p>")
    \(html)
    </main></body></html>
    """
  }
}
