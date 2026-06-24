import Foundation
#if canImport(HealthKit)
import HealthKit
#endif

/// Real Apple Health integration. Wraps `HKHealthStore` and bridges its
/// completion-handler queries to async/await. Marked `@MainActor` to match the
/// repo's service convention (`RestCueService`); the underlying HealthKit queries
/// run on their own queues and resume the continuations off the main thread.
@MainActor
final class HealthKitService: HealthService {
    #if canImport(HealthKit)
    private let store = HKHealthStore()
    #endif

    var isAvailable: Bool {
        #if canImport(HealthKit)
        HKHealthStore.isHealthDataAvailable()
        #else
        false
        #endif
    }

    func authorizationState() -> HealthAuthState {
        #if canImport(HealthKit)
        guard HKHealthStore.isHealthDataAvailable() else { return .unavailable }
        switch store.authorizationStatus(for: .workoutType()) {
        case .notDetermined: return .notDetermined
        case .sharingDenied: return .denied
        case .sharingAuthorized: return .authorized
        @unknown default: return .notDetermined
        }
        #else
        return .unavailable
        #endif
    }

    @discardableResult
    func requestAuthorization() async -> Bool {
        #if canImport(HealthKit)
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        var read: Set<HKObjectType> = [.workoutType()]
        if let steps = HKObjectType.quantityType(forIdentifier: .stepCount) { read.insert(steps) }
        if let mass = HKObjectType.quantityType(forIdentifier: .bodyMass) { read.insert(mass) }
        var share: Set<HKSampleType> = [.workoutType()]
        if let mass = HKObjectType.quantityType(forIdentifier: .bodyMass) { share.insert(mass) }
        do {
            try await store.requestAuthorization(toShare: share, read: read)
            return true
        } catch {
            print("[Pulse] HealthKit authorization failed: \(error)")
            return false
        }
        #else
        return false
        #endif
    }

    func steps(on date: Date) async throws -> Int {
        #if canImport(HealthKit)
        guard let type = HKObjectType.quantityType(forIdentifier: .stepCount) else { return 0 }
        let cal = Calendar.current
        let start = cal.startOfDay(for: date)
        let end = cal.date(byAdding: .day, value: 1, to: start) ?? date
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        return try await withCheckedThrowingContinuation { cont in
            let query = HKStatisticsQuery(quantityType: type,
                                          quantitySamplePredicate: predicate,
                                          options: .cumulativeSum) { _, stats, error in
                if let error { cont.resume(throwing: error); return }
                let sum = stats?.sumQuantity()?.doubleValue(for: .count()) ?? 0
                cont.resume(returning: Int(sum.rounded()))
            }
            store.execute(query)
        }
        #else
        return 0
        #endif
    }

    func dailySteps(lastDays days: Int) async throws -> [DaySteps] {
        #if canImport(HealthKit)
        guard days > 0, let type = HKObjectType.quantityType(forIdentifier: .stepCount) else { return [] }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        guard let start = cal.date(byAdding: .day, value: -(days - 1), to: today),
              let end = cal.date(byAdding: .day, value: 1, to: today) else { return [] }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        var interval = DateComponents(); interval.day = 1
        return try await withCheckedThrowingContinuation { cont in
            let query = HKStatisticsCollectionQuery(quantityType: type,
                                                    quantitySamplePredicate: predicate,
                                                    options: .cumulativeSum,
                                                    anchorDate: today,
                                                    intervalComponents: interval)
            query.initialResultsHandler = { _, collection, error in
                if let error { cont.resume(throwing: error); return }
                var out: [DaySteps] = []
                collection?.enumerateStatistics(from: start, to: end) { stat, _ in
                    let sum = stat.sumQuantity()?.doubleValue(for: .count()) ?? 0
                    out.append(DaySteps(date: stat.startDate, steps: Int(sum.rounded())))
                }
                cont.resume(returning: out)
            }
            store.execute(query)
        }
        #else
        return []
        #endif
    }

    func latestBodyweight() async throws -> BodyweightSample? {
        #if canImport(HealthKit)
        guard let type = HKObjectType.quantityType(forIdentifier: .bodyMass) else { return nil }
        // Bounded query: ask HealthKit for the single most-recent sample rather than
        // pulling years of history just to take the last element.
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
        return try await withCheckedThrowingContinuation { cont in
            let query = HKSampleQuery(sampleType: type, predicate: nil,
                                      limit: 1, sortDescriptors: [sort]) { _, samples, error in
                if let error { cont.resume(throwing: error); return }
                let sample = (samples as? [HKQuantitySample])?.first.map {
                    BodyweightSample(date: $0.endDate,
                                     kg: $0.quantity.doubleValue(for: .gramUnit(with: .kilo)))
                }
                cont.resume(returning: sample)
            }
            store.execute(query)
        }
        #else
        return nil
        #endif
    }

    func bodyweightHistory(lastDays days: Int) async throws -> [BodyweightSample] {
        #if canImport(HealthKit)
        guard days > 0, let type = HKObjectType.quantityType(forIdentifier: .bodyMass) else { return [] }
        let cal = Calendar.current
        let end = Date()
        guard let start = cal.date(byAdding: .day, value: -days, to: cal.startOfDay(for: end)) else { return [] }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [])
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: true)
        return try await withCheckedThrowingContinuation { cont in
            let query = HKSampleQuery(sampleType: type, predicate: predicate,
                                      limit: HKObjectQueryNoLimit, sortDescriptors: [sort]) { _, samples, error in
                if let error { cont.resume(throwing: error); return }
                let out = (samples as? [HKQuantitySample] ?? []).map {
                    BodyweightSample(date: $0.endDate,
                                     kg: $0.quantity.doubleValue(for: .gramUnit(with: .kilo)))
                }
                cont.resume(returning: out)
            }
            store.execute(query)
        }
        #else
        return []
        #endif
    }

    func saveWorkout(start: Date, end: Date) async throws {
        #if canImport(HealthKit)
        guard HKHealthStore.isHealthDataAvailable() else { return }
        let config = HKWorkoutConfiguration()
        config.activityType = .traditionalStrengthTraining
        let builder = HKWorkoutBuilder(healthStore: store, configuration: config, device: .local())
        try await builder.beginCollection(at: start)
        try await builder.endCollection(at: end)
        _ = try await builder.finishWorkout()
        #endif
    }

    func saveBodyweight(kg: Double, on date: Date) async throws {
        #if canImport(HealthKit)
        guard let type = HKObjectType.quantityType(forIdentifier: .bodyMass) else { return }
        let quantity = HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: kg)
        let sample = HKQuantitySample(type: type, quantity: quantity, start: date, end: date)
        try await store.save(sample)
        #endif
    }
}
