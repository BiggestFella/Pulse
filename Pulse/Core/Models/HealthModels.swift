import Foundation

/// One day's total step count. `date` is the start of that local day.
struct DaySteps: Codable, Equatable, Identifiable {
    var date: Date
    var steps: Int
    var id: Date { date }
}

/// A bodyweight reading pulled from (or written to) Apple Health, in kilograms.
struct BodyweightSample: Codable, Equatable, Identifiable {
    var date: Date
    var kg: Double
    var id: Date { date }
}

/// High-level authorization state for Pulse's Health integration. Proxied from
/// HealthKit's *write* share status — read authorization is deliberately
/// undiscoverable on iOS, so this only drives whether we show the "Connect"
/// prompt; reads degrade to empty when access wasn't granted.
enum HealthAuthState: Equatable {
    case unavailable      // HealthKit not available on this device
    case notDetermined    // the user hasn't been asked yet
    case authorized       // the user engaged with the permission sheet
    case denied           // the user declined sharing
}
