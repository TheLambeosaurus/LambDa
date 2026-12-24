import concurrent.futures as cf, gzip, html, html.parser, http.client, ipaddress, json, re, signal, socket, sys, urllib.parse as up, xml.etree.ElementTree as ET

SKIP_TAGS = {'script', 'style', 'svg', 'nav', 'footer', 'form', 'noscript', 'template', 'iframe'}
ALLOWED_MIMES = (
    'text/html', 'application/xhtml+xml', 'text/plain', 'text/markdown',
    'application/json', 'application/rss+xml', 'application/xml', 'text/xml'
)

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
        c = http.client.HTTPSConnection(h, timeout=7)
        c._create_connection = lambda addr, *a, **kw: socket.create_connection((ip, 443), 7)
        try:
            c.request('GET', path, headers={
                'User-Agent': 'LambDa/3.3 (Macintosh; local AI research reader)',
                'Accept': 'text/html,application/xhtml+xml,text/plain,text/markdown,application/json,application/rss+xml,application/xml;q=0.9',
                'Accept-Encoding': 'gzip'
            })
            r = c.getresponse()
            if r.status in (301, 302, 303, 307, 308):
                url = up.urljoin(url, r.getheader('Location') or '')
                continue
            mime = r.headers.get_content_type()
            if r.status != 200 or mime not in ALLOWED_MIMES:
                raise ValueError(r.status)
            raw = r.read(3_000_000)
            if (r.getheader('Content-Encoding') or '').lower() == 'gzip':
                try:
                    raw = gzip.decompress(raw)
                except Exception:
                    pass
            return url, raw.decode(r.headers.get_content_charset() or 'utf8', 'replace'), mime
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

def html_to_lines(raw_html):
    r = Reader()
    r.feed(raw_html or '')
    text = ' '.join(r.core if sum(map(len, r.core)) > 450 else r.parts)
    lines = [' '.join(l.split()) for l in text.splitlines() if len(l.strip()) > 2]
    title = ' '.join(' '.join(r.title).split())[:140]
    return title, lines

def terms(q):
    stop = set('what who where when the and are how from tell about this that for with why was can you give please does best latest docs documentation'.split())
    return set(re.findall(r'[a-z0-9_]{2,}', q.lower())) - stop

def read(u):
    try:
        url, s, m = get(u)
        if m in ('text/plain', 'text/markdown'):
            lines = [' '.join(l.split()) for l in s.splitlines() if len(l.strip()) > 1]
            title = up.urlsplit(url).hostname or url
        elif m == 'application/json':
            try:
                obj = json.loads(s)
                pretty = json.dumps(obj, indent=2, ensure_ascii=False)[:24000]
                lines = [l for l in pretty.splitlines() if l.strip()]
                title = (obj.get('metadata', {}).get('title') if isinstance(obj, dict) else None) or up.urlsplit(url).hostname or url
            except Exception:
                lines = [s[:12000]]
                title = up.urlsplit(url).hostname or url
        else:
            title, lines = html_to_lines(s)
            title = title or up.urlsplit(url).hostname or url
        if sum(map(len, lines)) < 40 or re.search('captcha|just a moment|access denied|verify you are human|enable javascript', title, re.I):
            return None
        return dict(title=title, url=url, lines=lines)
    except Exception:
        return None

# --- Clean Official Public Search Backends (Zero API Keys, Zero Scraping Blocks) ---

def search_stackoverflow(q):
    pages = []
    try:
        url = 'https://api.stackexchange.com/2.3/search/advanced?order=desc&sort=relevance&site=stackoverflow&pagesize=3&filter=withbody&' + up.urlencode({'q': q})
        _, body, _ = get(url)
        items = json.loads(body).get('items', [])
        qids = [str(it['question_id']) for it in items if it.get('answer_count', 0) > 0][:3]
        answers_by_q = {}
        if qids:
            aurl = f"https://api.stackexchange.com/2.3/questions/{';'.join(qids)}/answers?order=desc&sort=votes&site=stackoverflow&pagesize=6&filter=withbody"
            try:
                _, abody, _ = get(aurl)
                for ans in json.loads(abody).get('items', []):
                    qid = ans.get('question_id')
                    answers_by_q.setdefault(qid, []).append(ans)
            except Exception:
                pass
        for it in items[:2]:
            title = html.unescape(it.get('title') or 'Stack Overflow')
            link = it.get('link') or ''
            if not link.startswith('https://'):
                continue
            _, qlines = html_to_lines(it.get('body') or '')
            lines = [f"Stack Overflow Question (score {it.get('score', 0)}): {title}"] + qlines[:12]
            for ans in answers_by_q.get(it.get('question_id'), [])[:2]:
                _, alines = html_to_lines(ans.get('body') or '')
                tag = 'Accepted Answer' if ans.get('is_accepted') else f"Top Answer (score {ans.get('score', 0)})"
                lines.append(f"--- {tag} ---")
                lines.extend(alines[:18])
            if len(lines) > 1:
                pages.append(dict(title=f"{title} - Stack Overflow", url=link, lines=lines))
    except Exception:
        pass
    return pages

def search_wikipedia(q):
    pages = []
    try:
        surl = 'https://en.wikipedia.org/w/api.php?action=query&list=search&format=json&srlimit=2&' + up.urlencode({'srsearch': q})
        _, body, _ = get(surl)
        hits = json.loads(body).get('query', {}).get('search', [])
        if not hits:
            return []
        titles = '|'.join(h['title'] for h in hits[:2])
        eurl = 'https://en.wikipedia.org/w/api.php?action=query&prop=extracts&explaintext=1&exchars=4200&format=json&' + up.urlencode({'titles': titles})
        _, ebody, _ = get(eurl)
        for p in json.loads(ebody).get('query', {}).get('pages', {}).values():
            t = p.get('title') or ''
            ex = (p.get('extract') or '').strip()
            if not t or len(ex) < 80:
                continue
            lines = [' '.join(l.split()) for l in ex.splitlines() if len(l.strip()) > 2]
            link = 'https://en.wikipedia.org/wiki/' + up.quote(t.replace(' ', '_'))
            pages.append(dict(title=f"{t} - Wikipedia", url=link, lines=lines))
    except Exception:
        pass
    return pages

def search_mdn(q):
    pages = []
    try:
        url = 'https://developer.mozilla.org/api/v1/search?size=2&' + up.urlencode({'q': q})
        _, body, _ = get(url)
        for doc in json.loads(body).get('documents', [])[:2]:
            mdn_path = doc.get('mdn_url') or ''
            title = doc.get('title') or 'MDN Web Docs'
            summary = (doc.get('summary') or '').strip()
            if not mdn_path.startswith('/'):
                continue
            full_url = 'https://developer.mozilla.org' + mdn_path
            lines = [f"MDN Web Docs: {title}", summary] if summary else [f"MDN Web Docs: {title}"]
            fetched = read(full_url)
            if fetched and fetched.get('lines'):
                lines.extend(fetched['lines'][:20])
            pages.append(dict(title=f"{title} - MDN", url=full_url, lines=lines))
    except Exception:
        pass
    return pages

def search_github(q):
    pages = []
    try:
        url = 'https://api.github.com/search/repositories?per_page=3&sort=stars&' + up.urlencode({'q': q})
        _, body, _ = get(url)
        items = json.loads(body).get('items', [])
        lines = []
        top_url = ''
        for it in items[:3]:
            name = it.get('full_name') or ''
            desc = (it.get('description') or '').strip()
            stars = it.get('stargazers_count', 0)
            lang = it.get('language') or ''
            link = it.get('html_url') or ''
            if not top_url and link.startswith('https://'):
                top_url = link
            lines.append(f"{name} ({lang}, {stars} stars): {desc} [{link}]")
        if lines and top_url:
            pages.append(dict(title=f"GitHub Repositories: {q[:60]}", url=top_url, lines=lines))
    except Exception:
        pass
    return pages

def search_hn(q):
    pages = []
    try:
        url = 'https://hn.algolia.com/api/v1/search?hitsPerPage=3&tags=story&' + up.urlencode({'query': q})
        _, body, _ = get(url)
        hits = json.loads(body).get('hits', [])
        for h in hits[:2]:
            link = h.get('url') or ''
            title = h.get('title') or ''
            if link.startswith('https://') and title:
                fetched = read(link)
                if fetched:
                    pages.append(fetched)
    except Exception:
        pass
    return pages

def search_gnews(q):
    pages = []
    try:
        url = 'https://news.google.com/rss/search?hl=en-US&gl=US&ceid=US:en&' + up.urlencode({'q': q})
        _, body, _ = get(url)
        root = ET.fromstring(body)
        lines = []
        first_link = ''
        for it in root.findall('.//item')[:6]:
            title = (it.findtext('title') or '').strip()
            pub = (it.findtext('pubDate') or '').strip()
            link = (it.findtext('link') or '').strip()
            source = it.find('source')
            src_name = (source.text or '').strip() if source is not None else ''
            if not first_link and link.startswith('https://'):
                first_link = link
            if title:
                meta = f" ({src_name}, {pub[:16]})" if src_name or pub else ""
                lines.append(f"- {title}{meta}")
        if lines:
            pages.append(dict(
                title=f"Recent Articles & News: {q[:60]}",
                url=first_link or ('https://news.google.com/search?' + up.urlencode({'q': q})),
                lines=lines
            ))
    except Exception:
        pass
    return pages

def discover(q):
    # Legacy hook preserved for compatibility; multi-source search_pages handles rich structured APIs.
    return []

def search_pages(q):
    lower = q.lower()
    is_web_dev = bool(re.search(r'\b(css|html|javascript|js|typescript|ts|dom|fetch|flexbox|grid|browser|web\s+api|http|cors|svg)\b', lower))
    is_coding = is_web_dev or bool(re.search(
        r'\b(swift|swiftui|xcode|python|rust|golang|java|kotlin|cpp|c\+\+|react|node|npm|pip|git|github|docker|sql|api|sdk|framework|library|error|exception|crash|compile|build|regex|async|await|json|yaml|terminal|bash|zsh|linux|macos|ios)\b',
        lower
    ))
    tasks = [search_wikipedia, search_gnews]
    if is_coding:
        tasks.extend([search_stackoverflow, search_hn])
        tasks.append(search_mdn if is_web_dev else search_github)
    collected = []
    with cf.ThreadPoolExecutor(len(tasks)) as pool:
        futs = [pool.submit(fn, q) for fn in tasks]
        for fut in cf.as_completed(futs):
            try:
                collected.extend(fut.result() or [])
            except Exception:
                continue
    return collected

def run(q, limit):
    urls = list(dict.fromkeys(u.rstrip('.,;!?)') for u in re.findall(r'https?://[^\s<>"“”]+', q, re.I)))
    if len(urls) > 3:
        raise ValueError()
    if any(not u.lower().startswith('https://') for u in urls):
        raise ValueError()
    if not urls and (len(q) > 450 or '://' in q):
        raise ValueError()

    words = terms(q)
    if urls:
        with cf.ThreadPoolExecutor(4) as pool:
            pages = list(filter(None, pool.map(read, urls)))
        if len(pages) != len(urls):
            raise ValueError()
    else:
        discovered_urls = discover(q)
        pages = []
        if discovered_urls:
            with cf.ThreadPoolExecutor(4) as pool:
                pages.extend(filter(None, pool.map(read, discovered_urls)))
        pages.extend(search_pages(q))

        def score(p):
            hay = (p['title'] + ' ' + ' '.join(p['lines'][:16]))[:6000]
            overlap = len(words & terms(hay))
            title_hits = len(words & terms(p['title']))
            return overlap + title_hits * 2

        # Deduplicate by URL and rank by relevance
        seen_urls = set()
        deduped = []
        for p in pages:
            if p['url'] not in seen_urls and p.get('lines'):
                seen_urls.add(p['url'])
                deduped.append(p)
        deduped.sort(key=score, reverse=True)
        min_hits = 1 if len(words) <= 2 else 2
        relevant = [p for p in deduped if score(p) >= min_hits]
        pages = (relevant or deduped)[:4]

    if not pages:
        raise ValueError()

    def line_score(s):
        return len(words & terms(s))

    for p in pages:
        lines = p.pop('lines')
        chunks = [l[i:i + 650] for l in lines for i in range(0, len(l), 650)]
        order = sorted(range(len(chunks)), key=lambda i: 0 if i < 3 else 1 / (1 + line_score(chunks[i])))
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
    signal.alarm(28)
    try:
        print(json.dumps(run(**json.load(sys.stdin)), ensure_ascii=False))
    except Exception:
        print('[]')
