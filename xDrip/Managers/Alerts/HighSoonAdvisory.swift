import Foundation
import UserNotifications

/// Immutable provenance for the existing pen calculator, run with no NEW carbohydrates.
/// The advisory carries no dose to the UI: opening always requests a fresh calculation.
struct HighSoonAdvisoryContext: Sendable {
    let capturedAt: Date
    let treatmentRevision: Int
    let forecastInputChangeRevision: Int
    let sourceSignature: String
    let profile: PenDoseProfile
    let safetyForecast: GlucoseForecastResult
    let calculation: PenDoseCalculation
}

/// Optional early high advice. The existing measured-high and low alarms are independent.
/// A forecast crossing alone is insufficient: the same snapshot's existing calculator must
/// have a positive, checked result after IOB, COB, trend, limits and pen rounding.
enum HighSoonAdvisoryPolicy {
    static let enabledKey = "highSoonAdvisoryEnabled"
    static let notificationIdentifier = "highSoonAdvisory"
    static let categoryIdentifier = "highSoonAdvisoryCategory"
    static let openActionIdentifier = "highSoonOpenCalculator"
    static let lastScheduledKey = "highSoonLastScheduledAt"
    static let minimumInterval: TimeInterval = 30 * 60

    static func isEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey) == nil || defaults.bool(forKey: enabledKey)
    }

    struct Prediction {
        let peakMgdl: Double
        let peakDate: Date
        let windowStart: Date
        let activeInsulinUnits: Double
        var windowPoints: [GlucoseForecastPoint] = []
        var highLimitMgdl: Double? = nil
    }

    static func prediction(from outcome: GlucoseForecastSafetyOutcome,
                           expectedReferenceDate: Date, expectedSensorID: String?,
                           expectedGlucoseMgdl: Double, highLimitMgdl: Double,
                           at now: Date, onSkip: (String) -> Void = { _ in }) -> Prediction? {
        func skip(_ reason: String) -> Prediction? { onSkip(reason); return nil }
        let gridStep = GlucoseForecastEngine.configuration.integrationStepMinutes * 60
        let maximumMgdl = GlucoseForecastEngine.configuration.maximumGlucoseMgdl
        let safeRange = LowSoonAlertPolicy.currentMinimumMgdl...maximumMgdl
        // Reuse the established complete-grid/freshness/reference validation. Low-soon's
        // separate 60-minute result remains unchanged even if the 120-minute check fails.
        guard let window = LowSoonAlertPolicy.validatedPrediction(from: outcome,
                expectedReferenceDate: expectedReferenceDate, expectedSensorID: expectedSensorID,
                expectedGlucoseMgdl: expectedGlucoseMgdl, at: now)
        else { return skip(outcome.inputUnavailableReason ?? outcome.result.reason?.rawValue ?? "invalidSafetyInput") }
        guard highLimitMgdl.isFinite, highLimitMgdl > LowSoonAlertPolicy.predictedLimitMgdl,
              highLimitMgdl <= maximumMgdl else { return skip("invalidHighLimit") }
        guard window.currentMgdl < highLimitMgdl else { return skip("alreadyHigh") }
        guard window.minimumMgdl >= LowSoonAlertPolicy.predictedLimitMgdl else { return skip("forecastLowWithin30") }
        guard let slope = outcome.slope15MgdlPerMinute, slope.isFinite, slope > 0 else { return skip("trendNotRising") }
        guard let context = outcome.highAdvisory else { return skip("missingAdvisoryContext") }
        guard (0...30).contains(now.timeIntervalSince(context.capturedAt)) else { return skip("staleAdvisoryContext") }
        guard context.profile.isConfirmed else { return skip("unconfirmedProfile") }
        guard context.safetyForecast.reason == nil,
              context.safetyForecast.referenceDate == expectedReferenceDate,
              context.safetyForecast.referenceSensorID == expectedSensorID,
              let lastPoint = context.safetyForecast.points.last,
              abs(lastPoint.date.timeIntervalSince(expectedReferenceDate) - 120 * 60) < 0.001,
              context.safetyForecast.points.enumerated().allSatisfy({ index, point in
                  abs(point.date.timeIntervalSince(expectedReferenceDate) - Double(index) * gridStep) < 0.001
              }), context.safetyForecast.points.prefix(outcome.result.points.count)
                .elementsEqual(outcome.result.points) else { return skip("unavailableTwoHourSafety") }
        guard context.safetyForecast.points.allSatisfy({ safeRange.contains($0.glucoseMgdl) }) else {
            return skip(context.safetyForecast.points.contains { $0.glucoseMgdl < safeRange.lowerBound }
                ? "forecastLaterLow" : "invalidSafetyRange")
        }
        let calculation = context.calculation
        guard calculation.isAvailable, case .checked? = calculation.safety,
              !calculation.trendWasIntentionallyZero, calculation.glucoseMgdl == expectedGlucoseMgdl,
              calculation.glucoseMeasuredAt == expectedReferenceDate, calculation.glucoseSensorID == expectedSensorID,
              calculation.lines?.insulinOnBoardUnits == window.activeInsulinUnits else {
            return skip(calculation.unavailableReason?.rawValue ?? "penSafetyNotChecked")
        }
        guard let units = calculation.suggestedUnits, units.isFinite, units > 0 else {
            return skip(window.activeInsulinUnits > 0 ? "activeInsulinNoPositivePenSuggestion" : "noPositivePenSuggestion")
        }
        guard let atNow = LowSoonAlertPolicy.interpolated(outcome.result.points, at: now),
              let atEnd = LowSoonAlertPolicy.interpolated(outcome.result.points, at: window.windowEnd)
        else { return skip("incompleteCoverage") }
        let points = [atNow] + outcome.result.points.filter {
            $0.date > now && $0.date < window.windowEnd
        } + [atEnd]
        guard let peak = points.max(by: { $0.glucoseMgdl < $1.glucoseMgdl }),
              peak.glucoseMgdl > highLimitMgdl else { return skip("noCrossing") }
        return Prediction(peakMgdl: peak.glucoseMgdl, peakDate: peak.date,
            windowStart: now, activeInsulinUnits: window.activeInsulinUnits,
            windowPoints: outcome.result.points, highLimitMgdl: highLimitMgdl)
    }

    static func maySchedule(lastScheduled: Date?, at now: Date) -> Bool {
        guard now.timeIntervalSinceReferenceDate.isFinite else { return false }
        guard let lastScheduled else { return true }
        return now.timeIntervalSince(lastScheduled) >= minimumInterval
    }
}

/// A separate notification sound preference; it never changes the measured-high Alert Type.
enum HighSoonAdvisorySound: Equatable {
    case systemDefault
    case silent
    case named(ConstantsSounds)

    static let defaultsKey = "highSoonAdvisorySound"
    // UNNotificationSound requires files shorter than 30 seconds. These existing alarm
    // sounds are 30 seconds or longer; the ordinary alarm catalogue remains unchanged.
    static var availableSounds: [ConstantsSounds] {
        ConstantsSounds.allCases.filter {
            switch $0 {
            case .batterwakeup, .bruteforce, .modernalarm2, .modernalarm, .spaceship,
                 .Early_Sunrise, .Nightguard: return false
            default: return true
            }
        }
    }
    static var choices: [Self] { [.silent, .systemDefault] + availableSounds.map { .named($0) } }

    static func load(defaults: UserDefaults = .standard) -> Self {
        guard let stored = defaults.string(forKey: defaultsKey) else { return .systemDefault }
        if stored.isEmpty { return .silent }
        guard let sound = ConstantsSounds(rawValue: stored), availableSounds.contains(sound)
        else { return .systemDefault }
        return .named(sound)
    }

    func store(defaults: UserDefaults = .standard) {
        switch self {
        case .systemDefault: defaults.removeObject(forKey: Self.defaultsKey)
        case .silent: defaults.set("", forKey: Self.defaultsKey)
        case .named(let sound): defaults.set(sound.rawValue, forKey: Self.defaultsKey)
        }
    }

    static func apply(to content: UNMutableNotificationContent, defaults: UserDefaults = .standard) {
        content.sound = load(defaults: defaults).notificationSound
        content.interruptionLevel = .active
    }

    var notificationSound: UNNotificationSound? {
        switch self {
        case .systemDefault: return .default
        case .silent: return nil
        case .named(let sound):
            return UNNotificationSound(named: UNNotificationSoundName(ConstantsSounds.getSoundFile(forSound: sound)))
        }
    }
}


/// User-initiated test in Home's existing test menu. iOS can route it after the phone locks.
/// Its identifier and lack of actions keep alarms, treatment and evaluation state untouched.
enum ForecastAlertDeliveryTest {
    static let identifier = "forecastAlertDeliveryTest"
    static let settingsIdentifier = "discreetAlertDeliveryTest"

    static func isTest(_ id: String) -> Bool { id == identifier || id == settingsIdentifier }

    static func settingsRequest() -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = "TEST · iPhone fordeler"
        content.body = "Prøve af et almindeligt varsel. Ingen handling nødvendig."
        content.sound = .default
        return UNNotificationRequest(identifier: settingsIdentifier, content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 15, repeats: false))
    }

    static func request(defaults: UserDefaults = .standard) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = "TEST · Prognosevarsel"
        content.body = "Test af levering til iPhone eller Apple Watch."
        HighSoonAdvisorySound.apply(to: content, defaults: defaults)
        return UNNotificationRequest(identifier: identifier, content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 15, repeats: false))
    }
}
