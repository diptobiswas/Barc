import AppKit
import SwiftUI

struct PagePalette:Equatable {
  let colors:[UInt32]
  let dark:Bool
  static let slots=[
    "title","subtitle","background","backgroundExtra","foregroundPrimary","foregroundSecondary",
    "foregroundTertiary","focus","hover","cutoutColor","maxContrastColor","minContrastColor"
  ]
  var declarations:String {
    guard let first=colors.first else {return ""}
    var values=Array(repeating:UInt32(0),count:Self.slots.count)
    guard values.withUnsafeMutableBufferPointer({barc_tones(first,dark,$0.baseAddress,$0.count)}) else {return ""}
    var entries=zip(Self.slots,values).map { name,value in
      "--arc-palette-"+name+String(format:": #%08X;",value)
    }
    for (i,c) in colors.prefix(3).enumerated() {
      let suffix=colors.count==1 ? "simple-color":"gradient-color\(i)"
      entries.append("--arc-background-"+suffix+String(format:": #%06XFF;",c))
    }
    return ":root { "+entries.joined(separator:" ")+" }"
  }
}

// Blood applies these properties directly during cascade construction.
// Document scripts keep their own stylesheet list and global object.
final class PageTheme {
  private var live=false
  private var desired:PagePalette?
  private var installed:PagePalette?
  func attach(_ page:Page) {
    live=true
    update(page,desired)
  }
  func update(_ page:Page,_ palette:PagePalette?) {
    desired=palette
    guard live,desired != installed,!page.hasClosed else {return}
    installed=palette
    page.command("pageTheme",["text":palette?.declarations ?? ""])
  }
}

extension Store {
  func theme(_ p:Page) {
    guard state.flag("themeData",true),!isPrivate else {
      p.colorSheet.update(p,nil)
      return
    }
    let scheme:ColorScheme=window?.effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua ? .dark:.light
    let tab=state.tab(p.tabID)
    let owner=tab?.rank==2 ? state.space : state.spaces.first(where:{$0.id==tab?.space}) ?? state.space
    let theme=owner.colors
    p.colorSheet.update(p,PagePalette(colors:theme.paint(scheme).colors,dark:theme.isDark(scheme)))
  }
  func syncThemes() {
    for p in pages.values {theme(p)}
    if let peek {theme(peek)}
    for p in peeks.parked.values {theme(p)}
  }
}

extension Page {
  var factor:Double {
    switch zoom {
    case 33:return 1.0/3
    case 67:return 2.0/3
    default:return Double(zoom)/100
    }
  }
  func nextZoom(_ step:Int)->Int {
    Int(barc_zoom_step(UInt32(zoom),Int32(step.signum())))
  }
}
