import Foundation
import HealthKit

/// A read-only local summary for the selected interval. No permission prompts, observers or writes.
enum HealthRestAndTraining {
    struct Summary: Equatable, Sendable {
        let sleepMinutes: Int?
        let workoutMinutes: Int?
        let workoutCount: Int?
        let details: [String]
        var partial = false
    }

    static var readTypes: Set<HKObjectType> {
        [HKCategoryType(.sleepAnalysis), HKObjectType.workoutType()]
    }

    static func load(store: HKHealthStore, from: Date, to: Date) async throws -> Summary {
        let end = min(to, Date())
        guard from < end else { return empty }
        // Include samples crossing midnight. Strict start/end filters would omit them.
        let predicate = HKQuery.predicateForSamples(withStart: from, end: end, options: [])
        let sleep = HKSampleQueryDescriptor(predicates: [
            .categorySample(type: .init(.sleepAnalysis), predicate: predicate)
        ], sortDescriptors: [])
        let exercise = HKSampleQueryDescriptor(predicates: [.workout(predicate)], sortDescriptors: [])
        return try await read(from: from, to: end, sleep: {
            try await sleep.result(for: store)
        }, workouts: {
            try await exercise.result(for: store).map { workout in
                Workout(type: workout.workoutActivityType, start: workout.startDate, end: workout.endDate,
                        duration: workout.duration, events: (workout.workoutEvents ?? []).map {
                            ($0.type, $0.dateInterval.start)
                        }, sourceBundleID: workout.sourceRevision.source.bundleIdentifier)
            }
        })
    }

    static func read(from: Date, to: Date, sleep: () async throws -> [HKCategorySample],
                     workouts: () async throws -> [Workout]) async throws -> Summary {
        // Empty and private look identical. Only an unexpected error marks the day incomplete.
        func available<T>(_ fetch: () async throws -> [T]) async throws -> [T]? {
            try Task.checkCancellation()
            do { return try await fetch() }
            catch is CancellationError { throw CancellationError() }
            catch let error as HKError where [.errorNoData, .errorAuthorizationDenied,
                .errorAuthorizationNotDetermined, .errorRequiredAuthorizationDenied,
                .errorHealthDataRestricted].contains(error.code) { return [] }
            catch { return nil }
        }
        let stages = try await available(sleep)
        let sessions = try await available(workouts)
        try Task.checkCancellation()
        var summary = summarize(from: from, to: to, sleep: stages ?? [], workouts: sessions ?? [])
        summary.partial = stages == nil || sessions == nil
        return summary
    }

    private static let empty = Summary(sleepMinutes: nil, workoutMinutes: nil, workoutCount: nil, details: [])

    struct Workout {
        let type: HKWorkoutActivityType
        let start: Date
        let end: Date
        let duration: TimeInterval
        var events: [(HKWorkoutEventType, Date)] = []
        var sourceBundleID: String?

        var isTraining: Bool {
            // The Libre collector uses .other for a technical Watch session. Preserve
            // genuine workouts in the same category recorded by other identifiable apps.
            guard type == .other else { return true }
            guard let source = sourceBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !source.isEmpty, let app = Bundle.main.bundleIdentifier else { return false }
            return source != app && !source.hasPrefix(app + ".")
        }

        var name: String {
            switch type {
            case .walking: return "Gåtur"
            case .running: return "Løb"
            case .hiking: return "Vandring"
            case .cycling: return "Cykling"
            case .swimming: return "Svømning"
            case .rowing: return "Roning"
            case .yoga: return "Yoga"
            case .functionalStrengthTraining, .traditionalStrengthTraining: return "Styrketræning"
            case .highIntensityIntervalTraining: return "Intervaltræning"
            default: return "Træning"
            }
        }

        // Reconstruct active intervals before clipping, including pauses across midnight.
        var active: [DateInterval] {
            var result: [DateInterval] = []
            var since: Date? = start
            for (event, time) in events.sorted(by: { $0.1 < $1.1 }) where time >= start && time <= end {
                switch event {
                case .pause, .motionPaused:
                    if let since, since < time { result.append(DateInterval(start: since, end: time)) }
                    since = nil
                case .resume, .motionResumed:
                    if since == nil { since = time }
                default: continue
                }
            }
            if let since, since < end { result.append(DateInterval(start: since, end: end)) }
            return result
        }
    }

    private static func minutes(_ seconds: TimeInterval) -> Int? {
        guard seconds.isFinite, seconds > 0 else { return nil }
        return max(1, Int((seconds / 60).rounded()))
    }

    /// Intersect half-open intervals and count each second at most once across sources.
    private static func seconds(_ intervals: [DateInterval]) -> TimeInterval {
        var total: TimeInterval = 0
        var previousEnd = Date.distantPast
        for interval in intervals.sorted(by: { $0.start < $1.start }) {
            total += max(0, interval.end.timeIntervalSince(max(previousEnd, interval.start)))
            previousEnd = max(previousEnd, interval.end)
        }
        return total
    }

    static func summarize(from: Date, to: Date, sleep: [HKCategorySample], workouts: [Workout]) -> Summary {
        guard from < to else { return empty }
        func clip(_ start: Date, _ end: Date) -> DateInterval? {
            guard max(from, start) < min(to, end) else { return nil }
            return DateInterval(start: max(from, start), end: min(to, end))
        }
        let asleep: [DateInterval] = sleep.compactMap { sample in
            guard sample.categoryType == HKCategoryType(.sleepAnalysis),
                  let stage = HKCategoryValueSleepAnalysis(rawValue: sample.value),
                  HKCategoryValueSleepAnalysis.allAsleepValues.contains(stage) else { return nil }
            return clip(sample.startDate, sample.endDate)
        }
        var active: [DateInterval] = []
        var blocks: [(name: String, interval: DateInterval)] = []
        var reliable = true
        for workout in workouts.sorted(by: { $0.start < $1.start }) {
            guard workout.isTraining, workout.duration.isFinite, workout.duration > 0,
                  let interval = clip(workout.start, workout.end) else { continue }
            let spans = workout.active
            let clipped = spans.compactMap { clip($0.start, $0.end) }
            guard !clipped.isEmpty else { continue }
            // Some sources omit pause timestamps. Keep the count but avoid attributing
            // unknown pause minutes to the selected day or to a duplicate source.
            if abs(seconds(spans) - workout.duration) > 1 { reliable = false }
            active.append(contentsOf: clipped)
            if let last = blocks.last, last.interval.end > interval.start {
                let name = last.name == workout.name ? last.name : "Træning"
                blocks[blocks.count - 1] = (name, DateInterval(start: last.interval.start,
                    end: max(last.interval.end, interval.end)))
            } else {
                blocks.append((workout.name, interval))
            }
        }
        let details = blocks.map { name, interval in
            let start = interval.start.formatted(date: .omitted, time: .shortened)
            let end = interval.end.formatted(date: .omitted, time: .shortened)
            return "\(name) · \(start)–\(end)"
        }
        return Summary(sleepMinutes: minutes(seconds(asleep)),
                       workoutMinutes: reliable ? minutes(seconds(active)) : nil,
                       workoutCount: blocks.isEmpty ? nil : blocks.count, details: details)
    }
}
