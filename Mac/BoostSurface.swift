import SwiftUI

struct BoostSurface:View {
  let page:Page
  @ObservedObject var picker:BoostPicker
  var body:some View {
    VStack(spacing:0) {
      PageSurface(page:page)
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .overlay(alignment:.topLeading) {
          if let s=picker.session {
            ZapOverlay(s:s,picker:picker)
          }
        }
      if let s=picker.session,s.zapping {
        ZapShelf(s:s,picker:picker)
      }
    }
  }
}

private struct ZapOverlay:View {
  @ObservedObject var s:BoostSession
  @ObservedObject var picker:BoostPicker
  private var highlights:[CGRect] {
    if let current=picker.current {return current.rectangles}
    if let rect=picker.target {return [rect]}
    return []
  }
  var body:some View {
    GeometryReader { proxy in
      let size=proxy.size
      ZStack(alignment:.topLeading) {
        if picker.restoring != nil {
          Color.black.opacity(0.32).allowsHitTesting(false)
        } else if s.picking,let value=picker.sample {
          Text(value).font(.system(size:12,weight:.semibold,design:.monospaced))
            .padding(8).glass(9,weight:0.92).shadow(radius:4)
            .offset(x:max(0,min(size.width-80,picker.pointer.x+12)),y:max(0,min(size.height-35,picker.pointer.y+14)))
            .allowsHitTesting(false)
        } else if s.zapping {
          ForEach(Array(highlights.enumerated()),id:\.offset) { _,rect in
            let box=rect.insetBy(dx:-4,dy:-4)
            RoundedRectangle(cornerRadius:5).fill(.yellow.opacity(0.28))
              .overlay(RoundedRectangle(cornerRadius:5).strokeBorder(.yellow,lineWidth:2))
              .frame(width:box.width,height:box.height)
              .offset(x:box.minX,y:box.minY).allowsHitTesting(false)
          }
          if let target=picker.target,let current=picker.current {
            let w=min(size.width,427,max(364,target.width+8))
            let y=target.maxY+103<size.height ? target.maxY+12:target.minY-103
            choose(current).frame(width:w,height:91)
              .offset(x:max(0,min(size.width-w,target.midX-w/2)),y:max(0,min(y,size.height-91)))
          }
        }
      }
    }.clipped()
  }
  private func choose(_ current:ZapCandidate)->some View {
    VStack(alignment:.leading,spacing:0) {
      HStack(spacing:8) {
        Button("Zap this") {if let first=picker.options.first {picker.zap(first)}}
          .buttonStyle(.borderedProminent).tint(.orange).controlSize(.large)
        GeometryReader { geo in
          ZStack(alignment:.leading) {
            Color.secondary.opacity(0.13)
            Color.orange.opacity(0.85).frame(width:geo.size.width*(picker.fraction ?? 0))
            Text("Zap all related elements").frame(maxWidth:.infinity).font(.system(size:12,weight:.medium))
          }.clipShape(RoundedRectangle(cornerRadius:7))
            .contentShape(Rectangle())
            .onContinuousHover { stage in
              switch stage {
              case .active(let p):picker.fraction=max(0,min(1,p.x/max(1,geo.size.width)))
              case .ended:picker.fraction=nil
              }
            }
            .onTapGesture { point in
              picker.fraction=max(0,min(1,point.x/max(1,geo.size.width)))
              if let group=picker.current {picker.zap(group)}
            }
        }.frame(height:33).opacity(picker.options.count>1 ? 1:0.45)
          .allowsHitTesting(picker.options.count>1)
        Button("Cancel") {picker.cancel()}.controlSize(.large)
      }.padding(.horizontal,12).frame(height:58)
      HStack {
        Text(current.selector).lineLimit(1).truncationMode(.middle).font(.system(size:11,design:.monospaced))
        Spacer()
        Text("\(current.count) \(current.count==1 ? "element":"elements")").font(.caption)
      }.padding(.horizontal,13).frame(height:33).background(.black.opacity(0.045))
    }.glass(13,weight:0.95).shadow(color:.black.opacity(0.25),radius:12,y:3)
  }
}

private struct ZapShelf:View {
  @ObservedObject var s:BoostSession
  @ObservedObject var picker:BoostPicker
  var body:some View {
    HStack {
      if s.item.zapped.isEmpty {
        Spacer()
        Text("Click elements on the page to **Zap** them").foregroundStyle(.secondary)
        Spacer()
      } else {
        ScrollView(.horizontal,showsIndicators:false) {
          HStack(spacing:8) {
            ForEach(s.item.zapped,id:\.self) { selector in
              let active=picker.restoring==selector
              Button {picker.restore(selector)} label:{
                Image(systemName:active ? "arrow.uturn.backward":"bolt.fill")
                  .font(.system(size:13.5)).frame(width:38,height:38)
                  .background(.primary.opacity(active ? 0.14:0.07),in:RoundedRectangle(cornerRadius:9))
              }.buttonStyle(.plain).help("Restore "+selector).accessibilityLabel("Restore "+selector)
                .onHover { value in
                  if value {picker.restoring=selector}
                  else if active {picker.restoring=nil}
                }
            }
            if let restore=picker.restoring {
              Text("Restore "+restore).font(.caption).padding(7).background(.thinMaterial,in:Capsule())
            } else {Text("← Click to unzap").foregroundStyle(.secondary).padding(.leading,12)}
          }.padding(.leading,10)
        }
      }
      Button("Done") {s.endTools()}.buttonStyle(.borderedProminent).controlSize(.large)
    }.padding(.horizontal,10).frame(height:58).background(.regularMaterial)
  }
}
