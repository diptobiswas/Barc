import AppKit

extension Checks {
  func exerciseAsk() async {
    let host=Desktop.shared
    let first=m.state.space.active,saved=m.state.visits.count
    m.handle("command")
    let bar=CommandBar(m:m)
    m.query="Ask Pi dry run"
    var rows=bar.results
    check(rows.count==1 && rows[0].kind=="question" && rows[0].title=="Ask Pi…" && rows[0].url=="dry run",
      "Pi invocation yields exactly one review action")
    m.dismiss()
    check(m.page===p && m.pane == .none && host.questionWindow==nil,"Cancel leaves the web page intact")
    m.handle("command")
    for query in ["ASK BARC","  ask pi\tdraft","Ask Pi\u{2002}one","ask barc\nsecond"] {
      check(m.asked(query) != nil,"Whitespace and case for question prefix")
    }
    check(m.asked("ask piper")==nil && m.asked("Ask Barcelona")==nil,"Similar words still use ordinary search")
    m.query="ask pi revised question"
    rows=bar.results
    bar.pick(rows[0])
    await wait(310)
    guard let panel=host.questionWindow else {check(false,"Review opened");return}
    let model=panel.review
    capture("ask",in:panel)
    check(panel.contentView?.bounds.size==CGSize(width:620,height:650) && !panel.isVisible &&
        m.pane == .none && model.draft.question=="revised question" && model.draft.selection.isEmpty,
      "Editable review opens at 620 by 650 and includes no automatic selection")
    check(m.page===p && m.state.tabs.count==1 && m.state.visits.count==saved && p.url==original,
      "A question does not open a tab, visit a search provider or navigate the source")
    let setup="""
      (()=>{let node=document.createElement('p');node.id="ordinary";node.textContent="Only this excerpt";
      node.setAttribute('style','display:block;color:black;background:white;position:fixed;left:20px;top:30px;z-index:9');
      document.body.appendChild(node);window.getSelection().selectAllChildren(node);
      window.realSelection=window.getSelection;window.getSelection=()=>{throw Error("Page override should be ignored")};return true})()
      """
    check(await eval(p,setup) as? Bool==true,"Page selection and page-script override are active")
    model.read()
    await until("Isolated review reads only the visible selection") {model.draft.selection=="Only this excerpt" || !model.message.isEmpty}
    check(model.draft.selection=="Only this excerpt","Selection survives a hostile main-world replacement")
    _=await eval(p,"document.querySelector('input').focus();true")
    model.draft.selection=""
    model.read()
    await until("Editable fields are excluded from review") {!model.message.isEmpty}
    check(model.draft.selection.isEmpty,"A focused input does not contribute text")
    _=await eval(p,"window.getSelection=window.realSelection;document.activeElement.blur();true")
    model.use(.openAI)
    model.enabled=true
    model.key="synthetic-credential"
    model.draft.model="model-test"
    model.draft.instructions="A short answer"
    model.review()
    await wait(150)
    capture("review",in:panel)
    check(model.approved?.text=="revised question\n\nInstructions\nA short answer" && !model.busy,"Exact editable text is reviewed before submission")
    model.draft.question="new version"
    check(model.approved==nil,"Editing the draft clears its approval")
    model.review()
    model.use(.gemini)
    check(model.key.isEmpty && !model.enabled && model.draft.model.isEmpty && model.approved==nil,
      "Changing providers forgets the current permission and key")
    m.send("open",0,original+"&ask-switch")
    m.send("choose",first)
    await until("A rapid round-trip tab change retires the original draft") {model.retired}
    check(model.draft.question.isEmpty && model.draft.instructions.isEmpty && !model.busy && model.key.isEmpty,
      "Source changes erase request contents")
    panel.close()
    host.open(.incognito,from:m)
    let secret=host.models.values.first {$0.isPrivate}!
    check(secret.pane == .command && secret.active==nil && secret.pages.isEmpty,"A new private window starts at the command bar")
    secret.query="Ask Pi private draft"
    let restricted=CommandBar(m:secret)
    let blocked=restricted.results
    check(blocked.count==1 && blocked[0].title=="Ask Pi requires a regular browser window" &&
      blocked[0].kind=="question","Private Ask is a single locked command")
    restricted.pick(blocked[0])
    secret.submit(secret.query)
    check(secret.pane == .command && secret.pages.isEmpty && secret.state.tabs.isEmpty && secret.state.visits.isEmpty &&
      host.questionWindow==nil && secret.query=="Ask Pi private draft","Neither Return path can send a private question to search")
    secret.window?.close()
    let little=host.newWindow(little:true,from:m)
    little.query="Ask Barc tiny draft"
    let compact=CommandBar(m:little)
    compact.pick(compact.results[0])
    check(little.card && little.pane == .command && little.pages.isEmpty && host.questionWindow==nil,
      "Little windows also block questions before search")
    little.window?.close()
    m.send("flag",0,"askOnPage","",1)
    host.review(m,onPage:true)
    guard let onPage=host.questionWindow else {check(false,"On-page editor");return}
    m.send("flag",0,"askOnPage","",0)
    check(!onPage.review.validateSource() && onPage.review.retired,"Disabling Ask on Page revokes ongoing access")
    onPage.close()
    await checkProviders()
    host.review(m,question:"reload check")
    let window=host.questionWindow!
    p.command("reload")
    check(!window.review.validateSource() && window.review.retired,"Same-URL reload cancels a review")
    window.close()
    m.persist()
    let text=String(decoding:try! Data(contentsOf:m.file!),as:UTF8.self)
    check(!text.contains("revised question") && !text.contains("Only this excerpt") &&
      !text.contains("synthetic-credential") && !text.contains("private draft"),"Draft, selection and credential remain outside the saved workspace")
  }
  func checkProviders() async {
    let bodies:[AnswerSource:String]=[
      .openAI:#"{"output":[{"type":"message","content":[{"type":"output_text","text":"Visible answer"}]}]}"#,
      .claude:#"{"content":[{"type":"tool","text":"ignored"},{"type":"text","text":"Visible answer"}]}"#,
      .gemini:#"{"candidates":[{"finishReason":"STOP","content":{"parts":[{"text":"ignored","thought":true},{"text":"Visible answer"}]}}]}"#]
    let fields:[AnswerSource:String]=[.openAI:"Authorization",.claude:"x-api-key",.gemini:"x-goog-api-key"]
    for provider in [AnswerSource.openAI,.claude,.gemini] {
      let data=Data(bodies[provider]!.utf8)
      var calls=[URLRequest]()
      let review=QuestionReview(m,question:"Review me") {request in
        calls.append(request)
        try await Task.sleep(for:.milliseconds(35))
        return (data,200)
      }
      review.use(provider)
      review.enabled=true
      review.draft.model="test-model"
      review.key="synthetic-key"
      review.submit()
      check(!review.busy && calls.isEmpty && review.approved==nil,provider.rawValue+" requires separate one-time review")
      review.review()
      review.submit()
      review.submit()
      await until(provider.rawValue+" decodes text from a synthetic reply") {!review.busy && review.answer=="Visible answer"}
      check(calls.count==1 && review.approved==nil && calls.first?.url?.host==provider.host &&
        calls.first?.httpShouldHandleCookies==false && calls.first?.url?.query==nil &&
        calls.first?.value(forHTTPHeaderField:fields[provider]!)?.hasSuffix("synthetic-key")==true,
        provider.rawValue+" submits at most once to the expected origin")
      let body=String(decoding:calls[0].httpBody!,as:UTF8.self)
      check(body.contains("Review me") && body.contains("2048") && !body.contains("synthetic-key") &&
        !body.contains("127.0.0.1"),provider.rawValue+" sends no location, cookies or credential in the message body")
      review.review()
      review.submit()
      review.retire()
      await wait(60)
      check(calls.count==1 && review.answer.isEmpty && !review.busy,provider.rawValue+" retires a pending request")
    }
    var bad=QuestionDraft(provider:.gemini,model:"not/allowed",question:"example")
    check((try? bad.request("test"))==nil,"Model validation blocks path changes")
    bad.model="example"
    check((try? bad.request("a\nb"))==nil && (try? bad.decode(Data("{}".utf8),status:429))==nil,"Invalid credentials and rate limits fail closed")
    bad.question=String(repeating:"💡",count:8001)
    check((try? bad.request("test"))==nil,"Question size limit counts UTF-8 bytes")
    let blocked=Data(#"{"candidates":[{"finishReason":"SAFETY","content":{"parts":[{"text":"ignored"}]}}]}"#.utf8)
    check((try? bad.decode(blocked,status:200))==nil,"Provider refusals are respected")
  }
}
