import AppKit
import SwiftUI

extension Store {
  var allowsQuestion:Bool {!isPrivate && !little && !localFiles && window != nil}
  func asked(_ query:String)->(name:String,question:String)? {
    guard scope.isEmpty else {return nil}
    let typed=query.drop(while:\.isWhitespace)
    var prefix=String(typed.prefix(9))
    if let last=prefix.last,last.isWhitespace {prefix.removeLast();prefix+=" "}
    if prefix.count>=7 && prefix.prefix(6).lowercased()=="ask pi" && prefix.dropFirst(6).first?.isWhitespace==true {prefix="ask pi "}
    let size=Int(Array(prefix.utf8).withUnsafeBufferPointer {barc_question($0.baseAddress,$0.count)})
    if size==0 {return nil}
    return (size==6 ? "Ask Pi":"Ask Barc",String(typed.dropFirst(size).drop(while:\.isWhitespace)))
  }
  @discardableResult func reviewQuestion(_ input:String)->Bool {
    guard let entry=asked(input) else {return false}
    if allowsQuestion && Thread.isMainThread {
      MainActor.assumeIsolated {
        dismiss()
        Desktop.shared.review(self,question:entry.question)
      }
    }
    return true
  }
}

extension Page {
  // A script in the page can replace getSelection, Range or String. Ask the
  // main frame in a second realm. Never scrape the body or editable controls.
  func readExcerpt(limit:Int=32000,_ done:@escaping(String?)->Void) {
    let revision=documentRevision
    command("frames") { [weak self] result in
      guard let self,self.documentRevision==revision,
        let frame=result.mapAt("frameTree","frame")["id"] as? String else {done(nil);return}
      self.command("selectionWorld",["text":frame]) { [weak self] output in
        guard let self,self.documentRevision==revision,let id=output["executionContextId"] as? Int else {done(nil);return}
        let source=#"""
        (() => {
          const s=window.getSelection()
          if(!s || s.rangeCount!==1 || s.isCollapsed) return ""
          const r=s.getRangeAt(0)
          function permitted(n) {
            const e=n && (n.nodeType===1 ? n : n.parentElement)
            return !!(e && !e.isContentEditable && !e.closest(
              'input,textarea,select,[hidden],[inert],[aria-hidden="true"],[contenteditable]:not([contenteditable="false"])'))
          }
          if(!permitted(r.startContainer)||!permitted(r.endContainer)||!permitted(document.activeElement)||
              !r.getClientRects().length) return ""
          let fragment=r.cloneContents()
          if(fragment.querySelector('input,textarea,select,[hidden],[inert],[aria-hidden="true"],script,style,[contenteditable]')) return ""
          const value=s.toString()
          return value.length<=\#(limit) ? value:""
        })()
        """#
        self.command("signal",["x":id,"text":source]) { [weak self] result in
          let value=result.mapAt("result").textAt("value")
          done(self?.documentRevision==revision && value.utf8.count<=limit && !value.isEmpty ? value:nil)
        }
      }
    }
  }
}

@MainActor final class QuestionReview:ObservableObject {
  typealias Transport=(URLRequest) async throws->(Data,Int)
  weak var owner:Store?
  private weak var page:Page?
  private let initialPage:ObjectIdentifier?
  private let revision:UUID?,focus:UUID
  private let location:String?
  private let onPage:Bool
  let source:String
  let post:Transport
  @Published var draft:QuestionDraft {didSet {if draft != oldValue {invalidate()}}}
  @Published var enabled=false {didSet {invalidate();if !enabled {key=""}}}
  @Published var key="" {didSet {invalidate()}}
  @Published var message=""
  @Published private(set) var approved:QuestionDraft?
  @Published private(set) var answer=""
  @Published private(set) var busy=false
  @Published private(set) var retired=false
  private var generation=UUID()
  private var request:Task<Void,Never>?
  init(_ m:Store,question:String,fromPage:Bool=false,post:@escaping Transport=QuestionTransport.once) {
    owner=m
    onPage=fromPage
    let current=m.frontPage
    page=current
    location=current?.url
    revision=current?.documentRevision
    focus=m.focusRevision
    initialPage=current.map(ObjectIdentifier.init)
    draft=QuestionDraft(question:question)
    self.post=post
    var details=[fromPage ? "Ask on Page":(current==nil ? "Current Space":"Current tab")]
    if m.state.flag("draftTitle"),let title=current?.title,!title.isEmpty {details.append(title)}
    if m.state.flag("draftOrigin"),let current,let url=URL(string:current.url),
       let scheme=url.scheme,let host=url.host {details.append(scheme+"://"+host)}
    source=details.joined(separator:" · ")
  }
  @discardableResult func validateSource()->Bool {
    guard !retired,let owner,owner.allowsQuestion,owner.focusRevision==focus,
          owner.frontPage.map(ObjectIdentifier.init)==initialPage,owner.frontPage===page,
          page?.hasClosed != true,page?.documentRevision==revision,page?.url==location,
          !onPage || (page != nil && owner.state.flag("askOnPage")),
          fixture || owner.window?.isVisible==true else {retire();return false}
    return true
  }
  func invalidate() {
    generation=UUID()
    request?.cancel()
    request=nil
    approved=nil
    message=""
    answer=""
    busy=false
  }
  func reset() {
    enabled=false
    draft=QuestionDraft()
    invalidate()
  }
  func retire() {
    guard !retired else {return}
    retired=true
    reset()
  }
  func use(_ provider:AnswerSource) {
    guard provider != draft.provider else {return}
    enabled=false
    draft.model=""
    draft.provider=provider
  }
  func credential(_ action:QuestionKey.Action) {
    guard validateSource(),enabled || action == .remove else {return}
    invalidate()
    do {
      key=try QuestionKey.run(action,for:draft.provider,key:key)
      switch action {
      case .load:message="Loaded this provider’s key for this window."
      case .save:message="Saved to Keychain on this Mac."
      case .remove:enabled=false;message="Removed the saved key."
      }
    } catch {message=error.localizedDescription}
  }
  var canSelect:Bool {page.flatMap {ImportReader.web($0.url)} != nil}
  func read() {
    guard validateSource(),canSelect,let page else {return}
    invalidate()
    let token=generation
    page.readExcerpt { [weak self] text in
      guard let self,self.validateSource(),self.generation==token else {return}
      guard let text else {self.message="Select visible page text outside a form field.";return}
      self.draft.selection=text
    }
  }
  func review() {
    invalidate()
    guard validateSource(),enabled,draft.provider != .apple else {return}
    do {
      _=try draft.request(key)
      approved=draft
    } catch {message=error.localizedDescription}
  }
  func submit() {
    guard !busy,validateSource() else {return}
    let remote=draft.provider != .apple
    if remote && (!enabled || approved != draft) {message=AnswerIssue.review.message;return}
    let snapshot=draft,secret=key
    invalidate()
    let token=generation
    busy=true
    let transport=post
    request=Task { [weak self] in
      guard let self,self.generation==token,self.validateSource(),!Task.isCancelled else {return}
      defer {if self.generation==token {self.busy=false;self.request=nil}}
      do {
        let value:String
        if remote {
          let result=try await transport(snapshot.request(secret))
          value=try snapshot.decode(result.0,status:result.1)
        } else {value=try await snapshot.localAnswer()}
        guard self.generation==token,!Task.isCancelled,self.validateSource() else {return}
        self.answer=value
      } catch {
        guard self.generation==token,!Task.isCancelled,self.validateSource() else {return}
        self.message=(error as? AnswerIssue)?.message ?? "The request could not be completed. Barc didn’t retry."
      }
    }
  }
}

final class QuestionWindow:NSWindow {
  let review:QuestionReview
  private var watch:Task<Void,Never>?
  init(_ review:QuestionReview) {
    self.review=review
    let size=CGSize(width:620,height:650)
    super.init(contentRect:CGRect(origin:.zero,size:size),styleMask:[.titled,.closable,.miniaturizable,.resizable],
       backing:.buffered,defer:false)
    title="Ask Barc"
    isReleasedWhenClosed=false
    isRestorable=false
    tabbingMode = .disallowed
    let view=NSHostingView(rootView:QuestionEditor(model:review))
    view.sizingOptions=[]
    contentView=view
    contentMinSize=NSSize(width:550,height:480)
    setContentSize(size)
    center()
    watch=Task { [weak review] in
      while !Task.isCancelled {
        do {try await Task.sleep(for:.milliseconds(200))} catch {break}
        if review?.validateSource() != true {break}
      }
    }
  }
  override func close() {
    watch?.cancel()
    review.retire()
    contentView=nil
    super.close()
    if Desktop.shared.questionWindow===self {Desktop.shared.questionWindow=nil}
  }
}
extension Desktop {
  func review(_ m:Store,question:String?=nil,onPage:Bool=false) {
    guard m.allowsQuestion,!onPage || (m.state.flag("askOnPage") && m.frontPage != nil) else {
      m.notice="Ask Barc requires a regular browser window."
      return
    }
    if let win=questionWindow,question==nil,win.review.owner===m,win.review.validateSource() {
      if !fixture {win.makeKeyAndOrderFront(nil)}
      return
    }
    questionWindow?.close()
    let review=QuestionReview(m,question:question ?? "",fromPage:onPage)
    guard review.validateSource() else {return}
    let win=QuestionWindow(review)
    questionWindow=win
    if fixture {win.contentView?.layoutSubtreeIfNeeded()} else {win.makeKeyAndOrderFront(nil)}
  }
}
