import SwiftUI

struct TintWheel:View {
  @ObservedObject var s:BoostSession
  @State private var small:Bool?
  @State private var hover=false
  private var b:Boost {s.item}
  private var radius:CGFloat {b.strength==0 ? 40:b.strength*56}
  private var angle:CGFloat {b.strength==0 ? 0:b.hue}
  private func point(_ offset:Double)->CGPoint {
    let a=(angle+offset)*2*Double.pi
    return CGPoint(x:cos(a)*radius+73.5,y:sin(a)*radius+73.5)
  }
  private var rim:AnyShapeStyle {
    if b.strength>0 || hover || small != nil {
      let colors:[UInt32]=[0xeb4b39,0xea7738,0xf3bf4e,0xd0fc5e,0x95fb74,0x86fbad,
                          0x83f9ef,0x3972f6,0x342ef3,0x8037f5,0xda34bf,0xde396f,0xeb4b39]
      return AnyShapeStyle(AngularGradient(colors:colors.map{Color(barc:$0)},center:.center))
    }
    return AnyShapeStyle(LinearGradient(colors:[Color(white:0.18),Color(white:0.43),Color(white:0.88)],
      startPoint:.topTrailing,endPoint:.bottomLeading))
  }
  var body:some View {
    ZStack {
      RoundedRectangle(cornerRadius:15).fill(rim)
        .shadow(color:.black.opacity(0.18),radius:5,y:1)
      Canvas { context,size in
        let square=Path(roundedRect:CGRect(origin:.zero,size:size),cornerRadius:9)
        context.clip(to:square)
        context.fill(square,with:.linearGradient(Gradient(colors:[Color(white:0.95),.white]),
          startPoint:.zero,endPoint:CGPoint(x:54,y:112)))
        var dots=Path()
        for i in 0..<32 {
          for j in 0..<32 {
            dots.addEllipse(in:CGRect(x:Double(4*i+4),y:Double(4*j+4),width:0.8,height:0.8))
          }
        }
        context.fill(dots,with:.color(.black.opacity(0.105)))
      }.frame(width:133,height:133)
      if b.strength>0 || small != nil {
        Circle().stroke(.black.opacity(0.095),lineWidth:1).frame(width:radius*2,height:radius*2)
        Path { path in path.move(to:point(0));path.addLine(to:point(b.darkHue)) }
          .stroke(.black.opacity(0.19),lineWidth:1.4)
      }
      puck(dark:true)
      puck(dark:false)
    }.frame(width:147,height:147)
      .contentShape(Rectangle())
      .accessibilityElement(children:.ignore).accessibilityLabel("Tint")
      .accessibilityValue("\(Int(100*b.strength))%, \(Int(360*b.hue)) degrees")
      .accessibilityAdjustableAction { delta in
        s.change {$0.strength=min(1,max(0,$0.strength+(delta == .increment ? 0.05 : -0.05)))}
      }.onHover {hover=$0}.gesture(drag)
  }
  private func puck(dark:Bool)->some View {
    let t=b.strength
    let h=angle+(dark ? b.darkHue:0)
    let saturation=dark ? 0.48*pow(t,1.2):0.6*pow(t,1.3)
    let brightness=dark ? 0.27+0.08*pow(t,4):(t>0 ? 1-0.24*t:0.51)
    let tone=Color(hue:h-floor(h),saturation:saturation,brightness:brightness)
    return Circle().fill(.linearGradient(colors:[tone.opacity(0.92),tone],startPoint:.top,endPoint:.bottom))
      .overlay(Circle().strokeBorder(.white,lineWidth:2)).shadow(color:.black.opacity(0.28),radius:3,y:2)
      .frame(width:dark ? 22:32,height:dark ? 22:32).position(point(dark ? b.darkHue:0))
  }
  private var drag:some Gesture {
    DragGesture(minimumDistance:0).onChanged { step in
      if small==nil {
        let start=step.startLocation
        func distance(_ p:CGPoint)->CGFloat {hypot(start.x-p.x,start.y-p.y)}
        small=distance(point(0))>16 && distance(point(b.darkHue))<=11
        s.grouping(true)
      }
      let x=step.location.x-73.5,y=step.location.y-73.5
      let phase=atan2(y,x)/(2*Double.pi)
      if small==true {
        let offset=phase-angle
        s.change {$0.darkHue=offset-floor(offset)}
      } else {
        s.change {$0.hue=phase-floor(phase);$0.strength=min(1,hypot(x,y)/56)}
      }
    }.onEnded { _ in small=nil;s.grouping(false) }
  }
}
