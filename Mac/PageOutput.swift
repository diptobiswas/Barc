import AppKit
import PDFKit
import UniformTypeIdentifiers

extension Store {
  @MainActor func saveHTML() {
    guard !fixture,let page=frontPage else {return}
    let url=page.url, save=NSSavePanel()
    save.allowedContentTypes=[.html]
    save.nameFieldStringValue=(URL(string:url)?.host ?? "Page")+".html"
    guard save.runModal() == .OK,let target=save.url,page.url==url else {return}
    page.eval("document.documentElement.outerHTML") { [weak self,weak page] result in
      guard let html=result as? String,page?.url==url else { self?.notice="Couldn’t save the page.";return }
      do { try Data(("<!DOCTYPE html>\n"+html).utf8).write(to:target,options:.atomic) }
      catch { self?.notice="Couldn’t save the page." }
    }
  }
  @MainActor func printPage() {
    guard !fixture,let page=frontPage,let window else {return}
    page.command("pdf") { [weak self,weak page,weak window] result in
      guard let self,let window,let page,self.frontPage===page else {return}
      guard let encoded=result["data"] as? String,let data=Data(base64Encoded:encoded),
            let document=PDFDocument(data:data),
            let task=document.printOperation(for:NSPrintInfo.shared,scalingMode:.pageScaleToFit,autoRotate:true)
        else {self.notice="The page couldn’t be prepared for printing.";return}
      task.jobTitle=page.title
      task.runModal(for:window,delegate:nil,didRun:nil,contextInfo:nil)
    }
  }
}
