import Foundation
import Network
import PDFKit
import SwiftUI

// MARK: - 1. Zero-Setup Bonjour Home Mac Ollama Auto-Discovery (Wife taps 1 button, zero IP typing!)

struct DiscoveredMacHost: Identifiable, Hashable, Sendable {
    var id: String { "\(name):\(port)" }
    var name: String
    var hostName: String
    var port: Int
    var baseURL: String { "http://\(hostName):\(port)" }
}

@MainActor
final class IOSBonjourMacFinder: NSObject, ObservableObject, NetServiceBrowserDelegate, NetServiceDelegate {
    @Published var discoveredMacs: [DiscoveredMacHost] = []
    @Published var isSearching = false

    private var lambdaBrowser: NetServiceBrowser?
    private var ollamaBrowser: NetServiceBrowser?
    private var resolvingServices: [NetService] = []

    func startSearching() {
        stopSearching()
        discoveredMacs = []
        isSearching = true

        let b1 = NetServiceBrowser()
        b1.delegate = self
        b1.searchForServices(ofType: "_lambda-ollama._tcp.", inDomain: "local.")
        lambdaBrowser = b1

        let b2 = NetServiceBrowser()
        b2.delegate = self
        b2.searchForServices(ofType: "_ollama._tcp.", inDomain: "local.")
        ollamaBrowser = b2
    }

    func stopSearching() {
        lambdaBrowser?.stop()
        ollamaBrowser?.stop()
        lambdaBrowser = nil
        ollamaBrowser = nil
        for s in resolvingServices { s.stop() }
        resolvingServices.removeAll()
        isSearching = false
    }

    nonisolated func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        Task { @MainActor in
            service.delegate = self
            self.resolvingServices.append(service)
            service.resolve(withTimeout: 5.0)
        }
    }

    nonisolated func netServiceDidResolveAddress(_ sender: NetService) {
        let name = sender.name
        let host = (sender.hostName ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let port = sender.port > 0 ? sender.port : 11434
        Task { @MainActor in
            guard !host.isEmpty else { return }
            let item = DiscoveredMacHost(name: name, hostName: host, port: port)
            if !self.discoveredMacs.contains(where: { $0.baseURL == item.baseURL }) {
                self.discoveredMacs.append(item)
            }
        }
    }
}

// MARK: - 2. iOS Local Document Importer (Long PDFs, CSVs, Text -> Offline BM25 RAG)

enum IOSDocumentImporter {
    static func importDocument(from url: URL) -> IndexedDocument? {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        let ext = url.pathExtension.lowercased()

        if ext == "pdf" {
            guard let pdf = PDFDocument(url: url), pdf.pageCount > 0 else { return nil }
            var pages: [(page: Int?, text: String)] = []
            var total = 0
            for idx in 0..<min(pdf.pageCount, 300) {
                if let txt = pdf.page(at: idx)?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !txt.isEmpty {
                    pages.append((page: idx + 1, text: txt))
                    total += txt.count
                }
            }
            guard !pages.isEmpty else { return nil }
            return IndexedDocument(
                name: name,
                pageCount: pdf.pageCount,
                totalChars: total,
                chunks: DocumentRAG.chunkPages(pages, sourceName: name)
            )
        }

        if let data = try? Data(contentsOf: url),
           data.count <= 15_000_000,
           let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return DocumentRAG.indexPlainText(text, sourceName: name)
        }
        return nil
    }
}

// MARK: - 3. iOS ↔ Mac Private Sync Bundle Import/Export + Auto-Sync Security-Scoped Bookmark (iCloud Drive!)

enum IOSSyncBridge {
    private static let bookmarkKey = "com.trentonrobison.lambda.ios.syncBookmark"

    static var hasSavedSyncBookmark: Bool {
        UserDefaults.standard.data(forKey: bookmarkKey) != nil
    }

    static func saveSyncBookmark(for url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        if let data = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: bookmarkKey)
        }
    }

    static func resolveSavedSyncURL() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale) else {
            return nil
        }
        if isStale { saveSyncBookmark(for: url) }
        return url
    }

    static func clearSyncBookmark() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
    }

    static func exportBundle(chats: [IOSChat], memories: [MemoryItem]) -> LambDaSyncBundle {
        let synced: [SyncedChatRecord] = chats.prefix(80).map { c in
            SyncedChatRecord(
                id: c.id,
                customTitle: c.customTitle,
                isPinned: c.isPinned,
                updatedAt: c.updatedAt,
                messages: c.messages.map { m in
                    SyncedMessageRecord(id: m.id, role: m.role, content: m.content, thinking: m.thinking, modelName: m.modelLabel, createdAt: m.createdAt)
                }
            )
        }
        return LambDaSyncBundle(deviceName: UIDevice.current.name, chats: synced, memories: memories, routines: [])
    }

    static func syncWithFileURL(
        _ url: URL,
        localChats: [IOSChat],
        localMemories: [MemoryItem]
    ) throws -> (chats: [IOSChat], memories: [MemoryItem], importedCount: Int) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let localBundle = exportBundle(chats: localChats, memories: localMemories)
        var remoteBundle: LambDaSyncBundle? = nil
        if let data = try? Data(contentsOf: url),
           let dec = try? JSONDecoder().decode(LambDaSyncBundle.self, from: data) {
            remoteBundle = dec
        }

        let mergedSyncChats = SyncMergeEngine.mergeChats(local: localBundle.chats, remote: remoteBundle?.chats ?? [])
        let mergedMemories = SyncMergeEngine.mergeMemories(local: localMemories, remote: remoteBundle?.memories ?? [])

        var localMap = Dictionary(uniqueKeysWithValues: localChats.map { ($0.id, $0) })
        var imported = 0
        for sc in mergedSyncChats {
            if var ex = localMap[sc.id] {
                let existingIDs = Set(ex.messages.map(\.id))
                let newMsgs = sc.messages.filter { !existingIDs.contains($0.id) }.map { sm in
                    IOSMessage(id: sm.id, role: sm.role, content: sm.content, thinking: sm.thinking, modelLabel: sm.modelName, createdAt: sm.createdAt)
                }
                if !newMsgs.isEmpty || sc.updatedAt > ex.updatedAt {
                    ex.messages.append(contentsOf: newMsgs)
                    ex.customTitle = sc.customTitle ?? ex.customTitle
                    ex.isPinned = sc.isPinned
                    ex.updatedAt = max(ex.updatedAt, sc.updatedAt)
                    localMap[sc.id] = ex
                    imported += 1
                }
            } else {
                let fresh = IOSChat(
                    id: sc.id,
                    messages: sc.messages.map { sm in
                        IOSMessage(id: sm.id, role: sm.role, content: sm.content, thinking: sm.thinking, modelLabel: sm.modelName, createdAt: sm.createdAt)
                    },
                    customTitle: sc.customTitle,
                    isPinned: sc.isPinned,
                    updatedAt: sc.updatedAt
                )
                localMap[sc.id] = fresh
                imported += 1
            }
        }

        let finalChats = localMap.values.sorted { $0.updatedAt > $1.updatedAt }
        let outBundle = exportBundle(chats: finalChats, memories: mergedMemories)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted]
        if let outData = try? enc.encode(outBundle) {
            try? outData.write(to: url, options: .atomic)
        }
        return (finalChats, mergedMemories, imported)
    }
}
