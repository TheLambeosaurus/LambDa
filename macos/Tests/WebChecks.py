import web
for u in ['http://example.com','https://localhost','https://127.0.0.1','https://[::1]','file:///etc/hosts','https://abc:pwd@example.com','https://169.254.169.254','https://192.168.0.1','https://10.0.0.1','https://example.com:8080']:
 try:web.target(u)
 except ValueError:continue
 raise AssertionError(u)
def no_search(q): raise AssertionError("unexpected search")
web.discover=no_search
web.get=lambda u:(u,"<title>Demo</title><script>bad()</script><nav>ignore this</nav><main><p>Good text. "*1+"A short paragraph for the web reader, with enough text to be read as a document.</p></main>",'text/html')
pages=web.run("Compare https://a.example and https://b.example",1000)
assert len(pages)==2 and all("Good text" in p["text"] and "bad" not in p["text"] for p in pages)
print("Passed URL restrictions, direct request isolation, multiple links, script removal")
