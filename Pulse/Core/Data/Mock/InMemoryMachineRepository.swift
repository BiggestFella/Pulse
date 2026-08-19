import Foundation

@MainActor
struct InMemoryMachineRepository: MachineRepository {
    let store: MockStore

    /// Archived rows included on purpose — history rows resolve their machine
    /// tag through this; pickers filter to active themselves (mirrors the live
    /// repository and `fetchExercise(id:)`'s stance).
    func machines(forExercise exerciseID: Exercise.ID) async throws -> [Machine] {
        try await store.gate()
        return store.machines.filter { $0.exerciseID == exerciseID }
    }

    func saveMachine(_ machine: Machine) async throws -> Machine {
        try await store.gate()
        if let i = store.machines.firstIndex(where: { $0.id == machine.id }) {
            // Archiving is owned exclusively by archiveMachine — an ordinary
            // save (rename) must not resurrect an archived row (the live
            // repository's write row omits archived_at entirely).
            var updated = machine
            updated.archivedAt = store.machines[i].archivedAt
            store.machines[i] = updated
            return updated
        }
        store.machines.append(machine)
        return machine
    }

    func archiveMachine(id: Machine.ID) async throws {
        try await store.gate()
        guard let i = store.machines.firstIndex(where: { $0.id == id }) else {
            throw RepositoryError.notFound
        }
        store.machines[i].archivedAt = Date()
    }
}
