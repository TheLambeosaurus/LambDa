import Foundation
import PDFKit
import AppKit
@main struct QA {
 @MainActor static func main() async throws {
  let _=NSApplication.shared
  var count=0
  var errors=0
  func check(_ ok:Bool,_ label:String){count+=1;if !ok {errors+=1}; print(ok ? "PASS":"FAIL",label);fflush(stdout)}
  let d=Desk()
  check(d.chats.count==1 && d.prompt.isEmpty,"clean first launch")
  d.prompt="    \n";d.send();check(!d.running,"empty send")
  d.prompt=String(repeating:"a",count:18000);d.send();check(!d.running && !d.problem.isEmpty,"oversize input")
  let text=dataFolder.appending(path:"sample.txt")
  try Data("The meeting code is LIME42.".utf8).write(to:text)
  d.prompt="draft one";d.loadFile(text)
  check(d.file?.text?.contains("LIME42")==true,"attach text")
  let first=d.current;d.start()
  check(d.file==nil && d.prompt=="","isolate attachment")
  let second=d.current;d.prompt="draft 2";d.current=first
  check(d.file != nil && d.prompt=="draft one","recover draft and attachment")
  d.current=second;check(d.file==nil && d.prompt=="draft 2","switch back")
  d.forget();check(d.chats.count==1 && d.current==first,"delete chat")
  d.forget();check(d.chats.count==1 && d.chats[0].messages.isEmpty,"delete last chat")
  try Data(repeating:65,count:15001).write(to:text)
  d.loadFile(text);check(!d.problem.isEmpty && d.file==nil,"oversize file")
  d.loadFile(dataFolder.appending(path:"absent.txt"));check(!d.problem.isEmpty,"missing file")
  let pdf=dataFolder.appending(path:"test.pdf")
  var box=CGRect(x:0,y:0,width:400,height:280)
  let ctx=CGContext(pdf as CFURL,mediaBox:&box,nil)!
  ctx.beginPDFPage(nil)
  let line=CTLineCreateWithAttributedString(NSAttributedString(string:"The invoice total is 83 dollars.",attributes:[.font:NSFont.systemFont(ofSize:16)]))
  ctx.textPosition=CGPoint(x:30,y:140);CTLineDraw(line,ctx);ctx.endPDFPage();ctx.closePDF()
  d.loadFile(pdf);check(d.file?.text?.contains("83")==true,"PDF text")
  func ask(_ s:String)async->String {
    d.prompt=s;d.send();let t=d.job;await t?.value
    if !d.problem.isEmpty { print("Issue",d.problem);return "" }
    let v=d.chats[0].messages.last?.content ?? ""
    print("Reply",v.prefix(110));return v
  }
  let a=await ask("What is the invoice total? Reply with only the number.")
  check(a.contains("83"),"Gemma PDF comprehension")
  let b=await ask("What is that plus 17? Only a number.")
  check(b.contains("100"),"follow-up arithmetic")
  let saved=Desk();check(saved.chats.first?.messages.count==4 && saved.chats.first?.messages.last?.content==b,"reopen saved chat")
  d.start();d.loadFile(URL(fileURLWithPath:FileManager.default.currentDirectoryPath+"/Icon.png"))
  check(d.file?.image != nil,"image attachment")
  let v=await ask("What color is the speech bubble? A short phrase.")
  check(["teal","aqua","green","mint","turquoise","cyan"].contains{v.lowercased().contains($0)},"Gemma vision")
  d.start();d.reason=true
  let g=await ask("How many days in a leap year? Only the number.")
  check(g.contains("366"),"reasoning mode")
  d.reason=false;d.fast=true;d.start()
  let f=await ask("Translate good morning to Spanish. Only the translation.")
  check(f.count<64 && f.lowercased().contains("buenos"),"quick mode")
  d.start();d.prompt="Write 100 paragraphs about oceans.";d.send();let task=d.job;d.send();check(d.chats[0].messages.count==1,"duplicate submit")
  try await Task.sleep(for:.milliseconds(200));task?.cancel();await task?.value
  check(!d.running && d.job==nil,"stop generation")
  let again=await ask("Write only the answer to 8 times 7.")
  check(again.count<24 && again.contains("56"),"resend after stop")
  check(!FileManager.default.fileExists(atPath:lease.path),"release Atlas worker")
  try Data("broken".utf8).write(to:d.saveURL)
  let broken=Desk();check(!broken.problem.isEmpty && broken.chats.count==1,"malformed history")
  check(try FileManager.default.contentsOfDirectory(atPath:dataFolder.path).contains{$0.hasPrefix("recovery-")},"recovery copy")
  print("Total",count,"failures",errors);if errors>0{exit(1)}
 }
}
