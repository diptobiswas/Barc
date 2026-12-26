import SwiftUI

/// The travel guide on the welcome screen is drawn locally at each scale.
struct Trail: View {
  var angle: Double
  private func ink(_ hex: UInt32) -> Color {
    let r = Double(hex >> 16 & 255) / 255, g = Double(hex >> 8 & 255) / 255, b = Double(hex & 255) / 255
    let theta = angle * .pi / 180, c = cos(theta), s = sin(theta)
    let y = 0.213*r + 0.715*g + 0.072*b
    return Color(red:y + (r-y)*c + (b-y)*s,
      green:y + (g-y)*c + (0.143*r+0.140*g-0.283*b)*s,
      blue:y + (b-y)*c - (r-y)*s)
  }
  var body: some View {
    Canvas { context, size in
      let w = size.width, h = size.height
      context.fill(Path(CGRect(origin:.zero,size:size)),with:.linearGradient(
        Gradient(colors:[ink(0xff9478),ink(0xffe8ab)]),
        startPoint:.zero,endPoint:CGPoint(x:0,y:h)))
      context.fill(Path(ellipseIn:CGRect(x:w*0.318,y:h*0.303,width:h*0.263,height:h*0.263)),
                   with:.color(.white.opacity(0.85)))
      let layers: [(UInt32,[Double])] = [
        (0xba7d80,[0.51,0.54,0.56,0.52,0.51,0.48,0.445,0.39,0.37,0.38,0.37,0.36,0.425,0.44,0.46,0.47,0.51,0.52,0.51,0.50,0.48]),
        (0x855f67,[0.53,0.51,0.54,0.515,0.484,0.483,0.469,0.454,0.424,0.42,0.47,0.55,0.565,0.605,0.64,0.66,0.65,0.62,0.58,0.54,0.53]),
        (0x4f485b,[0.536,0.52,0.562,0.614,0.68,0.72,0.725,0.737,0.746,0.738,0.695,0.67,0.688,0.706,0.735,0.746,0.744,0.754,0.75,0.76,0.75]),
        (0x193043,[0.86,0.85,0.89,0.91,0.88,0.815,0.76,0.705,0.68,0.715,0.69,0.644,0.631,0.645,0.64,0.628,0.612,0.599,0.58,0.617,0.61])
      ]
      for (index, layer) in layers.enumerated() {
        var line = Path()
        line.move(to:CGPoint(x:0,y:h))
        let step = w/20
        for x in stride(from:0.0,through:Double(w)+1,by:1.0) {
          let t = x/step, i = min(19,Int(t))
          let a = t-Double(i), f = a*a*(3-2*a)
          let ridge = layer.1[i]*(1-f)+layer.1[i+1]*f
          let edge = 0.006*sin(x*0.29+Double(index)*5.1)+0.003*cos(x*0.36)
          line.addLine(to:CGPoint(x:x,y:(ridge+edge)*h))
        }
        line.addLine(to:CGPoint(x:w,y:h))
        line.closeSubpath()
        context.fill(line,with:.color(ink(layer.0)))
      }
    }
  }
}
extension Color {
  init(barc hex: UInt32) {
    self.init(red:Double(hex>>16 & 255)/255,green:Double(hex>>8 & 255)/255,blue:Double(hex & 255)/255)
  }
}
struct TravelPage: View {
  let scene: Int
  var delta = 0.0
  private var caption: String {
    switch scene {
    case 1,2: return "PHOTO JOURNAL     /     02"
    case 3: return "FIELD NOTES     /     03"
    default: return "FIELD NOTES     /     01"
    }
  }
  private var headline: String {
    switch scene {
    case 1,2: return "Studio\nnotebook"
    case 3: return "Maps of\ntomorrow"
    default: return "Above the\nclouds"
    }
  }
  var body: some View {
    VStack(alignment:.leading,spacing:0) {
      Trail(angle:(scene == 0 ? 0 : (scene == 3 ? 250 : 178)) + delta)
        .frame(width:446,height:300).clipShape(RoundedRectangle(cornerRadius:12))
      Text(caption).font(.system(size:11,weight:.bold)).tracking(2.4).padding(.top,36)
      Text(headline).font(.system(size:56,weight:.bold,design:.serif)).lineSpacing(-5)
        .fixedSize().padding(.top,16)
      Label("7.5 km     ·     3 hours     ·     Moderate",
        systemImage:"point.topleft.down.to.point.bottomright.curvepath").padding(.top,20)
      Spacer()
    }.padding(.horizontal,32).padding(.top,18)
      .frame(width:510,height:620)
      .background(.white,in:RoundedRectangle(cornerRadius:11))
  }
}
