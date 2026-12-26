import Foundation
import Security
#if canImport(FoundationModels)
import FoundationModels
#endif

enum AnswerSource:String,Identifiable,CaseIterable {
  case apple="Apple Intelligence",openAI="OpenAI API",claude="Claude API",gemini="Gemini API"
  var id:Self {self}
  var host:String {
    switch self {
    case .apple:return "This Mac"
    case .openAI:return "api.openai.com"
    case .claude:return "api.anthropic.com"
    case .gemini:return "generativelanguage.googleapis.com"
    }
  }
}
struct AnswerIssue:LocalizedError {
  let message:String
  init(_ message:String) {self.message=message}
  var errorDescription:String? {message}
  static let review=Self("Review this request before sending.")
  static let key=Self("Check the API key and its permissions.")
  static let keychain=Self("The device-only Keychain item is unavailable. You can enter a key just for this window.")
  static let local=Self("Apple Intelligence is unavailable or couldn’t answer. No cloud provider was contacted.")
  static let empty=Self("No usable answer was returned.")
  static let blocked=Self("The provider blocked this request.")
  static let large=Self("The answer exceeded 2 MB.")
}
struct QuestionDraft:Equatable {
  var provider:AnswerSource = .apple
  var model="",question="",selection="",instructions=""
  var text:String {
    var output=question
    if !selection.isEmpty {output+="\n\nSelected text\n"+selection}
    if !instructions.isEmpty {output+="\n\nInstructions\n"+instructions}
    return output
  }
  func validate()throws {
    guard !question.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,text.utf8.count<=32_000 else {
      throw AnswerIssue("Enter a question. Keep the combined text under 32 KB.")
    }
    if provider != .apple && !Array(model.utf8).withUnsafeBufferPointer({barc_model($0.baseAddress,$0.count)}) {
      throw AnswerIssue("Enter the model ID for this API account.")
    }
  }
  static func valid(_ key:String)->Bool {
    !key.isEmpty && key.utf8.count<4096 && key.utf8.allSatisfy {(33...126).contains($0)}
  }
  func request(_ key:String)throws->URLRequest {
    try validate()
    guard Self.valid(key) else {throw AnswerIssue.key}
    let path:String,params:Object,headers:[String:String]
    switch provider {
    case .apple:throw AnswerIssue.review
    case .openAI:
      path="/v1/responses"
      params=["input":text,"model":model,"max_output_tokens":2048,"store":false]
      headers=["Authorization":"Bearer "+key]
    case .claude:
      path="/v1/messages"
      params=["messages":[["role":"user","content":text]],"model":model,"max_tokens":2048]
      headers=["x-api-key":key,"anthropic-version":"2023-06-01"]
    case .gemini:
      path="/v1beta/models/"+model+":generateContent"
      params=["contents":[["role":"user","parts":[["text":text]]]],"generationConfig":["maxOutputTokens":2048]]
      headers=["x-goog-api-key":key]
    }
    guard let address=URL(string:"https://"+provider.host+path),address.host==provider.host,address.query==nil else {
      throw AnswerIssue.review
    }
    var req=URLRequest(url:address,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:45)
    req.httpMethod="POST"
    req.httpShouldHandleCookies=false
    req.setValue("application/json",forHTTPHeaderField:"Content-Type")
    for (name,value) in headers {req.setValue(value,forHTTPHeaderField:name)}
    req.httpBody=try JSONSerialization.data(withJSONObject:params)
    return req
  }
  func decode(_ data:Data,status:Int)throws->String {
    switch status {
    case 200..<300:break
    case 401,403:throw AnswerIssue.key
    case 404:throw AnswerIssue("This model is unavailable. Check the model ID and your access.")
    case 408,504:throw AnswerIssue("Request timed out. Barc didn’t retry.")
    case 429:throw AnswerIssue("The provider reported a limit. Check your API usage.")
    default:throw AnswerIssue("Request declined or unavailable. Barc didn’t retry.")
    }
    guard data.count<=2*1024*1024 else {throw AnswerIssue.large}
    guard let object=try? JSONSerialization.jsonObject(with:data) as? Object else {throw AnswerIssue.empty}
    var lines=[String]()
    switch provider {
    case .apple:throw AnswerIssue.review
    case .openAI:
      for message in object.arrayAt("output") where message.textAt("type")=="message" {
        for part in message.arrayAt("content") where part.textAt("type")=="output_text" {lines.append(part.textAt("text"))}
      }
    case .claude:
      for element in object.arrayAt("content") where element.textAt("type")=="text" {lines.append(element.textAt("text"))}
    case .gemini:
      let blocked=object.mapAt("promptFeedback").textAt("blockReason")
      guard blocked.isEmpty || blocked=="BLOCK_REASON_UNSPECIFIED" else {throw AnswerIssue.blocked}
      guard let result=object.arrayAt("candidates").first else {throw AnswerIssue.empty}
      guard ["","STOP","MAX_TOKENS"].contains(result.textAt("finishReason")) else {throw AnswerIssue.blocked}
      for part in result.mapAt("content").arrayAt("parts") where part.boolAt("thought") != true {lines.append(part.textAt("text"))}
    }
    let answer=lines.joined(separator:"\n").trimmingCharacters(in:.whitespacesAndNewlines)
    guard !answer.isEmpty else {throw AnswerIssue.empty}
    return answer
  }
  func localAnswer() async throws->String {
    try validate()
    guard provider == .apple && !fixture else {throw AnswerIssue.local}
    #if canImport(FoundationModels)
    if #available(macOS 26.0,*),SystemLanguageModel.default.isAvailable {
      let session=LanguageModelSession()
      do {return try await session.respond(to:text).content}
      catch {throw AnswerIssue.local}
    }
    #endif
    throw AnswerIssue.local
  }
}

private final class RejectRedirect:NSObject,URLSessionTaskDelegate {
  func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                  newRequest request:URLRequest,completionHandler:@escaping(URLRequest?)->Void) {
    completionHandler(nil)
  }
}
enum QuestionTransport {
  static func once(_ request:URLRequest) async throws->(Data,Int) {
    guard !fixture else {throw AnswerIssue.review}
    let config=URLSessionConfiguration.ephemeral
    config.httpShouldSetCookies=false
    config.httpCookieStorage=nil
    config.urlCache=nil
    config.urlCredentialStorage=nil
    config.timeoutIntervalForResource=60
    config.waitsForConnectivity=false
    let session=URLSession(configuration:config,delegate:RejectRedirect(),delegateQueue:nil)
    defer {session.invalidateAndCancel()}
    let (stream,answer)=try await session.bytes(for:request)
    guard let response=answer as? HTTPURLResponse,response.url==request.url else {throw AnswerIssue.review}
    guard (200...299).contains(response.statusCode) else {return (Data(),response.statusCode)}
    var data=Data()
    for try await byte in stream {
      guard data.count<2*1024*1024 else {throw AnswerIssue.large}
      data.append(byte)
    }
    return (data,response.statusCode)
  }
}

enum QuestionKey {
  enum Action:String,CaseIterable {case load="Load from Keychain",save="Save to Keychain",remove="Forget Saved Key"}
  static func run(_ action:Action,for provider:AnswerSource,key:String)throws->String {
    // No background discovery, cross-provider search, or automatic loading.
    guard !fixture,provider != .apple else {throw AnswerIssue.keychain}
    var match:[String:Any]=[
      kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"com.dipto.studio.barc.ask",
      kSecAttrAccount as String:provider.host,kSecAttrSynchronizable as String:false,
      kSecUseDataProtectionKeychain as String:true]
    switch action {
    case .load:
      match[kSecReturnData as String]=true
      var value:CFTypeRef?
      guard SecItemCopyMatching(match as CFDictionary,&value)==errSecSuccess,let data=value as? Data,
        let raw=String(data:data,encoding:.utf8),QuestionDraft.valid(raw) else {throw AnswerIssue.keychain}
      return raw
    case .save:
      guard QuestionDraft.valid(key) else {throw AnswerIssue.key}
      let attributes:[String:Any]=[kSecValueData as String:Data(key.utf8),
        kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
      let insert=match.merging(attributes,uniquingKeysWith:{a,_ in a})
      let result=SecItemAdd(insert as CFDictionary,nil)
      guard result==errSecSuccess || (result==errSecDuplicateItem &&
        SecItemUpdate(match as CFDictionary,attributes as CFDictionary)==errSecSuccess) else {throw AnswerIssue.keychain}
      return key
    case .remove:
      let status=SecItemDelete(match as CFDictionary)
      guard status==errSecSuccess || status==errSecItemNotFound else {throw AnswerIssue.keychain}
      return ""
    }
  }
}
