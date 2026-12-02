import Foundation

/// Machine identities and weights are personal, including when the phone is
/// offline. Resolve the current account at both sides of an asynchronous read.
@MainActor
final class WorkoutSetupCache {
    let storage: OfflineReadCache
    let account: () -> UUID?

    private var revision = 0

    init(storage: OfflineReadCache, account: @escaping () -> UUID?) {
        self.storage = storage
        self.account = account
    }

    func read<T: Codable>(_ key: String, fetch: () async throws -> T) async throws -> T {
        guard let user = account() else { throw RepositoryError.notFound }
        let scoped = "setup.\(user.uuidString).\(key)"
        let requestRevision = revision
        do {
            let value = try await fetch()
            guard user == account() else { throw RepositoryError.notFound }
            if revision == requestRevision { storage.save(value, key: scoped) }
            return value
        } catch {
            guard user == account(), SaveClassification.isOffline(error),
                  let value = storage.load(T.self, key: scoped) else { throw error }
            return value
        }
    }

    func storeConfirmed<T: Codable>(_ value: T, key: String, for user: UUID) throws {
        guard account() == user else { throw RepositoryError.notFound }
        revision += 1
        storage.save(value, key: "setup.\(user.uuidString).\(key)")
    }

    func updateMachine(_ machine: Machine, for user: UUID) {
        revision += 1
        let key = "setup.\(user.uuidString).machines.\(machine.exerciseID.uuidString)"
        guard var cached = storage.load([Machine].self, key: key) else { return }
        if let i = cached.firstIndex(where: { $0.id == machine.id }) { cached[i] = machine }
        else { cached.append(machine) }
        storage.save(cached, key: key)
    }

    func invalidate(_ key: String, for user: UUID?) async {
        guard let user else { return }
        revision += 1
        storage.remove(prefix: "setup.\(user.uuidString).\(key)")
    }
}
