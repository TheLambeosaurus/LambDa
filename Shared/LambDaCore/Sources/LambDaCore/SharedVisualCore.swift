import Foundation

// MARK: - Shared Cross-Platform Visual Studio Core (macOS + iOS)
// Keeps SVG sanitization, Mermaid cyclic-safe diagram rendering, Chart JSON parsing, and Drawing intent detection 100% identical across Mac and iPhone!

public struct SharedChartPoint: Identifiable, Hashable, Sendable {
    public var id: Int
    public var label: String
    public var value: Double
    public var series: String

    public init(id: Int, label: String, value: Double, series: String) {
        self.id = id
        self.label = label
        self.value = value
        self.series = series
    }
}

public struct SharedChartSpec: Sendable {
    public var kind: String // bar, horizontal_bar, line, area, pie, donut
    public var title: String
    public var xLabel: String
    public var yLabel: String
    public var points: [SharedChartPoint]

    public static func parse(_ json: String) -> SharedChartSpec? {
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawData = obj["data"] as? [[String: Any]], !rawData.isEmpty else { return nil }
        let kind = ((obj["type"] as? String) ?? "bar").lowercased()
        let title = (obj["title"] as? String) ?? "Chart"
        let xLabel = (obj["xLabel"] as? String) ?? ""
        let yLabel = (obj["yLabel"] as? String) ?? ""
        var pts: [SharedChartPoint] = []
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
            pts.append(SharedChartPoint(id: idx, label: label, value: v, series: series))
        }
        guard !pts.isEmpty else { return nil }
        return SharedChartSpec(kind: kind, title: title, xLabel: xLabel, yLabel: yLabel, points: pts)
    }
}

public enum SharedVisualCore {
    public static func detectDrawingRequest(in prompt: String) -> String? {
        let lower = prompt.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !lower.isEmpty, lower.count < 260 else { return nil }
        let codeSignals = ["python", "turtle", "matplotlib", "swift code", "html code", "svg code", "script", "program", "algorithm", "function"]
        if codeSignals.contains(where: { lower.contains($0) }) { return nil }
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

    public static func sanitizeSVG(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("```") {
            let lines = s.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            if lines.count >= 2 {
                let inner = lines.dropFirst().dropLast(lines.last?.trimmingCharacters(in: .whitespaces).hasPrefix("```") == true ? 1 : 0)
                s = inner.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if let start = s.range(of: "<svg", options: .caseInsensitive),
           let end = s.range(of: "</svg>", options: [.caseInsensitive, .backwards]) {
            s = String(s[start.lowerBound..<end.upperBound])
        } else if !s.lowercased().contains("<svg") {
            s = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 640 480\">\(s)</svg>"
        }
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

    public static func parseSVGDimensions(_ svg: String) -> (width: Int, height: Int) {
        if let rx = try? NSRegularExpression(pattern: #"viewBox\s*=\s*["']\s*[\d.\-]+\s+[\d.\-]+\s+([\d.]+)\s+([\d.]+)\s*["']"#, options: .caseInsensitive),
           let m = rx.firstMatch(in: svg, range: NSRange(svg.startIndex..., in: svg)),
           let wr = Range(m.range(at: 1), in: svg), let hr = Range(m.range(at: 2), in: svg),
           let w = Double(svg[wr]), let h = Double(svg[hr]), w > 20, h > 20 {
            let scale = min(1.0, 680.0 / max(w, h))
            return (max(240, Int(w * scale)), max(180, Int(h * scale)))
        }
        return (640, 480)
    }

    // MARK: - 100% Offline Cyclic-Safe Mermaid -> SVG Renderer (Shared Mac + iPhone)

    private struct Node { var id: String; var label: String; var shape: String }
    private struct Edge { var from: String; var to: String; var label: String; var dashed: Bool }
    private struct SeqMsg { var from: String; var to: String; var text: String; var dashed: Bool }

    public static func renderMermaidToSVG(_ raw: String, darkMode: Bool) -> String? {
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
        let specs: [(open: String, close: String, shape: String)] = [
            ("((", "))", "circle"), ("([", "])", "round"), ("[", "]", "rect"), ("(", ")", "round"), ("{", "}", "diamond")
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

    private static func splitFlowChain(_ line: String) -> [(nodeRaw: String, edgeLabel: String?, dashed: Bool)] {
        let chars = Array(line), n = chars.count
        var result: [(String, String?, Bool)] = []
        var cur = "", i = 0, bracketDepth = 0, inQuotes = false
        func matchString(_ s: String, at pos: Int) -> Bool {
            let arr = Array(s)
            guard pos + arr.count <= n else { return false }
            for k in 0..<arr.count { if chars[pos + k] != arr[k] { return false } }
            return true
        }
        while i < n {
            let ch = chars[i]
            if ch == "\"" { inQuotes.toggle(); cur.append(ch); i += 1; continue }
            if !inQuotes {
                if ch == "[" || ch == "(" || ch == "{" { bracketDepth += 1; cur.append(ch); i += 1; continue }
                if (ch == "]" || ch == ")" || ch == "}") && bracketDepth > 0 { bracketDepth -= 1; cur.append(ch); i += 1; continue }
            }
            if !inQuotes && bracketDepth == 0 {
                var opLen = 0, dashed = false
                if matchString("-.->", at: i) { opLen = 4; dashed = true }
                else if matchString("==>", at: i) { opLen = 3 }
                else if matchString("-->", at: i) { opLen = 3 }
                else if matchString("-- ", at: i) {
                    var j = i + 3, lbl = "", found = false
                    while j < n {
                        if matchString("-->", at: j) { found = true; break }
                        lbl.append(chars[j]); j += 1
                    }
                    if found {
                        result.append((cur.trimmingCharacters(in: .whitespaces), lbl.trimmingCharacters(in: .whitespaces), false))
                        cur = ""; i = j + 3; continue
                    }
                }
                if opLen > 0 {
                    var j = i + opLen
                    while j < n && chars[j] == " " { j += 1 }
                    var lbl = ""
                    if j < n && chars[j] == "|" {
                        j += 1
                        while j < n && chars[j] != "|" { lbl.append(chars[j]); j += 1 }
                        if j < n && chars[j] == "|" { j += 1 }
                    }
                    result.append((cur.trimmingCharacters(in: .whitespaces), lbl.trimmingCharacters(in: .whitespaces), dashed))
                    cur = ""; i = j; continue
                }
            }
            cur.append(ch); i += 1
        }
        let tail = cur.trimmingCharacters(in: .whitespaces)
        if !tail.isEmpty { result.append((tail, nil, false)) }
        return result
    }

    private static func wrapLabel(_ text: String, maxCharsPerLine: Int = 22) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.count <= maxCharsPerLine { return [trimmed] }
        let words = trimmed.split(separator: " ").map(String.init)
        var l1 = "", l2 = ""
        for w in words {
            if l1.isEmpty { l1 = w }
            else if l1.count + 1 + w.count <= maxCharsPerLine && l2.isEmpty { l1 += " " + w }
            else { l2 = l2.isEmpty ? w : (l2 + " " + w) }
        }
        if l2.isEmpty { return [String(l1.prefix(maxCharsPerLine + 4))] }
        return [l1, String(l2.prefix(maxCharsPerLine + 4))]
    }

    private static func renderFlowSVG(_ lines: [String], horizontal: Bool, darkMode: Bool) -> String? {
        var nodeMap: [String: Node] = [:], nodeOrder: [String] = [], edges: [Edge] = []
        func register(_ n: Node) {
            guard !n.id.isEmpty else { return }
            if let ex = nodeMap[n.id] {
                if (ex.label == ex.id && n.label != n.id) || (ex.shape == "rect" && n.shape != "rect") {
                    nodeMap[n.id] = Node(id: n.id, label: n.label != n.id ? n.label : ex.label, shape: n.shape != "rect" ? n.shape : ex.shape)
                }
            } else {
                nodeMap[n.id] = n; nodeOrder.append(n.id)
            }
        }
        for line in lines {
            let low = line.lowercased()
            if low.hasPrefix("subgraph") || low == "end" || low.hasPrefix("style ") || low.hasPrefix("classdef ") || low.hasPrefix("class ") { continue }
            let chain = splitFlowChain(line)
            if chain.count >= 2 {
                for idx in 0..<(chain.count - 1) {
                    let l = parseNodeToken(chain[idx].nodeRaw), r = parseNodeToken(chain[idx + 1].nodeRaw)
                    register(l); register(r)
                    edges.append(Edge(from: l.id, to: r.id, label: chain[idx].edgeLabel ?? "", dashed: chain[idx].dashed))
                }
            } else if line.contains("[") || line.contains("(") || line.contains("{") {
                register(parseNodeToken(line))
            }
        }
        guard !nodeOrder.isEmpty else { return nil }

        var inDegree = Dictionary(uniqueKeysWithValues: nodeOrder.map { ($0, 0) })
        var outgoing: [String: [String]] = [:]
        for e in edges { inDegree[e.to, default: 0] += 1; outgoing[e.from, default: []].append(e.to) }
        var layerOf: [String: Int] = [:]
        var queue = nodeOrder.filter { (inDegree[$0] ?? 0) == 0 }
        if queue.isEmpty { queue = [nodeOrder[0]] }
        for q in queue { layerOf[q] = 0 }
        var qi = 0
        while qi < queue.count {
            let cur = queue[qi]; qi += 1
            let curL = layerOf[cur] ?? 0
            for nxt in outgoing[cur] ?? [] where layerOf[nxt] == nil {
                layerOf[nxt] = curL + 1; queue.append(nxt)
            }
        }
        for id in nodeOrder where layerOf[id] == nil { layerOf[id] = 0 }
        let maxL = layerOf.values.max() ?? 0
        var layers = (0...maxL).map { l in nodeOrder.filter { (layerOf[$0] ?? 0) == l } }.filter { !$0.isEmpty }
        if layers.isEmpty { layers = [nodeOrder] }
        let effMax = max(0, layers.count - 1)

        let longest = nodeOrder.compactMap { nodeMap[$0] }.flatMap { wrapLabel($0.label) }.map(\.count).max() ?? 10
        let twoLine = nodeOrder.compactMap { nodeMap[$0] }.contains { wrapLabel($0.label).count > 1 }
        let nodeW = max(172, min(250, longest * 8 + 40)), nodeH = twoLine ? 54 : 44
        let gapX = 64, gapY = 54, pad = 32
        var pos: [String: (cx: Int, cy: Int)] = [:]
        let totalW: Int, totalH: Int
        if horizontal {
            let maxCol = layers.map(\.count).max() ?? 1
            totalW = pad * 2 + (effMax + 1) * nodeW + effMax * gapX
            totalH = pad * 2 + maxCol * nodeH + max(0, maxCol - 1) * gapY
            for (li, ids) in layers.enumerated() {
                let x = pad + li * (nodeW + gapX) + nodeW / 2
                let colH = ids.count * nodeH + max(0, ids.count - 1) * gapY
                let sy = (totalH - colH) / 2
                for (ri, id) in ids.enumerated() { pos[id] = (x, sy + ri * (nodeH + gapY) + nodeH / 2) }
            }
        } else {
            let maxRow = layers.map(\.count).max() ?? 1
            totalW = max(360, pad * 2 + maxRow * nodeW + max(0, maxRow - 1) * gapX)
            totalH = pad * 2 + (effMax + 1) * nodeH + effMax * gapY
            for (li, ids) in layers.enumerated() {
                let y = pad + li * (nodeH + gapY) + nodeH / 2
                let rowW = ids.count * nodeW + max(0, ids.count - 1) * gapX
                let sx = (totalW - rowW) / 2
                for (ci, id) in ids.enumerated() { pos[id] = (sx + ci * (nodeW + gapX) + nodeW / 2, y) }
            }
        }

        let bg = darkMode ? "#1b1c20" : "#fafafa", nodeFill = darkMode ? "#262830" : "#ffffff"
        let nodeStroke = darkMode ? "#525866" : "#cbd5e1", diamondFill = darkMode ? "#2c243b" : "#f5f3ff"
        let diamondStroke = darkMode ? "#8b5cf6" : "#7c3aed", textCol = darkMode ? "#f3f4f6" : "#111827"
        let lineCol = darkMode ? "#94a3b8" : "#64748b", badgeBg = darkMode ? "#1b1c20" : "#ffffff"

        var svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 \(totalW) \(totalH)">
        <defs><marker id="arr" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M 0 1 L 10 5 L 0 9 z" fill="\(lineCol)"/></marker></defs>
        <rect width="100%" height="100%" rx="10" fill="\(bg)"/>
        """
        for e in edges {
            guard let p1 = pos[e.from], let p2 = pos[e.to] else { continue }
            let isBack = horizontal ? (p2.cx <= p1.cx) : (p2.cy <= p1.cy)
            let dashAttr = e.dashed ? " stroke-dasharray=\"5,4\"" : ""
            if isBack && p1.cx == p2.cx && !horizontal {
                let sideX = p1.cx + nodeW / 2 + 38
                svg += "<path d=\"M \(p1.cx + nodeW / 2) \(p1.cy) C \(sideX) \(p1.cy) \(sideX) \(p2.cy) \(p2.cx + nodeW / 2 + 2) \(p2.cy)\" fill=\"none\" stroke=\"\(lineCol)\" stroke-width=\"1.6\" stroke-dasharray=\"4,3\" marker-end=\"url(#arr)\"/>"
                if !e.label.isEmpty {
                    let clean = xmlEscape(String(e.label.prefix(20))), midY = (p1.cy + p2.cy) / 2, bw = max(36, clean.count * 7 + 12)
                    svg += "<rect x=\"\(sideX - bw / 2)\" y=\"\(midY - 10)\" width=\"\(bw)\" height=\"20\" rx=\"5\" fill=\"\(badgeBg)\" stroke=\"\(nodeStroke)\" stroke-width=\"0.8\"/>"
                    svg += "<text x=\"\(sideX)\" y=\"\(midY + 4)\" text-anchor=\"middle\" font-family=\"-apple-system, sans-serif\" font-size=\"10.5\" fill=\"\(lineCol)\">\(clean)</text>"
                }
                continue
            }
            let x1 = horizontal ? p1.cx + (p2.cx >= p1.cx ? nodeW / 2 : -nodeW / 2) : p1.cx
            let y1 = horizontal ? p1.cy : p1.cy + (p2.cy >= p1.cy ? nodeH / 2 : -nodeH / 2)
            let x2 = horizontal ? p2.cx + (p2.cx >= p1.cx ? -nodeW / 2 - 2 : nodeW / 2 + 2) : p2.cx
            let y2 = horizontal ? p2.cy : p2.cy + (p2.cy >= p1.cy ? -nodeH / 2 - 2 : nodeH / 2 + 2)
            let midX = (x1 + x2) / 2, midY = (y1 + y2) / 2
            svg += "<path d=\"M \(x1) \(y1) Q \(horizontal ? midX : x1) \(horizontal ? y1 : midY) \(x2) \(y2)\" fill=\"none\" stroke=\"\(lineCol)\" stroke-width=\"1.8\"\(dashAttr) marker-end=\"url(#arr)\"/>"
            if !e.label.isEmpty {
                let clean = xmlEscape(String(e.label.prefix(24))), bw = max(36, clean.count * 7 + 14)
                svg += "<rect x=\"\(midX - bw / 2)\" y=\"\(midY - 10)\" width=\"\(bw)\" height=\"20\" rx=\"5\" fill=\"\(badgeBg)\" stroke=\"\(nodeStroke)\" stroke-width=\"0.8\"/>"
                svg += "<text x=\"\(midX)\" y=\"\(midY + 4)\" text-anchor=\"middle\" font-family=\"-apple-system, sans-serif\" font-size=\"11\" fill=\"\(lineCol)\">\(clean)</text>"
            }
        }
        for id in nodeOrder {
            guard let n = nodeMap[id], let p = pos[id] else { continue }
            let x = p.cx - nodeW / 2, y = p.cy - nodeH / 2, wrapped = wrapLabel(n.label)
            if n.shape == "diamond" {
                let dw = nodeW / 2 + 22, dh = nodeH / 2 + 8
                svg += "<polygon points=\"\(p.cx),\(p.cy - dh) \(p.cx + dw),\(p.cy) \(p.cx),\(p.cy + dh) \(p.cx - dw),\(p.cy)\" fill=\"\(diamondFill)\" stroke=\"\(diamondStroke)\" stroke-width=\"1.6\"/>"
            } else {
                let rx = n.shape == "circle" ? nodeH / 2 : (n.shape == "round" ? 18 : 8)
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
        var actors: [String] = [], msgs: [SeqMsg] = []
        func addActor(_ name: String) {
            let c = name.trimmingCharacters(in: .whitespaces)
            if !c.isEmpty && !actors.contains(c) { actors.append(c) }
        }
        let msgRx = try? NSRegularExpression(pattern: #"^([^->:]+?)\s*(-->>|->>|-->|->)\s*([^:]+?)\s*:\s*(.*)$"#)
        for line in lines {
            if line.lowercased().hasPrefix("participant ") || line.lowercased().hasPrefix("actor ") {
                addActor(line.split(separator: " ", maxSplits: 1).dropFirst().first.map(String.init) ?? "")
            } else if let msgRx, let m = msgRx.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                      let r1 = Range(m.range(at: 1), in: line), let r2 = Range(m.range(at: 2), in: line),
                      let r3 = Range(m.range(at: 3), in: line), let r4 = Range(m.range(at: 4), in: line) {
                let f = String(line[r1]).trimmingCharacters(in: .whitespaces), op = String(line[r2])
                let t = String(line[r3]).trimmingCharacters(in: .whitespaces), txt = String(line[r4]).trimmingCharacters(in: .whitespaces)
                addActor(f); addActor(t); msgs.append(SeqMsg(from: f, to: t, text: txt, dashed: op.hasPrefix("--")))
            }
        }
        guard !actors.isEmpty else { return nil }
        let colW = 160, pad = 26, topH = 44, rowH = 44
        let totalW = pad * 2 + actors.count * colW, totalH = topH + 34 + max(1, msgs.count) * rowH + 24
        let bg = darkMode ? "#1b1c20" : "#fafafa", boxFill = darkMode ? "#262830" : "#ffffff"
        let stroke = darkMode ? "#525866" : "#cbd5e1", textCol = darkMode ? "#f3f4f6" : "#111827", lineCol = darkMode ? "#94a3b8" : "#64748b"

        var svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 \(totalW) \(totalH)">
        <defs><marker id="sarr" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M 0 1 L 10 5 L 0 9 z" fill="\(lineCol)"/></marker></defs>
        <rect width="100%" height="100%" rx="10" fill="\(bg)"/>
        """
        var xOf: [String: Int] = [:]
        for (i, a) in actors.enumerated() {
            let cx = pad + i * colW + colW / 2; xOf[a] = cx
            svg += "<line x1=\"\(cx)\" y1=\"\(topH + 14)\" x2=\"\(cx)\" y2=\"\(totalH - 16)\" stroke=\"\(stroke)\" stroke-width=\"1.2\" stroke-dasharray=\"4,4\"/>"
            svg += "<rect x=\"\(cx - 60)\" y=\"14\" width=\"120\" height=\"32\" rx=\"7\" fill=\"\(boxFill)\" stroke=\"\(stroke)\" stroke-width=\"1.4\"/>"
            svg += "<text x=\"\(cx)\" y=\"34\" text-anchor=\"middle\" font-family=\"-apple-system, sans-serif\" font-size=\"12\" font-weight=\"600\" fill=\"\(textCol)\">\(xmlEscape(String(a.prefix(16))))</text>"
        }
        for (i, m) in msgs.enumerated() {
            guard let x1 = xOf[m.from], let x2 = xOf[m.to] else { continue }
            let y = topH + 38 + i * rowH, dash = m.dashed ? " stroke-dasharray=\"5,4\"" : ""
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
