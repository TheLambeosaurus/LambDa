import SwiftUI
import AppKit
import WebKit
import Charts
#if canImport(ImagePlayground)
import ImagePlayground
#endif

// MARK: - Generated / Drawn Image Record (Persisted Compactly via AttachmentDiskStore)

struct GeneratedImageRecord: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var title: String
    var caption: String = ""
    var sourceLabel: String = "AI Illustration"
    var imageFilename: String? = nil
    var imageBase64: String? = nil
    var svgSource: String? = nil
    var width: Int = 640
    var height: Int = 480

    var resolvedImageBase64: String? {
        if let imageBase64, !imageBase64.isEmpty { return imageBase64 }
        if let imageFilename, !imageFilename.isEmpty {
            return AttachmentDiskStore.loadBase64Image(filename: imageFilename)
        }
        return nil
    }
}

final class GeneratedImageCache: @unchecked Sendable {
    static let shared = GeneratedImageCache()
    private let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 48
    }

    func image(for record: GeneratedImageRecord) -> NSImage? {
        let key = (record.imageFilename ?? record.id.uuidString) as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let b64 = record.resolvedImageBase64,
              let data = Data(base64Encoded: b64),
              let img = NSImage(data: data),
              img.size.width > 0, img.size.height > 0 else {
            return nil
        }
        cache.setObject(img, forKey: key)
        return img
    }

    func store(_ img: NSImage, for record: GeneratedImageRecord) {
        let key = (record.imageFilename ?? record.id.uuidString) as NSString
        cache.setObject(img, forKey: key)
    }
}

// MARK: - Visual & Drawing Agent Tools (Works Online AND 100% Offline!)

enum VisualTools {
    static let toolNames: Set<String> = ["generate_image", "draw_picture"]

    static let toolSchemas: [[String: Any]] = [
        [
            "type": "function",
            "function": [
                "name": "generate_image",
                "description": "Generate a vibrant, high-resolution AI picture or illustration and display it directly inline inside the chat bubble. Use this whenever the user asks to draw, paint, sketch, illustrate, or create a picture of anything (animals, landscapes, portraits, scenes, icons). Never tell the user to run Python code to draw a picture!",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "prompt": ["type": "string", "description": "Rich visual description of what to draw (subject, colors, pose, lighting, background, art style)"],
                        "title": ["type": "string", "description": "Short friendly title for the picture (e.g. 'Tropical Macaw Parrot')"],
                        "style": ["type": "string", "enum": ["illustration", "photo", "painting", "sketch", "cartoon"], "description": "Optional visual art style (default: illustration)"],
                        "aspect_ratio": ["type": "string", "enum": ["square", "landscape", "portrait"], "description": "Optional aspect ratio (default: square)"]
                    ],
                    "required": ["prompt"]
                ]
            ]
        ],
        [
            "type": "function",
            "function": [
                "name": "draw_picture",
                "description": "Draw custom vector artwork directly inside the chat bubble using rich, colorful SVG (works 100% offline with zero internet!). LambDa automatically renders the SVG into a crisp picture right inside the chat. Use layered shapes, <defs> gradients, vibrant colors, clear viewBox=\"0 0 640 480\", and clean geometry. Great for custom illustrations, logos, scenes, floor plans, anatomy/educational diagrams, or whenever offline.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "title": ["type": "string", "description": "Short friendly title for the drawing (e.g. 'Colorful Parrot on a Branch')"],
                        "svg": ["type": "string", "description": "Complete self-contained <svg viewBox=\"0 0 640 480\" xmlns=\"http://www.w3.org/2000/svg\">...</svg> vector drawing with gradients, shading, and colorful layered shapes (no external URLs or scripts)"],
                        "caption": ["type": "string", "description": "Optional short caption shown below the picture"]
                    ],
                    "required": ["svg"]
                ]
            ]
        ]
    ]

    /// Detects direct user requests to draw/paint/illustrate something (even with typos like "draw parot")
    /// so smaller local models never fall back to printing Python turtle/matplotlib code!
    static func detectDrawingRequest(in prompt: String) -> String? {
        let lower = prompt.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !lower.isEmpty, lower.count < 260 else { return nil }
        // Don't hijack explicit code requests ("write python turtle code to draw...")
        let codeSignals = ["python", "turtle", "matplotlib", "swift code", "html code", "svg code", "script", "program", "algorithm", "function"]
        if codeSignals.contains(where: { lower.contains($0) }) { return nil }
        // Don't hijack diagram/chart requests (those use ```mermaid or ```chart)
        let diagramSignals = ["flowchart", "sequence diagram", "er diagram", "bar chart", "pie chart", "line chart", "architecture diagram"]
        if diagramSignals.contains(where: { lower.contains($0) }) { return nil }

        let drawPrefixes = [
            "draw ", "draw me ", "sketch ", "sketch me ", "paint ", "paint me ", "illustrate ",
            "create a picture of ", "create an image of ", "generate an image of ",
            "generate a picture of ", "make a picture of ", "make me a picture of ",
            "make a drawing of ", "make me a drawing of ", "make an image of ",
            "can you draw ", "could you draw ", "please draw ", "show me a drawing of ",
            "picture of "
        ]
        for prefix in drawPrefixes {
            if lower.hasPrefix(prefix) || lower.contains(" " + prefix) {
                return prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return nil
    }

    // MARK: - SVG Sanitizer (100% Offline & Script-Free)

    static func sanitizeSVG(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip markdown fences if model accidentally wrapped SVG in ```svg ... ```
        if s.hasPrefix("```") {
            let lines = s.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            if lines.count >= 2 {
                let inner = lines.dropFirst().dropLast(lines.last?.trimmingCharacters(in: .whitespaces).hasPrefix("```") == true ? 1 : 0)
                s = inner.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        // Extract <svg ...>...</svg> if surrounded by prose
        if let start = s.range(of: "<svg", options: .caseInsensitive),
           let end = s.range(of: "</svg>", options: [.caseInsensitive, .backwards]) {
            s = String(s[start.lowerBound..<end.upperBound])
        } else if !s.lowercased().contains("<svg") {
            s = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 640 480\">\(s)</svg>"
        }
        // Strip scripts, foreignObject, inline event handlers, javascript: URIs, and external image URLs
        s = s.replacingOccurrences(of: "<script[^>]*>[\\s\\S]*?</script>", with: "", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<foreignObject[^>]*>[\\s\\S]*?</foreignObject>", with: "", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"\son[a-zA-Z]+\s*=\s*"[^"]*""#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\son[a-zA-Z]+\s*=\s*'[^']*'"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"javascript\s*:"#, with: "blocked:", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"(?:xlink:)?href\s*=\s*"https?://[^"]*""#, with: "", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"(?:xlink:)?href\s*=\s*'https?://[^']*'"#, with: "", options: [.regularExpression, .caseInsensitive])

        if !s.lowercased().contains("xmlns=") {
            s = s.replacingOccurrences(of: "<svg", with: "<svg xmlns=\"http://www.w3.org/2000/svg\"", options: .caseInsensitive)
        }
        return s
    }

    static func parseSVGDimensions(_ svg: String) -> (width: Int, height: Int) {
        if let rx = try? NSRegularExpression(pattern: #"viewBox\s*=\s*["']\s*[\d.\-]+\s+[\d.\-]+\s+([\d.]+)\s+([\d.]+)\s*["']"#, options: .caseInsensitive),
           let m = rx.firstMatch(in: svg, range: NSRange(svg.startIndex..., in: svg)),
           let wr = Range(m.range(at: 1), in: svg), let hr = Range(m.range(at: 2), in: svg),
           let w = Double(svg[wr]), let h = Double(svg[hr]), w > 20, h > 20 {
            let scale = min(1.0, 680.0 / max(w, h))
            return (max(240, Int(w * scale)), max(180, Int(h * scale)))
        }
        return (640, 480)
    }

    // MARK: - Offscreen WebKit SVG -> Crisp Retina PNG Renderer

    @MainActor
    static func renderSVGToPNG(_ rawSVG: String, width: Int? = nil, height: Int? = nil) async -> (pngData: Data, width: Int, height: Int)? {
        let clean = sanitizeSVG(rawSVG)
        let dims = parseSVGDimensions(clean)
        let w = max(240, min(960, width ?? dims.width))
        let h = max(180, min(960, height ?? dims.height))

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false

        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: w, height: h), configuration: config)
        wv.setValue(false, forKey: "drawsBackground")

        let html = """
        <!doctype html><html><head><meta charset="utf-8"><style>
        html, body { margin: 0; padding: 0; width: 100%; height: 100%; overflow: hidden; display: flex; align-items: center; justify-content: center; background: transparent; }
        svg { width: 100%; height: 100%; max-width: 100%; max-height: 100%; display: block; }
        </style></head><body>\(clean)</body></html>
        """

        final class LoadDelegate: NSObject, WKNavigationDelegate {
            var onFinish: (() -> Void)?
            func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
                let cb = onFinish; onFinish = nil; cb?()
            }
            func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
                let cb = onFinish; onFinish = nil; cb?()
            }
            func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
                if navigationAction.request.url?.scheme == "about" { decisionHandler(.allow) }
                else { decisionHandler(.cancel) }
            }
        }

        let delegate = LoadDelegate()
        wv.navigationDelegate = delegate

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            var resumed = false
            delegate.onFinish = {
                guard !resumed else { return }
                resumed = true
                cont.resume()
            }
            wv.loadHTMLString(html, baseURL: nil)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                if !resumed {
                    resumed = true
                    delegate.onFinish = nil
                    cont.resume()
                }
            }
        }
        try? await Task.sleep(for: .milliseconds(80))

        let snapCfg = WKSnapshotConfiguration()
        snapCfg.rect = CGRect(x: 0, y: 0, width: w, height: h)
        snapCfg.afterScreenUpdates = true

        let image: NSImage? = await withCheckedContinuation { cont in
            wv.takeSnapshot(with: snapCfg) { img, _ in cont.resume(returning: img) }
        }
        guard let image,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            return nil
        }
        return (png, w, h)
    }

    // MARK: - Tool 1 Execution: draw_picture (100% Offline Instant Vector Drawing)

    @MainActor
    static func executeDrawPicture(title: String, svg: String, caption: String) async -> (ok: Bool, record: GeneratedImageRecord?, output: String, summary: String) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Illustration" : title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSVG = sanitizeSVG(svg)
        guard cleanSVG.count > 40 else {
            return (false, nil, "SVG drawing was empty or too short. Provide a complete <svg viewBox=\"0 0 640 480\">...</svg> illustration.", "Drawing too short")
        }

        guard let rendered = await renderSVGToPNG(cleanSVG) else {
            return (false, nil, "Could not rasterize SVG artwork. Ensure the SVG markup is valid XML.", "Drawing failed")
        }

        let id = UUID()
        let b64 = rendered.pngData.base64EncodedString()
        let filename = AttachmentDiskStore.saveBase64Image(b64, id: id)
        let record = GeneratedImageRecord(
            id: id,
            title: cleanTitle,
            caption: caption.trimmingCharacters(in: .whitespacesAndNewlines),
            sourceLabel: "Vector Drawing · Local",
            imageFilename: filename,
            imageBase64: filename == nil ? b64 : nil,
            svgSource: cleanSVG,
            width: rendered.width,
            height: rendered.height
        )
        if let nsImg = NSImage(data: rendered.pngData) {
            GeneratedImageCache.shared.store(nsImg, for: record)
        }
        AppLogger.shared.info("visual", "Rendered local vector drawing '\(cleanTitle)' (\(rendered.width)x\(rendered.height), \(rendered.pngData.count) B)")
        return (
            true,
            record,
            "Successfully drew and displayed '\(cleanTitle)' directly inside the chat bubble (\(rendered.width)x\(rendered.height) PNG). Do NOT paste the raw SVG code or Python code in your reply — just add a brief friendly caption!",
            "Drew \"\(cleanTitle.prefix(38))\""
        )
    }

    // MARK: - Tool 2 Execution: generate_image (4-Tier: Apple On-Device -> Gemini -> Pollinations -> SVG Fallback)

    @MainActor
    static func executeGenerateImage(
        prompt: String,
        title: String?,
        style: String?,
        aspectRatio: String?,
        geminiAPIKey: String?,
        allowWeb: Bool
    ) async -> (ok: Bool, record: GeneratedImageRecord?, output: String, summary: String) {
        let cleanPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPrompt.isEmpty else {
            return (false, nil, "Provide a descriptive `prompt` of what to draw.", "Missing prompt")
        }
        let cleanTitle = (title?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? String(cleanPrompt.prefix(48))
        let styleStr = (style ?? "illustration").lowercased()
        let dims: (Int, Int) = switch (aspectRatio ?? "square").lowercased() {
        case "landscape": (768, 512)
        case "portrait": (512, 768)
        default: (640, 640)
        }

        // Tier 1: Apple On-Device ImagePlayground (100% private on-device on macOS 15.4+ with Apple Intelligence)
        if let applePNG = await tryAppleImageCreator(prompt: cleanPrompt, style: styleStr) {
            return finalizeGeneratedImage(
                data: applePNG, title: cleanTitle, caption: "",
                sourceLabel: "Apple On-Device · Private", width: 640, height: 640
            )
        }

        // Tier 2: Google Gemini Free Image Generation (if user configured a free Gemini API key)
        if allowWeb, let gKey = geminiAPIKey?.trimmingCharacters(in: .whitespacesAndNewlines), !gKey.isEmpty {
            if let gemData = await tryGeminiImageGeneration(prompt: "\(cleanPrompt), \(styleStr) style", apiKey: gKey) {
                return finalizeGeneratedImage(
                    data: gemData, title: cleanTitle, caption: "",
                    sourceLabel: "Gemini AI Art", width: dims.0, height: dims.1
                )
            }
        }

        // Tier 3: Free Public AI Illustration (Pollinations.ai — zero API key, 1 image / 45s per network)
        if allowWeb {
            if let pollData = await tryPollinationsImage(prompt: "\(cleanPrompt), \(styleStr) style, detailed, vibrant colors", width: dims.0, height: dims.1) {
                return finalizeGeneratedImage(
                    data: pollData, title: cleanTitle, caption: "",
                    sourceLabel: "AI Art · Free Online", width: dims.0, height: dims.1
                )
            }
        }

        // Tier 4: Graceful guidance -> model streams a crisp colorful ```svg drawing directly in chat (instant, 100% offline!)
        let reason = allowWeb
            ? "Free online AI image generation is temporarily rate-limited or busy"
            : "Air-gapped Offline mode is enabled (and Apple On-Device Image Playground is not turned on)"
        return (
            false,
            nil,
            "\(reason). Output a clean, colorful, self-contained ```svg fenced block right in your reply (with viewBox=\"0 0 640 480\", <defs> gradients, background, and 15-30 layered shapes) so LambDa immediately renders the picture right inside chat! Do NOT output Python code.",
            "Switching to inline vector drawing"
        )
    }

    @MainActor
    private static func finalizeGeneratedImage(
        data: Data,
        title: String,
        caption: String,
        sourceLabel: String,
        width: Int,
        height: Int
    ) -> (ok: Bool, record: GeneratedImageRecord?, output: String, summary: String) {
        guard let nsImg = NSImage(data: data), nsImg.size.width > 0, nsImg.size.height > 0 else {
            return (false, nil, "Received unreadable image bytes. Call `draw_picture` to draw it as vector art instead.", "Invalid image")
        }
        let id = UUID()
        let b64 = data.base64EncodedString()
        let filename = AttachmentDiskStore.saveBase64Image(b64, id: id)
        let record = GeneratedImageRecord(
            id: id,
            title: title,
            caption: caption,
            sourceLabel: sourceLabel,
            imageFilename: filename,
            imageBase64: filename == nil ? b64 : nil,
            svgSource: nil,
            width: Int(nsImg.size.width),
            height: Int(nsImg.size.height)
        )
        GeneratedImageCache.shared.store(nsImg, for: record)
        AppLogger.shared.info("visual", "Generated image '\(title)' via \(sourceLabel) (\(Int(nsImg.size.width))x\(Int(nsImg.size.height)))")
        return (
            true,
            record,
            "Successfully generated and displayed '\(title)' directly inside the chat bubble via \(sourceLabel). Do NOT write Python or SVG code — just reply with a friendly short note about the picture!",
            "Created \"\(title.prefix(38))\""
        )
    }

    private static func tryAppleImageCreator(prompt: String, style: String) async -> Data? {
        #if canImport(ImagePlayground)
        guard #available(macOS 15.4, *) else { return nil }
        do {
            let creator = try await ImageCreator()
            let chosenStyle: ImagePlaygroundStyle
            switch style {
            case "sketch": chosenStyle = .sketch
            case "cartoon", "animation": chosenStyle = .animation
            default: chosenStyle = .illustration
            }
            let effectiveStyle = creator.availableStyles.contains(chosenStyle)
                ? chosenStyle
                : (creator.availableStyles.first ?? .illustration)
            for try await created in creator.images(for: [.text(prompt)], style: effectiveStyle, limit: 1) {
                let rep = NSBitmapImageRep(cgImage: created.cgImage)
                if let png = rep.representation(using: .png, properties: [:]) {
                    return png
                }
            }
        } catch {
            AppLogger.shared.info("visual", "Apple ImageCreator unavailable: \(error.localizedDescription)")
        }
        #endif
        return nil
    }

    private static func tryGeminiImageGeneration(prompt: String, apiKey: String) async -> Data? {
        let models = ["gemini-2.5-flash-image", "gemini-2.0-flash-exp-image-generation"]
        let conf = URLSessionConfiguration.ephemeral
        let session = URLSession(configuration: conf)
        defer { session.invalidateAndCancel() }

        for model in models {
            var comps = URLComponents(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent")!
            comps.queryItems = [URLQueryItem(name: "key", value: apiKey)]
            guard let url = comps.url else { continue }
            var req = URLRequest(url: url, timeoutInterval: 35)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: Any] = [
                "contents": [["parts": [["text": prompt]]]],
                "generationConfig": ["responseModalities": ["IMAGE", "TEXT"]]
            ]
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
            guard let (data, resp) = try? await session.data(for: req),
                  let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let candidates = obj["candidates"] as? [[String: Any]] else { continue }
            for cand in candidates {
                guard let content = cand["content"] as? [String: Any],
                      let parts = content["parts"] as? [[String: Any]] else { continue }
                for part in parts {
                    if let inline = part["inlineData"] as? [String: Any],
                       let mime = inline["mimeType"] as? String, mime.hasPrefix("image/"),
                       let b64 = inline["data"] as? String,
                       let imgData = Data(base64Encoded: b64) {
                        return imgData
                    }
                }
            }
        }
        return nil
    }

    private static func tryPollinationsImage(prompt: String, width: Int, height: Int) async -> Data? {
        let encoded = prompt.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "colorful+illustration"
        let seed = Int.random(in: 1...999_999)
        guard let url = URL(string: "https://image.pollinations.ai/prompt/\(encoded)?width=\(width)&height=\(height)&nologo=true&seed=\(seed)") else {
            return nil
        }
        let conf = URLSessionConfiguration.ephemeral
        let session = URLSession(configuration: conf)
        defer { session.invalidateAndCancel() }
        var req = URLRequest(url: url, timeoutInterval: 28)
        req.setValue("LambDa/\(AppUpdater.currentVersion)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            return nil
        }
        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        guard contentType.hasPrefix("image/"), data.count > 1024 else {
            return nil
        }
        return data
    }
}

// MARK: - Inline Generated / Drawn Image Card (With Copy, Save PNG, Zoom & View SVG)

struct GeneratedImageCard: View {
    let record: GeneratedImageRecord
    @State private var showFullSize = false
    @State private var showSVGCode = false
    @State private var copied = false

    private var nsImage: NSImage? {
        GeneratedImageCache.shared.image(for: record)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "paintbrush.pointed.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(record.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                Text(record.sourceLabel)
                    .font(.system(size: 10, weight: .medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(CodexTheme.subtleHover, in: Capsule())
                    .foregroundStyle(.secondary)
                Spacer()
                if record.svgSource != nil {
                    Button {
                        showSVGCode.toggle()
                    } label: {
                        Label(showSVGCode ? "Picture" : "SVG", systemImage: showSVGCode ? "photo" : "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
                if nsImage != nil {
                    Button {
                        copyImage()
                    } label: {
                        Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(copied ? Color.primary : Color.secondary)

                    Button {
                        saveImagePanel()
                    } label: {
                        Label("Save", systemImage: "square.and.arrow.down")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)

                    Button {
                        showFullSize = true
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("View full size")
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(CodexTheme.subtleHover)

            Divider().opacity(0.6)

            if showSVGCode, let svg = record.svgSource {
                ScrollView(.horizontal, showsIndicators: true) {
                    Text(verbatim: svg)
                        .font(.system(size: 11.5, design: .monospaced))
                        .padding(11)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 260)
            } else if let img = nsImage {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 540, maxHeight: 440)
                    .frame(maxWidth: .infinity)
                    .padding(10)
                    .background(Color.black.opacity(0.03))
                    .onTapGesture { showFullSize = true }
            } else {
                Text("Image unavailable on disk.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(14)
            }

            if !record.caption.isEmpty && record.caption.lowercased() != record.title.lowercased() {
                Divider().opacity(0.4)
                Text(record.caption)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
            }
        }
        .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(CodexTheme.border, lineWidth: 1))
        .sheet(isPresented: $showFullSize) {
            if let img = nsImage {
                VStack(spacing: 12) {
                    HStack {
                        Text(record.title).font(.headline)
                        Spacer()
                        Button("Save Image…") { saveImagePanel() }.buttonStyle(.bordered)
                        Button("Done") { showFullSize = false }.buttonStyle(.borderedProminent).keyboardShortcut(.cancelAction)
                    }
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: 820, maxHeight: 680)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .padding(20)
                .frame(minWidth: 520, minHeight: 460)
            }
        }
    }

    private func copyImage() {
        guard let img = nsImage else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([img])
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
    }

    private func saveImagePanel() {
        guard let b64 = record.resolvedImageBase64, let data = Data(base64Encoded: b64) else { return }
        let isJPEG = data.prefix(2) == Data([0xFF, 0xD8])
        let ext = isJPEG ? "jpg" : "png"
        let safe = record.title.replacingOccurrences(of: "[^A-Za-z0-9 _-]", with: "", options: .regularExpression).prefix(40)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(safe.isEmpty ? "LambDa-Drawing" : String(safe)).\(ext)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? data.write(to: url, options: .atomic)
    }
}

// MARK: - Cached Retina SVG -> NSImage Renderer (Zero Idle WKWebViews in Chat Transcript!)

final class SVGRasterCache: @unchecked Sendable {
    static let shared = SVGRasterCache()
    private let cache = NSCache<NSString, NSImage>()
    private let pngCache = NSCache<NSString, NSData>()

    private init() {
        cache.countLimit = 64
        pngCache.countLimit = 64
    }

    func image(for svg: String) -> NSImage? {
        cache.object(forKey: svg as NSString)
    }

    func pngData(for svg: String) -> Data? {
        pngCache.object(forKey: svg as NSString) as Data?
    }

    func store(image: NSImage, pngData: Data, for svg: String) {
        cache.setObject(image, forKey: svg as NSString)
        pngCache.setObject(pngData as NSData, forKey: svg as NSString)
    }
}

struct RenderedSVGImageView: View {
    let svg: String
    let maxHeight: CGFloat
    var onTap: (() -> Void)? = nil
    @State private var rendered: NSImage? = nil

    var body: some View {
        Group {
            if let img = rendered ?? SVGRasterCache.shared.image(for: svg) {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 580, maxHeight: maxHeight)
                    .frame(maxWidth: .infinity)
                    .padding(10)
                    .contentShape(Rectangle())
                    .onTapGesture { onTap?() }
            } else {
                HStack(spacing: 8) {
                    CalmSpinner(size: 13)
                    Text("Rendering artwork…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: min(maxHeight, 160))
            }
        }
        .task(id: svg) {
            if let hit = SVGRasterCache.shared.image(for: svg) {
                rendered = hit
                return
            }
            let dims = VisualTools.parseSVGDimensions(svg)
            if let res = await VisualTools.renderSVGToPNG(svg, width: dims.width, height: dims.height),
               let img = NSImage(data: res.pngData) {
                SVGRasterCache.shared.store(image: img, pngData: res.pngData, for: svg)
                rendered = img
            }
        }
    }
}

// MARK: - Inline SVG Auto-Renderer (Renders Any ```svg Block as a Crisp Retina Picture Right in Chat!)

struct InlineSVGPreviewCard: View {
    let svgCode: String
    let filename: String?
    @State private var showCode = false
    @State private var showFullSize = false
    @State private var copied = false

    private var sanitized: String { VisualTools.sanitizeSVG(svgCode) }
    private var aspectHeight: CGFloat {
        let dims = VisualTools.parseSVGDimensions(sanitized)
        let ratio = CGFloat(dims.height) / max(1, CGFloat(dims.width))
        return min(400, max(200, 540 * ratio))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "paintbrush.pointed.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(filename ?? "Vector Illustration")
                    .font(.system(size: 12, weight: .semibold))
                Text("Local · Offline")
                    .font(.system(size: 10, weight: .medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(CodexTheme.subtleHover, in: Capsule())
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    showCode.toggle()
                } label: {
                    Label(showCode ? "Picture" : "SVG", systemImage: showCode ? "photo" : "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)

                Button {
                    Task {
                        let img: NSImage?
                        if let cached = SVGRasterCache.shared.image(for: sanitized) {
                            img = cached
                        } else if let png = await VisualTools.renderSVGToPNG(sanitized) {
                            img = NSImage(data: png.pngData)
                        } else {
                            img = nil
                        }
                        if let img {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.writeObjects([img])
                        } else {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(svgCode, forType: .string)
                        }
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(copied ? Color.primary : Color.secondary)

                Button {
                    Task {
                        let pngData: Data?
                        if let cached = SVGRasterCache.shared.pngData(for: sanitized) {
                            pngData = cached
                        } else {
                            pngData = await VisualTools.renderSVGToPNG(sanitized)?.pngData
                        }
                        if let pngData {
                            let panel = NSSavePanel()
                            panel.nameFieldStringValue = "LambDa-Illustration.png"
                            if panel.runModal() == .OK, let url = panel.url {
                                try? pngData.write(to: url, options: .atomic)
                            }
                        }
                    }
                } label: {
                    Label("Save PNG", systemImage: "square.and.arrow.down")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)

                Button {
                    showFullSize = true
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("View full size")
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(CodexTheme.subtleHover)

            Divider().opacity(0.6)

            if showCode {
                ScrollView(.horizontal, showsIndicators: true) {
                    Text(verbatim: svgCode)
                        .font(.system(size: 12, design: .monospaced))
                        .padding(11)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 260)
            } else {
                RenderedSVGImageView(svg: sanitized, maxHeight: aspectHeight, onTap: { showFullSize = true })
                    .background(Color.black.opacity(0.03))
            }
        }
        .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(CodexTheme.border, lineWidth: 1))
        .sheet(isPresented: $showFullSize) {
            VStack(spacing: 12) {
                HStack {
                    Text(filename ?? "Vector Illustration").font(.headline)
                    Spacer()
                    Button("Done") { showFullSize = false }.buttonStyle(.borderedProminent).keyboardShortcut(.cancelAction)
                }
                RenderedSVGImageView(svg: sanitized, maxHeight: 640)
            }
            .padding(20)
            .frame(minWidth: 540, minHeight: 460)
        }
    }
}

// MARK: - Native SwiftUI Charts Renderer (```chart JSON -> Bar / Line / Area / Pie Charts)

struct InlineChartPoint: Identifiable, Sendable {
    var id: Int
    var label: String
    var value: Double
    var series: String
}

struct InlineChartSpec: Sendable {
    var kind: String // bar, horizontal_bar, line, area, pie
    var title: String
    var xLabel: String
    var yLabel: String
    var points: [InlineChartPoint]

    static func parse(_ json: String) -> InlineChartSpec? {
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawData = obj["data"] as? [[String: Any]], !rawData.isEmpty else { return nil }
        let kind = ((obj["type"] as? String) ?? "bar").lowercased()
        let title = (obj["title"] as? String) ?? "Chart"
        let xLabel = (obj["xLabel"] as? String) ?? ""
        let yLabel = (obj["yLabel"] as? String) ?? ""
        var pts: [InlineChartPoint] = []
        for (idx, row) in rawData.enumerated() {
            let label = (row["label"] as? String) ?? (row["x"] as? String) ?? (row["name"] as? String) ?? "#\(idx + 1)"
            let val: Double?
            if let d = row["value"] as? Double { val = d }
            else if let i = row["value"] as? Int { val = Double(i) }
            else if let d = row["y"] as? Double { val = d }
            else if let i = row["y"] as? Int { val = Double(i) }
            else if let s = row["value"] as? String { val = Double(s) }
            else { val = nil }
            guard let v = val, v.isFinite else { continue }
            let series = (row["series"] as? String) ?? "Series"
            pts.append(InlineChartPoint(id: idx, label: label, value: v, series: series))
        }
        guard !pts.isEmpty else { return nil }
        return InlineChartSpec(kind: kind, title: title, xLabel: xLabel, yLabel: yLabel, points: pts)
    }
}

struct InlineChartCard: View {
    let rawJSON: String
    let spec: InlineChartSpec
    @State private var showJSON = false

    private let palette: [Color] = [.blue, .green, .orange, .purple, .pink, .cyan, .indigo, .mint]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: spec.kind == "pie" || spec.kind == "donut" ? "chart.pie.fill" : (spec.kind == "line" || spec.kind == "area" ? "chart.xyaxis.line" : "chart.bar.fill"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(spec.title)
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Button {
                    showJSON.toggle()
                } label: {
                    Label(showJSON ? "Chart" : "Data", systemImage: showJSON ? "chart.bar" : "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(CodexTheme.subtleHover)

            Divider().opacity(0.6)

            if showJSON {
                ScrollView(.horizontal, showsIndicators: true) {
                    Text(verbatim: rawJSON)
                        .font(.system(size: 12, design: .monospaced))
                        .padding(11)
                        .textSelection(.enabled)
                }
            } else {
                chartBody
                    .frame(height: 230)
                    .padding(14)
            }
        }
        .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(CodexTheme.border, lineWidth: 1))
    }

    @ViewBuilder
    private var chartBody: some View {
        switch spec.kind {
        case "pie", "donut":
            Chart(spec.points) { pt in
                SectorMark(
                    angle: .value("Value", max(0, pt.value)),
                    innerRadius: .ratio(spec.kind == "donut" ? 0.52 : 0.0),
                    angularInset: 1.5
                )
                .foregroundStyle(by: .value("Category", pt.label))
                .cornerRadius(4)
            }
            .chartLegend(position: .trailing, alignment: .center)

        case "line":
            Chart(spec.points) { pt in
                LineMark(x: .value(spec.xLabel.isEmpty ? "X" : spec.xLabel, pt.label), y: .value(spec.yLabel.isEmpty ? "Y" : spec.yLabel, pt.value))
                    .foregroundStyle(by: .value("Series", pt.series))
                    .interpolationMethod(.catmullRom)
                PointMark(x: .value(spec.xLabel.isEmpty ? "X" : spec.xLabel, pt.label), y: .value(spec.yLabel.isEmpty ? "Y" : spec.yLabel, pt.value))
                    .foregroundStyle(by: .value("Series", pt.series))
            }
            .chartLegend(Set(spec.points.map(\.series)).count > 1 ? .visible : .hidden)

        case "area":
            Chart(spec.points) { pt in
                AreaMark(x: .value(spec.xLabel.isEmpty ? "X" : spec.xLabel, pt.label), y: .value(spec.yLabel.isEmpty ? "Y" : spec.yLabel, pt.value))
                    .foregroundStyle(Color.blue.opacity(0.24))
                    .interpolationMethod(.catmullRom)
                LineMark(x: .value(spec.xLabel.isEmpty ? "X" : spec.xLabel, pt.label), y: .value(spec.yLabel.isEmpty ? "Y" : spec.yLabel, pt.value))
                    .foregroundStyle(.blue)
                    .interpolationMethod(.catmullRom)
            }

        case "horizontal_bar":
            Chart(spec.points) { pt in
                BarMark(x: .value(spec.yLabel.isEmpty ? "Value" : spec.yLabel, pt.value), y: .value(spec.xLabel.isEmpty ? "Label" : spec.xLabel, pt.label))
                    .foregroundStyle(palette[pt.id % palette.count].gradient)
                    .cornerRadius(4)
                    .annotation(position: .trailing) {
                        Text(formatChartValue(pt.value)).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                    }
            }

        default: // bar
            Chart(spec.points) { pt in
                BarMark(x: .value(spec.xLabel.isEmpty ? "Label" : spec.xLabel, pt.label), y: .value(spec.yLabel.isEmpty ? "Value" : spec.yLabel, pt.value))
                    .foregroundStyle(palette[pt.id % palette.count].gradient)
                    .cornerRadius(5)
                    .annotation(position: .top) {
                        Text(formatChartValue(pt.value)).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                    }
            }
        }
    }

    private func formatChartValue(_ v: Double) -> String {
        v.rounded() == v ? String(Int(v)) : String(format: "%.1f", v)
    }
}

// MARK: - 100% Offline Native Mermaid Diagram Renderer (Flowcharts, Graphs, Sequence, State)

enum MermaidRenderer {
    struct Node: Sendable {
        var id: String
        var label: String
        var shape: String // rect, round, diamond, circle
    }
    struct Edge: Sendable {
        var from: String
        var to: String
        var label: String
        var dashed: Bool
    }
    struct SequenceMsg: Sendable {
        var from: String
        var to: String
        var text: String
        var dashed: Bool
    }

    /// Converts Mermaid flowchart/graph/sequence/state syntax into a clean, self-contained SVG diagram (100% offline!).
    static func renderToSVG(_ raw: String, darkMode: Bool) -> String? {
        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("%%") }
        guard let first = lines.first?.lowercased() else { return nil }

        if first.hasPrefix("sequencediagram") {
            return renderSequenceSVG(Array(lines.dropFirst()), darkMode: darkMode)
        }
        if first.hasPrefix("flowchart") || first.hasPrefix("graph") || first.hasPrefix("statediagram") {
            let horizontal = first.contains(" lr") || first.contains(" rl")
            return renderFlowSVG(Array(lines.dropFirst()), horizontal: horizontal, darkMode: darkMode)
        }
        return nil
    }

    private static func xmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func parseNodeToken(_ raw: String) -> Node {
        let t = raw.trimmingCharacters(in: .whitespaces)
        // Patterns: id["Label"], id(Label), id{Label}, id((Label)), or bare id
        let specs: [(open: String, close: String, shape: String)] = [
            ("((", "))", "circle"),
            ("([", "])", "round"),
            ("[", "]", "rect"),
            ("(", ")", "round"),
            ("{", "}", "diamond")
        ]
        for sp in specs {
            if let openR = t.range(of: sp.open), let closeR = t.range(of: sp.close, options: .backwards), openR.upperBound <= closeR.lowerBound {
                let id = String(t[..<openR.lowerBound]).trimmingCharacters(in: .whitespaces)
                var label = String(t[openR.upperBound..<closeR.lowerBound]).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                if label.isEmpty { label = id }
                return Node(id: id.isEmpty ? label : id, label: label, shape: sp.shape)
            }
        }
        let cleanID = t.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
        return Node(id: cleanID, label: cleanID, shape: "rect")
    }

    /// Splits chained Mermaid lines (e.g. `A[Browser] --> B[TLS] -->|OK| C[Done]`) respecting brackets & quotes.
    private static func splitFlowChain(_ line: String) -> [(nodeRaw: String, edgeLabel: String?, dashed: Bool)] {
        let chars = Array(line)
        let n = chars.count
        var result: [(String, String?, Bool)] = []
        var cur = ""
        var i = 0
        var bracketDepth = 0
        var inQuotes = false

        func matchString(_ s: String, at pos: Int) -> Bool {
            let arr = Array(s)
            guard pos + arr.count <= n else { return false }
            for k in 0..<arr.count {
                if chars[pos + k] != arr[k] { return false }
            }
            return true
        }

        while i < n {
            let ch = chars[i]
            if ch == "\"" {
                inQuotes.toggle()
                cur.append(ch); i += 1; continue
            }
            if !inQuotes {
                if ch == "[" || ch == "(" || ch == "{" {
                    bracketDepth += 1
                    cur.append(ch); i += 1; continue
                }
                if (ch == "]" || ch == ")" || ch == "}") && bracketDepth > 0 {
                    bracketDepth -= 1
                    cur.append(ch); i += 1; continue
                }
            }

            if !inQuotes && bracketDepth == 0 {
                // Check -.-> , ==> , --> (with optional |label|)
                var opLen = 0
                var dashed = false
                if matchString("-.->", at: i) { opLen = 4; dashed = true }
                else if matchString("==>", at: i) { opLen = 3 }
                else if matchString("-->", at: i) { opLen = 3 }
                else if matchString("-- ", at: i) {
                    // Look ahead for " -->"
                    var j = i + 3
                    var lbl = ""
                    var found = false
                    while j < n {
                        if matchString("-->", at: j) {
                            found = true; break
                        }
                        lbl.append(chars[j]); j += 1
                    }
                    if found {
                        result.append((cur.trimmingCharacters(in: .whitespaces), lbl.trimmingCharacters(in: .whitespaces), false))
                        cur = ""
                        i = j + 3
                        continue
                    }
                }

                if opLen > 0 {
                    var j = i + opLen
                    while j < n && chars[j] == " " { j += 1 }
                    var lbl = ""
                    if j < n && chars[j] == "|" {
                        j += 1
                        while j < n && chars[j] != "|" {
                            lbl.append(chars[j]); j += 1
                        }
                        if j < n && chars[j] == "|" { j += 1 }
                    }
                    result.append((cur.trimmingCharacters(in: .whitespaces), lbl.trimmingCharacters(in: .whitespaces), dashed))
                    cur = ""
                    i = j
                    continue
                }
            }
            cur.append(ch)
            i += 1
        }
        let tail = cur.trimmingCharacters(in: .whitespaces)
        if !tail.isEmpty {
            result.append((tail, nil, false))
        }
        return result
    }

    private static func wrapLabel(_ text: String, maxCharsPerLine: Int = 22) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.count <= maxCharsPerLine { return [trimmed] }
        let words = trimmed.split(separator: " ").map(String.init)
        var line1 = ""
        var line2 = ""
        for w in words {
            if line1.isEmpty {
                line1 = w
            } else if line1.count + 1 + w.count <= maxCharsPerLine && line2.isEmpty {
                line1 += " " + w
            } else {
                line2 = line2.isEmpty ? w : (line2 + " " + w)
            }
        }
        if line2.isEmpty { return [String(line1.prefix(maxCharsPerLine + 4))] }
        return [line1, String(line2.prefix(maxCharsPerLine + 4))]
    }

    private static func renderFlowSVG(_ lines: [String], horizontal: Bool, darkMode: Bool) -> String? {
        var nodeMap: [String: Node] = [:]
        var nodeOrder: [String] = []
        var edges: [Edge] = []

        func register(_ n: Node) {
            guard !n.id.isEmpty else { return }
            if let existing = nodeMap[n.id] {
                if (existing.label == existing.id && n.label != n.id) || (existing.shape == "rect" && n.shape != "rect") {
                    nodeMap[n.id] = Node(id: n.id, label: n.label != n.id ? n.label : existing.label, shape: n.shape != "rect" ? n.shape : existing.shape)
                }
            } else {
                nodeMap[n.id] = n
                nodeOrder.append(n.id)
            }
        }

        for line in lines {
            let low = line.lowercased()
            if low.hasPrefix("subgraph") || low == "end" || low.hasPrefix("style ") || low.hasPrefix("classdef ") || low.hasPrefix("class ") {
                continue
            }
            let chain = splitFlowChain(line)
            if chain.count >= 2 {
                for idx in 0..<(chain.count - 1) {
                    let left = parseNodeToken(chain[idx].nodeRaw)
                    let right = parseNodeToken(chain[idx + 1].nodeRaw)
                    register(left)
                    register(right)
                    edges.append(Edge(from: left.id, to: right.id, label: chain[idx].edgeLabel ?? "", dashed: chain[idx].dashed))
                }
            } else if line.contains("[") || line.contains("(") || line.contains("{") {
                register(parseNodeToken(line))
            }
        }
        guard !nodeOrder.isEmpty else { return nil }

        // Assign clean BFS topological layers from roots (visit each node ONCE so cycles like A->B->C->A never explode height!)
        var inDegree: [String: Int] = Dictionary(uniqueKeysWithValues: nodeOrder.map { ($0, 0) })
        var outgoing: [String: [String]] = [:]
        for e in edges {
            inDegree[e.to, default: 0] += 1
            outgoing[e.from, default: []].append(e.to)
        }
        var layerOf: [String: Int] = [:]
        var queue = nodeOrder.filter { (inDegree[$0] ?? 0) == 0 }
        if queue.isEmpty { queue = [nodeOrder[0]] }
        for q in queue { layerOf[q] = 0 }
        var qi = 0
        while qi < queue.count {
            let cur = queue[qi]; qi += 1
            let curL = layerOf[cur] ?? 0
            for nxt in outgoing[cur] ?? [] {
                if layerOf[nxt] == nil {
                    layerOf[nxt] = curL + 1
                    queue.append(nxt)
                }
            }
        }
        for id in nodeOrder where layerOf[id] == nil {
            layerOf[id] = 0
        }

        let maxLayer = layerOf.values.max() ?? 0
        var layers: [[String]] = (0...maxLayer).map { l in nodeOrder.filter { (layerOf[$0] ?? 0) == l } }.filter { !$0.isEmpty }
        if layers.isEmpty { layers = [nodeOrder] }
        let effectiveMaxLayer = max(0, layers.count - 1)

        let longestWrappedLine = nodeOrder.compactMap { nodeMap[$0] }.flatMap { wrapLabel($0.label) }.map(\.count).max() ?? 10
        let hasTwoLineNode = nodeOrder.compactMap { nodeMap[$0] }.contains { wrapLabel($0.label).count > 1 }
        let nodeW = max(172, min(250, longestWrappedLine * 8 + 40))
        let nodeH = hasTwoLineNode ? 54 : 44
        let gapX = 64, gapY = 54, pad = 32
        var pos: [String: (cx: Int, cy: Int)] = [:]
        let totalW: Int
        let totalH: Int

        if horizontal {
            let maxColNodes = layers.map(\.count).max() ?? 1
            totalW = pad * 2 + (effectiveMaxLayer + 1) * nodeW + effectiveMaxLayer * gapX
            totalH = pad * 2 + maxColNodes * nodeH + max(0, maxColNodes - 1) * gapY
            for (li, ids) in layers.enumerated() {
                let x = pad + li * (nodeW + gapX) + nodeW / 2
                let colH = ids.count * nodeH + max(0, ids.count - 1) * gapY
                let startY = (totalH - colH) / 2
                for (ri, id) in ids.enumerated() {
                    pos[id] = (x, startY + ri * (nodeH + gapY) + nodeH / 2)
                }
            }
        } else {
            let maxRowNodes = layers.map(\.count).max() ?? 1
            totalW = max(360, pad * 2 + maxRowNodes * nodeW + max(0, maxRowNodes - 1) * gapX)
            totalH = pad * 2 + (effectiveMaxLayer + 1) * nodeH + effectiveMaxLayer * gapY
            for (li, ids) in layers.enumerated() {
                let y = pad + li * (nodeH + gapY) + nodeH / 2
                let rowW = ids.count * nodeW + max(0, ids.count - 1) * gapX
                let startX = (totalW - rowW) / 2
                for (ci, id) in ids.enumerated() {
                    pos[id] = (startX + ci * (nodeW + gapX) + nodeW / 2, y)
                }
            }
        }

        let bg = darkMode ? "#1b1c20" : "#fafafa"
        let nodeFill = darkMode ? "#262830" : "#ffffff"
        let nodeStroke = darkMode ? "#525866" : "#cbd5e1"
        let diamondFill = darkMode ? "#2c243b" : "#f5f3ff"
        let diamondStroke = darkMode ? "#8b5cf6" : "#7c3aed"
        let textCol = darkMode ? "#f3f4f6" : "#111827"
        let lineCol = darkMode ? "#94a3b8" : "#64748b"
        let badgeBg = darkMode ? "#1b1c20" : "#ffffff"

        var svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 \(totalW) \(totalH)">
        <defs><marker id="arr" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M 0 1 L 10 5 L 0 9 z" fill="\(lineCol)"/></marker></defs>
        <rect width="100%" height="100%" rx="10" fill="\(bg)"/>
        """

            for e in edges {
            guard let p1 = pos[e.from], let p2 = pos[e.to] else { continue }
            let isBackEdge = horizontal ? (p2.cx <= p1.cx) : (p2.cy <= p1.cy)
            let dashAttr = e.dashed ? " stroke-dasharray=\"5,4\"" : ""
            if isBackEdge && p1.cx == p2.cx && !horizontal {
                // Clean curved side-loop for vertical cycle back-edges (e.g. Server -> Browser)
                let sideX = p1.cx + nodeW / 2 + 38
                let x1 = p1.cx + nodeW / 2, y1 = p1.cy
                let x2 = p2.cx + nodeW / 2 + 2, y2 = p2.cy
                svg += "<path d=\"M \(x1) \(y1) C \(sideX) \(y1) \(sideX) \(y2) \(x2) \(y2)\" fill=\"none\" stroke=\"\(lineCol)\" stroke-width=\"1.6\" stroke-dasharray=\"4,3\" marker-end=\"url(#arr)\"/>"
                if !e.label.isEmpty {
                    let clean = xmlEscape(String(e.label.prefix(20)))
                    let midY = (y1 + y2) / 2
                    let bw = max(36, clean.count * 7 + 12)
                    svg += "<rect x=\"\(sideX - bw / 2)\" y=\"\(midY - 10)\" width=\"\(bw)\" height=\"20\" rx=\"5\" fill=\"\(badgeBg)\" stroke=\"\(nodeStroke)\" stroke-width=\"0.8\"/>"
                    svg += "<text x=\"\(sideX)\" y=\"\(midY + 4)\" text-anchor=\"middle\" font-family=\"-apple-system, sans-serif\" font-size=\"10.5\" fill=\"\(lineCol)\">\(clean)</text>"
                }
                continue
            }
            let x1: Int, y1: Int, x2: Int, y2: Int
            if horizontal {
                x1 = p1.cx + (p2.cx >= p1.cx ? nodeW / 2 : -nodeW / 2); y1 = p1.cy
                x2 = p2.cx + (p2.cx >= p1.cx ? -nodeW / 2 - 2 : nodeW / 2 + 2); y2 = p2.cy
            } else {
                x1 = p1.cx; y1 = p1.cy + (p2.cy >= p1.cy ? nodeH / 2 : -nodeH / 2)
                x2 = p2.cx; y2 = p2.cy + (p2.cy >= p1.cy ? -nodeH / 2 - 2 : nodeH / 2 + 2)
            }
            let midX = (x1 + x2) / 2, midY = (y1 + y2) / 2
            svg += "<path d=\"M \(x1) \(y1) Q \(horizontal ? midX : x1) \(horizontal ? y1 : midY) \(x2) \(y2)\" fill=\"none\" stroke=\"\(lineCol)\" stroke-width=\"1.8\"\(dashAttr) marker-end=\"url(#arr)\"/>"
            if !e.label.isEmpty {
                let clean = xmlEscape(String(e.label.prefix(24)))
                let bw = max(36, clean.count * 7 + 14)
                svg += "<rect x=\"\(midX - bw / 2)\" y=\"\(midY - 10)\" width=\"\(bw)\" height=\"20\" rx=\"5\" fill=\"\(badgeBg)\" stroke=\"\(nodeStroke)\" stroke-width=\"0.8\"/>"
                svg += "<text x=\"\(midX)\" y=\"\(midY + 4)\" text-anchor=\"middle\" font-family=\"-apple-system, sans-serif\" font-size=\"11\" fill=\"\(lineCol)\">\(clean)</text>"
            }
        }

        for id in nodeOrder {
            guard let n = nodeMap[id], let p = pos[id] else { continue }
            let x = p.cx - nodeW / 2, y = p.cy - nodeH / 2
            let wrapped = wrapLabel(n.label)
            if n.shape == "diamond" {
                let dw = nodeW / 2 + 22
                let dh = nodeH / 2 + 8
                svg += "<polygon points=\"\(p.cx),\(p.cy - dh) \(p.cx + dw),\(p.cy) \(p.cx),\(p.cy + dh) \(p.cx - dw),\(p.cy)\" fill=\"\(diamondFill)\" stroke=\"\(diamondStroke)\" stroke-width=\"1.6\"/>"
            } else if n.shape == "circle" {
                svg += "<rect x=\"\(x)\" y=\"\(y)\" width=\"\(nodeW)\" height=\"\(nodeH)\" rx=\"\(nodeH / 2)\" fill=\"\(nodeFill)\" stroke=\"\(nodeStroke)\" stroke-width=\"1.5\"/>"
            } else {
                let rx = n.shape == "round" ? 18 : 8
                svg += "<rect x=\"\(x)\" y=\"\(y)\" width=\"\(nodeW)\" height=\"\(nodeH)\" rx=\"\(rx)\" fill=\"\(nodeFill)\" stroke=\"\(nodeStroke)\" stroke-width=\"1.5\"/>"
            }
            if wrapped.count == 1 {
                svg += "<text x=\"\(p.cx)\" y=\"\(p.cy + 4)\" text-anchor=\"middle\" font-family=\"-apple-system, sans-serif\" font-size=\"12.5\" font-weight=\"500\" fill=\"\(textCol)\">\(xmlEscape(wrapped[0]))</text>"
            } else {
                svg += "<text x=\"\(p.cx)\" y=\"\(p.cy - 4)\" text-anchor=\"middle\" font-family=\"-apple-system, sans-serif\" font-size=\"12\" font-weight=\"500\" fill=\"\(textCol)\">\(xmlEscape(wrapped[0]))</text>"
                svg += "<text x=\"\(p.cx)\" y=\"\(p.cy + 12)\" text-anchor=\"middle\" font-family=\"-apple-system, sans-serif\" font-size=\"12\" font-weight=\"500\" fill=\"\(textCol)\">\(xmlEscape(wrapped[1]))</text>"
            }
        }
        svg += "</svg>"
        return svg
    }

    private static func renderSequenceSVG(_ lines: [String], darkMode: Bool) -> String? {
        var actors: [String] = []
        var msgs: [SequenceMsg] = []
        func addActor(_ name: String) {
            let c = name.trimmingCharacters(in: .whitespaces)
            if !c.isEmpty && !actors.contains(c) { actors.append(c) }
        }
        let msgRx = try? NSRegularExpression(pattern: #"^([^->:]+?)\s*(-->>|->>|-->|->)\s*([^:]+?)\s*:\s*(.*)$"#)
        for line in lines {
            if line.lowercased().hasPrefix("participant ") || line.lowercased().hasPrefix("actor ") {
                let rest = line.split(separator: " ", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
                addActor(rest)
            } else if let msgRx, let m = msgRx.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                      let r1 = Range(m.range(at: 1), in: line), let r2 = Range(m.range(at: 2), in: line),
                      let r3 = Range(m.range(at: 3), in: line), let r4 = Range(m.range(at: 4), in: line) {
                let from = String(line[r1]).trimmingCharacters(in: .whitespaces)
                let op = String(line[r2])
                let to = String(line[r3]).trimmingCharacters(in: .whitespaces)
                let txt = String(line[r4]).trimmingCharacters(in: .whitespaces)
                addActor(from); addActor(to)
                msgs.append(SequenceMsg(from: from, to: to, text: txt, dashed: op.hasPrefix("--")))
            }
        }
        guard !actors.isEmpty else { return nil }
        let colW = 160, pad = 26, topH = 44, rowH = 44
        let totalW = pad * 2 + actors.count * colW
        let totalH = topH + 34 + max(1, msgs.count) * rowH + 24
        let bg = darkMode ? "#1b1c20" : "#fafafa"
        let boxFill = darkMode ? "#262830" : "#ffffff"
        let stroke = darkMode ? "#525866" : "#cbd5e1"
        let textCol = darkMode ? "#f3f4f6" : "#111827"
        let lineCol = darkMode ? "#94a3b8" : "#64748b"

        var svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 \(totalW) \(totalH)">
        <defs><marker id="sarr" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M 0 1 L 10 5 L 0 9 z" fill="\(lineCol)"/></marker></defs>
        <rect width="100%" height="100%" rx="10" fill="\(bg)"/>
        """
        var xOf: [String: Int] = [:]
        for (i, a) in actors.enumerated() {
            let cx = pad + i * colW + colW / 2
            xOf[a] = cx
            svg += "<line x1=\"\(cx)\" y1=\"\(topH + 14)\" x2=\"\(cx)\" y2=\"\(totalH - 16)\" stroke=\"\(stroke)\" stroke-width=\"1.2\" stroke-dasharray=\"4,4\"/>"
            svg += "<rect x=\"\(cx - 60)\" y=\"14\" width=\"120\" height=\"32\" rx=\"7\" fill=\"\(boxFill)\" stroke=\"\(stroke)\" stroke-width=\"1.4\"/>"
            svg += "<text x=\"\(cx)\" y=\"34\" text-anchor=\"middle\" font-family=\"-apple-system, sans-serif\" font-size=\"12\" font-weight=\"600\" fill=\"\(textCol)\">\(xmlEscape(String(a.prefix(16))))</text>"
        }
        for (i, m) in msgs.enumerated() {
            guard let x1 = xOf[m.from], let x2 = xOf[m.to] else { continue }
            let y = topH + 38 + i * rowH
            let dash = m.dashed ? " stroke-dasharray=\"5,4\"" : ""
            if x1 == x2 {
                svg += "<path d=\"M \(x1) \(y) H \(x1 + 42) V \(y + 18) H \(x1 + 4)\" fill=\"none\" stroke=\"\(lineCol)\" stroke-width=\"1.6\"\(dash) marker-end=\"url(#sarr)\"/>"
                svg += "<text x=\"\(x1 + 48)\" y=\"\(y + 12)\" font-family=\"-apple-system, sans-serif\" font-size=\"11\" fill=\"\(textCol)\">\(xmlEscape(String(m.text.prefix(28))))</text>"
            } else {
                let adjX2 = x2 > x1 ? x2 - 4 : x2 + 4
                svg += "<line x1=\"\(x1)\" y1=\"\(y)\" x2=\"\(adjX2)\" y2=\"\(y)\" stroke=\"\(lineCol)\" stroke-width=\"1.6\"\(dash) marker-end=\"url(#sarr)\"/>"
                svg += "<text x=\"\((x1 + x2) / 2)\" y=\"\(y - 7)\" text-anchor=\"middle\" font-family=\"-apple-system, sans-serif\" font-size=\"11.5\" fill=\"\(textCol)\">\(xmlEscape(String(m.text.prefix(34))))</text>"
            }
        }
        svg += "</svg>"
        return svg
    }
}

struct InlineMermaidDiagramCard: View {
    let mermaidCode: String
    @Environment(\.colorScheme) private var colorScheme
    @State private var showCode = false
    @State private var showFullSize = false
    @State private var copied = false

    private var svg: String? {
        MermaidRenderer.renderToSVG(mermaidCode, darkMode: colorScheme == .dark)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text("Diagram")
                    .font(.system(size: 11.5, weight: .semibold))
                Spacer()
                if svg != nil {
                    Button {
                        showCode.toggle()
                    } label: {
                        Label(showCode ? "Diagram" : "Code", systemImage: showCode ? "point.3.connected.trianglepath.dotted" : "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)

                    Button {
                        Task {
                            if let s = svg, let png = await VisualTools.renderSVGToPNG(s) {
                                let panel = NSSavePanel()
                                panel.nameFieldStringValue = "LambDa-Diagram.png"
                                if panel.runModal() == .OK, let url = panel.url {
                                    try? png.pngData.write(to: url, options: .atomic)
                                }
                            }
                        }
                    } label: {
                        Label("Save PNG", systemImage: "square.and.arrow.down")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)

                    Button {
                        showFullSize = true
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("View full size")
                }
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(mermaidCode, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(copied ? Color.primary : Color.secondary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(CodexTheme.subtleHover)

            Divider().opacity(0.6)

            if showCode || svg == nil {
                ScrollView(.horizontal, showsIndicators: true) {
                    Text(verbatim: mermaidCode)
                        .font(.system(size: 12, design: .monospaced))
                        .padding(11)
                        .textSelection(.enabled)
                }
            } else if let s = svg {
                let dims = VisualTools.parseSVGDimensions(s)
                let h = min(460, max(180, CGFloat(dims.height) + 20))
                RenderedSVGImageView(svg: s, maxHeight: h, onTap: { showFullSize = true })
            }
        }
        .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(CodexTheme.border, lineWidth: 1))
        .sheet(isPresented: $showFullSize) {
            if let s = svg {
                VStack(spacing: 12) {
                    HStack {
                        Text("Diagram").font(.headline)
                        Spacer()
                        Button("Done") { showFullSize = false }.buttonStyle(.borderedProminent).keyboardShortcut(.cancelAction)
                    }
                    RenderedSVGImageView(svg: s, maxHeight: 680)
                }
                .padding(20)
                .frame(minWidth: 520, minHeight: 460)
            }
        }
    }
}

// MARK: - Inline Interactive HTML Widget Preview Card

struct InlineHTMLWidgetCard: View {
    let htmlCode: String
    let filename: String?
    var onOpenInOutput: ((String, String?, String) -> Void)? = nil
    @State private var showPreview: Bool
    @State private var copied = false

    init(htmlCode: String, filename: String?, onOpenInOutput: ((String, String?, String) -> Void)? = nil) {
        self.htmlCode = htmlCode
        self.filename = filename
        self.onOpenInOutput = onOpenInOutput
        let lower = htmlCode.lowercased()
        let looksVisual = lower.contains("<canvas") || lower.contains("<svg") || (lower.contains("<style") && lower.contains("<button"))
        _showPreview = State(initialValue: looksVisual)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: showPreview ? "sparkles.rectangle.stack" : "chevron.left.forwardslash.chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(filename ?? (showPreview ? "Interactive Preview" : "html"))
                    .font(.system(size: 11.5, weight: .semibold, design: showPreview ? .default : .monospaced))
                Spacer()
                Button {
                    showPreview.toggle()
                } label: {
                    Label(showPreview ? "Code" : "Live Preview", systemImage: showPreview ? "chevron.left.forwardslash.chevron.right" : "play.rectangle")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.blue)

                if let onOpenInOutput {
                    Button {
                        onOpenInOutput("html", filename, htmlCode)
                    } label: {
                        Label("Inspect", systemImage: "sidebar.right")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(htmlCode, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(copied ? Color.primary : Color.secondary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(CodexTheme.subtleHover)

            Divider().opacity(0.6)

            if showPreview {
                OfflineHTMLPreview(html: htmlCode)
                    .frame(height: 300)
                    .frame(maxWidth: .infinity)
            } else {
                ScrollView(.horizontal, showsIndicators: true) {
                    Text(SyntaxHighlighter.highlight(htmlCode, language: "html"))
                        .font(.system(size: 12.5, design: .monospaced))
                        .padding(11)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 280)
            }
        }
        .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(CodexTheme.border, lineWidth: 1))
    }
}

// MARK: - GitHub-Style Alert Callouts, Math Formulas, Checklists & Collapsible Details

enum CalloutKind: String, Hashable, Sendable {
    case note = "NOTE"
    case tip = "TIP"
    case important = "IMPORTANT"
    case warning = "WARNING"
    case caution = "CAUTION"

    var title: String { rawValue.capitalized }
    var icon: String {
        switch self {
        case .note: return "info.circle.fill"
        case .tip: return "lightbulb.fill"
        case .important: return "exclamationmark.bubble.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .caution: return "octagon.fill"
        }
    }
    var color: Color {
        switch self {
        case .note: return .blue
        case .tip: return .green
        case .important: return .purple
        case .warning: return .orange
        case .caution: return .red
        }
    }
}

struct CalloutCard: View {
    let kind: CalloutKind
    let text: String
    var onOpenURL: ((URL) -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Rectangle()
                .fill(kind.color)
                .frame(width: 3.5)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: kind.icon)
                        .font(.system(size: 12))
                        .foregroundStyle(kind.color)
                    Text(kind.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(kind.color)
                }
                let attr = MarkdownAttributedBuilder.buildProse(from: MarkdownParser.parse(text))
                SelectableRichTextView(
                    attributedText: attr,
                    signature: ("callout:\(kind.rawValue):\(text)").hashValue,
                    wrapsLines: true,
                    onOpenLink: onOpenURL
                )
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(kind.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(kind.color.opacity(0.24), lineWidth: 1))
        .fixedSize(horizontal: false, vertical: true)
    }
}

enum MathFormatter {
    private static let replacements: [(String, String)] = [
        ("\\times", "×"), ("\\cdot", "·"), ("\\pm", "±"), ("\\mp", "∓"), ("\\div", "÷"),
        ("\\leq", "≤"), ("\\le", "≤"), ("\\geq", "≥"), ("\\ge", "≥"), ("\\neq", "≠"), ("\\ne", "≠"),
        ("\\approx", "≈"), ("\\equiv", "≡"), ("\\sim", "∼"), ("\\propto", "∝"),
        ("\\infty", "∞"), ("\\sum", "∑"), ("\\prod", "∏"), ("\\int", "∫"), ("\\partial", "∂"), ("\\nabla", "∇"),
        ("\\rightarrow", "→"), ("\\to", "→"), ("\\leftarrow", "←"), ("\\leftrightarrow", "↔"), ("\\Rightarrow", "⇒"), ("\\iff", "⇔"),
        ("\\in", "∈"), ("\\notin", "∉"), ("\\subset", "⊂"), ("\\subseteq", "⊆"), ("\\cup", "∪"), ("\\cap", "∩"),
        ("\\forall", "∀"), ("\\exists", "∃"), ("\\emptyset", "∅"), ("\\therefore", "∴"),
        ("\\alpha", "α"), ("\\beta", "β"), ("\\gamma", "γ"), ("\\delta", "δ"), ("\\epsilon", "ε"),
        ("\\theta", "θ"), ("\\lambda", "λ"), ("\\mu", "μ"), ("\\pi", "π"), ("\\sigma", "σ"), ("\\tau", "τ"),
        ("\\phi", "φ"), ("\\omega", "ω"), ("\\Delta", "Δ"), ("\\Sigma", "Σ"), ("\\Omega", "Ω"), ("\\Lambda", "Λ"),
        ("\\left", ""), ("\\right", ""), ("\\,", " "), ("\\;", " "), ("\\quad", "  ")
    ]
    private static let superMap: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
        "+": "⁺", "-": "⁻", "=": "⁼", "(": "⁽", ")": "⁾", "n": "ⁿ", "i": "ⁱ"
    ]
    private static let subMap: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄", "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
        "+": "₊", "-": "₋", "=": "₌", "(": "₍", ")": "₎", "i": "ᵢ", "n": "ₙ", "x": "ₓ"
    ]

    static func pretty(_ latex: String) -> String {
        var s = latex.trimmingCharacters(in: .whitespacesAndNewlines)
        // \frac{a}{b} -> (a) / (b) or a/b
        if let fracRx = try? NSRegularExpression(pattern: #"\\frac\{([^{}]+)\}\{([^{}]+)\}"#) {
            for _ in 0..<4 {
                let ns = s as NSString
                guard let m = fracRx.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { break }
                let num = ns.substring(with: m.range(at: 1))
                let den = ns.substring(with: m.range(at: 2))
                let rep = (num.count <= 3 && den.count <= 3) ? "\(num)/\(den)" : "(\(num)) / (\(den))"
                s = ns.replacingCharacters(in: m.range, with: rep)
            }
        }
        // \sqrt{x} -> √(x)
        if let sqrtRx = try? NSRegularExpression(pattern: #"\\sqrt\{([^{}]+)\}"#) {
            let ns = s as NSString
            s = sqrtRx.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: ns.length), withTemplate: "√($1)")
        }
        // \text{...} or \mathrm{...} -> ...
        if let textRx = try? NSRegularExpression(pattern: #"\\(?:text|mathrm|mathbf)\{([^{}]+)\}"#) {
            let ns = s as NSString
            s = textRx.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: ns.length), withTemplate: "$1")
        }
        for (k, v) in replacements {
            s = s.replacingOccurrences(of: k, with: v)
        }
        // Superscripts ^{...} or ^x
        if let supRx = try? NSRegularExpression(pattern: #"\^(?:\{([^{}]+)\}|([0-9ni]))"#) {
            let ns = s as NSString
            let matches = supRx.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed()
            for m in matches {
                let grp = m.range(at: 1).location != NSNotFound ? ns.substring(with: m.range(at: 1)) : ns.substring(with: m.range(at: 2))
                if grp.allSatisfy({ superMap[$0] != nil }) {
                    let mapped = String(grp.compactMap { superMap[$0] })
                    s = (s as NSString).replacingCharacters(in: m.range, with: mapped)
                }
            }
        }
        // Subscripts _{...} or _x
        if let subRx = try? NSRegularExpression(pattern: #"_(?:\{([^{}]+)\}|([0-9inx]))"#) {
            let ns = s as NSString
            let matches = subRx.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed()
            for m in matches {
                let grp = m.range(at: 1).location != NSNotFound ? ns.substring(with: m.range(at: 1)) : ns.substring(with: m.range(at: 2))
                if grp.allSatisfy({ subMap[$0] != nil }) {
                    let mapped = String(grp.compactMap { subMap[$0] })
                    s = (s as NSString).replacingCharacters(in: m.range, with: mapped)
                }
            }
        }
        return s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }
    /// Renders display math with native baseline-offset superscripts/subscripts so digits never suffer Unicode fallback kerning gaps.
    static func prettyAttributed(_ latex: String, baseSize: CGFloat = 16) -> AttributedString {
        var s = latex.trimmingCharacters(in: .whitespacesAndNewlines)
        if let fracRx = try? NSRegularExpression(pattern: #"\\frac\{([^{}]+)\}\{([^{}]+)\}"#) {
            for _ in 0..<4 {
                let ns = s as NSString
                guard let m = fracRx.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { break }
                let num = ns.substring(with: m.range(at: 1))
                let den = ns.substring(with: m.range(at: 2))
                let rep = (num.count <= 3 && den.count <= 3) ? "\(num)/\(den)" : "(\(num)) / (\(den))"
                s = ns.replacingCharacters(in: m.range, with: rep)
            }
        }
        if let sqrtRx = try? NSRegularExpression(pattern: #"\\sqrt\{([^{}]+)\}"#) {
            let ns = s as NSString
            s = sqrtRx.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: ns.length), withTemplate: "√($1)")
        }
        if let textRx = try? NSRegularExpression(pattern: #"\\(?:text|mathrm|mathbf)\{([^{}]+)\}"#) {
            let ns = s as NSString
            s = textRx.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: ns.length), withTemplate: "$1")
        }
        for (k, v) in replacements {
            s = s.replacingOccurrences(of: k, with: v)
        }
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)

        let baseFont = Font.system(size: baseSize, weight: .medium, design: .serif)
        let scriptFont = Font.system(size: max(10, baseSize * 0.68), weight: .medium, design: .serif)

        var out = AttributedString()
        let chars = Array(s)
        var i = 0
        var plainBuf = ""

        func flushPlain() {
            guard !plainBuf.isEmpty else { return }
            var piece = AttributedString(plainBuf)
            piece.font = baseFont
            out.append(piece)
            plainBuf = ""
        }

        while i < chars.count {
            let ch = chars[i]
            if (ch == "^" || ch == "_") && i + 1 < chars.count {
                let isSup = (ch == "^")
                var content = ""
                var nextIdx = i + 1
                if chars[nextIdx] == "{" {
                    nextIdx += 1
                    var depth = 1
                    while nextIdx < chars.count && depth > 0 {
                        if chars[nextIdx] == "{" { depth += 1 }
                        else if chars[nextIdx] == "}" { depth -= 1; if depth == 0 { nextIdx += 1; break } }
                        content.append(chars[nextIdx])
                        nextIdx += 1
                    }
                } else {
                    content.append(chars[nextIdx])
                    nextIdx += 1
                }
                if !content.isEmpty {
                    flushPlain()
                    var script = AttributedString(content)
                    script.font = scriptFont
                    script.baselineOffset = isSup ? (baseSize * 0.34) : -(baseSize * 0.22)
                    out.append(script)
                    i = nextIdx
                    continue
                }
            }
            plainBuf.append(ch)
            i += 1
        }
        flushPlain()
        return out
    }
}

struct MathEquationCard: View {
    let latex: String
    @State private var copied = false

    var body: some View {
        HStack(spacing: 10) {
            Spacer(minLength: 4)
            Text(MathFormatter.prettyAttributed(latex, baseSize: 16))
                .textSelection(.enabled)
                .multilineTextAlignment(.center)
            Spacer(minLength: 4)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(latex, forType: .string)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.caption2)
                    .foregroundStyle(copied ? .primary : .tertiary)
            }
            .buttonStyle(.plain)
            .help("Copy LaTeX formula")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(CodexTheme.border, lineWidth: 1))
    }
}

struct ChecklistItem: Hashable, Sendable {
    var checked: Bool
    var text: String
}

struct ChecklistBlockView: View {
    let items: [ChecklistItem]
    var onOpenURL: ((URL) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: item.checked ? "checkmark.square.fill" : "square")
                        .font(.system(size: 14))
                        .foregroundStyle(item.checked ? Color.green : Color.secondary)
                        .padding(.top, 2)
                    let attr = MarkdownAttributedBuilder.buildProse(from: [.paragraph(text: item.text, index: 0)])
                    SelectableRichTextView(
                        attributedText: attr,
                        signature: ("chk:\(item.checked):\(item.text)").hashValue,
                        wrapsLines: true,
                        onOpenLink: onOpenURL
                    )
                    .opacity(item.checked ? 0.85 : 1.0)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

struct CollapsibleDetailsCard: View {
    let summary: String
    let bodyMarkdown: String
    var onOpenURL: ((URL) -> Void)? = nil
    var onOpenCodeInOutput: ((String, String?, String) -> Void)? = nil
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.14)) { expanded.toggle() }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(summary)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                Divider().opacity(0.6)
                MarkdownView(text: bodyMarkdown, onOpenURL: onOpenURL, onOpenCodeInOutput: onOpenCodeInOutput)
                    .padding(11)
            }
        }
        .background(CodexTheme.cardBg, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(CodexTheme.border, lineWidth: 1))
    }
}
