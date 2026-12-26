import SwiftUI

struct QuestionEditor:View {
  @ObservedObject var model:QuestionReview
  @State private var forget=false
  @FocusState private var focus:Bool
  private var remote:Bool {model.draft.provider != .apple}
  private var auth:some View {
    VStack(alignment:.leading,spacing:9) {
      Toggle("Allow \(model.draft.provider.rawValue) in this window",isOn:$model.enabled)
      Text("This requires API access. Switching providers or closing this window turns access off.")
        .font(.callout).foregroundStyle(.secondary)
      if model.enabled {
        TextField("Model ID",text:$model.draft.model).textFieldStyle(.roundedBorder)
        SecureField("API key",text:$model.key).textFieldStyle(.roundedBorder)
      }
      HStack {
        if model.enabled {
          Button("Load from Keychain") {model.credential(.load)}
          Button("Save to Keychain") {model.credential(.save)}.disabled(model.key.isEmpty)
        }
        Button("Forget Saved Key") {forget=true}
          .alert("Remove the saved key for \(model.draft.provider.rawValue)?",isPresented:$forget) {
            Button("Cancel",role:.cancel) {}
            Button("Remove",role:.destructive) {model.credential(.remove)}
          }
      }.controlSize(.small)
    }.padding(12).background(.quinary,in:RoundedRectangle(cornerRadius:12))
  }
  private func editor(_ title:String,_ value:Binding<String>,_ size:CGFloat)->some View {
    VStack(alignment:.leading,spacing:5) {
      Text(title).font(.headline)
      TextEditor(text:value).font(.body).scrollContentBackground(.hidden).frame(minHeight:size)
        .padding(5).background(Color(nsColor:.textBackgroundColor),in:RoundedRectangle(cornerRadius:7))
        .overlay(RoundedRectangle(cornerRadius:7).stroke(Color.primary.opacity(0.12)))
        .accessibilityLabel(title)
    }
  }
  @ViewBuilder private var content:some View {
    if let draft=model.approved {
      Text("Review the exact text").font(.headline)
      LabeledContent("Destination",value:draft.provider.host)
      LabeledContent("Model",value:draft.model)
      Text(verbatim:draft.text).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
        .frame(maxWidth:.infinity,alignment:.leading).padding(14)
        .background(.background,in:RoundedRectangle(cornerRadius:9))
      Text("This provider will receive the text above, your API credential and model settings. It may retain the request and charge your account.")
        .foregroundStyle(.secondary)
    } else {
      Picker("Answer with",selection:Binding(get:{model.draft.provider},set:{model.use($0)})) {
        ForEach(AnswerSource.allCases) {Text($0.rawValue).tag($0)}
      }.frame(maxWidth:352)
      if remote {auth}
      else {Text("Answers run on this Mac when Apple Intelligence is available.").foregroundStyle(.secondary)}
      editor("Question",$model.draft.question,74).focused($focus)
      VStack(alignment:.trailing,spacing:6) {
        editor("Selected text",$model.draft.selection,62)
        if model.canSelect {
          Button("Use Selection from Page") {model.read()}.controlSize(.small)
        }
      }
      editor("Instructions",$model.draft.instructions,46)
      Text("Only the text in these fields goes to the model. \(model.draft.text.utf8.count) of 32,000 bytes.")
        .foregroundStyle(.secondary).font(.callout)
    }
  }
  var body:some View {
    if model.retired {
      ContentUnavailableView("The original page changed",systemImage:"lock.shield",
        description:Text("Barc cleared the draft and canceled the review. Start again from the tab you want to use."))
        .frame(maxWidth:.infinity,maxHeight:.infinity)
    } else {
      VStack(spacing:14) {
        HStack(spacing:12) {
          Image(systemName:"sparkles").font(.system(size:30)).foregroundStyle(.indigo)
          VStack(alignment:.leading,spacing:3) {
            Text("Ask Barc").font(.title2.bold())
            Text(model.source).lineLimit(1).truncationMode(.middle)
            Text("Navigating or switching tabs clears this draft.").foregroundStyle(.secondary).font(.callout)
          }
          Spacer()
          Button("Clear") {model.reset()}
        }
        Divider()
        ScrollViewReader { scroll in
          ScrollView {
            VStack(alignment:.leading,spacing:12) {
              Group {content}.disabled(model.busy)
              if !model.answer.isEmpty {
                Divider()
                Text("Answer").font(.headline).id("reply")
                Text(verbatim:model.answer).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
              }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,2)
          }.onChange(of:model.answer) {if !model.answer.isEmpty {scroll.scrollTo("reply",anchor:.top)}}
        }
        Divider()
        HStack {
          if !model.message.isEmpty {Text(model.message).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)}
          Spacer()
          if model.busy {
            ProgressView().controlSize(.small)
            Button("Stop") {model.invalidate()}
          } else if !remote {
            Button("Ask on This Mac") {model.submit()}.buttonStyle(.borderedProminent)
          } else if model.approved != nil {
            Button("Back to Edit") {model.invalidate()}
            Button("Send Once to "+model.draft.provider.rawValue) {model.submit()}.buttonStyle(.borderedProminent)
          } else {
            Button("Review Request") {model.review()}.disabled(!model.enabled || model.key.isEmpty)
          }
        }
      }.padding(22).background(Color(nsColor:.windowBackgroundColor)).onAppear {focus=true}
    }
  }
}
