import base64, concurrent.futures as cf, html, html.parser, http.client, ipaddress, json, re, signal, socket, sys, urllib.parse as up

SKIP_TAGS = {'script', 'style', 'svg', 'nav', 'footer', 'form', 'noscript', 'template', 'iframe'}

def target(url):
    p = up.urlsplit(url)
    h = p.hostname or ''
    if p.scheme != 'https' or p.username is not None or p.port not in (None, 443) or '.' not in h or not re.fullmatch('[a-zA-Z0-9.-]+', h) or h.endswith(('.local', '.internal', '.localhost')):
        raise ValueError()
    ips = [ipaddress.ip_address(r[4][0]) for r in socket.getaddrinfo(h, 443, socket.AF_INET, socket.SOCK_STREAM)]
    if not ips or not all(i.is_global and not i.is_multicast for i in ips):
        raise ValueError()
    return h, str(ips[0]), up.quote(up.urlunsplit(('', '', p.path or '/', p.query, '')), safe="/?&=:+@%$;,~!()*'-_")

def get(url):
    for _ in range(6):
        h, ip, path = target(url)
        c = http.client.HTTPSConnection(h, timeout=6)
        c._create_connection = lambda addr, *a, **kw: socket.create_connection((ip, 443), 6)
        try:
            c.request('GET', path, headers={
                'User-Agent': 'LambDa/3.0 (Macintosh; personal reader)',
                'Accept': 'text/html,text/plain,text/markdown'
            })
            r = c.getresponse()
            if r.status in (301, 302, 303, 307, 308):
                url = up.urljoin(url, r.getheader('Location') or '')
                continue
            mime = r.headers.get_content_type()
            if r.status != 200 or mime not in ('text/html', 'application/xhtml+xml', 'text/plain', 'text/markdown'):
                raise ValueError(r.status)
            return url, r.read(3_000_000).decode(r.headers.get_content_charset() or 'utf8', 'replace'), mime
        finally:
            c.close()
    raise ValueError()

class Reader(html.parser.HTMLParser):
    def __init__(self):
        super().__init__()
        self.skip_stack = []
        self.title = []
        self.parts = []
        self.in_title = False
        self.main_depth = 0
        self.core = []

    def handle_starttag(self, t, a):
        if t in SKIP_TAGS:
            self.skip_stack.append(t)
            return
        if self.skip_stack:
            return
        if t == 'title':
            self.in_title = True
        if t in ('article', 'main'):
            self.main_depth += 1
        if t in ('p', 'br', 'li', 'div', 'h1', 'h2', 'h3', 'h4', 'tr', 'pre', 'code'):
            self.handle_data('\n')

    def handle_endtag(self, t):
        if self.skip_stack and self.skip_stack[-1] == t:
            self.skip_stack.pop()
            return
        if t == 'title':
            self.in_title = False
        if t in ('article', 'main') and self.main_depth > 0:
            self.main_depth -= 1

    def handle_data(self, s):
        if self.skip_stack:
            return
        if self.in_title:
            self.title.append(s)
            return
        self.parts.append(s)
        if self.main_depth > 0:
            self.core.append(s)

def search_bing(q):
    s = get('https://www.bing.com/search?' + up.urlencode({'q': q}))[1]
    links = []
    for block in re.split(r'<li\b[^>]*class="b_algo\b[^"]*"', s)[1:12]:
        a = re.search(r'<h2[^>]*>\s*<a\b[^>]*href="([^"]+)"', block)
        if not a:
            continue
        u = html.unescape(a[1])
        try:
            if u.startswith('https://www.bing.com/ck/'):
                token = up.parse_qs(up.urlsplit(u).query)['u'][0]
                if not token.startswith('a1'):
                    continue
                u = base64.urlsafe_b64decode(token[2:] + '===').decode()
            if u.startswith('https://') and u not in links:
                links.append(u)
        except Exception:
            continue
    return links

def search_ddg(q):
    s = get('https://html.duckduckgo.com/html/?' + up.urlencode({'q': q}))[1]
    links = []
    for href in re.findall(r'class="result__a"[^>]*href="([^"]+)"', s)[:10]:
        u = html.unescape(href)
        if u.startswith('//'):
            u = 'https:' + u
        if 'uddg=' in u:
            vals = up.parse_qs(up.urlsplit(u).query).get('uddg')
            if vals:
                u = vals[0]
        if u.startswith('https://') and u not in links:
            links.append(u)
    return links

def terms(q):
    stop = set('what who where when the and are how from tell about this that for with why was can you give please'.split())
    return set(re.findall(r'\w{3,}', q.lower())) - stop

def read(u):
    try:
        url, s, m = get(u)
        r = Reader()
        if m in ('text/plain', 'text/markdown'):
            r.parts = [s]
        else:
            r.feed(s)
        text = ' '.join(r.core if sum(map(len, r.core)) > 450 else r.parts)
        lines = [' '.join(l.split()) for l in text.splitlines() if len(l.strip()) > 2]
        title = ' '.join(' '.join(r.title).split())[:140] or up.urlsplit(url).hostname
        if sum(map(len, lines)) < 70 or re.search('captcha|just a moment|access denied|verify you are human', title, re.I):
            return
        return dict(title=title, url=url, lines=lines)
    except Exception:
        return

def discover(q):
    links = []
    try:
        links = search_bing(q)
    except Exception:
        links = []
    if not links:
        try:
            links = search_ddg(q)
        except Exception:
            links = []
    try:
        url, s, _ = get('https://en.wikipedia.org/w/index.php?' + up.urlencode({'search': q}))
        wiki = [url] if url.startswith('https://en.wikipedia.org/wiki/') else [
            'https://en.wikipedia.org' + html.unescape(x)
            for x in re.findall(r'mw-search-result-heading"><a href="(/wiki/[^"]+)"', s)[:1]
        ]
    except Exception:
        wiki = []
    seen = set()
    results = []
    for u in wiki + links:
        h = up.urlsplit(u).hostname
        if h not in seen:
            results.append(u)
            seen.add(h)
    return results[:6]

def run(q, limit):
    urls = list(dict.fromkeys(u.rstrip('.,;!?)') for u in re.findall(r'https?://[^\s<>"“”]+', q, re.I)))
    if len(urls) > 3:
        raise ValueError()
    if any(not u.lower().startswith('https://') for u in urls):
        raise ValueError()
    if not urls and (len(q) > 450 or '://' in q):
        raise ValueError()
    targets = urls or discover(q)
    words = terms(q)
    with cf.ThreadPoolExecutor(4) as pool:
        pages = list(filter(None, pool.map(read, targets)))
    if urls and len(pages) != len(urls):
        raise ValueError()

    def score(s):
        return len(words & terms(s))

    if not urls:
        pages.sort(key=lambda p: score(p['title'] + ' ' + ' '.join(p['lines'])[:8000]), reverse=True)
        pages = [p for p in pages if score(p['title'] + ' ' + ' '.join(p['lines'])) >= min(2, len(words))][:3]
    if not pages:
        raise ValueError()
    for p in pages:
        lines = p.pop('lines')
        chunks = [l[i:i + 650] for l in lines for i in range(0, len(l), 650)]
        order = sorted(range(len(chunks)), key=lambda i: 0 if i < 2 else 1 / (1 + score(chunks[i])))
        picked = []
        left = limit // len(pages)
        for i in order:
            part = chunks[i].encode()[:left].decode('utf8', 'ignore')
            picked.append((i, part))
            left -= len(part.encode()) + 1
            if left < 30:
                break
        p['text'] = '\n'.join(t for i, t in sorted(picked))
    return pages

if __name__ == '__main__':
    signal.alarm(32)
    try:
        print(json.dumps(run(**json.load(sys.stdin)), ensure_ascii=False))
    except Exception:
        print('[]')
