import SwiftUI
import UniformTypeIdentifiers

enum SidebarExport:String,CaseIterable,Identifiable {
  case bookmarks = "Barc Bookmarks.html", markdown = "Barc Data Export.md"
  var id:Self {self}
  var title:String {self == .bookmarks ? "Export Bookmarks…":"Export Data…"}

  /// All positions come from the live sidebar. Never include archived tabs,
  /// form state, cookies, browsing history, or the contents of documents.
  func text(_ state:Workspace)->String {
    var lines=[String]()
    let html=self == .bookmarks
    func clean(_ s:String)->String {
      s.components(separatedBy:.newlines).joined(separator:" ")
    }
    func escaped(_ s:String)->String {
      clean(s).replacingOccurrences(of:"&",with:"&amp;")
        .replacingOccurrences(of:"<",with:"&lt;").replacingOccurrences(of:">",with:"&gt;")
        .replacingOccurrences(of:"\"",with:"&quot;").replacingOccurrences(of:"'",with:"&apos;")
    }
    func start(_ title:String,_ depth:Int) {
      if html {
        lines.append("<DT><H3>\(escaped(title))</H3>")
        lines.append("<DL><p>")
      } else {
        if !lines.isEmpty {lines.append("")}
        lines.append(String(repeating:"#",count:depth)+" "+clean(title))
      }
    }
    func end() {if html {lines.append("</DL><p>")}}
    func append(_ t:Tab) {
      let address=t.rank>0 && !t.home.isEmpty ? t.home:t.url
      guard t.kind=="page",let url=ImportReader.web(address),url.user==nil,url.password==nil else {return}
      if html {
        let title=t.name.isEmpty ? url.host ?? address:t.name
        lines.append("<DT><A HREF=\"\(escaped(url.absoluteString))\">\(escaped(title))</A>")
      } else {lines.append("- "+url.absoluteString)}
    }
    if html {
      lines=["<!DOCTYPE NETSCAPE-Bookmark-file-1>",
        "<META HTTP-EQUIV=\"Content-Type\" CONTENT=\"text/html; charset=UTF-8\">",
        "<TITLE>Barc Bookmarks</TITLE>","<H1>Barc Bookmarks</H1>","<DL><p>"]
    }
    let live=Dictionary(grouping:state.tabs.filter {$0.archived==0},by:\.space)
    let all=Dictionary(grouping:state.folders ?? [],by:\.space)
    for (i,space) in state.spaces.enumerated() {
      start(space.name.isEmpty ? "Space \(i+1)":space.name,1)
      if !html {start("Favorites",2)}
      let tabs=live[space.id,default:[]]
      let pinned=Dictionary(grouping:tabs.filter {$0.rank==1},by:{$0.folderID ?? 0})
      let folders=Dictionary(grouping:all[space.id,default:[]],by:\.parent)
      var done=Set<Int>()
      func nested(_ id:Int,_ depth:Int) {
        guard depth<64 else {return}
        for f in folders[id,default:[]] where done.insert(f.id).inserted {
          start(f.name,depth)
          for t in pinned[f.id,default:[]] {append(t)}
          nested(f.id,depth+1)
          end()
        }
      }
      for t in tabs where t.rank==2 {append(t)}
      for t in pinned[0,default:[]] {append(t)}
      if !html {for t in tabs where t.rank==0 {append(t)}}
      nested(0,2)
      end()
    }
    end()
    return lines.joined(separator:"\n")+"\n"
  }
  @MainActor func save(_ m:Store,in window:NSWindow?) {
    guard !fixture,!m.isPrivate,!m.isolatedList,let window else {return}
    let panel=NSSavePanel()
    panel.title=title
    panel.nameFieldStringValue=rawValue
    panel.message=self == .bookmarks ?
      "This file contains the names and full addresses of your Favorites and pinned tabs across Spaces." :
      "This file contains full addresses from all Spaces, including Today. Keep it private."
    panel.allowedContentTypes=self == .bookmarks ? [.html]:[UTType(filenameExtension:"md") ?? .plainText]
    panel.beginSheetModal(for:window) { answer in
      guard answer == .OK,let url=panel.url else {return}
      do {try Data(text(m.state).utf8).write(to:url,options:.atomic)}
      catch {window.presentError(error)}
    }
  }
}
