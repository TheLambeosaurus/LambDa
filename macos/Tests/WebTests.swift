import AppKit
@main struct WebQA {
 @MainActor static func main() async throws {
  let _=NSApplication.shared
  let d=Desk()
  func check(_ ok:Bool,_ title:String){print(ok ? "PASS":"FAIL",title);fflush(stdout)}
  func ask(_ q:String) async {
   d.start();d.web=true;d.prompt=q;d.send();await d.job?.value
   print(d.problem,d.chats[0].messages.last?.content.prefix(160) ?? "")
  }
  await ask("https://127.0.0.1:11539/api/tags")
  check(!d.problem.isEmpty && d.prompt.contains("127.") && d.chats[0].messages.isEmpty,"reject loopback")
  d.web=true;d.prompt="Mars rover";d.send();let j=d.job;j?.cancel();await j?.value
  check(!d.running && d.prompt=="Mars rover","cancel")
  d.prompt=""
  if !CommandLine.arguments.contains("--quick") {
  await ask("NASA Mars Perseverance rover")
  let msg=d.chats[0].messages.last
  check(msg?.sources?.isEmpty==false && msg?.content.lowercased().contains("perseverance")==true,"live search")
  check(!d.web && Desk().chats.first?.messages.last?.sources?.first?.url==msg?.sources?.first?.url,"one shot and saved links")
  }
  d.fast=true
  await ask("What is https://example.com used for?")
  check(d.chats[0].messages.last?.sources?.first?.url.host()=="example.com" && d.chats[0].messages.last?.content.lowercased().contains("document")==true,"Quick direct read")
 }
}
