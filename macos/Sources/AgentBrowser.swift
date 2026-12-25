import SwiftUI
import AppKit
import WebKit

// MARK: - Browser Agent Models

struct BrowserBookmark: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var title: String
    var url: String
    var icon: String = "globe"

    static let defaults: [BrowserBookmark] = [
        BrowserBookmark(id: UUID(uuidString: "22222222-2222-2222-2222-222222222201")!, title: "Amazon Orders", url: "https://www.amazon.com/gp/css/order-history", icon: "shippingbox"),
        BrowserBookmark(id: UUID(uuidString: "22222222-2222-2222-2222-222222222202")!, title: "Google", url: "https://www.google.com", icon: "magnifyingglass"),
        BrowserBookmark(id: UUID(uuidString: "22222222-2222-2222-2222-222222222203")!, title: "Gmail", url: "https://mail.google.com", icon: "envelope"),
        BrowserBookmark(id: UUID(uuidString: "22222222-2222-2222-2222-222222222204")!, title: "GitHub", url: "https://github.com", icon: "chevron.left.forwardslash.chevron.right")
    ]
}

@MainActor
final class BrowserTabItem: Identifiable, ObservableObject {
    let id = UUID()
    let webView: WKWebView
    @Published var title: String = "New Tab"
    @Published var urlString: String = ""
    @Published var hasLoadedPage: Bool = false

    init(webView: WKWebView) {
        self.webView = webView
    }
}

struct BrowserVisit: Identifiable, Hashable, Sendable {
    var id = UUID()
    var url: String
    var title: String
    var summary: String
    var timestamp: Date = Date()
}

struct PendingBrowserAction: Identifiable, Sendable {
    var id = UUID()
    var actionTitle: String
    var targetDescription: String
    var host: String
}

enum BrowserUserDecision: Sendable {
    case proceed
    case cancel
}

// MARK: - Live Persistent Agent Browser Controller (WKWebView)

@MainActor
final class AgentBrowserController: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    @Published var tabs: [BrowserTabItem] = []
    @Published var activeTabID: UUID = UUID()
    @Published var bookmarks: [BrowserBookmark] = []
    @Published var lastDownloadNotice: String? = nil

    var webView: WKWebView {
        if let active = tabs.first(where: { $0.id == activeTabID }) { return active.webView }
        return tabs[0].webView
    }

    @Published var currentURLString: String = ""
    @Published var addressBarText: String = ""
    @Published var pageTitle: String = ""
    @Published var isLoading: Bool = false
    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false
    @Published var loadProgress: Double = 0
    @Published var hasLoadedPage: Bool = false
    @Published var isAgentControlling: Bool = false
    @Published var agentStatusText: String = ""
    @Published var waitingForUserMessage: String? = nil
    @Published var pendingAction: PendingBrowserAction? = nil
    @Published var confirmEveryClick: Bool = false
    @Published var lastError: String? = nil
    @Published var visitedHistory: [BrowserVisit] = []
    var onNeedsAttention: (() -> Void)? = nil

    private var navContinuation: CheckedContinuation<Void, Never>?
    private var userWaitContinuation: CheckedContinuation<BrowserUserDecision, Never>?
    private var actionApprovalContinuation: CheckedContinuation<Bool, Never>?
    private var progressObservation: NSKeyValueObservation?
    private var titleObservation: NSKeyValueObservation?
    private var urlObservation: NSKeyValueObservation?
    private var loadingObservation: NSKeyValueObservation?

    private let sharedConfig: WKWebViewConfiguration

    override init() {
        let config = WKWebViewConfiguration()
        #if QA
        config.websiteDataStore = .nonPersistent()
        #else
        config.websiteDataStore = .default()
        #endif
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.defaultWebpagePreferences.preferredContentMode = .desktop
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.applicationNameForUserAgent = "Version/18.6 Safari/605.1.15"
        self.sharedConfig = config

        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 820, height: 700), configuration: config)
        wv.allowsBackForwardNavigationGestures = true
        let initialTab = BrowserTabItem(webView: wv)

        super.init()
        self.tabs = [initialTab]
        self.activeTabID = initialTab.id
        if let data = try? Data(contentsOf: KnowledgeStore.bookmarksURL),
           let saved = try? JSONDecoder().decode([BrowserBookmark].self, from: data), !saved.isEmpty {
            self.bookmarks = saved
        } else {
            self.bookmarks = BrowserBookmark.defaults
        }
        wv.navigationDelegate = self
        wv.uiDelegate = self
        setupObservations()
    }

    // MARK: - Multi-Tab Management & Quick Bookmarks

    @discardableResult
    func newTab(url: String? = nil, switchTo: Bool = true) -> BrowserTabItem {
        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 820, height: 700), configuration: sharedConfig)
        wv.allowsBackForwardNavigationGestures = true
        wv.navigationDelegate = self
        wv.uiDelegate = self
        let tab = BrowserTabItem(webView: wv)
        tabs.append(tab)
        if switchTo {
            selectTab(id: tab.id)
        }
        if let url, let normalized = Self.normalizeURL(url) {
            tab.hasLoadedPage = true
            tab.urlString = normalized.absoluteString
            if switchTo {
                hasLoadedPage = true
                addressBarText = normalized.absoluteString
            }
            wv.load(URLRequest(url: normalized))
        }
        return tab
    }

    func selectTab(id: UUID) {
        guard let target = tabs.first(where: { $0.id == id }) else { return }
        activeTabID = target.id
        let wv = target.webView
        currentURLString = wv.url?.absoluteString ?? target.urlString
        addressBarText = currentURLString == "about:blank" ? "" : currentURLString
        pageTitle = (wv.title?.isEmpty == false) ? (wv.title ?? "") : target.title
        hasLoadedPage = target.hasLoadedPage || (!currentURLString.isEmpty && currentURLString != "about:blank")
        isLoading = wv.isLoading
        loadProgress = wv.estimatedProgress
        canGoBack = wv.canGoBack
        canGoForward = wv.canGoForward
        setupObservations()
    }

    func closeTab(id: UUID) {
        guard tabs.count > 1 else {
            // Reset single remaining tab back to start page
            tabs[0].hasLoadedPage = false
            tabs[0].title = "New Tab"
            tabs[0].urlString = ""
            hasLoadedPage = false
            currentURLString = ""
            addressBarText = ""
            pageTitle = ""
            tabs[0].webView.loadHTMLString("", baseURL: nil)
            return
        }
        guard let idx = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs[idx].webView.stopLoading()
        tabs.remove(at: idx)
        if activeTabID == id {
            let nextIdx = min(idx, tabs.count - 1)
            selectTab(id: tabs[nextIdx].id)
        }
    }

    func addBookmarkForCurrentPage() {
        guard !currentURLString.isEmpty, currentURLString != "about:blank" else { return }
        guard !bookmarks.contains(where: { $0.url == currentURLString }) else { return }
        let label = pageTitle.isEmpty ? (URL(string: currentURLString)?.host ?? "Site") : String(pageTitle.prefix(26))
        bookmarks.append(BrowserBookmark(title: label, url: currentURLString, icon: "bookmark.fill"))
        saveBookmarks()
    }

    func removeBookmark(id: UUID) {
        bookmarks.removeAll { $0.id == id }
        saveBookmarks()
    }

    private func saveBookmarks() {
        #if !QA
        if let data = try? JSONEncoder().encode(bookmarks) {
            try? data.write(to: KnowledgeStore.bookmarksURL, options: .atomic)
        }
        #endif
    }

    func listTabsForAgent() -> (ok: Bool, output: String, summary: String) {
        let lines = tabs.enumerated().map { idx, tab in
            let marker = tab.id == activeTabID ? " (ACTIVE)" : ""
            let title = tab.webView.title?.isEmpty == false ? tab.webView.title! : tab.title
            let url = tab.webView.url?.absoluteString ?? tab.urlString
            return "[\(idx + 1)]\(marker) \(title) — \(url.isEmpty ? "empty" : url)"
        }
        return (true, "Open Browser Tabs (\(tabs.count)):\n" + lines.joined(separator: "\n"), "Listed \(tabs.count) tabs")
    }

    func openNewTabForAgent(url: String) async -> (ok: Bool, output: String, summary: String, needsUserAction: Bool, authReason: String) {
        _ = newTab(url: nil, switchTo: true)
        return await openURLForAgent(url)
    }

    func switchTabForAgent(tabNumber: Int) async -> (ok: Bool, output: String, summary: String) {
        let idx = tabNumber - 1
        guard idx >= 0 && idx < tabs.count else {
            return (false, "Tab #\(tabNumber) does not exist. Currently open tabs: 1..\(tabs.count).", "Invalid tab #\(tabNumber)")
        }
        selectTab(id: tabs[idx].id)
        let snap = await inspectCurrentPage()
        return (true, "Switched to Tab #\(tabNumber).\n\n\(snap.formatted)", "Switched to tab #\(tabNumber)")
    }

    private func setupObservations() {
        progressObservation?.invalidate()
        titleObservation?.invalidate()
        urlObservation?.invalidate()
        loadingObservation?.invalidate()
        let activeWV = webView
        progressObservation = activeWV.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in self?.loadProgress = wv.estimatedProgress }
        }
        titleObservation = activeWV.observe(\.title, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in
                let t = wv.title ?? ""
                self?.pageTitle = t
                if let tab = self?.tabs.first(where: { $0.webView === wv }), !t.isEmpty {
                    tab.title = t
                }
            }
        }
        urlObservation = activeWV.observe(\.url, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in
                let s = wv.url?.absoluteString ?? ""
                self?.currentURLString = s
                if let tab = self?.tabs.first(where: { $0.webView === wv }) {
                    tab.urlString = s
                    if !s.isEmpty && s != "about:blank" {
                        tab.hasLoadedPage = true
                        if tab.title == "New Tab", let host = wv.url?.host { tab.title = host }
                    }
                }
                if !s.isEmpty && s != "about:blank" {
                    self?.addressBarText = s
                    self?.hasLoadedPage = true
                }
                self?.canGoBack = wv.canGoBack
                self?.canGoForward = wv.canGoForward
            }
        }
        loadingObservation = activeWV.observe(\.isLoading, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in
                self?.isLoading = wv.isLoading
                self?.canGoBack = wv.canGoBack
                self?.canGoForward = wv.canGoForward
            }
        }
    }

    // MARK: - Manual User Navigation Controls

    func navigateManual(_ raw: String) {
        guard let url = Self.normalizeURL(raw) else {
            lastError = "Enter a valid website address (https://…)."
            return
        }
        lastError = nil
        hasLoadedPage = true
        addressBarText = url.absoluteString
        webView.load(URLRequest(url: url))
    }

    func goBack() {
        if webView.canGoBack { webView.goBack() }
    }

    func goForward() {
        if webView.canGoForward { webView.goForward() }
    }

    func reloadOrStop() {
        if isLoading {
            webView.stopLoading()
        } else {
            webView.reload()
        }
    }

    func openInExternalBrowser() {
        if let url = webView.url, (url.scheme == "http" || url.scheme == "https") {
            NSWorkspace.shared.open(url)
        }
    }

    func clearWebsiteData() {
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        webView.configuration.websiteDataStore.removeData(ofTypes: types, modifiedSince: .distantPast) { [weak self] in
            Task { @MainActor in
                self?.lastError = nil
                self?.agentStatusText = "Cleared browser cookies & site data."
            }
        }
    }

    func captureAnnotatedScreenshotBase64() async -> String? {
        _ = try? await evalJSString(Self.showNumberBadgesScript)
        try? await Task.sleep(for: .milliseconds(80))
        let cfg = WKSnapshotConfiguration()
        cfg.afterScreenUpdates = true
        let image: NSImage? = await withCheckedContinuation { cont in
            webView.takeSnapshot(with: cfg) { img, _ in cont.resume(returning: img) }
        }
        _ = try? await evalJSString(Self.clearNumberBadgesScript)
        guard let image, image.size.width > 0, image.size.height > 0 else { return nil }
        let factor = min(1.0, 960.0 / max(image.size.width, image.size.height))
        let targetSize = NSSize(width: max(1, image.size.width * factor), height: max(1, image.size.height * factor))
        let scaled = NSImage(size: targetSize)
        scaled.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: targetSize))
        scaled.unlockFocus()
        guard let tiff = scaled.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.72]) else {
            return nil
        }
        return jpg.base64EncodedString()
    }

    /// Waits for dynamic SPA DOM updates to become quiet via MutationObserver (falls back cleanly at maxMs).
    func waitForDOMSettle(quietMs: Int = 260, maxMs: Int = 1800) async {
        let script = """
        return await new Promise(function(resolve) {
          var done = false;
          var finish = function() {
            if (done) return;
            done = true;
            try { obs.disconnect(); } catch (_) {}
            resolve('settled');
          };
          var quietTimer = setTimeout(finish, quietMs);
          var maxTimer = setTimeout(finish, maxMs);
          var obs = new MutationObserver(function() {
            clearTimeout(quietTimer);
            quietTimer = setTimeout(finish, quietMs);
          });
          try {
            obs.observe(document.documentElement || document.body, { childList: true, subtree: true, attributes: true });
          } catch (_) {
            clearTimeout(maxTimer);
            finish();
          }
        });
        """
        _ = try? await webView.callAsyncJavaScript(
            script,
            arguments: ["quietMs": quietMs, "maxMs": maxMs],
            in: nil,
            contentWorld: .page
        )
    }

    func captureScreenshotPNG() async -> Data? {
        let cfg = WKSnapshotConfiguration()
        cfg.afterScreenUpdates = true
        return await withCheckedContinuation { cont in
            webView.takeSnapshot(with: cfg) { image, _ in
                guard let image,
                      let tiff = image.tiffRepresentation,
                      let rep = NSBitmapImageRep(data: tiff),
                      let png = rep.representation(using: .png, properties: [:]) else {
                    cont.resume(returning: nil)
                    return
                }
                cont.resume(returning: png)
            }
        }
    }

    // MARK: - Handoff & Approval Resolution

    func resolveUserWait(_ decision: BrowserUserDecision) {
        waitingForUserMessage = nil
        let cont = userWaitContinuation
        userWaitContinuation = nil
        cont?.resume(returning: decision)
    }

    func resolvePendingAction(approved: Bool) {
        pendingAction = nil
        let cont = actionApprovalContinuation
        actionApprovalContinuation = nil
        cont?.resume(returning: approved)
    }

    func cancelAllPending() {
        isAgentControlling = false
        agentStatusText = ""
        resolveUserWait(.cancel)
        resolvePendingAction(approved: false)
        if let cont = navContinuation {
            navContinuation = nil
            cont.resume()
        }
        Task { await clearHighlight() }
    }

    // MARK: - URL Normalization & Safety Classification

    nonisolated static func normalizeURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidate: String
        if trimmed.contains("://") {
            candidate = trimmed
        } else if trimmed.contains(".") || trimmed.lowercased().hasPrefix("localhost") {
            candidate = "https://" + trimmed
        } else {
            return nil
        }
        guard let url = URL(string: candidate),
              let scheme = url.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              let host = url.host, !host.isEmpty else {
            return nil
        }
        return url
    }

    nonisolated static func isSensitiveAction(label: String, tag: String = "", inputType: String = "") -> Bool {
        let lower = label.lowercased()
        let sensitiveKeywords = [
            "refund", "replacement", "replace item", "return or replace", "confirm return",
            "confirm refund", "submit", "place order", "place your order", "buy now",
            "purchase", "checkout", "proceed to checkout", "pay now", "make payment",
            "cancel order", "cancel item", "cancel subscription", "delete", "remove item",
            "erase", "close account", "deactivate", "transfer", "send money", "wire",
            "authorize", "approve", "sign out", "log out", "unsubscribe", "confirm"
        ]
        if sensitiveKeywords.contains(where: { lower.contains($0) }) {
            return true
        }
        // Only treat explicit <input type="submit"> (not every generic <button> like "Continue") as sensitive
        if tag.lowercased() == "input" && inputType.lowercased() == "submit" && !lower.contains("search") && !lower.contains("go") && !lower.contains("continue") && !lower.contains("next") {
            return true
        }
        return false
    }

    // MARK: - Agent Browser Tool Schemas (Exposed to Local & Cloud Tool Models)

    nonisolated static let toolSchemas: [[String: Any]] = [
        [
            "type": "function",
            "function": [
                "name": "browser_open",
                "description": "Open a URL in LambDa's live built-in interactive Browser pane so you and the user can see and interact with the real website (including logged-in sites like Amazon, portals, or web apps). Automatically returns the loaded page title, visible text, and numbered interactive elements [1], [2], etc.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "url": ["type": "string", "description": "Website URL to open (e.g. 'https://www.amazon.com/your-orders/...')"]
                    ],
                    "required": ["url"]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "browser_inspect",
                "description": "Inspect the page currently open in LambDa's Browser pane. Returns the URL, title, clean visible text, login/CAPTCHA warnings, and a numbered list of visible interactive elements ([1], [2], ...) that can be clicked or filled.",
                "parameters": [
                    "type": "object",
                    "properties": [:],
                    "required": []
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "browser_click",
                "description": "Click a button, link, radio option, checkbox, or tab in LambDa's Browser pane using its [id] number from browser_inspect (or by visible text). Sensitive actions like refunds, purchases, cancellations, or submissions automatically highlight the button and prompt the user to approve before clicking.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "element_id": ["type": "integer", "description": "Numeric element ID from browser_inspect (e.g. 12)"],
                        "text": ["type": "string", "description": "Optional visible label fallback if element_id is omitted"]
                    ],
                    "required": []
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "browser_type",
                "description": "Type text into an input box or textarea in LambDa's Browser pane by its [id] number. Never use for passwords — call browser_wait_for_user so the user can enter credentials directly.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "element_id": ["type": "integer", "description": "Numeric element ID of the text field from browser_inspect"],
                        "text": ["type": "string", "description": "Text to enter"],
                        "submit": ["type": "boolean", "description": "If true, press Enter / submit after typing (default false)"]
                    ],
                    "required": ["element_id", "text"]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "browser_select",
                "description": "Select an option from a <select> dropdown menu in LambDa's Browser pane.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "element_id": ["type": "integer", "description": "Numeric element ID of the <select> dropdown from browser_inspect"],
                        "option": ["type": "string", "description": "Visible option text or value to select"]
                    ],
                    "required": ["element_id", "option"]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "browser_scroll",
                "description": "Scroll the current web page in LambDa's Browser pane to reveal more content and buttons.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "direction": ["type": "string", "enum": ["down", "up", "top", "bottom"], "description": "Scroll direction"]
                    ],
                    "required": ["direction"]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "browser_back",
                "description": "Navigate back to the previous page in LambDa's Browser pane.",
                "parameters": [
                    "type": "object",
                    "properties": [:],
                    "required": []
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "browser_wait_for_user",
                "description": "Pause automation and ask the user to take an action directly inside LambDa's Browser pane (such as signing into their account, entering a password/2FA code, solving a CAPTCHA, or verifying payment details). When the user clicks 'Continue Agent', automatically returns a fresh snapshot of the page.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "message": ["type": "string", "description": "Clear, friendly instruction for what the user should do in the browser before clicking Continue"]
                    ],
                    "required": ["message"]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "browser_new_tab",
                "description": "Open a URL in a NEW tab inside LambDa's multi-tab Browser pane (great for comparing two products, flights, or pages side-by-side without losing the current tab).",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "url": ["type": "string", "description": "Website URL to open in a new tab"]
                    ],
                    "required": ["url"]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "browser_switch_tab",
                "description": "Switch to an open browser tab by its 1-based tab number (e.g. 1, 2) and inspect its page.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "tab_number": ["type": "integer", "description": "1-based tab index from browser_list_tabs"]
                    ],
                    "required": ["tab_number"]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "browser_list_tabs",
                "description": "List all currently open tabs in LambDa's Browser pane with their 1-based numbers, titles, and URLs.",
                "parameters": [
                    "type": "object",
                    "properties": [:],
                    "required": []
                ]
            ]
        ]
    ]

    nonisolated static let toolNames: Set<String> = [
        "browser_open", "browser_inspect", "browser_click", "browser_type",
        "browser_select", "browser_scroll", "browser_back", "browser_wait_for_user",
        "browser_new_tab", "browser_switch_tab", "browser_list_tabs"
    ]

    // MARK: - Agent Tool Execution Methods

    func openURLForAgent(_ raw: String) async -> (ok: Bool, output: String, summary: String, needsUserAction: Bool, authReason: String) {
        guard let url = Self.normalizeURL(raw) else {
            return (false, "Invalid URL '\(raw)'. Please provide a full https:// URL.", "Invalid browser URL", false, "")
        }
        isAgentControlling = true
        hasLoadedPage = true
        lastError = nil
        let host = url.host ?? raw
        agentStatusText = "Opening \(host)…"
        addressBarText = url.absoluteString

        await loadAndWait(url: url, timeoutSeconds: 12)
        await waitForDOMSettle(quietMs: 280, maxMs: 1800)
        // Follow immediate client-side / JS browser-check redirects (e.g. Amazon /nojavascript -> /ap/signin)
        for _ in 0..<4 {
            let cur = (webView.url?.absoluteString ?? "").lowercased()
            if webView.isLoading {
                await waitForCurrentLoad(timeoutSeconds: 8)
                await waitForDOMSettle(quietMs: 260, maxMs: 1400)
            } else if cur.contains("nojavascript") || cur.contains("verifying") {
                try? await Task.sleep(for: .milliseconds(800))
            } else {
                break
            }
        }

        let snap = await inspectCurrentPage()
        recordVisit(url: currentURLString.isEmpty ? url.absoluteString : currentURLString, title: pageTitle, summary: snap.shortSummary)
        agentStatusText = "Viewing \(pageTitle.isEmpty ? host : String(pageTitle.prefix(36)))"
        return (true, snap.formatted, "Opened \(host)", snap.needsUserAction, snap.authReason)
    }

    func loadHTMLForTesting(_ html: String, baseURL: URL? = URL(string: "https://example.test/")) async {
        hasLoadedPage = true
        if let dangling = navContinuation {
            navContinuation = nil
            dangling.resume()
        }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            navContinuation = cont
            webView.loadHTMLString(html, baseURL: baseURL)
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(5))
                if let pending = self?.navContinuation {
                    self?.navContinuation = nil
                    pending.resume()
                }
            }
        }
        try? await Task.sleep(for: .milliseconds(150))
    }

    func inspectCurrentPage() async -> (formatted: String, shortSummary: String, needsUserAction: Bool, authReason: String) {
        let js = Self.inspectScript
        guard let raw = try? await evalJSString(js),
              let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let url = webView.url?.absoluteString ?? "(no page open)"
            return ("Browser URL: \(url)\nPage could not be inspected yet. Open a URL with browser_open first.", "No page open", false, "")
        }

        let url = (obj["url"] as? String) ?? webView.url?.absoluteString ?? ""
        let title = (obj["title"] as? String) ?? webView.title ?? ""
        let text = (obj["text"] as? String) ?? ""
        let needsAuth = (obj["needsAuth"] as? Bool) ?? false
        let authReason = (obj["authReason"] as? String) ?? ""
        let scrollInfo = (obj["scrollInfo"] as? String) ?? ""
        let elements = (obj["elements"] as? [[String: Any]]) ?? []

        var lines: [String] = []
        lines.append("LIVE BROWSER SNAPSHOT")
        lines.append("URL: \(url)")
        lines.append("Title: \(title)")
        if !scrollInfo.isEmpty { lines.append("Viewport: \(scrollInfo)") }

        if needsAuth {
            lines.append("")
            lines.append("⚠️ USER ACTION REQUIRED: \(authReason)")
            lines.append("IMPORTANT: Do NOT ask for passwords in chat and do NOT attempt to bypass login/CAPTCHA. Immediately call `browser_wait_for_user` telling the user to complete this right inside LambDa's Browser pane and click Continue.")
        }

        lines.append("")
        lines.append("INTERACTIVE ELEMENTS (\(elements.count) visible):")
        if elements.isEmpty {
            lines.append("(No interactive controls detected on this page)")
        } else {
            for el in elements {
                let id = (el["id"] as? Int) ?? 0
                let tag = (el["tag"] as? String) ?? ""
                let type = (el["type"] as? String) ?? ""
                let label = (el["label"] as? String) ?? ""
                let value = (el["value"] as? String) ?? ""
                let checked = (el["checked"] as? Bool)
                let options = (el["options"] as? [String]) ?? []

                var desc = "[\(id)] \(tag)"
                if !type.isEmpty && type != tag { desc += "(\(type))" }
                if !label.isEmpty { desc += " \"\(label)\"" }
                if let checked { desc += checked ? " [CHECKED]" : " [unchecked]" }
                if !value.isEmpty { desc += " value=\"\(value)\"" }
                if !options.isEmpty { desc += " options=[\(options.prefix(12).joined(separator: " | "))]" }
                lines.append(desc)
            }
        }

        lines.append("")
        lines.append("VISIBLE PAGE TEXT:")
        lines.append(text.isEmpty ? "(empty)" : text)

        let short = title.isEmpty ? (URL(string: url)?.host ?? "Page") : title
        return (lines.joined(separator: "\n"), short, needsAuth, authReason)
    }

    func clickElement(elementID: Int?, textFallback: String?, bypassApprovalForTests: Bool = false) async -> (ok: Bool, output: String, summary: String) {
        isAgentControlling = true

        // Step 1: Locate, scroll into view, highlight, and inspect target element metadata
        let locateArgs: [String: Any] = [
            "id": elementID ?? -1,
            "text": textFallback ?? ""
        ]
        guard let locateJSON = jsonString(locateArgs),
              let rawInfo = try? await evalJSString("(\(Self.locateAndHighlightScript))(\(locateJSON))"),
              let infoData = rawInfo.data(using: .utf8),
              let info = try? JSONSerialization.jsonObject(with: infoData) as? [String: Any] else {
            return (false, "Could not inspect target element on page.", "Click failed")
        }

        guard (info["found"] as? Bool) == true else {
            let reason = (info["error"] as? String) ?? "Element not found."
            return (false, "Click failed: \(reason) Run `browser_inspect` to get current element IDs.", "Element not found")
        }

        let resolvedID = (info["id"] as? Int) ?? elementID ?? -1
        let label = (info["label"] as? String) ?? textFallback ?? "element #\(resolvedID)"
        let tag = (info["tag"] as? String) ?? "element"
        let inputType = (info["type"] as? String) ?? ""
        let host = webView.url?.host ?? "current page"

        let sensitive = Self.isSensitiveAction(label: label, tag: tag, inputType: inputType)
        if !bypassApprovalForTests && (sensitive || confirmEveryClick) {
            agentStatusText = "Waiting for your approval to click \"\(label.prefix(36))\"…"
            pendingAction = PendingBrowserAction(
                actionTitle: sensitive ? "Approve Sensitive Click?" : "Approve Browser Click?",
                targetDescription: "Click \(tag): \"\(label)\"",
                host: host
            )
            onNeedsAttention?()
            if let dangling = actionApprovalContinuation {
                actionApprovalContinuation = nil
                dangling.resume(returning: false)
            }
            let approved = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                actionApprovalContinuation = cont
            }
            if !approved {
                await clearHighlight()
                agentStatusText = "Click canceled by user."
                return (false, "User rejected clicking \(tag) \"\(label)\". Ask how they would like to proceed.", "Rejected click: \(label.prefix(36))")
            }
        }

        // Step 2: Execute realistic click & wait for navigation or SPA render
        agentStatusText = "Clicking \"\(label.prefix(36))\"…"
        let beforeURL = webView.url?.absoluteString ?? ""
        let clickPayload = jsonString(["id": resolvedID]) ?? "{}"
        _ = try? await evalJSString("(\(Self.performClickScript))(\(clickPayload))")

        // Give navigation a moment to start, then await load completion or MutationObserver DOM settle
        try? await Task.sleep(for: .milliseconds(220))
        if webView.isLoading {
            await waitForCurrentLoad(timeoutSeconds: 10)
            await waitForDOMSettle(quietMs: 260, maxMs: 1600)
        } else {
            await waitForDOMSettle(quietMs: 240, maxMs: 1400)
        }
        await clearHighlight()

        let snap = await inspectCurrentPage()
        let afterURL = webView.url?.absoluteString ?? ""
        if afterURL != beforeURL && !afterURL.isEmpty {
            recordVisit(url: afterURL, title: pageTitle, summary: snap.shortSummary)
        }
        agentStatusText = "Clicked \"\(label.prefix(36))\""
        return (true, "Clicked \(tag) \"\(label)\".\n\n\(snap.formatted)", "Clicked \"\(label.prefix(38))\"")
    }

    func typeIntoElement(elementID: Int, text: String, submit: Bool) async -> (ok: Bool, output: String, summary: String) {
        isAgentControlling = true
        let payload = jsonString(["id": elementID, "text": text, "submit": submit]) ?? "{}"
        guard let raw = try? await evalJSString("(\(Self.typeScript))(\(payload))"),
              let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (false, "Failed to type into element [\(elementID)].", "Type failed")
        }

        guard (obj["ok"] as? Bool) == true else {
            let err = (obj["error"] as? String) ?? "Could not type into element [\(elementID)]."
            return (false, err, "Type blocked")
        }

        if submit {
            try? await Task.sleep(for: .milliseconds(220))
            if webView.isLoading {
                await waitForCurrentLoad(timeoutSeconds: 10)
            }
            await waitForDOMSettle(quietMs: 240, maxMs: 1400)
        } else {
            await waitForDOMSettle(quietMs: 150, maxMs: 600)
        }
        await clearHighlight()

        let snap = await inspectCurrentPage()
        let fieldLabel = (obj["label"] as? String) ?? "field #\(elementID)"
        agentStatusText = "Typed into \"\(fieldLabel.prefix(32))\""
        return (true, "Entered text into \"\(fieldLabel)\".\n\n\(snap.formatted)", "Typed into \"\(fieldLabel.prefix(34))\"")
    }

    func selectDropdownOption(elementID: Int, option: String) async -> (ok: Bool, output: String, summary: String) {
        isAgentControlling = true
        let payload = jsonString(["id": elementID, "option": option]) ?? "{}"
        guard let raw = try? await evalJSString("(\(Self.selectScript))(\(payload))"),
              let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (false, "Could not update dropdown [\(elementID)].", "Select failed")
        }
        guard (obj["ok"] as? Bool) == true else {
            let err = (obj["error"] as? String) ?? "Option '\(option)' not found."
            return (false, err, "Select failed")
        }
        await waitForDOMSettle(quietMs: 220, maxMs: 1200)
        let chosen = (obj["chosen"] as? String) ?? option
        let snap = await inspectCurrentPage()
        agentStatusText = "Selected \"\(chosen.prefix(34))\""
        return (true, "Selected dropdown option \"\(chosen)\".\n\n\(snap.formatted)", "Selected \"\(chosen.prefix(34))\"")
    }

    func scrollPage(direction: String) async -> (ok: Bool, output: String, summary: String) {
        isAgentControlling = true
        let dir = direction.lowercased()
        let js: String
        switch dir {
        case "up": js = "window.scrollBy({top: -Math.round(window.innerHeight * 0.78), behavior: 'instant'}); 'ok';"
        case "top": js = "window.scrollTo({top: 0, behavior: 'instant'}); 'ok';"
        case "bottom": js = "window.scrollTo({top: document.body.scrollHeight, behavior: 'instant'}); 'ok';"
        default: js = "window.scrollBy({top: Math.round(window.innerHeight * 0.78), behavior: 'instant'}); 'ok';"
        }
        _ = try? await evalJSString(js)
        try? await Task.sleep(for: .milliseconds(250))
        let snap = await inspectCurrentPage()
        agentStatusText = "Scrolled \(dir)"
        return (true, "Scrolled \(dir).\n\n\(snap.formatted)", "Scrolled \(dir)")
    }

    func goBackForAgent() async -> (ok: Bool, output: String, summary: String) {
        guard webView.canGoBack else {
            return (false, "Cannot go back — already at the first page in browser history.", "Cannot go back")
        }
        isAgentControlling = true
        agentStatusText = "Going back…"
        webView.goBack()
        try? await Task.sleep(for: .milliseconds(350))
        if webView.isLoading {
            await waitForCurrentLoad(timeoutSeconds: 8)
        }
        try? await Task.sleep(for: .milliseconds(300))
        let snap = await inspectCurrentPage()
        return (true, "Navigated back.\n\n\(snap.formatted)", "Navigated back")
    }

    func waitForUserInBrowser(message: String) async -> (ok: Bool, output: String, summary: String) {
        isAgentControlling = false
        let cleanMsg = message.trimmingCharacters(in: .whitespacesAndNewlines)
        waitingForUserMessage = cleanMsg.isEmpty
            ? "Complete the step in the browser below, then click Continue Agent."
            : cleanMsg
        agentStatusText = "Waiting for you in the browser…"
        onNeedsAttention?()

        if let dangling = userWaitContinuation {
            userWaitContinuation = nil
            dangling.resume(returning: .cancel)
        }
        let decision = await withCheckedContinuation { (cont: CheckedContinuation<BrowserUserDecision, Never>) in
            userWaitContinuation = cont
        }

        if decision == .cancel {
            return (false, "User stopped the browser task.", "Stopped by user")
        }

        isAgentControlling = true
        agentStatusText = "Resuming after your update…"
        try? await Task.sleep(for: .milliseconds(300))
        let snap = await inspectCurrentPage()
        if !currentURLString.isEmpty {
            recordVisit(url: currentURLString, title: pageTitle, summary: snap.shortSummary)
        }
        return (true, "User completed their step and resumed the agent.\n\n\(snap.formatted)", "User resumed browser")
    }

    // MARK: - Private WebView Helpers

    private func loadAndWait(url: URL, timeoutSeconds: Double) async {
        if let dangling = navContinuation {
            navContinuation = nil
            dangling.resume()
        }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            navContinuation = cont
            webView.load(URLRequest(url: url))
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                if let pending = self?.navContinuation {
                    self?.navContinuation = nil
                    pending.resume()
                }
            }
        }
    }

    private func waitForCurrentLoad(timeoutSeconds: Double) async {
        guard webView.isLoading else { return }
        if let dangling = navContinuation {
            navContinuation = nil
            dangling.resume()
        }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            navContinuation = cont
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                if let pending = self?.navContinuation {
                    self?.navContinuation = nil
                    pending.resume()
                }
            }
        }
    }

    private func clearHighlight() async {
        _ = try? await evalJSString("var el = document.getElementById('lambda-agent-highlight'); if (el) el.remove(); 'ok';")
    }

    private func evalJSString(_ script: String) async throws -> String {
        let result = try await webView.evaluateJavaScript(script)
        if let s = result as? String { return s }
        if let n = result as? NSNumber { return n.stringValue }
        return ""
    }

    private func jsonString(_ dict: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let str = String(data: data, encoding: .utf8) else { return nil }
        return str
    }

    private func recordVisit(url: String, title: String, summary: String) {
        guard !url.isEmpty, url != "about:blank" else { return }
        if visitedHistory.first?.url == url {
            visitedHistory[0].title = title.isEmpty ? visitedHistory[0].title : title
            visitedHistory[0].timestamp = Date()
            return
        }
        visitedHistory.insert(BrowserVisit(url: url, title: title.isEmpty ? url : title, summary: summary), at: 0)
        if visitedHistory.count > 25 { visitedHistory.removeLast(visitedHistory.count - 25) }
    }

    // MARK: - WKNavigationDelegate & WKUIDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        lastError = nil
        if let cont = navContinuation {
            navContinuation = nil
            cont.resume()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let nsErr = error as NSError
        if nsErr.code != NSURLErrorCancelled {
            lastError = error.localizedDescription
        }
        if let cont = navContinuation {
            navContinuation = nil
            cont.resume()
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let nsErr = error as NSError
        if nsErr.code != NSURLErrorCancelled {
            lastError = error.localizedDescription
        }
        if let cont = navContinuation {
            navContinuation = nil
            cont.resume()
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download)
            return
        }
        let scheme = (url.scheme ?? "").lowercased()
        if scheme == "https" || scheme == "http" || scheme == "about" || scheme == "blob" {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        let safe = URL(fileURLWithPath: suggestedFilename).lastPathComponent
        var dst = downloads.appending(path: safe.isEmpty ? "download" : safe)
        if FileManager.default.fileExists(atPath: dst.path) {
            let stem = dst.deletingPathExtension().lastPathComponent
            let ext = dst.pathExtension
            dst = downloads.appending(path: "\(stem)-\(Int(Date().timeIntervalSince1970))" + (ext.isEmpty ? "" : ".\(ext)"))
        }
        lastDownloadNotice = "Downloading \(dst.lastPathComponent) to Downloads…"
        completionHandler(dst)
    }

    func downloadDidFinish(_ download: WKDownload) {
        lastDownloadNotice = "Saved download to ~/Downloads"
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            if self.lastDownloadNotice?.contains("Saved download") == true { self.lastDownloadNotice = nil }
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        lastDownloadNotice = "Download failed: \(error.localizedDescription)"
    }

    // Open target="_blank" links in the same live pane so clicks never vanish!
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url,
           let scheme = url.scheme?.lowercased(),
           (scheme == "https" || scheme == "http") {
            webView.load(URLRequest(url: url))
        }
        return nil
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        agentStatusText = "Page alert: \(message.prefix(60))"
        completionHandler()
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        // Never auto-confirm JS confirm dialogs silently — reject safely so user decides
        completionHandler(false)
    }

    // MARK: - Injected DOM Inspection & Interaction Scripts (Shadow DOM + Same-Origin Iframes)

    private static let inspectScript = #"""
    (function() {
      try {
        window.__lambdaElements = {};

        function isVisible(el, win) {
          if (!el || !el.getBoundingClientRect) return false;
          var style = (win || window).getComputedStyle(el);
          if (!style || style.display === 'none' || style.visibility === 'hidden') return false;
          var r = el.getBoundingClientRect();
          if (r.width <= 2 || r.height <= 2) return false;
          if (parseFloat(style.opacity || '1') === 0) {
            var tag = (el.tagName || '').toLowerCase();
            if (tag === 'input' && style.pointerEvents !== 'none' && r.width >= 8 && r.height >= 8) return true;
            return false;
          }
          return true;
        }

        function clean(s, maxLen) {
          return String(s || '').replace(/\s+/g, ' ').trim().slice(0, maxLen || 120);
        }

        function labelFor(el, rootDoc) {
          var doc = rootDoc || el.ownerDocument || document;
          var aria = el.getAttribute('aria-label') || '';
          if (aria) return clean(aria, 100);
          var labelledBy = el.getAttribute('aria-labelledby');
          if (labelledBy) {
            var rootNode = (el.getRootNode && el.getRootNode()) || doc;
            var lblEl = (rootNode.getElementById && rootNode.getElementById(labelledBy)) || doc.getElementById(labelledBy);
            if (lblEl) return clean(lblEl.innerText || lblEl.textContent, 100);
          }
          if (el.id) {
            var rootNode2 = (el.getRootNode && el.getRootNode()) || doc;
            var forLabel = (rootNode2.querySelector && rootNode2.querySelector('label[for="' + CSS.escape(el.id) + '"]'))
              || doc.querySelector('label[for="' + CSS.escape(el.id) + '"]');
            if (forLabel) return clean(forLabel.innerText || forLabel.textContent, 100);
          }
          var closestLabel = el.closest && el.closest('label');
          if (closestLabel) {
            var lt = clean(closestLabel.innerText || closestLabel.textContent, 100);
            if (lt) return lt;
          }
          var tag = (el.tagName || '').toLowerCase();
          if (tag === 'input') {
            var t = (el.type || 'text').toLowerCase();
            if (t === 'submit' || t === 'button' || t === 'reset') return clean(el.value || el.title || el.name || 'Submit', 100);
            return clean(el.placeholder || el.title || el.name || t, 100);
          }
          var txt = clean(el.innerText || el.textContent || el.title || el.alt || '', 100);
          if (txt) return txt;
          var img = el.querySelector && el.querySelector('img[alt]');
          if (img && img.alt) return clean(img.alt, 80);
          return clean(el.getAttribute('name') || el.getAttribute('placeholder') || '', 80);
        }

        var selector = [
          'a[href]', 'button', 'input:not([type="hidden"])', 'textarea', 'select',
          '[role="button"]', '[role="link"]', '[role="tab"]', '[role="radio"]',
          '[role="checkbox"]', '[role="menuitem"]', '[role="option"]', 'summary'
        ].join(',');

        var collected = [];
        var seen = new Set();
        var extraTextChunks = [];

        function walkRoot(root, ownerDoc, win, ox, oy, depth) {
          if (!root || depth > 5) return;
          try {
            var matches = root.querySelectorAll(selector);
            for (var i = 0; i < matches.length; i++) {
              var m = matches[i];
              if (seen.has(m)) continue;
              seen.add(m);
              if (!isVisible(m, win) || m.disabled) continue;
              var r = m.getBoundingClientRect();
              collected.push({ el: m, doc: ownerDoc, win: win, ox: ox, oy: oy, top: r.top + oy, bottom: r.bottom + oy });
            }
          } catch (_) {}

          // Walk open Shadow DOM roots & same-origin iframes
          try {
            var all = root.querySelectorAll('*');
            for (var j = 0; j < all.length && collected.length < 180; j++) {
              var node = all[j];
              if (node.shadowRoot) {
                var srTxt = clean(node.shadowRoot.textContent || '', 400);
                if (srTxt) extraTextChunks.push(srTxt);
                walkRoot(node.shadowRoot, ownerDoc, win, ox, oy, depth + 1);
              }
              if ((node.tagName || '').toLowerCase() === 'iframe') {
                try {
                  var fDoc = node.contentDocument;
                  var fWin = node.contentWindow;
                  if (fDoc && fDoc.body && isVisible(node, win)) {
                    var fr = node.getBoundingClientRect();
                    var fTxt = clean(fDoc.body.innerText || '', 600);
                    if (fTxt) extraTextChunks.push(fTxt);
                    walkRoot(fDoc, fDoc, fWin, ox + fr.left, oy + fr.top, depth + 1);
                  }
                } catch (_) { /* cross-origin iframe safely skipped */ }
              }
            }
          } catch (_) {}
        }

        walkRoot(document, document, window, 0, 0, 0);

        var inView = [];
        var offView = [];
        var vh = window.innerHeight || 800;
        for (var j = 0; j < collected.length; j++) {
          var item = collected[j];
          if (item.bottom >= -20 && item.top <= vh + 20) inView.push(item);
          else offView.push(item);
        }

        var ordered = inView.concat(offView).slice(0, 80);
        var elements = [];
        var hasVisiblePassword = false;

        for (var k = 0; k < ordered.length; k++) {
          var rec = ordered[k];
          var node = rec.el;
          var id = k + 1;
          try { node.setAttribute('data-lambda-id', String(id)); } catch (_) {}
          window.__lambdaElements[id] = rec;

          var tag = (node.tagName || '').toLowerCase();
          var type = (tag === 'input') ? ((node.type || 'text').toLowerCase()) : (node.getAttribute('role') || '');
          var ac = (node.getAttribute('autocomplete') || '').toLowerCase();
          var isSensitiveField = (type === 'password') || ac.indexOf('cc-') >= 0 || ac.indexOf('password') >= 0;
          if (type === 'password') hasVisiblePassword = true;

          var lbl = labelFor(node, rec.doc);
          var entry = { id: id, tag: tag, type: type, label: lbl };

          if (type === 'checkbox' || type === 'radio' || node.getAttribute('role') === 'radio' || node.getAttribute('role') === 'checkbox') {
            entry.checked = !!(node.checked || node.getAttribute('aria-checked') === 'true');
          }
          if (isSensitiveField) {
            entry.value = '[REDACTED — ask user via browser_wait_for_user]';
          } else if (tag === 'input' || tag === 'textarea') {
            if (type !== 'submit' && type !== 'button' && type !== 'checkbox' && type !== 'radio') {
              entry.value = clean(node.value || '', 80);
            }
          } else if (tag === 'select') {
            var opts = [];
            for (var o = 0; o < node.options.length && o < 15; o++) {
              var opt = node.options[o];
              opts.push((opt.selected ? '*' : '') + clean(opt.text || opt.value, 50));
            }
            entry.options = opts;
          }
          elements.push(entry);
        }

        var mainBodyText = clean(document.body ? document.body.innerText : '', 4200);
        var combinedExtra = extraTextChunks.length ? (' ' + extraTextChunks.join(' ')) : '';
        var bodyText = clean(mainBodyText + combinedExtra, 4600);
        var lowerTitle = (document.title || '').toLowerCase();
        var lowerURL = (location.href || '').toLowerCase();
        var lowerSample = bodyText.slice(0, 1200).toLowerCase();
        var hasCaptcha = !!document.querySelector('iframe[src*="recaptcha"], iframe[src*="hcaptcha"], iframe[src*="turnstile"], input[name*="captcha"], #captchacharacters')
          || lowerSample.indexOf('enter the characters you see') >= 0
          || lowerSample.indexOf('verify you are human') >= 0;

        var needsAuth = false;
        var authReason = '';
        if (hasCaptcha) {
          needsAuth = true;
          authReason = 'A human verification / CAPTCHA check is shown on this page.';
        } else if (hasVisiblePassword
          || lowerURL.indexOf('/ap/signin') >= 0
          || lowerURL.indexOf('ap%2fsignin') >= 0
          || lowerURL.indexOf('/signin') >= 0
          || lowerURL.indexOf('/login') >= 0
          || lowerURL.indexOf('/nojavascript') >= 0
          || lowerSample.indexOf('verifying your browser') >= 0
          || lowerSample.indexOf('verifying browser') >= 0
          || (lowerSample.indexOf('sign in') >= 0 && lowerSample.indexOf('email or mobile phone') >= 0)) {
          needsAuth = true;
          authReason = 'This page asks you to sign in or verify your browser.';
        } else if (lowerTitle.indexOf('two-step') >= 0 || lowerSample.indexOf('two-step verification') >= 0 || lowerSample.indexOf('one-time password') >= 0 || lowerSample.indexOf('verification code') >= 0) {
          needsAuth = true;
          authReason = 'This page asks for a 2FA / verification code.';
        }

        var maxScroll = Math.max(1, (document.body ? document.body.scrollHeight : 1) - vh);
        var pct = Math.min(100, Math.round((window.scrollY / maxScroll) * 100));
        var scrollInfo = 'Scroll ' + pct + '% (' + Math.round(window.scrollY) + 'px / ' + Math.round(maxScroll) + 'px)';

        return JSON.stringify({
          url: location.href,
          title: document.title || '',
          text: bodyText,
          elements: elements,
          needsAuth: needsAuth,
          authReason: authReason,
          scrollInfo: scrollInfo
        });
      } catch (e) {
        return JSON.stringify({ url: location.href, title: document.title || '', text: 'Inspection error: ' + String(e), elements: [], needsAuth: false });
      }
    })();
    """#

    private static let locateAndHighlightScript = #"""
    function(args) {
      var rec = null;
      var el = null;
      var ox = 0, oy = 0;
      var doc = document;

      function resolveLabel(node, ownerDoc) {
        var d = ownerDoc || node.ownerDocument || document;
        var aria = node.getAttribute('aria-label') || '';
        if (aria) return aria;
        var rootNode = (node.getRootNode && node.getRootNode()) || d;
        var lb = node.getAttribute('aria-labelledby');
        if (lb) {
          var lbEl = (rootNode.getElementById && rootNode.getElementById(lb)) || d.getElementById(lb);
          if (lbEl) return lbEl.innerText || lbEl.textContent || '';
        }
        if (node.id) {
          var fl = (rootNode.querySelector && rootNode.querySelector('label[for="' + CSS.escape(node.id) + '"]'))
            || d.querySelector('label[for="' + CSS.escape(node.id) + '"]');
          if (fl) return fl.innerText || fl.textContent || '';
        }
        var cl = node.closest && node.closest('label');
        if (cl) {
          var ct = cl.innerText || cl.textContent || '';
          if (ct.trim()) return ct;
        }
        return node.innerText || node.value || node.title || node.placeholder || '';
      }

      if (args.id && args.id > 0 && window.__lambdaElements && window.__lambdaElements[args.id]) {
        rec = window.__lambdaElements[args.id];
        el = rec.el; ox = rec.ox || 0; oy = rec.oy || 0; doc = rec.doc || document;
      }
      if (!el && args.id && args.id > 0) {
        el = document.querySelector('[data-lambda-id="' + args.id + '"]');
      }
      if (!el && args.text) {
        var needle = String(args.text).toLowerCase().trim();
        var map = window.__lambdaElements || {};
        var keys = Object.keys(map);
        for (var i = 0; i < keys.length; i++) {
          var cand = map[keys[i]];
          var n = cand && cand.el;
          if (!n) continue;
          var t = String(resolveLabel(n, cand.doc) || '').replace(/\s+/g, ' ').toLowerCase().trim();
          if (t && (t === needle || t.indexOf(needle) >= 0)) {
            rec = cand; el = n; ox = cand.ox || 0; oy = cand.oy || 0; doc = cand.doc || document;
            break;
          }
        }
      }
      if (!el) return JSON.stringify({ found: false, error: 'No matching element found.' });

      try { el.scrollIntoView({ behavior: 'instant', block: 'center', inline: 'center' }); } catch (_) {}
      var rect = el.getBoundingClientRect();
      var old = document.getElementById('lambda-agent-highlight');
      if (old) old.remove();

      var ring = document.createElement('div');
      ring.id = 'lambda-agent-highlight';
      ring.style.position = 'fixed';
      ring.style.left = Math.max(2, rect.left + ox - 4) + 'px';
      ring.style.top = Math.max(2, rect.top + oy - 4) + 'px';
      ring.style.width = (rect.width + 8) + 'px';
      ring.style.height = (rect.height + 8) + 'px';
      ring.style.border = '3px solid #3b82f6';
      ring.style.borderRadius = '8px';
      ring.style.boxShadow = '0 0 0 4px rgba(59, 130, 246, 0.28)';
      ring.style.background = 'rgba(59, 130, 246, 0.10)';
      ring.style.pointerEvents = 'none';
      ring.style.zIndex = '2147483647';
      document.documentElement.appendChild(ring);

      var idVal = parseInt(el.getAttribute('data-lambda-id') || String(args.id || -1), 10);
      var lbl = String(resolveLabel(el, doc) || '').replace(/\s+/g, ' ').trim().slice(0, 100);
      return JSON.stringify({
        found: true,
        id: idVal,
        tag: (el.tagName || '').toLowerCase(),
        type: (el.type || '').toLowerCase(),
        label: lbl || ('element #' + idVal)
      });
    }
    """#

    private static let performClickScript = #"""
    function(args) {
      var rec = (window.__lambdaElements && window.__lambdaElements[args.id]) || null;
      var el = (rec && rec.el) || document.querySelector('[data-lambda-id="' + args.id + '"]');
      if (!el) return 'missing';
      var win = (rec && rec.win) || window;
      el.focus && el.focus();
      var opts = { bubbles: true, cancelable: true, view: win };
      el.dispatchEvent(new win.MouseEvent('mousedown', opts));
      el.dispatchEvent(new win.MouseEvent('mouseup', opts));
      el.click();
      return 'clicked';
    }
    """#

    private static let typeScript = #"""
    function(args) {
      var rec = (window.__lambdaElements && window.__lambdaElements[args.id]) || null;
      var el = (rec && rec.el) || document.querySelector('[data-lambda-id="' + args.id + '"]');
      if (!el) return JSON.stringify({ ok: false, error: 'Element [' + args.id + '] not found. Call browser_inspect first.' });
      var win = (rec && rec.win) || window;
      var tag = (el.tagName || '').toLowerCase();
      var type = (el.type || '').toLowerCase();
      var ac = (el.getAttribute('autocomplete') || '').toLowerCase();
      if (type === 'password' || ac.indexOf('password') >= 0 || ac.indexOf('cc-') >= 0) {
        return JSON.stringify({ ok: false, error: 'Blocked typing into sensitive/password field. Call browser_wait_for_user so the user can enter it directly.' });
      }
      try { el.scrollIntoView({ behavior: 'instant', block: 'center' }); } catch (_) {}
      el.focus();
      var proto = (tag === 'textarea') ? win.HTMLTextAreaElement.prototype : win.HTMLInputElement.prototype;
      var setter = Object.getOwnPropertyDescriptor(proto, 'value');
      if (setter && setter.set) setter.set.call(el, args.text);
      else el.value = args.text;
      el.dispatchEvent(new win.Event('input', { bubbles: true }));
      el.dispatchEvent(new win.Event('change', { bubbles: true }));
      if (args.submit) {
        el.dispatchEvent(new win.KeyboardEvent('keydown', { key: 'Enter', code: 'Enter', keyCode: 13, bubbles: true }));
        el.dispatchEvent(new win.KeyboardEvent('keyup', { key: 'Enter', code: 'Enter', keyCode: 13, bubbles: true }));
        if (el.form) {
          if (el.form.requestSubmit) el.form.requestSubmit();
          else el.form.submit();
        }
      }
      var lbl = (el.getAttribute('aria-label') || el.placeholder || el.name || tag).trim();
      return JSON.stringify({ ok: true, label: lbl });
    }
    """#

    private static let selectScript = #"""
    function(args) {
      var rec = (window.__lambdaElements && window.__lambdaElements[args.id]) || null;
      var el = (rec && rec.el) || document.querySelector('[data-lambda-id="' + args.id + '"]');
      if (!el || (el.tagName || '').toLowerCase() !== 'select') {
        return JSON.stringify({ ok: false, error: 'Element [' + args.id + '] is not a <select> dropdown.' });
      }
      var win = (rec && rec.win) || window;
      var needle = String(args.option || '').toLowerCase().trim();
      var match = null;
      for (var i = 0; i < el.options.length; i++) {
        var o = el.options[i];
        var t = (o.text || '').toLowerCase().trim();
        var v = (o.value || '').toLowerCase().trim();
        if (t === needle || v === needle) { match = o; break; }
      }
      if (!match) {
        for (var j = 0; j < el.options.length; j++) {
          var o2 = el.options[j];
          var t2 = (o2.text || '').toLowerCase().trim();
          var v2 = (o2.value || '').toLowerCase().trim();
          if (t2.indexOf(needle) >= 0 || v2.indexOf(needle) >= 0) { match = o2; break; }
        }
      }
      if (!match) return JSON.stringify({ ok: false, error: 'Dropdown option "' + args.option + '" not found.' });
      el.value = match.value;
      el.dispatchEvent(new win.Event('input', { bubbles: true }));
      el.dispatchEvent(new win.Event('change', { bubbles: true }));
      return JSON.stringify({ ok: true, chosen: match.text || match.value });
    }
    """#

    private static let showNumberBadgesScript = #"""
    (function() {
      var old = document.getElementById('lambda-badge-layer');
      if (old) old.remove();
      var map = window.__lambdaElements || {};
      var layer = document.createElement('div');
      layer.id = 'lambda-badge-layer';
      layer.style.position = 'fixed';
      layer.style.inset = '0';
      layer.style.pointerEvents = 'none';
      layer.style.zIndex = '2147483646';
      var vh = window.innerHeight || 800;
      var vw = window.innerWidth || 1000;
      Object.keys(map).slice(0, 45).forEach(function(k) {
        var rec = map[k];
        if (!rec || !rec.el) return;
        var r = rec.el.getBoundingClientRect();
        var top = r.top + (rec.oy || 0);
        var left = r.left + (rec.ox || 0);
        if (top < -5 || top > vh || left < -5 || left > vw) return;
        var b = document.createElement('div');
        b.textContent = k;
        b.style.position = 'fixed';
        b.style.left = Math.max(2, left) + 'px';
        b.style.top = Math.max(2, top) + 'px';
        b.style.padding = '1px 4px';
        b.style.font = '700 10px -apple-system, sans-serif';
        b.style.background = '#111827';
        b.style.color = '#fff';
        b.style.border = '1px solid #3b82f6';
        b.style.borderRadius = '4px';
        layer.appendChild(b);
      });
      document.documentElement.appendChild(layer);
      return 'ok';
    })();
    """#

    private static let clearNumberBadgesScript = #"""
    (function() {
      var old = document.getElementById('lambda-badge-layer');
      if (old) old.remove();
      return 'ok';
    })();
    """#
}

// MARK: - SwiftUI Live Browser Container & Interactive Pane

struct AgentWebViewHost: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> NSView {
        let container = NSView(frame: .zero)
        webView.translatesAutoresizingMaskIntoConstraints = false
        if webView.superview !== container {
            webView.removeFromSuperview()
            container.addSubview(webView)
            NSLayoutConstraint.activate([
                webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                webView.topAnchor.constraint(equalTo: container.topAnchor),
                webView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
            ])
        }
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        if webView.superview !== container {
            for sub in container.subviews { sub.removeFromSuperview() }
            webView.removeFromSuperview()
            container.addSubview(webView)
            NSLayoutConstraint.activate([
                webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                webView.topAnchor.constraint(equalTo: container.topAnchor),
                webView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
            ])
        }
    }
}

struct AgentBrowserPaneView: View {
    @ObservedObject var browser: AgentBrowserController
    var onAttachScreenshot: ((Data, String) -> Void)? = nil
    var onStopAgent: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            // Multi-Tab Strip
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(browser.tabs) { tab in
                        let active = tab.id == browser.activeTabID
                        HStack(spacing: 5) {
                            Image(systemName: tab.hasLoadedPage ? "globe" : "plus.square")
                                .font(.system(size: 9.5))
                                .foregroundStyle(active ? .primary : .secondary)
                            Text(tab.title.isEmpty ? "New Tab" : tab.title)
                                .font(.system(size: 11, weight: active ? .semibold : .regular))
                                .lineLimit(1)
                                .frame(maxWidth: 120, alignment: .leading)
                            Button {
                                browser.closeTab(id: tab.id)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(active ? CodexTheme.elevatedBg : CodexTheme.cardBg.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(active ? CodexTheme.border : Color.clear, lineWidth: 1))
                        .contentShape(Rectangle())
                        .onTapGesture { browser.selectTab(id: tab.id) }
                    }
                    Button {
                        browser.newTab()
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .background(CodexTheme.subtleHover, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .help("New browser tab")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
            }
            .background(CodexTheme.inspectorBg)

            Divider().opacity(0.5)

            // Compact Browser Toolbar (Back / Forward / Reload / URL Bar / Bookmark / Menu)
            HStack(spacing: 6) {
                Button { browser.goBack() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .foregroundStyle(browser.canGoBack ? .primary : .tertiary)
                .disabled(!browser.canGoBack)
                .help("Back")

                Button { browser.goForward() } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .foregroundStyle(browser.canGoForward ? .primary : .tertiary)
                .disabled(!browser.canGoForward)
                .help("Forward")

                Button { browser.reloadOrStop() } label: {
                    Image(systemName: browser.isLoading ? "xmark" : "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(browser.isLoading ? "Stop loading" : "Reload")

                HStack(spacing: 5) {
                    Image(systemName: browser.currentURLString.hasPrefix("https://") ? "lock.fill" : "globe")
                        .font(.system(size: 10))
                        .foregroundStyle(browser.currentURLString.hasPrefix("https://") ? .green : .secondary)
                    TextField("Enter URL or ask LambDa to browse…", text: $browser.addressBarText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .onSubmit {
                            browser.navigateManual(browser.addressBarText)
                        }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4.5)
                .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(CodexTheme.border, lineWidth: 1))

                Button {
                    browser.addBookmarkForCurrentPage()
                } label: {
                    let isSaved = browser.bookmarks.contains(where: { $0.url == browser.currentURLString })
                    Image(systemName: isSaved ? "star.fill" : "star")
                        .font(.system(size: 11.5))
                        .foregroundStyle(isSaved ? .yellow : .secondary)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .disabled(!browser.hasLoadedPage)
                .help("Bookmark this page")

                Menu {
                    if let onAttachScreenshot, browser.hasLoadedPage {
                        Button {
                            Task {
                                if let png = await browser.captureScreenshotPNG() {
                                    let host = URL(string: browser.currentURLString)?.host ?? "browser"
                                    onAttachScreenshot(png, "\(host)-screenshot.png")
                                }
                            }
                        } label: {
                            Label("Send Screenshot to Chat", systemImage: "camera")
                        }
                    }
                    if browser.hasLoadedPage {
                        Button { browser.openInExternalBrowser() } label: {
                            Label("Open in Safari", systemImage: "safari")
                        }
                    }
                    Divider()
                    Button {
                        browser.confirmEveryClick.toggle()
                    } label: {
                        Label(
                            browser.confirmEveryClick ? "Confirm Every Click: On" : "Confirm Sensitive Clicks Only",
                            systemImage: browser.confirmEveryClick ? "checkmark.shield.fill" : "shield"
                        )
                    }
                    Divider()
                    Button(role: .destructive) {
                        browser.clearWebsiteData()
                    } label: {
                        Label("Clear Browser Cookies & Data", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 22)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Browser options & safety controls")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(CodexTheme.inspectorBg)

            if browser.isLoading && browser.loadProgress > 0 && browser.loadProgress < 1 {
                ProgressView(value: browser.loadProgress)
                    .progressViewStyle(.linear)
                    .tint(.blue)
                    .frame(height: 2)
            }

            // Quick Bookmarks Strip
            if !browser.bookmarks.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(browser.bookmarks) { bm in
                            Button {
                                browser.navigateManual(bm.url)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: bm.icon).font(.system(size: 9.5)).foregroundStyle(.secondary)
                                    Text(bm.title).font(.system(size: 10.5, weight: .medium)).lineLimit(1)
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(CodexTheme.subtleHover, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Open in New Tab") { browser.newTab(url: bm.url) }
                                Button("Remove Bookmark", role: .destructive) { browser.removeBookmark(id: bm.id) }
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                }
                .background(CodexTheme.inspectorBg)
            }

            if let dlNotice = browser.lastDownloadNotice {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(.blue).font(.caption)
                    Text(dlNotice).font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer()
                    Button { browser.lastDownloadNotice = nil } label: { Image(systemName: "xmark").font(.caption2) }
                        .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.blue.opacity(0.08))
            }

            Divider()

            // Live Agent Status / User Handoff / Sensitive Click Approval Banners
            if let waitMsg = browser.waitingForUserMessage {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 7) {
                        Image(systemName: "person.badge.key.fill")
                            .foregroundStyle(.blue)
                        Text("Your turn in the browser")
                            .font(.system(size: 12.5, weight: .semibold))
                        Spacer()
                    }
                    Text(waitMsg)
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button {
                            browser.resolveUserWait(.proceed)
                        } label: {
                            Label("Continue Agent", systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)
                        .controlSize(.small)

                        Button("Stop Task", role: .destructive) {
                            browser.resolveUserWait(.cancel)
                            onStopAgent?()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        Spacer()
                    }
                }
                .padding(10)
                .background(CodexTheme.inspectorBg)
                .overlay(Color.blue.opacity(0.12).allowsHitTesting(false))
                .overlay(Rectangle().frame(height: 1).foregroundStyle(Color.blue.opacity(0.30)), alignment: .bottom)
            } else if let act = browser.pendingAction {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 7) {
                        Image(systemName: "hand.raised.fill")
                            .foregroundStyle(.orange)
                        Text(act.actionTitle)
                            .font(.system(size: 12.5, weight: .semibold))
                        Spacer()
                        Text(act.host)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Text(act.targetDescription)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(2)
                    HStack(spacing: 8) {
                        Button {
                            browser.resolvePendingAction(approved: true)
                        } label: {
                            Label("Approve Click", systemImage: "checkmark")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)
                        .controlSize(.small)

                        Button("Reject", role: .destructive) {
                            browser.resolvePendingAction(approved: false)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        Spacer()
                    }
                }
                .padding(10)
                .background(CodexTheme.inspectorBg)
                .overlay(Color.orange.opacity(0.14).allowsHitTesting(false))
                .overlay(Rectangle().frame(height: 1).foregroundStyle(Color.orange.opacity(0.35)), alignment: .bottom)
            } else if browser.isAgentControlling {
                HStack(spacing: 7) {
                    CalmSpinner(size: 11)
                    Text(browser.agentStatusText.isEmpty ? "LambDa is using the browser…" : browser.agentStatusText)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button("Take Over") {
                        browser.cancelAllPending()
                        onStopAgent?()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(CodexTheme.inspectorBg)
                .overlay(Color.blue.opacity(0.08).allowsHitTesting(false))
                .overlay(Rectangle().frame(height: 1).foregroundStyle(CodexTheme.border), alignment: .bottom)
            }

            if let err = browser.lastError, !err.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.caption)
                    Text(err).font(.system(size: 11.5)).foregroundStyle(.orange).lineLimit(2)
                    Spacer()
                    Button { browser.lastError = nil } label: { Image(systemName: "xmark").font(.caption2) }
                        .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.08))
            }

            // Live WebView or Friendly Start Page
            ZStack {
                if browser.hasLoadedPage {
                    AgentWebViewHost(webView: browser.webView)
                } else {
                    browserEmptyLanding
                        .background(CodexTheme.inspectorBg)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(
                RoundedRectangle(cornerRadius: 0)
                    .stroke(
                        browser.pendingAction != nil
                            ? Color.orange.opacity(0.75)
                            : (browser.isAgentControlling ? Color.blue.opacity(0.65) : Color.clear),
                        lineWidth: 2
                    )
                    .allowsHitTesting(false)
            )
        }
    }

    private var browserEmptyLanding: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "safari")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(.secondary)
                VStack(spacing: 5) {
                    Text("Built-in Browser")
                        .font(.system(size: 15, weight: .semibold))
                    Text("Sign in to websites directly here — LambDa inspects pages, fills forms, and pauses for your approval before sensitive clicks.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 300)
                }

                HStack(spacing: 8) {
                    quickSiteButton("Amazon Orders", url: "https://www.amazon.com/gp/css/order-history", icon: "shippingbox")
                    quickSiteButton("Google", url: "https://www.google.com", icon: "magnifyingglass")
                    quickSiteButton("GitHub", url: "https://github.com", icon: "chevron.left.forwardslash.chevron.right")
                }

                VStack(alignment: .leading, spacing: 7) {
                    Label("Logins stay locally on your Mac inside WebKit", systemImage: "lock.shield")
                    Label("Passwords & 2FA are always entered by you", systemImage: "key")
                    Label("Refunds, purchases, and cancellations ask approval", systemImage: "hand.raised")
                }
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .padding(12)
                .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(CodexTheme.border, lineWidth: 1))
            }
            .padding(28)
            .frame(maxWidth: .infinity)
        }
    }

    private func quickSiteButton(_ title: String, url: String, icon: String) -> some View {
        Button {
            browser.navigateManual(url)
        } label: {
            Label(title, systemImage: icon)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(CodexTheme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
    }
}
