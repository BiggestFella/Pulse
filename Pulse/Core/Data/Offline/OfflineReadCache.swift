import Foundation
import Observation

/// File-backed JSON store for offline read snapshots (BAK-236). One file per
/// cache key under `Application Support/offline-read-cache/`. Mirrors the
/// robustness rules of `PendingSessionStore` (BAK-214): a decode failure never
/// crashes — the corrupt file's bytes are set aside (timestamped) for later
/// diagnosis, the file is discarded, and the read is a miss; writes are atomic
/// and best-effort (a persistence failure logs and is swallowed — caching must
/// never break the read path it decorates).
@MainActor
final class OfflineReadCache {
    private let directory: URL
    private let account: (() -> UUID?)?

    /// A nil scope means an account was required but has signed out.
    var scope: URL? {
        guard let account else { return directory }
        return account().map { directory.appendingPathComponent($0.uuidString, isDirectory: true) }
    }

    /// `directory` is injectable so tests can point at a temp dir; production
    /// uses Application Support (persists across launches; not purged like Caches).
    init(directory: URL? = nil, account: (() -> UUID?)? = nil) {
        let dir = directory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("offline-read-cache", isDirectory: true)
        self.directory = dir
        self.account = account
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    private func url(for key: String) -> URL? {
        scope?.appendingPathComponent("\(key).json")
    }

    /// Reads a snapshot; nil on miss. A corrupt/undecodable file is set aside
    /// (original bytes preserved, timestamped) and removed — it is never served
    /// and never crashes the caller.
    func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let url = url(for: key), let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            print("[Pulse] OfflineReadCache: unreadable \(url.lastPathComponent) set aside: \(error)")
            let stamp = Int(Date().timeIntervalSince1970)
            let asideURL = url.deletingPathExtension()
                .appendingPathExtension("unreadable-\(stamp).json")
            try? data.write(to: asideURL, options: .atomic)
            try? FileManager.default.removeItem(at: url)
            return nil
        }
    }

    /// Persists a snapshot atomically, replacing any previous one for `key`.
    func save<T: Encodable>(_ value: T, key: String) {
        guard let url = url(for: key) else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: url, options: .atomic)
        }
        catch { print("[Pulse] OfflineReadCache: save failed for \(key): \(error)") }
    }

    func remove(key: String) {
        if let url = url(for: key) { try? FileManager.default.removeItem(at: url) }
    }

    /// Drops every snapshot whose key starts with `prefix` — write-through
    /// invalidation for dynamic key families (e.g. `"schedule."`).
    func remove(prefix: String) {
        guard let directory = scope else { return }
        let files = (try? FileManager.default
            .contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Wipes snapshots in the active account’s directory.
    func removeAll() {
        remove(prefix: "")
    }
}

/// Minimal observable signal that the most recent decorated read was served
/// from the offline cache instead of the network (BAK-236). The Today tab
/// shows a one-line "offline copy" notice while it's set; any successful
/// remote call through a decorated repository clears it.
@MainActor
@Observable
final class OfflineReadStatus {
    private(set) var isShowingOfflineCopy = false
    func servedFromCache() { isShowingOfflineCopy = true }
    func servedFresh() { isShowingOfflineCopy = false }
}
