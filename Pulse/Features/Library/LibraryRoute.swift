import Foundation

/// Navigation destinations the Library pushes. The destination *screens* are
/// separate features; here we only carry the routing intent (rendered as a
/// stub) so UI tests can assert the right push happened.
enum LibraryRoute: Hashable {
    case exerciseDetail(id: String)
    case programDetail(programID: UUID, name: String)
    case folderDetail(folderID: UUID, name: String)
    case workoutDetail(id: UUID, name: String)
    case createWizard
    case workoutEditor(id: UUID)
    case routineBuilder
    case folderCreate
    case folderEdit(folderID: UUID, name: String, colorToken: String)

    /// Stable marker for the stub destination + UI assertions.
    var marker: String {
        switch self {
        case .exerciseDetail(let id): return "exdetail:\(id)"
        case .programDetail(let id, _): return "program:\(id)"
        case .folderDetail(let id, _): return "folder:\(id)"
        case .workoutDetail(let id, _): return "workoutDetail:\(id)"
        case .createWizard:           return "wizard:workout"
        case .workoutEditor(let id):  return "editor:\(id)"
        case .routineBuilder:         return "builder:routine"
        case .folderCreate:           return "builder:folder"
        case .folderEdit(let id, _, _): return "folderEdit:\(id)"
        }
    }
}
