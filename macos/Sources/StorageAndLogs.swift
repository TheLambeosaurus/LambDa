import Foundation
import Security
import AppKit

// MARK: - In-Memory Image Cache (Prevents Repeated Disk Reads & JPEG Decodes on Main Thread)

final class AttachmentImageCache: @unchecked Sendable {
    static let shared = AttachmentImageCache()
    private let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 48
    }

    func image(for record: AttachmentRecord) -> NSImage? {
        let key = (record.imageFilename ?? record.id.uuidString) as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }
        guard let b64 = record.resolvedImageBase64,
              let data = Data(base64Encoded: b64),
              let img = NSImage(data: data) else {
            return nil
        }
        cache.setObject(img, forKey: key)
        return img
    }
}

// MARK: - Rotating Redacted Local Diagnostic Logger

final class AppLogger: @unchecked Sendable {
    static let shared = AppLogger()

    private let queue = DispatchQueue(label: "com.trentonrobison.lambda.logger", qos: .utility)
    private let maxBytes = 512 * 1024

    private var logURL: URL { dataFolder.appending(path: "lambda.log") }
    private var rotatedLogURL: URL { dataFolder.appending(path: "lambda.log.old") }

    private init() {}

    func info(_ category: String, _ message: String) {
        write(level: "INFO", category: category, message: message)
    }

    func warn(_ category: String, _ message: String) {
        write(level: "WARN", category: category, message: message)
    }

    func error(_ category: String, _ message: String) {
        write(level: "ERROR", category: category, message: message)
    }

    private func write(level: String, category: String, message: String) {
        let scrubbed = LogRedactor.scrub(message)
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        let ts = ISO8601DateFormatter().string(from: Date())
        let line = "[\(ts)] [\(level)] [\(category)] \(scrubbed)\n"
        queue.async { [logURL, rotatedLogURL, maxBytes] in
            let fm = FileManager.default
            try? fm.createDirectory(at: dataFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            if let attrs = try? fm.attributesOfItem(atPath: logURL.path),
               let size = attrs[.size] as? Int, size >= maxBytes {
                try? fm.removeItem(at: rotatedLogURL)
                try? fm.moveItem(at: logURL, to: rotatedLogURL)
            }
            guard let data = line.data(using: .utf8) else { return }
            if fm.fileExists(atPath: logURL.path), let fh = try? FileHandle(forWritingTo: logURL) {
                defer { try? fh.close() }
                _ = try? fh.seekToEnd()
                try? fh.write(contentsOf: data)
            } else {
                try? data.write(to: logURL, options: .atomic)
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: logURL.path)
            }
        }
    }

    func recentLines(limit: Int = 80) -> String {
        queue.sync {
            guard let text = try? String(contentsOf: logURL, encoding: .utf8) else { return "(no log entries yet)" }
            let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
            return lines.suffix(limit).joined(separator: "\n")
        }
    }

    var logFileURL: URL { logURL }
}

// MARK: - Apple Keychain Storage for Provider API Keys (With Legacy 0600 Migration)

enum KeychainKeyStore {
    private static let service = "com.trentonrobison.lambda.provider-keys"

    static func load(account: String) -> String? {
        #if QA
        return nil
        #else
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var out: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        guard status == errSecSuccess, let data = out as? Data,
              let value = String(data: data, encoding: .utf8), !value.isEmpty else {
            return nil
        }
        return value
        #endif
    }

    @discardableResult
    static func save(_ value: String, account: String) -> Bool {
        #if QA
        return false
        #else
        guard let data = value.data(using: .utf8) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
        #endif
    }

    static func delete(account: String) {
        #if QA
        return
        #else
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        #endif
    }
}

// MARK: - External Attachment Image Store (Keeps chats.json Small & Fast)

enum AttachmentDiskStore {
    static var attachmentsDir: URL { dataFolder.appending(path: "attachments") }

    static func saveBase64Image(_ base64: String, id: UUID) -> String? {
        guard let data = Data(base64Encoded: base64) else { return nil }
        let fm = FileManager.default
        try? fm.createDirectory(at: attachmentsDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let filename = "\(id.uuidString).jpg"
        let dst = attachmentsDir.appending(path: filename)
        do {
            try data.write(to: dst, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dst.path)
            return filename
        } catch {
            AppLogger.shared.warn("attachments", "Failed saving external attachment \(filename): \(error.localizedDescription)")
            return nil
        }
    }

    static func loadBase64Image(filename: String) -> String? {
        let safeName = URL(fileURLWithPath: filename).lastPathComponent
        guard !safeName.isEmpty else { return nil }
        let url = attachmentsDir.appending(path: safeName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return data.base64EncodedString()
    }
}

// MARK: - Off-Main-Thread Chat Persistence Actor With Rolling .bak Backup & Recovery

actor ChatPersistenceActor {
    private let saveURL: URL
    private let backupURL: URL

    init(directory: URL) {
        self.saveURL = directory.appending(path: "chats.json")
        self.backupURL = directory.appending(path: "chats.json.bak")
    }

    /// Offloads base64 images to external disk files, rotates previous valid chats.json -> chats.json.bak,
    /// and atomically writes the compact chats.json off the main thread.
    func persist(_ rawChats: [Chat]) throws {
        try Self.writeCompactChats(rawChats, saveURL: saveURL, backupURL: backupURL)
    }

    nonisolated static func persistSynchronously(_ rawChats: [Chat], directory: URL) throws {
        try writeCompactChats(
            rawChats,
            saveURL: directory.appending(path: "chats.json"),
            backupURL: directory.appending(path: "chats.json.bak")
        )
    }

    private nonisolated static func writeCompactChats(_ rawChats: [Chat], saveURL: URL, backupURL: URL) throws {
        var compactChats = rawChats
        for ci in compactChats.indices {
            for mi in compactChats[ci].messages.indices {
                if var atts = compactChats[ci].messages[mi].attachments {
                    var mutated = false
                    for ai in atts.indices {
                        if let b64 = atts[ai].imageBase64, b64.count > 8_192, atts[ai].imageFilename == nil {
                            if let filename = AttachmentDiskStore.saveBase64Image(b64, id: atts[ai].id) {
                                atts[ai].imageFilename = filename
                                atts[ai].imageBase64 = nil
                                mutated = true
                            }
                        }
                    }
                    if mutated {
                        compactChats[ci].messages[mi].attachments = atts
                    }
                }
                if var imgs = compactChats[ci].messages[mi].generatedImages {
                    var mutatedImgs = false
                    for gi in imgs.indices {
                        if let b64 = imgs[gi].imageBase64, b64.count > 8_192, imgs[gi].imageFilename == nil {
                            if let filename = AttachmentDiskStore.saveBase64Image(b64, id: imgs[gi].id) {
                                imgs[gi].imageFilename = filename
                                imgs[gi].imageBase64 = nil
                                mutatedImgs = true
                            }
                        }
                    }
                    if mutatedImgs {
                        compactChats[ci].messages[mi].generatedImages = imgs
                    }
                }
            }
        }

        let fm = FileManager.default
        try fm.createDirectory(at: saveURL.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoded = try JSONEncoder().encode(compactChats)

        // Preserve last known-good chats.json as rolling backup before overwriting
        if fm.fileExists(atPath: saveURL.path) {
            try? fm.removeItem(at: backupURL)
            try? fm.copyItem(at: saveURL, to: backupURL)
        }
        try encoded.write(to: saveURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: saveURL.path)
    }

    static func loadWithBackupRecovery(from directory: URL) -> (chats: [Chat]?, warning: String?) {
        let primary = directory.appending(path: "chats.json")
        let backup = directory.appending(path: "chats.json.bak")
        let fm = FileManager.default

        func decodeValid(_ url: URL) throws -> [Chat] {
            let saved = try JSONDecoder().decode([Chat].self, from: Data(contentsOf: url))
            guard Set(saved.map(\.id)).count == saved.count else { throw ChatIssue.message("Duplicate chat IDs") }
            return saved
        }

        if fm.fileExists(atPath: primary.path) {
            do {
                return (try decodeValid(primary), nil)
            } catch {
                AppLogger.shared.error("persistence", "Primary chats.json failed decode: \(error.localizedDescription)")
                // Preserve corrupted primary for manual recovery
                try? fm.copyItem(at: primary, to: directory.appending(path: "recovery-" + UUID().uuidString + ".json"))
                // Try rolling .bak automatically!
                if fm.fileExists(atPath: backup.path), let recovered = try? decodeValid(backup) {
                    AppLogger.shared.warn("persistence", "Recovered \(recovered.count) chat(s) from chats.json.bak")
                    return (recovered, "Recovered your chat history automatically from backup.")
                }
                return (nil, "Unreadable history preserved in a recovery copy.")
            }
        } else if fm.fileExists(atPath: backup.path), let recovered = try? decodeValid(backup) {
            return (recovered, "Restored chat history from backup.")
        }
        return (nil, nil)
    }
}
