import Foundation

/// Only working sets on this exact setup may seed its next working weight.
struct WorkoutSetup: Equatable, Hashable {
    let exerciseID: Exercise.ID
    let variationID: Variation.ID?
    let machineID: Machine.ID?
    let convention: LoadConvention

    var cacheKey: String {
        "target.\(exerciseID.uuidString).\(variationID?.uuidString ?? "base").\(machineID?.uuidString ?? "none").\(convention.rawValue)"
    }

    func matches(_ set: SessionSet) -> Bool {
        set.exerciseID == exerciseID && set.variationID == variationID &&
        set.machineID == machineID && (set.loadConvention ?? .total) == convention
    }

    func latest(in groups: [HistoricSetGroup]) -> HistoricSetGroup? {
        for group in groups.sorted(by: {
            $0.date == $1.date ? $0.id.uuidString > $1.id.uuidString : $0.date > $1.date
        }) {
            let sets = group.sets.filter { matches($0) && $0.type == .working }
                .sorted { $0.order == $1.order ? $0.id.uuidString < $1.id.uuidString : $0.order < $1.order }
            if !sets.isEmpty { return HistoricSetGroup(id: group.id, date: group.date, sets: sets) }
        }
        return nil
    }
}

extension Machine {
    /// Sorting and validation at the boundary also tolerates older/imported stacks.
    /// Keep even imperial display safely inside the integer formatter's range.
    static func validLoad(_ kg: Double) -> Bool {
        kg.isFinite && kg >= 0 && kg < Double(Int.max) * Units.kilogramsPerPound
    }

    var stack: [Double] { Array(Set(loadsKg.filter(Self.validLoad))).sorted() }

    func selectable(_ weight: Double) -> Double {
        stack.min { abs($0 - weight) < abs($1 - weight) } ?? weight
    }

    func adjacent(to weight: Double, increasing: Bool, fallback: Double) -> Double {
        let loads = stack
        guard let first = loads.first, let last = loads.last else {
            return max(0, increasing ? weight + fallback : weight - fallback)
        }
        return increasing ? loads.first(where: { $0 > weight + 0.000001 }) ?? last
            : loads.last(where: { $0 < weight - 0.000001 }) ?? first
    }
}
