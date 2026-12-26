import AppKit
import SwiftUI
import ImageIO

enum SiteArt {
  // Decode a small declared site icon, normalize to a 32px PNG and only keep
  // that representation. No host-based service or native network fallback.
  static func png(_ data:Data) -> String? {
    guard data.count<=131072,
          data.starts(with:[137,80,78,71,13,10,26,10]) || data.starts(with:[0,0,1,0]) ||
            data.starts(with:[255,216,255]) || data.starts(with:"GIF8".utf8),
          let input=CGImageSourceCreateWithData(data as CFData,nil),
          let meta=CGImageSourceCopyPropertiesAtIndex(input,0,nil) as? [String:Any],
          let w=meta[kCGImagePropertyPixelWidth as String] as? Int,(1...512).contains(w),
          let h=meta[kCGImagePropertyPixelHeight as String] as? Int,(1...512).contains(h),
          let thumb=CGImageSourceCreateThumbnailAtIndex(input,0,[
            kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceThumbnailMaxPixelSize:32
          ] as CFDictionary) else {return nil}
    return NSBitmapImageRep(cgImage:thumb).representation(using:.png,properties:[:])?.base64EncodedString()
  }

  private static let strokes:NSCache<NSString,NSColor>={
    let cache=NSCache<NSString,NSColor>()
    cache.countLimit=128
    return cache
  }()

  static func highlight(_ favicon:String?) -> Color? {
    guard let favicon,!favicon.isEmpty,favicon.utf8.count<16384 else {return nil}
    if let hit=strokes.object(forKey:favicon as NSString) {
      return hit.alphaComponent>0 ? Color(nsColor:hit):nil
    }
    guard let data=Data(base64Encoded:favicon),data.starts(with:[137,80,78,71]),
          let rep=NSBitmapImageRep(data:data),rep.pixelsWide<=32,rep.pixelsHigh<=32 else {return nil}
    var bins=Array(repeating:(weight:0.0,hue:0.0,saturation:0.0,brightness:0.0),count:24)
    for y in 0..<rep.pixelsHigh {
      for x in 0..<rep.pixelsWide {
        guard let color=rep.colorAt(x:x,y:y)?.usingColorSpace(.sRGB),
              color.alphaComponent>0.5,color.saturationComponent>=0.12,color.brightnessComponent>=0.15 else {continue}
        let h=Double(color.hueComponent), k=min(23,max(0,Int(h*24)))
        let weight=Double(color.alphaComponent*color.saturationComponent)
        bins[k].weight+=weight
        bins[k].hue+=h*weight
        bins[k].saturation+=Double(color.saturationComponent)*weight
        bins[k].brightness+=Double(color.brightnessComponent)*weight
      }
    }
    guard let peak=bins.max(by:{$0.weight<$1.weight}),peak.weight>0 else {
      strokes.setObject(.clear,forKey:favicon as NSString)
      return nil
    }
    let tint=NSColor(calibratedHue:peak.hue/peak.weight,saturation:max(0.45,peak.saturation/peak.weight),
                     brightness:min(0.76,max(0.58,peak.brightness/peak.weight)),alpha:1)
    strokes.setObject(tint,forKey:favicon as NSString)
    return Color(nsColor:tint)
  }

  static let request="""
    (async()=>{
      const icon=document.querySelector('link[rel~="icon" i][href],link[rel="apple-touch-icon" i][href]');
      if(!icon)return "";
      const u=new URL(icon.getAttribute("href"),document.baseURI||location.href);
      if(u.protocol==="data:") {
        if(u.href.length>175000||!/^data:image\\/(?:png|gif|jpeg|x-icon);base64,/i.test(u.href))return "";
        return u.href.split(",")[1];
      }
      if(u.origin!==location.origin||!/^https?:$/.test(u.protocol)||u.username||u.password)return "";
      const controller=new AbortController();
      const timer=setTimeout(()=>controller.abort(),1800);
      try {
        const r=await fetch(u.href,{credentials:"omit",redirect:"error",referrerPolicy:"no-referrer",signal:controller.signal});
        if(!r.ok||Number(r.headers.get("content-length")||0)>131072)return "";
        const bytes=new Uint8Array(await r.arrayBuffer());
        if(bytes.length>131072)return "";
        let text="";
        for(let i=0;i<bytes.length;i+=4096)text+=String.fromCharCode(...bytes.subarray(i,i+4096));
        return btoa(text);
      } catch(e) {return ""} finally {clearTimeout(timer)}
    })()
    """
}

extension Store {
  func loadIcon(_ p:Page) {
    guard p.declaresIcon,let tab=state.tab(p.tabID),tab.url==p.url,tab.kind=="page",!p.articleOnly,
          tab.rank==0 || tab.home==tab.url,p.iconAddress != p.url else {return}
    let stamp=p.documentRevision, address=p.url
    p.iconAddress=address
    p.eval(SiteArt.request) { [weak p, weak family] value in
      guard let p,p.documentRevision==stamp,p.url==address,let m=family?.owner(of:p),
            m.pages[p.tabID]===p,let t=m.state.tab(p.tabID),t.url==address,
            let base64=value as? String,!base64.isEmpty,base64.utf8.count<=175000,
            let data=Data(base64Encoded:base64),let png=SiteArt.png(data),png != t.favicon else {return}
      m.send("favicon",p.tabID,png,address)
    }
  }
}
