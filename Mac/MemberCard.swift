import SwiftUI
import UniformTypeIdentifiers

struct MemberCard:View {
  let name:String,date:Date?,tint:Int
  var point:CGPoint?=nil
  static let colors:[[Int]]=[[0xf7c2a6,0xe23d2e],[0xb9cbff,0x2f5be8],[0xd3efb9,0x23945a],[0xfbe3a0,0xe8692a]]
  static func color(_ i:Int,_ j:Int)->Color {
    let c=colors[colors.indices.contains(i) ? i:0][j]
    return Color(red:Double((c>>16)&255)/255,green:Double((c>>8)&255)/255,blue:Double(c&255)/255)
  }
  private var ink:Color {Self.color(tint,1)}
  private var paper:Color {Color(red:1,green:0.99,blue:0.92)}
  private func stamp(_ value:Int,_ label:String)->some View {
    VStack(spacing:-1) {
      Text(label).font(.system(size:6.5,weight:.heavy))
      Text(String(value)).font(.system(size:14,weight:.heavy,design:.rounded))
    }.frame(width:38,height:38).background(paper,in:Circle())
      .overlay(Circle().stroke(ink,lineWidth:1.5))
      .overlay(Circle().inset(by:4).stroke(ink,style:StrokeStyle(lineWidth:0.8,dash:[2,1.5])))
  }
  var body:some View {
    VStack(alignment:.leading,spacing:0) {
      ZStack {
        Self.color(tint,0)
        Image(nsImage:DockArt.icon("Original")).resizable().interpolation(.high)
          .frame(width:182,height:182).rotationEffect(.degrees(-11))
        if let p=point {
          RadialGradient(colors:[.white.opacity(0.53),.white.opacity(0)],center:UnitPoint(x:p.x/240,y:p.y/240),
                         startRadius:2,endRadius:120).blendMode(.screen)
        }
      }.frame(width:208,height:164).clipShape(RoundedRectangle(cornerRadius:4))
      Text(name).font(.system(size:24,weight:.heavy)).lineLimit(1).minimumScaleFactor(0.5).padding(.top,18)
      Text("@" + name.lowercased().filter {$0.isLetter || $0.isNumber})
        .font(.system(size:11,weight:.medium,design:.monospaced)).lineLimit(1).padding(.top,2)
      Spacer()
      if let date {
        HStack(spacing:-5) {
          stamp(Calendar.current.component(.year,from:date)%100,"EARLY").rotationEffect(.degrees(-8))
          let months=Calendar.current.dateComponents([.month],from:date,to:Date()).month ?? 0
          if months>=12 {stamp(months/12,months>=24 ? "YEARS":"YEAR").rotationEffect(.degrees(6))}
          else if months>0 {stamp(months,months>1 ? "MONTHS":"MONTH").rotationEffect(.degrees(6))}
        }.padding(.bottom,10)
      }
      HStack(alignment:.bottom) {
        HStack(spacing:6) {
          Text("B").font(.system(size:11,weight:.bold,design:.serif))
          Image(systemName:"barcode").resizable().frame(width:12,height:13)
          Text(date?.formatted(date:.abbreviated,time:.omitted) ?? "Session")
            .font(.system(size:8,weight:.bold))
        }.padding(.horizontal,6).frame(height:15).overlay(RoundedRectangle(cornerRadius:2).stroke(ink))
        Spacer()
        Text("BARC\nMEMBER").font(.system(size:9,design:.serif)).multilineTextAlignment(.trailing)
      }
    }.padding(16).frame(width:240,height:360).foregroundStyle(ink)
      .background(paper,in:RoundedRectangle(cornerRadius:6))
      .accessibilityElement(children:.combine)
  }
}

struct MemberArea:View {
  @ObservedObject var nav:SettingsNavigation
  @ObservedObject var m:Store
  @Environment(\.accessibilityReduceMotion) var reduced
  @State private var point:CGPoint?
  @State private var editing=false
  @State private var draft=""
  @State private var preview=false
  @State private var feedback=""
  var name:String {
    let current=m.state.prefs.memberName ?? ""
    return current.isEmpty ? "Barc Member":current
  }
  var date:Date? {
    guard let n=m.state.prefs.memberSince,n>0 else {return nil}
    return Date(timeIntervalSince1970:Double(n))
  }
  var shade:Int {m.state.prefs.memberTint ?? 0}
  var plain:MemberCard {MemberCard(name:name,date:date,tint:shade)}
  @MainActor func art()->NSImage? {
    let image=ImageRenderer(content:plain)
    image.scale=3
    return image.nsImage
  }
  @MainActor func save() {
    guard !fixture,let image=art()?.tiffRepresentation,let bitmap=NSBitmapImageRep(data:image),
      let data=bitmap.representation(using:.png,properties:[:]) else {return}
    let panel=NSSavePanel()
    panel.allowedContentTypes=[.png]
    panel.nameFieldStringValue="Barc Member.png"
    guard panel.runModal() == .OK,let url=panel.url else {return}
    do {try data.write(to:url,options:.atomic);feedback="Saved"}
    catch {feedback=error.localizedDescription}
  }
  var card:some View {
    VStack(spacing:14) {
      MemberCard(name:name,date:date,tint:shade,point:point)
        .shadow(color:.black.opacity(0.16),radius:9,y:4)
        .rotation3DEffect(.degrees(point == nil ? 0:5),
          axis:(x:180-(point?.y ?? 180),y:(point?.x ?? 120)-120,z:1),perspective:0.55)
        .animation(.easeOut(duration:0.18),value:point==nil)
        .onContinuousHover { phase in
          if !reduced,case .active(let p)=phase {point=p} else {point=nil}
        }
      HStack(spacing:12) {
        ForEach(0..<4,id:\.self) { i in
          Button {m.send("memberTint",0,"","",i)} label: {
            Circle().fill(MemberCard.color(i,1)).frame(width:16,height:16)
              .overlay(Circle().inset(by:-3).stroke(Color.primary.opacity(shade==i ? 0.65:0),lineWidth:1.5))
          }.buttonStyle(.plain).accessibilityLabel(["Coral","Blue","Green","Sunset"][i])
            .accessibilityAddTraits(shade==i ? .isSelected:[])
        }
      }
      Button("Edit Name…") {draft=m.state.prefs.memberName ?? "";editing=true}
        .popover(isPresented:$editing) {
          VStack(alignment:.leading,spacing:12) {
            Text("Name on your card").font(.headline)
            TextField("Barc Member",text:$draft).textFieldStyle(.roundedBorder)
            HStack {
              Button("Reset") {apply("")}
              Spacer()
              Button("Cancel") {editing=false}.keyboardShortcut(.cancelAction)
              Button("Done") {apply(draft)}.disabled(draft.utf8.count>240).keyboardShortcut(.defaultAction)
            }
          }.padding().frame(width:290)
        }
    }
  }
  func apply(_ value:String) {
    m.send("memberName",0,value)
    nav.window?.title=nav.title
    editing=false
  }
  var actions:some View {
    VStack(alignment:.leading,spacing:12) {
      Label(m.isPrivate ? "Private window":"On this Mac",systemImage:m.isPrivate ? "eyeglasses":"laptopcomputer")
        .font(.headline)
      Text(m.family.archive==nil ? "Changes stay in memory until you close this session." :
        "Spaces, tabs and history live on this Mac. Windows that share your sidebar update together.")
        .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
      Button("Manage Profiles…") {nav.show(.profiles)}
      Divider().padding(.vertical,5)
      Text("Member card").font(.headline)
      HStack {
        Button("Save…") {save()}
        Button("Copy") {
          if !fixture,let image=art() {
            NSPasteboard.general.clearContents()
            feedback=NSPasteboard.general.writeObjects([image]) ? "Copied":"Couldn’t copy"
          }
        }
        Button("Share…") {preview=true}.popover(isPresented:$preview) {
          VStack(spacing:16) {
            plain
            Text("This picture includes your displayed name and date.").font(.callout)
            HStack {
              Button("Cancel") {preview=false}
              if let image=art() {ShareLink(item:Image(nsImage:image),preview:SharePreview("Barc member card",image:Image(nsImage:image)))}
            }
          }.padding(24)
        }
      }
      if !feedback.isEmpty {Text(feedback).font(.caption).foregroundStyle(.secondary)}
      Divider().padding(.vertical,5)
      Text("Your data").font(.headline)
      Group {
        LabeledContent("Import from another browser") {Button("Import…") {nav.returnToBrowser {m.startImport()}}}
        LabeledContent("Pinned tabs & Favorites") {Button("Export…") {SidebarExport.bookmarks.save(m,in:nav.window)}}
        LabeledContent("All Spaces as Markdown") {Button("Export Data") {SidebarExport.markdown.save(m,in:nav.window)}}
      }.disabled(m.isPrivate || m.isolatedList)
    }.frame(maxWidth:.infinity,alignment:.leading)
  }
  var body:some View {
    ScrollView {
      VStack(spacing:25) {
        DefaultBrowser()
        HStack(alignment:.top,spacing:34) {card;actions}
      }.padding(.horizontal,34).padding(.vertical,16)
    }
  }
}
