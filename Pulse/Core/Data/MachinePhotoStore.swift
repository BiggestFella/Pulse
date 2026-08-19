import Foundation
import SwiftUI

/// On-device storage for machine identification photos (BAK-311), keyed by
/// `Machine.ID`. Deliberately local-only in v1: the photo is a visual aid for
/// "which apparatus is this?", not synced data — keeping it out of the backend
/// avoids a whole Supabase Storage surface (bucket + storage RLS). Documented
/// limitation: photos don't follow the account to a new device (follow-up
/// ticket covers cloud sync).
protocol MachinePhotoStoring {
    /// The stored photo's file URL, or nil when none has been saved.
    func photoURL(for id: Machine.ID) -> URL?
    func savePhoto(_ data: Data, for id: Machine.ID) throws
    func deletePhoto(for id: Machine.ID)
}

/// JPEG-per-machine files under Application Support/MachinePhotos. The base
/// directory is injectable so tests write to a temp dir.
struct FileMachinePhotoStore: MachinePhotoStoring {
    private let directory: URL

    init(directory: URL? = nil) {
        self.directory = directory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("MachinePhotos", isDirectory: true)
    }

    private func fileURL(for id: Machine.ID) -> URL {
        directory.appendingPathComponent("\(id.uuidString).jpg")
    }

    func photoURL(for id: Machine.ID) -> URL? {
        let url = fileURL(for: id)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func savePhoto(_ data: Data, for id: Machine.ID) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: fileURL(for: id), options: .atomic)
    }

    func deletePhoto(for id: Machine.ID) {
        try? FileManager.default.removeItem(at: fileURL(for: id))
    }
}

/// Temp-directory-backed store for previews and the `-uiMock` path, so UI
/// tests never touch the simulator's Application Support. Same file mechanics
/// as the real store, different root.
struct InMemoryMachinePhotoStore: MachinePhotoStoring {
    private let backing = FileMachinePhotoStore(
        directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("MachinePhotos-uiMock", isDirectory: true))

    func photoURL(for id: Machine.ID) -> URL? { backing.photoURL(for: id) }
    func savePhoto(_ data: Data, for id: Machine.ID) throws { try backing.savePhoto(data, for: id) }
    func deletePhoto(for id: Machine.ID) { backing.deletePhoto(for: id) }
}

/// Environment seam so any view can render/attach machine photos without the
/// engine owning file IO. Defaults to the on-device file store; `AppShell`
/// swaps in the in-memory store under `-uiMock`.
private struct MachinePhotoStoreKey: EnvironmentKey {
    static let defaultValue: any MachinePhotoStoring = FileMachinePhotoStore()
}

extension EnvironmentValues {
    var machinePhotoStore: any MachinePhotoStoring {
        get { self[MachinePhotoStoreKey.self] }
        set { self[MachinePhotoStoreKey.self] = newValue }
    }
}
