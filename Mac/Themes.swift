import SwiftUI
import AppKit

struct SpacePaint: Codable, Equatable {
  var colors: [UInt32] = []
  var intensity = 55
  var noise = 10
  var vibrant = false
  var angle = 125
  var solid = false
  var gradient: LinearGradient {
    let radians = Double(angle) * .pi / 180
    let dx = sin(radians)/2, dy = -cos(radians)/2
    return LinearGradient(colors:colors.map { Color(barc:$0) },
      startPoint:UnitPoint(x:0.5-dx,y:0.5-dy),endPoint:UnitPoint(x:0.5+dx,y:0.5+dy))
  }
  func values(_ value:Double) -> Int { Int(min(100,max(0,(value*100).rounded()))) }
  init(colors:[UInt32] = [],intensity:Int = 55,noise:Int = 10,vibrant:Bool = false,angle:Int = 125,solid:Bool = false) {
    self.colors=colors;self.intensity=intensity;self.noise=noise;self.vibrant=vibrant;self.angle=angle;self.solid=solid
  }
  static func rgb(_ channels:[Double]) -> UInt32 {
    channels.prefix(3).reduce(UInt32(0)) { ($0 << 8) | UInt32(min(255,max(0,($1*255).rounded()))) }
  }
  static func read(_ object:Object) -> SpacePaint? {
    let value = object.mapAt("style","color","_0")
    let gradient = value.mapAt("blendedGradient","_0")
    let single = value.mapAt("blendedSingleColor","_0")
    let solid = gradient.isEmpty
    let paint = solid ? single : gradient
    let modifiers = paint.mapAt("modifiers")
    let inputs = solid ? [paint.mapAt("baseColor")] : paint.arrayAt("baseColors")
    var result = SpacePaint()
    for color in inputs.prefix(3) {
      let rgb = ["red","green","blue"].compactMap { color[$0] as? Double }
      guard rgb.count == 3 && rgb.allSatisfy(\.isFinite) else { continue }
      result.colors.append(Self.rgb(rgb))
    }
    if result.colors.isEmpty { return nil }
    result.solid = solid
    result.vibrant = object["isVibrant"] as? Bool ?? false
    result.noise = result.values(modifiers["noiseFactor"] as? Double ?? 0)
    result.intensity = result.values(modifiers["intensityFactor"] as? Double ?? 0.55)
    return result
  }
}

struct SpacePalette: Codable,Equatable {
  var mode = "auto"
  var light = SpacePaint()
  var dark = SpacePaint()
  func isDark(_ scheme:ColorScheme) -> Bool { mode == "dark" || (mode != "light" && scheme == .dark) }
  func paint(_ scheme:ColorScheme) -> SpacePaint { isDark(scheme) ? dark : light }
  func lightInk(_ scheme:ColorScheme)->Bool {
    let paint=paint(scheme),base=isDark(scheme) ? 0.095:0.965
    if paint.colors.isEmpty {return isDark(scheme)}
    let weight=Double(paint.intensity)/100
    let alpha=paint.solid ? 0.19+0.55*weight : (paint.vibrant ? weight:min(1,0.55+weight*0.8))
    // A dark swatch can be chosen in Light mode and vice versa. Compute
    // contrast from the actual Space background, independent of page CSS.
    func channel(_ bits:UInt32)->Double {
      let color=paint.colors.reduce(0.0) { $0+Double(($1>>bits)&255)/255 }
      let c=base*(1-alpha)+alpha*color/Double(paint.colors.count)
      return c<0.04045 ? c/12.92 : pow((c+0.055)/1.055,2.4)
    }
    let level=0.2126*channel(16)+0.7152*channel(8)+0.0722*channel(0)
    return level<0.179
  }
  static let privateWindow = SpacePalette(mode:"dark",light:SpacePaint(colors:[0x141318,0x2b2638]),
    dark:SpacePaint(colors:[0x141318,0x2b2638],intensity:90,noise:14))
  static let defaults:[SpacePalette] = [
    ([0xdcebff,0xf2f7ff],[0x1e1f24,0x2c2e36]), ([0xd7d6fa,0xf6e9ec],[0x34235d,0x342e46]),
    ([0xc6f4f0,0xcde3ca],[0x133432,0x123f3b]), ([0xf9d2ed,0xefbbcb],[0x653457,0x351851]),
    ([0xe8e9eb,0xd4d6d7],[0x191b1d,0x323338]), ([0xffe7b9,0xf1d3a4],[0x473225,0x4a281e]),
    ([0xc1dbff,0xd4b9fa],[0x14233d,0x41355f]), ([0xffcb49,0xfa7a6e],[0x6c3714,0x612225])
  ].map { (pair:([UInt32],[UInt32])) in
    SpacePalette(light:SpacePaint(colors:pair.0),dark:SpacePaint(colors:pair.1,intensity:90,noise:14))
  }
  static func arc(_ raw:Object) -> SpacePalette? {
    let base = raw.mapAt("windowTheme","background")
    let one = base.mapAt("single","_0")
    if let paint = SpacePaint.read(one) {
      let mode = one.textAt("contentOverBackgroundAppearance")
      return SpacePalette(mode:["dark","light"].contains(mode) ? mode : "auto",light:paint,dark:paint)
    }
    let set = base.mapAt("appearanceBased")
    let variants = set["_0"] as? Object ?? set
    if let light = SpacePaint.read(variants.mapAt("light")), let dark = SpacePaint.read(variants.mapAt("dark")) {
      return SpacePalette(light:light,dark:dark)
    }
    return nil
  }
  // A Space can have a theme and no tabs. Its preview is a Space row only,
  // never a made-up URL or renderer.
  static func decorate(_ list:[Imported],from source:Data) -> [Imported] {
    guard let raw = try? JSONSerialization.jsonObject(with:source) as? Object else { return list }
    var rows = list, byID = Dictionary(grouping:list.indices,by:{ list[$0].key })
    for c in raw.mapAt("sidebar").arrayAt("containers") {
      guard let all = c["spaces"] as? [Any] else { continue }
      for index in all.indices {
        guard let s = all[index] as? Object else { continue }
        let name = s.textAt("title"), id = s.textAt("id")
        guard !name.isEmpty else { continue }
        let key = !id.isEmpty ? id : ((index > 0 ? all[index-1] as? String : nil) ?? name)
        let info = s.mapAt("customInfo"), palette = arc(info)
        if let entries = byID[key] {
          for i in entries { rows[i].palette = palette }
        } else if rows.count < 50000 {
          let profile = s.mapAt("profile","custom","_0").textAt("directoryBasename")
          byID[key] = [rows.count]
          rows.append(Imported(space:name,folder:"",rank:0,title:"Empty Space",url:"",spaceKey:key,
                               profile:profile,icon:info.mapAt("iconType").textAt("emoji_v2"),palette:palette,emptySpace:true))
        }
      }
    }
    return rows
  }
}

extension Space {
  var colors: SpacePalette {
    let selected = SpacePalette.defaults[min(SpacePalette.defaults.count-1,max(0,theme))]
    guard var custom = palette else { return selected }
    if custom.light.colors.isEmpty { custom.light = selected.light }
    if custom.dark.colors.isEmpty { custom.dark = selected.dark }
    return custom
  }
}

extension Store {
  var palette: SpacePalette { isPrivate ? .privateWindow : state.space.colors }
  func changePalette(_ colors:SpacePalette) {
    guard let data = try? JSONEncoder().encode(colors) else { return }
    send("palette",0,String(decoding:data,as:UTF8.self))
  }
}

private enum Grain {
  static let image: CGImage = {
    let n = 192
    var code:UInt32 = 7
    let pixels = Data((0..<(n*n)).map { _ -> UInt8 in
      code = code &* 1664525 &+ 1013904223
      return UInt8(code >> 24)
    })
    return CGImage(width:n,height:n,bitsPerComponent:8,bitsPerPixel:8,bytesPerRow:n,
      space:CGColorSpaceCreateDeviceGray(),bitmapInfo:[],provider:CGDataProvider(data:pixels as CFData)!,
      decode:nil,shouldInterpolate:false,intent:.defaultIntent)!
  }()
}

struct SpaceBackdrop: View {
  var paint: SpacePaint
  var dark: Bool
  @Environment(\.accessibilityReduceTransparency) var opaque
  var body: some View {
    ZStack {
      if (paint.vibrant || paint.solid) && !opaque { Rectangle().fill(.regularMaterial) }
      else { dark ? Color(barc:0x181820) : Color(barc:0xf6f7fa) }
      let weight = Double(paint.intensity)/100
      paint.gradient
        .saturation(paint.vibrant || paint.solid ? 1:0.3+weight)
        .opacity(paint.solid ? 0.19+0.55*weight : (paint.vibrant ? weight : min(1,0.55+weight*0.8)))
      if paint.noise > 0 {
        Image(decorative:Grain.image,scale:2).resizable(resizingMode:.tile)
          .interpolation(.none).blendMode(.overlay).opacity(Double(paint.noise)/450)
          .allowsHitTesting(false)
      }
    }
  }
}

extension Workspace {
  var rowHeight: CGFloat { CGFloat(min(44,max(28,prefs.rowHeight ?? 40))) }
  var textSize: CGFloat { CGFloat(min(16,max(11,prefs.textSize ?? 14))) }
}

private struct ThemePad: View {
  @Binding var paint: SpacePaint
  @Binding var selected: Int
  @State private var moving: Int?
  @Environment(\.accessibilityReduceMotion) private var reduced
  private let radius: CGFloat = 85
  private let center = CGPoint(x:98,y:98)
  private func components(_ hex: UInt32) -> (hue:CGFloat,saturation:CGFloat,brightness:CGFloat) {
    let color = NSColor(Color(barc:hex)).usingColorSpace(.sRGB) ?? .blue
    return (color.hueComponent,color.saturationComponent,color.brightnessComponent)
  }
  private func position(_ hex: UInt32) -> CGPoint {
    let point = components(hex), ang = 2*CGFloat.pi*point.hue
    return CGPoint(x:center.x+radius*point.saturation*cos(ang),y:center.y+radius*point.saturation*sin(ang))
  }
  private func change(_ p:CGPoint) {
    let keys = paint.colors.indices
    guard !keys.isEmpty else { return }
    func distance(_ i:Int) -> Double {
      let a = position(paint.colors[i])
      return hypot(a.x-p.x,a.y-p.y)
    }
    if moving == nil, let nearest = keys.min(by:{distance($0)<distance($1)}) {
      moving = distance(nearest) < 20 ? nearest : min(selected,paint.colors.count-1)
    }
    guard let index = moving, keys.contains(index) else { return }
    selected = index
    let dx = p.x-center.x, dy = p.y-center.y
    let theta = atan2(dy,dx)/(2 * .pi)
    let brightness = max(0.4,components(paint.colors[index]).brightness)
    let c = NSColor(srgbRed:1,green:1,blue:1,alpha:1)
    let rgb = NSColor(hue:theta < 0 ? theta+1 : theta,saturation:min(1,hypot(dx,dy)/radius),
                      brightness:brightness,alpha:1).usingColorSpace(.sRGB) ?? c
    paint.colors[index] = SpacePaint.rgb([rgb.redComponent,rgb.greenComponent,rgb.blueComponent])
  }
  var body: some View {
    ZStack {
      Circle().fill(AngularGradient(colors:[.red,.yellow,.green,.cyan,.blue,.pink,.red],center:.center))
        .overlay(Circle().fill(RadialGradient(colors:[.white,.white.opacity(0)],center:.center,startRadius:0,endRadius:radius)))
        .padding(13)
      ForEach(paint.colors.indices,id:\.self) { i in
        Circle().fill(Color(barc:paint.colors[i]))
          .overlay(Circle().stroke(.white,lineWidth:i==selected ? 3:1.5))
          .frame(width:i==selected ? 26:20,height:i==selected ? 26:20)
          .shadow(color:.black.opacity(0.4),radius:3,y:1)
          .position(position(paint.colors[i]))
      }
    }.frame(width:196,height:196).contentShape(Circle())
      .gesture(DragGesture(minimumDistance:0).onChanged { change($0.location) }.onEnded { _ in moving=nil })
      .accessibilityHidden(true)
  }
}

private struct ColorStops: View {
  @Binding var paint: SpacePaint
  @State private var selected = 0
  private func update(_ i:Int, _ color:Color) {
    guard paint.colors.indices.contains(i), let c = NSColor(color).usingColorSpace(.sRGB) else { return }
    paint.colors[i] = SpacePaint.rgb([c.redComponent,c.greenComponent,c.blueComponent])
  }
  private func add(_ opposite: Bool) {
    guard paint.colors.count < 3 else { return }
    let index = paint.colors.count
    let base = paint.colors.first ?? 0x276bfc
    let c = NSColor(Color(barc:base)).usingColorSpace(.sRGB) ?? .blue
    let offset: CGFloat = opposite ? (index==1 ? 0.5:210/360) : (index==1 ? 40/360 : -40/360)
    let v = (1 + c.hueComponent + offset).truncatingRemainder(dividingBy:1)
    paint.colors.append(base)
    update(index,Color(hue:v,saturation:max(0.2,c.saturationComponent),brightness:c.brightnessComponent))
    selected = index
    paint.solid = false
  }
  var body: some View {
    HStack(alignment:.center,spacing:14) {
      ThemePad(paint:$paint,selected:$selected)
      VStack(alignment:.leading,spacing:10) {
        ForEach(paint.colors.indices,id:\.self) { i in
          HStack {
            ColorPicker("Color \(i+1)",selection:Binding(get:{
              Color(barc:paint.colors.indices.contains(i) ? paint.colors[i] : 0)
            },set:{ update(i,$0); selected = i }),supportsOpacity:false).labelsHidden()
            TextField("Hex",text:Binding(get:{
              paint.colors.indices.contains(i) ? String(format:"#%06X",paint.colors[i]) : ""
            },set:{ text in
              let s = text.trimmingCharacters(in:CharacterSet(charactersIn:"# "))
              if s.count==6, let h = UInt32(s,radix:16), paint.colors.indices.contains(i) {
                paint.colors[i] = h; selected = i
              }
            })).font(.body.monospaced()).frame(width:86)
            if paint.colors.count > 1 {
              Tool("Remove Color","minus.circle") {
                if paint.colors.indices.contains(i) {
                  paint.colors.remove(at:i)
                  paint.solid = paint.colors.count==1
                  selected = 0
                }
              }
            }
          }.frame(height:26)
        }
        if paint.colors.count < 3 {
          Menu("Add Color") {
            Button("Analogous") { add(false) }
            Button("Complementary") { add(true) }
          }.fixedSize()
        }
        Toggle("Translucent",isOn:$paint.vibrant)
      }
    }
  }
}

private struct PaintEditor: View {
  @Binding var palette: SpacePalette
  @State var editDark: Bool
  var paint: Binding<SpacePaint> { editDark ? $palette.dark : $palette.light }
  private func control(_ text:String,_ value:Binding<Int>,limit:Int = 100) -> some View {
    HStack {
      Text(text).frame(width:80,alignment:.leading)
      Slider(value:Binding(get:{Double(value.wrappedValue)},set:{value.wrappedValue=Int($0.rounded())}),
             in:0...Double(limit),step:1).accessibilityLabel(text)
      Text("\(value.wrappedValue)" + (limit==360 ? "°" : "%")).monospacedDigit().frame(width:44,alignment:.trailing)
    }
  }
  var body: some View {
    VStack(alignment:.leading,spacing:9) {
      Picker("Appearance",selection:$palette.mode) {
        Text("Auto").tag("auto")
        Text("Light").tag("light")
        Text("Dark").tag("dark")
      }.pickerStyle(.segmented)
        .onChange(of:palette.mode) { _,v in if v != "auto" { editDark = v == "dark" } }
      if palette.mode == "auto" {
        Picker("Edit",selection:$editDark) {
          Text("Light Colors").tag(false)
          Text("Dark Colors").tag(true)
        }.pickerStyle(.segmented)
      }
      ColorStops(paint:paint).id(editDark)
      control("Intensity",paint.intensity)
      control("Grain",paint.noise)
      if paint.wrappedValue.colors.count>1 { control("Angle",paint.angle,limit:360) }
    }
  }
}

private struct EditSpace: View {
  @ObservedObject var m: Store
  let space: Space
  @Environment(\.colorScheme) private var scheme
  @State private var name: String
  @State private var draft: SpacePalette
  @State private var icon: String
  @State private var picker = false
  @State private var remove = false
  @State private var target: Int?
  private let icons = ["🌱","🌿","🌞","🏠","🌍","👾","🧪","🎨","📌","☕️","🎧","🪩",
                       "house.fill","paperplane.fill","briefcase.fill","folder.fill","moon.stars.fill",
                       "rectangle.grid.2x2.fill","heart.fill","safari.fill","music.note","bolt.fill",
                       "camera.fill","paintbrush.fill","book.fill","star.fill","globe","leaf.fill",
                       "gamecontroller.fill","sparkles","graduationcap.fill","building.2.fill","play.fill",
                       "cloud.fill","hammer.fill","figure.run"]
  init(m:Store,space:Space) {
    self.m=m
    self.space=space
    _name=State(initialValue:space.name)
    _draft=State(initialValue:space.colors)
    _icon=State(initialValue:space.icon ?? "")
  }
  private func commit() {
    if space.name != name && !name.isEmpty { m.send("renameSpace",0,name) }
    if space.icon != icon { m.send("spaceIcon",0,icon) }
    if draft != space.colors { m.changePalette(draft) }
  }
  var body: some View {
    ScrollView {
      VStack(spacing:15) {
        HStack {
          Button { picker.toggle() } label: {
            SpaceIcon(icon:icon.isEmpty ? "circle.fill" : icon).font(.title2).frame(width:30,height:30)
          }.buttonStyle(.plain).accessibilityLabel("Change Space Icon")
            .popover(isPresented:$picker) {
              VStack(alignment:.leading) {
                TextField("Emoji or SF Symbol",text:$icon).onSubmit { picker=false }
                LazyVGrid(columns:Array(repeating:GridItem(.fixed(32)),count:6),spacing:6) {
                  ForEach(icons,id:\.self) { symbol in
                    Button { icon=symbol;picker=false } label: {
                      SpaceIcon(icon:symbol).frame(width:30,height:30)
                    }.buttonStyle(.plain).accessibilityLabel(symbol)
                  }
                }
                Button("Remove Icon") { icon="";picker=false }
              }.padding().frame(width:260)
            }
          TextField("Space name",text:$name).font(.title2.weight(.semibold)).textFieldStyle(.plain)
            .onSubmit { commit() }
          Spacer()
          Menu(m.state.profileName(space.profile)) {
            ForEach(m.state.profiles,id:\.self) { id in
              Button(m.state.profileName(id)) { if id != space.profile { target=id } }
            }
          }.fixedSize()
        }.padding(10)
          .background(SpaceBackdrop(paint:draft.paint(scheme),dark:draft.isDark(scheme))
            .clipShape(RoundedRectangle(cornerRadius:12)))
          .environment(\.colorScheme,draft.lightInk(scheme) ? .dark:.light)
        HStack(spacing:10) {
          ForEach(SpacePalette.defaults.indices,id:\.self) { i in
            let option = SpacePalette.defaults[i]
            Button { draft=option } label: {
              Circle().fill(option.paint(scheme).gradient)
                .overlay(Circle().stroke(.primary.opacity(0.08)))
                .overlay { if draft==option { Image(systemName:"checkmark").foregroundStyle(.primary) } }
            }.buttonStyle(.plain).frame(width:34,height:34).accessibilityLabel("Preset \(i+1)")
          }
        }
        PaintEditor(palette:$draft,editDark:draft.isDark(scheme))
        HStack {
          Button("Delete Space…",role:.destructive) { remove=true }.disabled(m.state.spaces.count==1)
          Spacer()
          Button("Reset") { draft = SpacePalette.defaults[0] }
          Button("Save") { commit();m.dismiss() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
        }
      }.padding(.horizontal,10)
    }
    .confirmationDialog("Delete \(space.name) and archive its tabs?",isPresented:$remove) {
      Button("Delete Space",role:.destructive) { m.send("deleteSpace"); m.dismiss() }
    }
    .confirmationDialog("Change the profile and reload this Space? Unsubmitted changes on its pages will be lost.",
      isPresented:Binding(get:{target != nil},set:{if !$0 {target=nil}}),presenting:target) { id in
        Button("Change Profile") { m.send("spaceProfile",0,"","",id);m.dismiss() }
      }
  }
}

struct SpacesEditor: View {
  @ObservedObject var m: Store
  var body: some View {
    HStack(alignment:.top,spacing:16) {
      VStack(alignment:.leading,spacing:10) {
        List {
          ForEach(m.state.spaces) { space in
            Button { m.send("space",space.id) } label: {
              HStack {
                SpaceIcon(icon:space.icon.flatMap { $0.isEmpty ? nil : $0 } ?? "circle.fill").frame(width:22)
                Text(space.name).lineLimit(1)
                Spacer(minLength:0)
              }.contentShape(Rectangle()).padding(.vertical,6).padding(.horizontal,3)
                .background(Color.primary.opacity(space.id==m.state.current ? 0.1:0),in:RoundedRectangle(cornerRadius:6))
            }.buttonStyle(.plain).contextMenu {
              Button("Move to Top") { m.send("spaceBefore",space.id,"","",m.state.spaces[0].id) }
              Button("Move to Bottom") { m.send("spaceBefore",space.id) }
            }
          }.onMove { from,to in
            guard let i = from.first else { return }
            let items = m.state.spaces
            m.send("spaceBefore",items[i].id,"","",items.indices.contains(to) ? items[to].id:0)
          }
        }.listStyle(.sidebar).scrollContentBackground(.hidden)
        Button("New Space…") { m.newSpace() }
        Button("New Profile…") { m.newSpace(true) }
      }.frame(minWidth:130,idealWidth:190,maxWidth:225)
      Divider()
      EditSpace(m:m,space:m.state.space).id(m.state.current).frame(maxWidth:.infinity)
    }
  }
}
