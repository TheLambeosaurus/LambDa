import SwiftUI
import UIKit
import WebKit
import Charts
#if canImport(ImagePlayground)
import ImagePlayground
#endif

// MARK: - 1. iOS Cached Retina SVG -> UIImage Renderer (Zero Idle WKWebViews in Chat!)

final class IOSSVGRasterCache: @unchecked Sendable {
    static let shared = IOSSVGRasterCache()
    private let cache = NSCache<NSString, UIImage>()

    private init() { cache.countLimit = 48 }

    func image(for svg: String) -> UIImage? {
        cache.object(forKey: svg as NSString)
    }

    func store(_ img: UIImage, for svg: String) {
        cache.setObject(img, forKey: svg as NSString)
    }
}

enum IOSSVGRenderer {
    @MainActor
    static func renderToImage(_ rawSVG: String) async -> UIImage? {
        let clean = SharedVisualCore.sanitizeSVG(rawSVG)
        if let hit = IOSSVGRasterCache.shared.image(for: clean) { return hit }
        let dims = SharedVisualCore.parseSVGDimensions(clean)
        let w = CGFloat(max(240, min(720, dims.width)))
        let h = CGFloat(max(180, min(720, dims.height)))

        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        cfg.defaultWebpagePreferences.allowsContentJavaScript = false
        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: w, height: h), configuration: cfg)
        wv.isOpaque = false
        wv.backgroundColor = .clear

        let html = """
        <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1.0"><style>
        html,body{margin:0;padding:0;width:100%;height:100%;display:flex;align-items:center;justify-content:center;background:transparent;overflow:hidden;}
        svg{width:100%;height:100%;max-width:100%;max-height:100%;display:block;}
        </style></head><body>\(clean)</body></html>
        """

        final class Loader: NSObject, WKNavigationDelegate {
            var done: (() -> Void)?
            func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { let d = done; done = nil; d?() }
            func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { let d = done; done = nil; d?() }
        }
        let loader = Loader()
        wv.navigationDelegate = loader
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            var resumed = false
            loader.done = { guard !resumed else { return }; resumed = true; cont.resume() }
            wv.loadHTMLString(html, baseURL: nil)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                if !resumed { resumed = true; loader.done = nil; cont.resume() }
            }
        }
        try? await Task.sleep(for: .milliseconds(80))
        let snap = WKSnapshotConfiguration()
        snap.rect = CGRect(x: 0, y: 0, width: w, height: h)
        let img: UIImage? = await withCheckedContinuation { cont in
            wv.takeSnapshot(with: snap) { image, _ in cont.resume(returning: image) }
        }
        if let img {
            IOSSVGRasterCache.shared.store(img, for: clean)
        }
        return img
    }
}

// MARK: - 2. iOS Inline AI Image Generator (Apple ImagePlayground -> Gemini -> Pollinations -> Offline SVG)

enum IOSImageGenerator {
    static func generate(
        prompt: String,
        geminiAPIKey: String?,
        allowWeb: Bool
    ) async -> (imageData: Data, sourceLabel: String, title: String)? {
        let cleanPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPrompt.isEmpty else { return nil }
        let title = String(cleanPrompt.prefix(46))

        // Tier 1: Apple On-Device ImagePlayground (iOS 18.4+, 100% private)
        if let applePNG = await tryAppleImageCreator(prompt: cleanPrompt) {
            return (applePNG, "Apple On-Device · Private", title)
        }

        // Tier 2: Google Gemini Native Image Generation (if user configured free Gemini key)
        if allowWeb, let key = geminiAPIKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
            if let gemData = await tryGeminiImage(prompt: cleanPrompt, apiKey: key) {
                return (gemData, "Gemini AI Art", title)
            }
        }

        // Tier 3: Free Pollinations AI Art (zero API key)
        if allowWeb {
            if let pollData = await tryPollinations(prompt: cleanPrompt) {
                return (pollData, "AI Art · Free Online", title)
            }
        }

        return nil
    }

    private static func tryAppleImageCreator(prompt: String) async -> Data? {
        #if canImport(ImagePlayground)
        guard #available(iOS 18.4, *) else { return nil }
        do {
            let creator = try await ImageCreator()
            let style = creator.availableStyles.contains(.illustration) ? ImagePlaygroundStyle.illustration : (creator.availableStyles.first ?? .illustration)
            for try await created in creator.images(for: [.text(prompt)], style: style, limit: 1) {
                let ui = UIImage(cgImage: created.cgImage)
                return ui.jpegData(compressionQuality: 0.88)
            }
        } catch {
            return nil
        }
        #endif
        return nil
    }

    private static func tryGeminiImage(prompt: String, apiKey: String) async -> Data? {
        let models = ["gemini-2.5-flash-image", "gemini-2.0-flash-exp-image-generation"]
        for model in models {
            var comps = URLComponents(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent")!
            comps.queryItems = [URLQueryItem(name: "key", value: apiKey)]
            guard let url = comps.url else { continue }
            var req = URLRequest(url: url, timeoutInterval: 35)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: Any] = [
                "contents": [["parts": [["text": "\(prompt), colorful detailed illustration style"]]]],
                "generationConfig": ["responseModalities": ["IMAGE", "TEXT"]]
            ]
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let cands = obj["candidates"] as? [[String: Any]] else { continue }
            for cand in cands {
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

    private static func tryPollinations(prompt: String) async -> Data? {
        let styled = "\(prompt), vibrant illustration, detailed"
        let encoded = styled.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "illustration"
        let seed = Int.random(in: 1...999_999)
        guard let url = URL(string: "https://image.pollinations.ai/prompt/\(encoded)?width=640&height=640&nologo=true&seed=\(seed)") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 28)
        req.setValue("LambDa-iOS/5.0", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased().hasPrefix("image/"),
              data.count > 1024 else { return nil }
        return data
    }
}

// MARK: - 3. iOS Inline Visual Cards (Generated Picture, SVG Drawing, Mermaid Diagram, SwiftUI Charts)

struct IOSGeneratedImageCard: View {
    let base64: String
    let title: String
    let sourceLabel: String
    @State private var savedFlash = false
    @State private var showZoom = false

    private var uiImage: UIImage? {
        guard let data = Data(base64Encoded: base64) else { return nil }
        return UIImage(data: data)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "paintbrush.pointed.fill").font(.caption).foregroundStyle(.teal)
                Text(title).font(.caption.weight(.semibold)).lineLimit(1)
                Text(sourceLabel)
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.07), in: Capsule())
                    .foregroundStyle(.secondary)
                Spacer()
                if let uiImage {
                    Button {
                        UIImageWriteToSavedPhotosAlbum(uiImage, nil, nil, nil)
                        savedFlash = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { savedFlash = false }
                    } label: {
                        Image(systemName: savedFlash ? "checkmark.circle.fill" : "square.and.arrow.down")
                            .font(.subheadline)
                            .foregroundStyle(savedFlash ? .green : .teal)
                    }
                    ShareLink(item: Image(uiImage: uiImage), preview: SharePreview(title, image: Image(uiImage: uiImage))) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.05))

            if let uiImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 360)
                    .onTapGesture { showZoom = true }
            }
        }
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.1), lineWidth: 1))
        .sheet(isPresented: $showZoom) {
            if let uiImage {
                NavigationStack {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFit()
                        .padding()
                        .navigationTitle(title)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showZoom = false }
                            }
                        }
                }
            }
        }
    }
}

struct IOSRenderedSVGView: View {
    let svg: String
    let title: String
    let badge: String
    @State private var image: UIImage? = nil
    @State private var showCode = false
    @State private var showZoom = false
    let rawSource: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: badge == "Diagram" ? "point.3.connected.trianglepath.dotted" : "paintbrush.pointed.fill")
                    .font(.caption)
                    .foregroundStyle(.teal)
                Text(title).font(.caption.weight(.semibold)).lineLimit(1)
                Spacer()
                Button(showCode ? "View" : "Code") { showCode.toggle() }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.teal)
                if let image {
                    ShareLink(item: Image(uiImage: image), preview: SharePreview(title, image: Image(uiImage: image))) {
                        Image(systemName: "square.and.arrow.up").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.05))

            if showCode {
                ScrollView(.horizontal) {
                    Text(verbatim: rawSource)
                        .font(.caption.monospaced())
                        .padding(10)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 220)
            } else if let img = image ?? IOSSVGRasterCache.shared.image(for: SharedVisualCore.sanitizeSVG(svg)) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 340)
                    .padding(8)
                    .onTapGesture { showZoom = true }
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Rendering…").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 110)
            }
        }
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.1), lineWidth: 1))
        .task(id: svg) {
            if let hit = IOSSVGRasterCache.shared.image(for: SharedVisualCore.sanitizeSVG(svg)) {
                image = hit
                return
            }
            image = await IOSSVGRenderer.renderToImage(svg)
        }
        .sheet(isPresented: $showZoom) {
            if let img = image {
                NavigationStack {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFit()
                        .padding()
                        .navigationTitle(title)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("Done") { showZoom = false } }
                        }
                }
            }
        }
    }
}

struct IOSInlineChartCard: View {
    let spec: SharedChartSpec
    let rawJSON: String
    @State private var showJSON = false
    private let palette: [Color] = [.teal, .blue, .orange, .purple, .green, .pink, .indigo]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: spec.kind == "pie" || spec.kind == "donut" ? "chart.pie.fill" : "chart.bar.fill")
                    .font(.caption)
                    .foregroundStyle(.teal)
                Text(spec.title).font(.caption.weight(.semibold)).lineLimit(1)
                Spacer()
                Button(showJSON ? "Chart" : "Data") { showJSON.toggle() }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.teal)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.05))

            if showJSON {
                ScrollView(.horizontal) {
                    Text(verbatim: rawJSON).font(.caption.monospaced()).padding(10)
                }
            } else {
                chartView
                    .frame(height: 220)
                    .padding(12)
            }
        }
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.1), lineWidth: 1))
    }

    @ViewBuilder
    private var chartView: some View {
        switch spec.kind {
        case "pie", "donut":
            Chart(spec.points) { pt in
                SectorMark(angle: .value("Value", max(0, pt.value)), innerRadius: .ratio(spec.kind == "donut" ? 0.5 : 0.0), angularInset: 1.5)
                    .foregroundStyle(by: .value("Label", pt.label))
                    .cornerRadius(4)
            }
            .chartLegend(position: .bottom)
        case "line":
            Chart(spec.points) { pt in
                LineMark(x: .value("X", pt.label), y: .value("Y", pt.value)).foregroundStyle(.teal).interpolationMethod(.catmullRom)
                PointMark(x: .value("X", pt.label), y: .value("Y", pt.value)).foregroundStyle(.teal)
            }
        case "area":
            Chart(spec.points) { pt in
                AreaMark(x: .value("X", pt.label), y: .value("Y", pt.value)).foregroundStyle(Color.teal.opacity(0.24)).interpolationMethod(.catmullRom)
                LineMark(x: .value("X", pt.label), y: .value("Y", pt.value)).foregroundStyle(.teal).interpolationMethod(.catmullRom)
            }
        case "horizontal_bar":
            Chart(spec.points) { pt in
                BarMark(x: .value("Value", pt.value), y: .value("Label", pt.label))
                    .foregroundStyle(palette[pt.id % palette.count].gradient)
                    .cornerRadius(4)
            }
        default:
            Chart(spec.points) { pt in
                BarMark(x: .value("Label", pt.label), y: .value("Value", pt.value))
                    .foregroundStyle(palette[pt.id % palette.count].gradient)
                    .cornerRadius(5)
            }
        }
    }
}
