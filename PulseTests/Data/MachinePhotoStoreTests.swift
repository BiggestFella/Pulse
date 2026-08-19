import XCTest
@testable import Pulse

// BAK-311 — on-device machine photo storage: save/overwrite/delete round-trip
// against a throwaway directory.
final class MachinePhotoStoreTests: XCTestCase {

    private var directory: URL!
    private var store: FileMachinePhotoStore!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("machine-photos-test-\(UUID().uuidString)")
        store = FileMachinePhotoStore(directory: directory)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    func testSaveReadDeleteRoundTrip() throws {
        let id = UUID()
        XCTAssertNil(store.photoURL(for: id))

        let payload = Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3])   // arbitrary bytes
        try store.savePhoto(payload, for: id)
        let url = try XCTUnwrap(store.photoURL(for: id))
        XCTAssertEqual(try Data(contentsOf: url), payload)

        // Overwrite replaces in place — same URL, new bytes.
        let replacement = Data([9, 9, 9])
        try store.savePhoto(replacement, for: id)
        XCTAssertEqual(try Data(contentsOf: url), replacement)

        store.deletePhoto(for: id)
        XCTAssertNil(store.photoURL(for: id))
    }

    func testPhotosAreKeyedPerMachine() throws {
        let a = UUID(), b = UUID()
        try store.savePhoto(Data([1]), for: a)
        XCTAssertNotNil(store.photoURL(for: a))
        XCTAssertNil(store.photoURL(for: b))
        store.deletePhoto(for: b)   // deleting an absent photo is a no-op
        XCTAssertNotNil(store.photoURL(for: a))
    }
}
