import SwiftUI

struct TileGeometry {
  let width:CGFloat, gap:CGFloat, height:CGFloat, count:Int, columns:Int, stretch:Bool

  init(width:CGFloat,count:Int,settings s:Workspace) {
    self.width=max(0,width)
    self.count=count
    let limit=s.favoriteLimit, narrow=s.flag("narrowSidebar")
    columns=Int(barc_favorite_columns(UInt32(max(0,min(width,4096))),UInt32(count),UInt32(limit),narrow))
    let dense=limit>4 || narrow
    gap=dense ? 6:8
    stretch=s.flag("stretchLastFavoritesRow")
    let target=((47-(40-s.rowHeight)*11/8)*s.sidebarScale).rounded()
    let tile=((width-gap*CGFloat(columns-1))/CGFloat(columns)).rounded(.down)
    height=dense ? max(1,min(target,tile)):target
  }
  var rows:Int {(count+columns-1)/columns}
  var size:CGSize { CGSize(width:width,height:max(0,CGFloat(rows)*(gap+height)-gap)) }

  func tile(_ index:Int) -> CGRect {
    let row=index/columns
    let slots=stretch ? max(1,min(columns,count-row*columns)):columns
    let w=max(0,(width+gap)/CGFloat(slots)-gap)
    let x=(2*CGFloat(index%columns)*(w+gap)).rounded()/2
    return CGRect(x:x,y:CGFloat(row)*(height+gap),width:w,height:height)
  }
}

private struct FavoriteLayout:Layout {
  var settings:Workspace

  func sizeThatFits(proposal:ProposedViewSize,subviews:Subviews,cache:inout ()) -> CGSize {
    let width=proposal.width.flatMap{$0.isFinite ? $0:nil} ?? CGFloat(settings.prefs.width-16)
    return TileGeometry(width:width,count:subviews.count,settings:settings).size
  }

  func placeSubviews(in box:CGRect,proposal:ProposedViewSize,subviews:Subviews,cache:inout ()) {
    let grid=TileGeometry(width:box.width,count:subviews.count,settings:settings)
    for (index,view) in subviews.enumerated() {
      let frame=grid.tile(index).offsetBy(dx:box.minX,dy:box.minY)
      view.place(at:frame.origin,anchor:.topLeading,proposal:ProposedViewSize(frame.size))
    }
  }
}

struct FavoriteGrid:View {
  @ObservedObject var m:Store
  var favorites:[Tab]
  var body:some View {
    FavoriteLayout(settings:m.state) {
      ForEach(favorites) { item in FavoriteButton(m:m,item:item) }
    }
    .padding(.leading,-2).padding(.trailing,4)
  }
}

struct FavoriteButton:View {
  @ObservedObject var m:Store
  let item:Tab
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var over=false
  @State private var dropping=false
  @State private var tileBounds:CGRect = .zero
  var active:Bool { m.state.shown.contains(item.id) }
  var dark:Bool {scheme == .dark}
  var border:Color { SiteArt.highlight(item.favicon) ?? Color(white:dark ? 0.95:0.11) }
  var floating:Bool {m.hasPeek(item.id)}
  var glyph:CGFloat {(16*m.state.sidebarScale).rounded()}
  var shape:RoundedRectangle {RoundedRectangle(cornerRadius:12,style:.continuous)}
  var muted:Bool {item.muted}
  var sound:Bool {muted || m.pages[item.id]?.isPlaying==true}
  var back:Color {
    if active || over || dropping {return Color.white.opacity(dark ? 0.18:0.55)}
    return dark ? Color.white.opacity(0.08):Color.black.opacity(0.046)
  }

  private var symbol:some View {
    GeometryReader { geo in
      SiteIcon(favicon:item.favicon,symbol:item.symbol,size:glyph)
        .font(.system(size:glyph,weight:.medium))
        .modifier(LastIcon(marked:m.highlighted(item.id)))
        .opacity(m.faded(item) ? 0.46:1)
        .frame(width:glyph,height:glyph)
        .offset(x:floor((geo.size.width-glyph)/2),y:floor((geo.size.height-glyph)/2))
    }
  }

  private var tile:some View {
    Button {
      m.endFavoriteCard()
      let ev=NSApp.currentEvent
      let mouse=ev?.type == .leftMouseUp || ev?.type == .leftMouseDown
      m.favoritePress(item.id,clicks:mouse ? ev?.clickCount ?? 1:1,modifiers:ev?.modifierFlags ?? [])
    } label: {
      symbol
        .background(shape.fill(back).shadow(color:.black.opacity(active ? 0.1:0),radius:2,y:1))
        .overlay {
          if active || dropping {
            shape.strokeBorder(dropping ? Color.accentColor:border.opacity(0.5),lineWidth:2)
          }
        }
        .contentShape(shape)
    }.buttonStyle(.plain)
    .accessibilityLabel(item.name)
    .accessibilityAddTraits(active ? [.isSelected]:[])
    .contextMenu {TabMenu(m:m,t:item)}
    .onDrag {m.endFavoriteCard();return m.tabProvider(item.id)}
    .onDrop(of:[.barcTab],isTargeted:$dropping) {providers in
      m.receiveTab(providers) {id in m.send("before",id,"","",item.id)}
    }
  }

  @ViewBuilder private var indicators:some View {
    let badge=m.badge(item)
    Circle().fill(badge == .x ? Color(white:dark ? 1:0.267):Color(red:234/255,green:67/255,blue:53/255))
      .frame(width:5,height:5)
      .opacity(badge==nil ? 0:1)
      .animation(reduced ? nil:.easeOut(duration:0.30),value:badge)
      .padding(8)
      .allowsHitTesting(false)
      .accessibilityLabel("Unread activity")
  }

  var body:some View {
    tile
      .overlay(alignment:.topTrailing) { indicators }
      .overlay(alignment:.bottomTrailing) {
        Image(systemName:"rectangle.on.rectangle.circle.fill")
          .symbolRenderingMode(.palette).foregroundStyle(.white,Color.blue)
          .font(.system(size:16,weight:.medium))
          .scaleEffect(floating ? 1:0.1)
          .opacity(floating ? 1:0)
          .animation(reduced ? nil:(floating ? .spring(response:0.4,dampingFraction:0.6):.easeIn(duration:0.1)),value:floating)
          .padding(3).allowsHitTesting(false).accessibilityLabel("Peek")
      }
      .overlay(alignment:.bottomLeading) {
        if sound {
          Button {m.send("mute",item.id)} label:{
            Image(systemName:muted ? "speaker.slash.fill":"speaker.wave.2.fill")
              .font(.system(size:10,weight:.semibold)).frame(width:20,height:20)
              .background(.regularMaterial,in:Circle()).contentShape(Circle())
          }.buttonStyle(.plain).help(muted ? "Unmute Tab":"Mute Tab")
            .accessibilityLabel(muted ? "Unmute Tab":"Mute Tab")
            .padding(2)
        }
      }
      .help(item.name)
      .onGeometryChange(for:CGRect.self) { $0.frame(in:.named("BarcViewport")) } action: {
        tileBounds=$0
        m.tiles.bounds[item.id]=$0
      }
      .onDisappear {if m.tiles.bounds[item.id]==tileBounds {m.tiles.bounds[item.id]=nil}}
      .onHover { inside in
        over=inside
        if inside {m.hoverFavorite(item.id,anchor:tileBounds)}
        else {m.leaveFavorite(item.id)}
      }
  }
}
