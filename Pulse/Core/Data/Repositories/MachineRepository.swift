import Foundation

/// User-defined machines for an exercise (BAK-311). Machines are strictly
/// per-user and per-exercise — never curated, never shared across exercises
/// (a multi-station apparatus is re-created per exercise; documented product
/// decision on the ticket). Archive, never delete: logged sets reference
/// machines and history must keep resolving its tags.
protocol MachineRepository {
    /// Every machine defined for an exercise, archived included — history rows
    /// need archived names; pickers filter to `archivedAt == nil` themselves.
    func machines(forExercise exerciseID: Exercise.ID) async throws -> [Machine]
    /// Insert or update (rename). Returns the persisted machine.
    func saveMachine(_ machine: Machine) async throws -> Machine
    func prefer(_ id: Machine.ID, for exerciseID: Exercise.ID) async throws
    func archiveMachine(id: Machine.ID) async throws
}
