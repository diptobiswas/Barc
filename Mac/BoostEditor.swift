import AppKit
import SwiftUI

private struct BoostButton:ButtonStyle {
  var active=false
  var accent=Color(barc:0x333333)
  @State private var hot=false
  func makeBody(configuration:Configuration)->some View {
    configuration.label
      .font(.system(size:14,weight:.semibold))
      .foregroundStyle(active ? Color.white:Color(barc:0x333333))
      .frame(maxWidth:.infinity,minHeight:38,maxHeight:38)
      .contentShape(Rectangle())
      .background(active ? accent:Color(barc:hot ? 0xdfdfe0:0xebebed),in:RoundedRectangle(cornerRadius:8))
      .opacity(configuration.isPressed ? 0.7:1)
      .onHover {hot=$0}
  }
}

struct BoostEditor:View {
  @ObservedObject var s:BoostSession
  @State private var overClose=false
  @State private var overUndo=false
  @State private var overName=false
  @State private var renaming=false
  @State private var title=""
  @FocusState private var nameFocused:Bool
  private var b:Boost {s.item}
  var body:some View {
    VStack(spacing:0) {
      if s.code {BoostCode(s:s)}
      else {header;controls}
    }
    .frame(width:s.code ? 480:183,height:588,alignment:.top)
    .background(Color(barc:0xfdfdff).gesture(move))
    .coordinateSpace(name:"boost-panel")
    .clipShape(RoundedRectangle(cornerRadius:12))
    .environment(\.colorScheme,.light)
    .onChange(of:nameFocused) {_,active in if !active && renaming {submitName()} }
    .overlay(alignment:.bottom) {
      if !s.problem.isEmpty {
        Button(s.problem) {s.problem=""}.buttonStyle(.plain).foregroundStyle(.red)
          .font(.caption).lineLimit(2).padding(.bottom,4)
      }
    }
  }
  private var move:some Gesture {
    DragGesture(minimumDistance:2,coordinateSpace:.global)
      .onChanged {s.panel?.drag($0)}.onEnded {_ in s.panel?.drag(nil)}
  }
  private func submitName() {s.rename(title);renaming=false}
  private var header:some View {
    HStack(spacing:0) {
      Button {s.store?.finishBoost()} label:{
        Image(systemName:"xmark.circle.fill").font(.system(size:16,weight:.medium))
          .foregroundStyle(Color(barc:overClose ? 0x939394:0xababac)).onHover {overClose=$0}
      }.buttonStyle(.plain).frame(width:40,height:40).help("Done").accessibilityLabel("Done")
      if renaming {
        TextField("My Boost",text:$title).textFieldStyle(.plain).focused($nameFocused)
          .boostControl("name",s).onSubmit {submitName()}.onExitCommand {renaming=false}
          .onAppear {nameFocused=true}.onDisappear {s.controls["name"]=nil}
      } else {titleMenu}
      Button {s.undo()} label:{
        Image(systemName:"arrow.counterclockwise").font(.system(size:16,weight:.medium))
          .foregroundStyle(Color(barc:overUndo ? 0x555555:0x929294)).frame(width:40,height:40)
      }.buttonStyle(.plain).disabled(!s.canUndo).help("Undo").accessibilityLabel("Undo")
        .onHover {overUndo=$0}
        .contextMenu {Button("Redo") {s.undo(true)}.disabled(s.future.isEmpty)}
    }
    .frame(width:183,height:40)
    .background(Color(barc:0xf5f5f7).gesture(move))
    .overlay(alignment:.bottom){Divider().opacity(0.4)}
  }
  private var titleMenu:some View {
    Menu {
      Button("Rename this Boost…") {title=b.name;renaming=true}.disabled(!s.canEditName)
      Button("Shuffle") {s.shuffle()}
      Button("Reset all Edits") {s.change {$0=$0.reset}}.disabled(b.untouched)
      Button("Share Boost…") {s.store?.shareBoost(b)}.disabled(b.untouched)
      Button("Delete this Boost",role:.destructive) {s.store?.deleteBoost(b)}.disabled(!s.canEditName)
      Divider()
      Toggle("Enabled",isOn:Binding(get:{b.enabled},set:{ _ in s.store?.toggleBoost(b)}))
      Button("All Boosts…") {
        guard let store=s.store else {return}
        store.finishBoost()
        store.library="Boosts"
        store.pane = .library
      }
    } label:{
      HStack(spacing:5) {
        Text("\(b.name) \(Image(systemName:"chevron.down"))").lineLimit(1).font(.system(size:13,weight:.semibold))
      }.foregroundStyle(Color(barc:0x333333))
        .frame(maxWidth:97,minHeight:24)
        .background(.black.opacity(overName ? 0.055:0),in:RoundedRectangle(cornerRadius:6))
    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
      .boostControl("title",s).frame(width:103)
      .onHover {overName=$0}.accessibilityLabel(b.name)
  }
  private var controls:some View {
    VStack(spacing:15) {
      TintWheel(s:s).boostControl("tint",s)
      HStack(spacing:10) {
        square("lightbulb","Invert lightness",active:b.invert){s.change {$0.invert.toggle()}}
        square("slider.horizontal.3","Advanced color controls",active:s.advanced){s.advanced.toggle()}
          .popover(isPresented:$s.advanced,arrowEdge:.bottom) {
            AdvancedBoost(s:s).environment(\.colorScheme,.light)
          }
        square("nosign","Reset to original colors",dim:s.originalColors){s.resetColor()}
      }.frame(width:147).boostControl("tones",s)
      VStack(spacing:0) {
        ForEach(0..<4,id:\.self) { row in
          HStack(spacing:1.5) {
            ForEach(0..<5,id:\.self) { col in BoostFont(s:s,i:Boost.faces[row*5+col]) }
          }
        }
      }.frame(width:147,height:120).boostControl("fonts",s)
        .background(.white,in:RoundedRectangle(cornerRadius:9))
        .shadow(color:.black.opacity(0.15),radius:5,y:2)
      HStack(spacing:8) {size;letterCase}.boostControl("size",s)
      Button {s.toggleZap()} label: {
        wide("Zap","bolt.fill",b.zapped.isEmpty ? "":String(b.zapped.count))
      }.buttonStyle(BoostButton(active:s.zapping)).boostControl("zap",s)
      Button {s.setCode(true)} label:{
        wide("Code","curlybraces",[b.css.isEmpty ? nil:"CSS",b.js.isEmpty ? nil:"JS"].compactMap{$0}.joined(separator:" "))
      }.buttonStyle(BoostButton()).boostControl("code",s)
    }.frame(width:147).padding(.top,18)
  }
  private func wide(_ label:String,_ icon:String,_ badge:String)->some View {
    HStack(spacing:6) {
      Text(label)
      if !badge.isEmpty {
        Text(badge).font(.caption2.weight(.bold)).padding(.horizontal,4).padding(.vertical,1)
          .background(.primary.opacity(0.1),in:Capsule())
      }
      Spacer()
      Image(systemName:icon).font(.system(size:14,weight:.medium))
    }.padding(.horizontal,13)
  }
  private func square(_ icon:String,_ label:String,active:Bool=false,dim:Bool=false,_ action:@escaping ()->Void)->some View {
    Button(action:action) {
      Image(systemName:icon).font(.system(size:15,weight:.medium)).opacity(dim ? 0.35:1)
    }.buttonStyle(BoostButton(active:active)).frame(width:42).help(label).accessibilityLabel(label)
  }
  private var size:some View {
    Button(b.textScale==1 ? "Size":"\(Int((b.textScale*100).rounded()))%") {s.setScale()}
      .buttonStyle(BoostButton(active:b.textScale != 1,accent:Color(barc:b.textScale<1 ? 0x2500eb:0xff6320)))
      .contextMenu {
        ForEach([80,90,100,110,125,150],id:\.self) { pct in
          Button(pct==100 ? "Original":"\(pct)%") {s.setScale(Double(pct)/100)}
        }
      }
  }
  private var letterCase:some View {
    let choices=["none","upper","lower","capitalize"]
    let index=choices.firstIndex(of:b.textCase) ?? 0
    return Button(["Case","AA","aa","Aa"][index]) {s.change {$0.textCase=choices[(index+1)%4]}}
      .buttonStyle(BoostButton(active:index>0,accent:Color(barc:[0,0xffa012,0xff631e,0xff201d][index])))
      .contextMenu {
        ForEach(choices.indices,id:\.self) { i in
          Button(["Original","UPPERCASE","lowercase","Capitalize"][i]) {s.change {$0.textCase=choices[i]}}
        }
      }
  }
}

struct AdvancedBoost:View {
  @ObservedObject var s:BoostSession
  var body:some View {
    VStack(alignment:.leading,spacing:18) {
      slider("Contrast",\.contrast)
      slider("Brightness",\.brightness)
      slider("Original Saturation",\.saturation)
    }.padding(20).frame(width:224)
  }
  private func slider(_ title:String,_ path:WritableKeyPath<Boost,Double>)->some View {
    VStack(alignment:.leading,spacing:5) {
      Text(title).font(.system(size:13,weight:.medium))
      Slider(value:Binding(get:{s.item[keyPath:path]},set:{v in s.change{$0[keyPath:path]=v}}),
        in:0...100,onEditingChanged:{s.grouping($0)}).tint(.gray).accessibilityLabel(title)
    }
  }
}

private struct BoostFont:View {
  @ObservedObject var s:BoostSession
  let i:Int
  @State private var hot=false
  var body:some View {
    let font:Font=i==0 ? .system(size:12):i==1 ? .system(size:12,design:.rounded):.custom(Boost.fonts[i],size:12)
    return Button {s.change{$0.font=($0.font==i ? 255:i)}} label:{
      Text("Aa").font(font).lineLimit(1).foregroundStyle(Color(barc:0x929293))
        .frame(width:26,height:26)
        .background(Color(barc:0x000000).opacity(s.item.font==i ? 0.15:hot ? 0.075:0),in:Circle())
        .contentShape(Circle())
    }.buttonStyle(.plain).onHover {hot=$0}.help(Boost.fonts[i]).accessibilityLabel(Boost.fonts[i])
  }
}

private extension View {
  func boostControl(_ name:String,_ session:BoostSession)->some View {
    onGeometryChange(for:CGRect.self) { proxy in proxy.frame(in:.named("boost-panel")) }
      action: { frame in session.controls[name]=frame }
  }
}
