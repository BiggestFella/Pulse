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

    /// `directory` is injectable so tests can point at a temp dir; production
    /// uses Application Support (persists across launches; not purged like Caches).
    init(directory: URL? = nil) {
        let dir = directory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("offline-read-cache", isDirectory: true)
        self.directory = dir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    private func url(for key: String) -> URL {
        directory.appendingPathComponent("\(key).json")
    }

    /// Reads a snapshot; nil on miss. A corrupt/undecodable file is set aside
    /// (original bytes preserved, timestamped) and removed — it is never served
    /// and never crashes the caller.
    func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        let url = url(for: key)
        guard let data = try? Data(contentsOf: url) else { return nil }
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
        do { try JSONEncoder().encode(value).write(to: url(for: key), options: .atomic) }
        catch { print("[Pulse] OfflineReadCache: save failed for \(key): \(error)") }
    }

    func remove(key: String) {
        try? FileManager.default.removeItem(at: url(for: key))
    }

    /// Drops every snapshot whose key starts with `prefix` — write-through
    /// invalidation for dynamic key families (e.g. `"schedule."`).
    func remove(prefix: String) {
        let files = (try? FileManager.default
            .contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Wipes the whole cache. Cached reads are per-account data — a future
    /// sign-out path (BAK-8) must call this so snapshots never survive an
    /// account switch (no sign-out exists today; `AuthGateway` only signs in).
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
