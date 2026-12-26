import SwiftUI

struct CaptureLayout {
  var page:CGRect,area:CGRect,ring:CGRect,menu:CGRect
  var scaleX:CGFloat,scaleY:CGFloat
  var sections:[[CaptureAction]]
  init(_ c:Capture,size:CGSize) {
    let bounds=CGRect(origin:.zero,size:size)
    page=bounds
    scaleX=size.width/c.viewport.width
    scaleY=size.height/c.viewport.height
    let groups=c.sections(in:max(0,size.height-16))
    sections=groups
    let width=min(273,max(1,size.width-16)),height=min(Capture.menuHeight(groups),max(1,size.height-16))
    let r=(c.lens ?? .zero).applying(CGAffineTransform(scaleX:scaleX,y:scaleY))
    var beside=false
    if c.lifted && !r.isEmpty {
      let factor=max(0.01,min(1,(size.width-24)/r.width,(size.height-24)/r.height))
      let w=floor(r.width*factor),h=floor(r.height*factor)
      beside=w+18+width<=size.width-16
      let x=(size.width-w-(beside ? width:0))/2
      area=CGRect(x:(x*2).rounded()/2,y:((size.height-h)).rounded()/2,width:w,height:h)
    } else {
      area=c.lastHit==nil ? r:r.insetBy(dx:-2,dy:-2)
    }
    ring=area.insetBy(dx:-4,dy:-4)
    let fits=beside && ring.maxX+10+width<=size.width-8 && ring.minY+height<=size.height-8
    let x=fits ? ring.maxX+10 : barc_pick_menu_x(ring.minX,ring.maxX,size.width,width)
    menu=CGRect(x:x,y:max(8,min(size.height-height-8,ring.minY)),width:width,height:height)
  }
}

struct CaptureLayer:View {
  @ObservedObject var c:Capture
  @Environment(\.accessibilityReduceMotion) private var reduced
  var body:some View {
    GeometryReader { proxy in
      let layout=CaptureLayout(c,size:proxy.size)
      ZStack(alignment:.topLeading) {
        if let shade=c.shade {Image(decorative:shade,scale:1).resizable()}
        else {Image(decorative:c.background,scale:1).resizable().overlay(.black.opacity(0.25))}
        if c.lens != nil {
          light(layout)
            .animation(reduced || c.dragging || c.image != nil ? nil:.spring(response:0.22,dampingFraction:0.88),value:layout.area)
        }
        CaptureArea(c:c,selected:c.image != nil)
        if c.image==nil {
          hint.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.bottom)
            .padding(.bottom,36.5).allowsHitTesting(false)
        } else if c.editing==nil {
          CaptureMenu(c:c,groups:layout.sections,size:layout.menu.size)
            .offset(x:layout.menu.minX,y:layout.menu.minY)
            .transition(.opacity)
        }
        if !c.toast.isEmpty {
          Text(c.toast).font(.system(size:13,weight:.semibold)).foregroundStyle(.white)
            .padding(.horizontal,17).padding(.vertical,10).background(.black.opacity(0.82),in:Capsule())
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.bottom).padding(.bottom,23).allowsHitTesting(false)
        }
        if let editing=c.editing {MarkupLayer(c:c,model:editing,from:layout.area)}
      }.clipped()
    }
  }
  @ViewBuilder func light(_ layout:CaptureLayout)->some View {
    let area=layout.area
    let shape=RoundedRectangle(cornerRadius:4.5,style:.circular)
    ZStack(alignment:.topLeading) {
      if !c.lifted {
        Image(decorative:c.background,scale:1).resizable()
          .frame(width:layout.page.width,height:layout.page.height)
          .offset(x:-area.minX,y:-area.minY)
      }
      if let image=c.image {
        let inset=c.lifted || c.lastHit==nil ? 0.0:2.0
        Image(decorative:image,scale:1).resizable()
          .frame(width:max(0,area.width-2*inset),height:max(0,area.height-2*inset))
          .offset(x:inset,y:inset)
      }
    }
    .frame(width:area.width,height:area.height,alignment:.topLeading)
    .clipShape(shape)
    .background(RoundedRectangle(cornerRadius:8.5,style:.circular)
      .fill(Color(.sRGB,red:22/255,green:28/255,blue:47/255)).padding(-4)
      .shadow(color:.black.opacity(0.32),radius:10,y:3))
    .offset(x:area.minX,y:area.minY).allowsHitTesting(false)
  }
  var hint:some View {
    Text(c.lastHit==nil ? "Drag to capture a portion of this page":"Click or drag to capture a portion of this page")
      .font(.system(size:14,weight:.semibold))
      .foregroundStyle(Color(.sRGB,red:0.204,green:0.021,blue:0.58,opacity:0.78))
      .frame(maxWidth:354,minHeight:65)
      .background {
        ZStack {
          Color.white
          RadialGradient(colors:[Color(red:1,green:0.6,blue:0.6).opacity(0.29),.clear],
                         center:.leading,startRadius:0,endRadius:178)
          RadialGradient(colors:[Color(red:0,green:0.278,blue:1).opacity(0.20),.clear],
                         center:.trailing,startRadius:0,endRadius:185)
        }.clipShape(RoundedRectangle(cornerRadius:17))
      }
      .overlay(RoundedRectangle(cornerRadius:17).stroke(LinearGradient(colors:[.pink.opacity(0.18),.blue.opacity(0.22)],startPoint:.leading,endPoint:.trailing)))
      .shadow(color:.black.opacity(0.18),radius:18,y:4)
  }
}
