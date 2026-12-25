import Foundation

@main struct IOSChecks {
    static func main() {
        var count = 0
        var errors = 0
        func check(_ ok: Bool, _ name: String) {
            count += 1
            print(ok ? "PASS" : "FAIL", name)
            if !ok { errors += 1 }
        }

        // 1. Balanced Wikipedia parentheses preserved & private/local URLs rejected
        let extracted = IOSWebResearch.extractSafeHTTPSURLs(
            from: "Read (https://en.wikipedia.org/wiki/Swift_(programming_language)). Also https://127.0.0.1/secret and https://192.168.1.5/admin"
        )
        check(
            extracted.map(\.absoluteString) == ["https://en.wikipedia.org/wiki/Swift_(programming_language)"],
            "IOSWebResearch preserves balanced Wikipedia parens and blocks private/loopback URLs"
        )

        // 2. Bug #4 regression: RFC1918 172.16-31 blocked, while public Google 172.217.x.x is ALLOWED!
        check(!IOSWebResearch.isPublicHTTPS(URL(string: "https://172.16.0.1/a")!), "Blocks 172.16.x.x private IP")
        check(!IOSWebResearch.isPublicHTTPS(URL(string: "https://172.24.5.1/a")!), "Blocks 172.24.x.x private IP")
        check(!IOSWebResearch.isPublicHTTPS(URL(string: "https://172.31.255.1/a")!), "Blocks 172.31.x.x private IP")
        check(IOSWebResearch.isPublicHTTPS(URL(string: "https://172.217.14.206/search")!), "Allows public 172.217.x.x IP (not mistakenly blocked by 172.2 prefix)")
        check(!IOSWebResearch.isPublicHTTPS(URL(string: "https://[::1]/local")!), "Blocks IPv6 loopback [::1]")
        check(!IOSWebResearch.isPublicHTTPS(URL(string: "http://example.com")!), "Blocks non-HTTPS URLs")
        check(!IOSWebResearch.isPublicHTTPS(URL(string: "https://myprinter.local/status")!), "Blocks .local mDNS hostnames")

        // 3. Bug #9 regression: multiline <script> and <style> blocks stripped completely
        let multilineHTML = """
        <html>
        <head>
        <style>
          body { color: red; }
          .secret-css { display: none; }
        </style>
        <script type="text/javascript">
          const leaked = "DO_NOT_LEAK_JS";
          console.log(leaked);
        </script>
        </head>
        <body>
          <nav>
            Nav Menu Item
          </nav>
          <main><h1>Clean Article &amp; Facts</h1><p>Useful body text here.</p></main>
          <footer>
            Copyright Footer
          </footer>
        </body>
        </html>
        """
        let stripped = IOSWebResearch.stripHTML(multilineHTML)
        check(
            stripped.contains("Clean Article & Facts")
                && stripped.contains("Useful body text here.")
                && !stripped.contains("DO_NOT_LEAK_JS")
                && !stripped.contains("secret-css")
                && !stripped.contains("Nav Menu Item")
                && !stripped.contains("Copyright Footer"),
            "IOSWebResearch.stripHTML strips multiline <script>, <style>, <nav>, and <footer> blocks cleanly"
        )

        // 4. Auto-search heuristics
        check(IOSWebResearch.shouldAutoSearch(prompt: "What is the latest SwiftUI version?"), "shouldAutoSearch triggers for factual/latest questions")
        check(!IOSWebResearch.shouldAutoSearch(prompt: "Hi there"), "shouldAutoSearch skips casual short greetings")

        // 5. LambDa 7.0 iOS Share Extension & Siri lambda:// handoff parser
        let shareURL = LambDaDeepLinkParser.buildShareURL(
            text: "Explain this recipe simply",
            urlString: "https://example.com/soup",
            title: "Tomato Soup",
            autoSend: true
        )
        let parsedShare = shareURL.flatMap { LambDaDeepLinkParser.parse($0) }
        check(
            parsedShare?.autoSend == true
                && (parsedShare?.prompt.contains("Explain this recipe simply") ?? false)
                && (parsedShare?.prompt.contains("https://example.com/soup") ?? false),
            "LambDaDeepLinkParser round-trips Share Extension Safari link + instruction cleanly"
        )
        let siriAsk = LambDaDeepLinkParser.parse(URL(string: "lambda://ask?q=Dinner%20ideas")!)
        check(
            siriAsk?.prompt == "Dinner ideas" && siriAsk?.autoSend == true,
            "LambDaDeepLinkParser parses Siri/Action Button lambda://ask deep links"
        )

        print("IOSChecks Total", count, "failures", errors)
        if errors > 0 { exit(1) }
    }
}
