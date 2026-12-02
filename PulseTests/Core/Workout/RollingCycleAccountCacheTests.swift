import XCTest
@testable import Pulse

@MainActor
final class RollingCycleAccountCacheTests: XCTestCase {
    private final class Remote: RollingCycleRepository {
        var cycle: RollingCycle?
        var offline = false
        var duringLoad: (() -> Void)?
        func load() async throws -> RollingCycle? {
            duringLoad?()
            if offline { throw URLError(.notConnectedToInternet) }
            return cycle
        }
        func save(_ cycle: RollingCycle?) async throws { self.cycle = cycle }
    }

    func testOfflineCycleIsPrivateAcrossAccountSwitchAndSignOut() async throws {
        let remote = Remote()
        let a = UUID(), b = UUID()
        var user: UUID? = a
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = CachedRollingCycleRepository(wrapping: remote, cache: OfflineReadCache(directory: dir),
                                                status: OfflineReadStatus(), account: { user })
        let cycle = RollingCycle(workoutIDs: [UUID()], restWeekdays: [7], startedAt: .now)
        try await repo.save(cycle)
        remote.offline = true
        let cached = try await repo.load()
        XCTAssertEqual(cached, cycle)
        for other in [b, nil] {
            user = other
            do { _ = try await repo.load(); XCTFail("Returned another account’s cycle") } catch { }
        }
        user = a
        remote.offline = false
        remote.duringLoad = { user = b }
        do { _ = try await repo.load(); XCTFail("Returned a cycle after the account switched") } catch { }
        remote.duringLoad = nil
        remote.offline = true
        do { _ = try await repo.load(); XCTFail("Cached the previous account’s read for the new account") } catch { }
    }
}
