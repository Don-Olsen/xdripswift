import Foundation
import Combine
import os.log

/// Match the same integer pen steps from typing through persistence on both devices.
/// A tolerance is only for binary round-off. Never round a typed dose onto another step.
enum PenDoseStep {
    static func validBounds(step: Double, maximum: Double) -> Bool {
        step.isFinite && (0.1...1).contains(step) &&
            maximum.isFinite && (1...25).contains(maximum)
    }

    static func count(_ units: Double, step: Double) -> Int? {
        guard units.isFinite, units >= 0, step.isFinite, step > 0 else { return nil }
        let ratio = units / step
        guard let ticks = Int(exactly: ratio.rounded()), ticks > 0 || units == 0,
              abs(ratio - ratio.rounded()) < 1e-8 else { return nil }
        return ticks
    }

    static func isValid(_ units: Double, step: Double) -> Bool {
        count(units, step: step) != nil
    }

    /// Only for calculated proposals. Preserve the existing floor rule, then
    /// materialize whole ticks in decimal so 12 × 0.1 is exactly the same
    /// input as "1.2". Typed and received amounts still face strict bounds.
    static func roundedProposal(_ bounded: Double, step: Double, maximum: Double) -> Double? {
        let locale = Locale(identifier: "en_US_POSIX")
        guard validBounds(step: step, maximum: maximum), bounded.isFinite, bounded >= 0,
              let ticks = Int(exactly: floor(min(bounded, maximum) / step + 1e-10)),
              let increment = Decimal(string: String(step), locale: locale),
              let ceiling = Decimal(string: String(maximum), locale: locale) else { return nil }
        var amount = Decimal(ticks) * increment
        // The small floor tolerance must never permit a tick beyond a
        // deliberately chosen maximum just below the next step.
        if amount > ceiling { amount -= increment }
        guard let units = Double(NSDecimalNumber(decimal: amount).stringValue),
              (0...maximum).contains(units), isValid(units, step: step) else { return nil }
        return units
    }

    static func number(_ text: String) -> Double? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard input.range(of: #"^[0-9]+(?:[.][0-9]+)?$"#, options: .regularExpression) != nil,
              let value = Double(input), value.isFinite,
              value != 0 || !input.contains(where: { ("1"..."9").contains($0) }) else { return nil }
        return value
    }
}

/// Manual treatment entries have their own WatchConnectivity lifetime. They must not be
/// scoped to (or discarded with) a Libre sensor connection session.
enum WatchManualTreatmentMessageKey {
    static let treatment = "watchManualTreatment"
    static let treatmentID = "watchManualTreatmentID"
    static let stored = "watchManualTreatmentStored"
    static let error = "watchManualTreatmentError"
}

/// The pen calculator lives on iPhone. The Watch only carries frozen user input and
/// an immutable log operation. These keys share the existing WCSession transport.
enum WatchPenMessageKey {
    static let operation = "watchPenLogOperation"
    static let operationID = "watchPenLogOperationID"
    static let stored = "watchPenLogStored"
    static let error = "watchPenLogError"
    static let reviewRequest = "watchPenReview"
    static let reviewAccepted = "watchPenReviewAccepted"
    static let calculationRequest = "watchPenCalculate"
    static let calculationResponse = "watchPenCalculation"
    static let calculationError = "watchPenCalculationError"
    static let profileSettings = "watchPenProfileSettings"
    static let profileAvailable = "watchPenProfileAvailable"
    static let dataSignature = "watchPenDataSignature"
}

/// Remember what the user confirmed, independently of later phone settings.
/// The immutable recordedAt + minutes determines the deadline, including on retries.
struct WatchSplitReminder: Codable, Equatable {
    let minutes: Int
    let percentageNow: Int

    var isValid: Bool { (15...240).contains(minutes) && (10...100).contains(percentageNow) }
}

struct WatchPenProfileSettings: Codable, Equatable {
    let penStepUnits: Double
    let maximumUnits: Double
    let profileSignature: String
    var splitEnabled: Bool? = nil
    var splitReminder: WatchSplitReminder? = nil

    var isValid: Bool {
        PenDoseStep.validBounds(step: penStepUnits, maximum: maximumUnits) && !profileSignature.isEmpty
    }

    func accepts(_ units: Double) -> Bool {
        guard isValid, units.isFinite, (0...maximumUnits).contains(units) else { return false }
        return PenDoseStep.isValid(units, step: penStepUnits)
    }
}

struct WatchPenCalculationRequest: Codable, Equatable {
    let requestID: UUID
    let carbohydrateGrams: Double
    let mealKindRaw: String
    let pendingTreatmentIDs: [UUID]
    let pendingReadingIDs: [UUID]
    let latestWatchReadingAt: Date?
    let profileSignature: String
    /// Missing on older watches, which always coupled slow absorption and splitting.
    var splitRequested: Bool? = nil

    var hasExplicitMealChoice: Bool {
        guard let splitRequested else { return false }
        return !splitRequested || (mealKindRaw == "slow" && carbohydrateGrams > 0)
    }
}

/// Every displayed value comes from one calculation on iPhone. A nil suggestion
/// means unavailable or blocked; it is never presented as an approved 0 E dose.
struct WatchPenCalculationResponse: Codable, Equatable {
    static let maximumAge: TimeInterval = 60

    let requestID: UUID
    let calculatedAt: Date
    let suggestedUnits: Double?
    let glucoseMgdl: Double?
    let glucoseMeasuredAt: Date?
    let glucoseTrendMgdl: Double?
    let iobUnits: Double
    let cobGrams: Double
    let safetyRaw: String?
    let safetyReason: String?
    let unavailableReason: String?
    let pizzaNowUnits: Double?
    let pizzaReminderMinutes: Int?
    let profileSignature: String
    let dataSignature: String
    var limitReached: Bool? = nil
    var trendMinutes: Int? = nil
    var profileMismatch: Bool? = nil
    var splitRequested: Bool? = nil
    var validUntil: Date? = nil
    var pizzaPercentageNow: Int? = nil

    /// Status and glucose arrive independently. A backfill can change the
    /// context without changing the most recent measurement.
    static func glucoseHistoryChanged(previousDates: [Double], previousValues: [Double],
                                      dates: [Double], values: [Double]) -> Bool {
        previousDates != dates || previousValues != values
    }

    static func trendArrow(_ change: Double?) -> String {
        guard let change, change.isFinite else { return "" }
        return change > 0 ? " ↑" : change < 0 ? " ↓" : " →"
    }

    /// The same gate protects display, copying and final confirmation. Older phones
    /// cannot vouch for the split choice or the active profile interval.
    func checkedUnits(for request: WatchPenCalculationRequest,
                      profile: WatchPenProfileSettings?, signature: String?, at now: Date) -> Double? {
        guard request.requestID == requestID, request.hasExplicitMealChoice,
              request.splitRequested == splitRequested,
              request.profileSignature == profileSignature,
              let profile, profile.profileSignature == profileSignature,
              !dataSignature.isEmpty, signature == dataSignature,
              let validUntil, now >= calculatedAt, now < validUntil,
              now.timeIntervalSince(calculatedAt) < Self.maximumAge,
              safetyRaw == "checked", unavailableReason == nil,
              let suggestedUnits, profile.accepts(suggestedUnits) else { return nil }
        if splitRequested == true {
            guard profile.splitEnabled == true, pizzaNowUnits == suggestedUnits,
                  let pizzaReminderMinutes, pizzaReminderMinutes > 0 else { return nil }
        } else if pizzaNowUnits != nil || pizzaReminderMinutes != nil { return nil }
        return suggestedUnits
    }
}

struct WatchBolusOperation: Codable, Equatable, Identifiable {
    let operationID: UUID
    let insulinID: UUID
    let carbsID: UUID
    let recordedAt: Date
    let insulinUnits: Double
    let carbohydrateGrams: Double
    let mealKindRaw: String
    /// Decided at confirmation. Retries never turn an offline log into a reminder.
    let pizzaReminderRequested: Bool
    /// True when insulin was entered without a current checked matching suggestion.
    let manualWithoutCurrentSuggestion: Bool
    /// The confirmed pen bounds used when the user recorded an already-taken dose.
    /// Carbohydrate-only entries need no pen profile and leave these nil.
    let penStepUnits: Double?
    let maximumUnits: Double?
    let profileSignature: String?
    /// Frozen at confirmation. Legacy and offline-origin logs never start meal quiet.
    var allowsMealQuietStart: Bool? = nil
    /// The same freshness anchor used by Watch calculation requests, frozen before queueing.
    var latestWatchReadingAt: Date? = nil
    /// Optional for operations written by a previous version.
    var splitReminder: WatchSplitReminder? = nil

    var id: UUID { operationID }

    func mayStartMealQuiet(at now: Date, latestPhoneReadingAt: Date? = nil,
                           phoneOwnsSensor: Bool = false) -> Bool {
        guard allowsMealQuietStart == true, (0...30).contains(now.timeIntervalSince(recordedAt)) else { return false }
        guard let latestWatchReadingAt else { return phoneOwnsSensor }
        guard latestWatchReadingAt.timeIntervalSince1970.isFinite,
              latestWatchReadingAt <= now.addingTimeInterval(20),
              now.timeIntervalSince(latestWatchReadingAt) <= 180,
              let latestPhoneReadingAt, latestPhoneReadingAt.timeIntervalSince1970.isFinite,
              (0...330).contains(now.timeIntervalSince(latestPhoneReadingAt)) else { return false }
        // Match the existing phone calculation's one-second timestamp tolerance.
        return latestPhoneReadingAt.addingTimeInterval(1) >= latestWatchReadingAt
    }

    func isValid(at now: Date = Date()) -> Bool {
        let timestamp = recordedAt.timeIntervalSince1970
        let penValid: Bool
        if insulinUnits == 0 {
            penValid = true
        } else if let penStepUnits, let maximumUnits, let profileSignature {
            penValid = WatchPenProfileSettings(penStepUnits: penStepUnits,
                maximumUnits: maximumUnits, profileSignature: profileSignature).accepts(insulinUnits)
        } else {
            penValid = false
        }
        return insulinUnits.isFinite && insulinUnits >= 0 &&
            carbohydrateGrams.isFinite && (0...500).contains(carbohydrateGrams) &&
            (insulinUnits > 0 || carbohydrateGrams > 0) &&
            ["fast", "normal", "slow"].contains(mealKindRaw) &&
            penValid &&
            timestamp.isFinite && timestamp >= 0 && recordedAt <= now.addingTimeInterval(60 * 60)
    }
}

/// Presentation only: finish a submitted Watch draft after its exact operation is durably
/// queued. Phone receipts can update this receipt, never the next editable draft.
struct WatchBolusLogCompletion: Equatable {
    let operation: WatchBolusOperation
    private(set) var isStoredOnPhone = false

    static func finish(didStore: Bool, at recordedAt: Date,
                       previouslyPendingIDs: Set<UUID>, pending: [WatchBolusOperation],
                       submitted: (carbs: Double, insulin: Double, meal: String),
                       carbohydrateGrams: inout Double, insulinUnits: inout Double,
                       mealKindRaw: String) -> Self? {
        guard didStore else { return nil }
        let candidates = pending.filter {
            !previouslyPendingIDs.contains($0.id) && $0.recordedAt == recordedAt &&
                $0.carbohydrateGrams == submitted.carbs && $0.insulinUnits == submitted.insulin &&
                $0.mealKindRaw == submitted.meal
        }
        guard candidates.count == 1, let operation = candidates.first else { return nil }
        // The frozen confirmation may differ from input edited behind the dialog.
        // Always show the exact stored operation, but finish only its unchanged draft.
        if carbohydrateGrams == submitted.carbs, insulinUnits == submitted.insulin,
           mealKindRaw == submitted.meal {
            carbohydrateGrams = 0
            insulinUnits = 0
        }
        return Self(operation: operation)
    }

    mutating func acceptPhoneConfirmation(_ confirmed: WatchBolusOperation?) {
        if confirmed == operation { isStoredOnPhone = true }
    }

    var amountText: String {
        let food = operation.carbohydrateGrams > 0 ? "\(operation.carbohydrateGrams.formatted()) g" : nil
        let insulin = operation.insulinUnits > 0 ? "\(operation.insulinUnits.formatted()) E" : nil
        if let food, let insulin { return "\(food) og \(insulin)" }
        return food ?? insulin ?? ""
    }
}

struct WatchPenLogReceipt {
    let id: UUID
    let stored: Bool
    let error: String?

    init?(_ message: [String: Any]) {
        guard let rawID = message[WatchPenMessageKey.operationID] as? String,
              let id = UUID(uuidString: rawID),
              let stored = message[WatchPenMessageKey.stored] as? Bool else { return nil }
        self.id = id
        self.stored = stored
        self.error = message[WatchPenMessageKey.error] as? String
    }

    var failureMessage: String {
        switch error {
        case "invalidOperation", "conflictingOperation", "invalidTreatment":
            return "iPhone afviste registreringen · kontrollér mængder og profil. Den er bevaret på uret"
        default:
            return "iPhone kunne ikke gemme registreringen endnu · prøver igen"
        }
    }
}

enum WatchManualTreatmentKind: String, Codable, Equatable {
    // These wire values are permanent: older queued insulin/carbs entries retain their meaning.
    case insulin
    case carbs
    case basalInjection
    // Distinct wire kind: a pre-follow-up iPhone must reject and retain this
    // rather than silently saving an ordinary meal without the rescue marker.
    case rescueCarbs

    enum DecodingError: Error { case unsupportedKind }

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        guard let kind = Self(rawValue: value) else { throw DecodingError.unsupportedKind }
        self = kind
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    var title: String {
        switch self {
        case .insulin: return "Bolus (hurtigtvirkende)"
        case .carbs: return "Kulhydrat"
        case .rescueCarbs: return "Mod lavt blodsukker"
        case .basalInjection: return "Basal (langtidsvirkende)"
        }
    }

    var unit: String {
        switch self {
        case .insulin, .basalInjection: return "U"
        case .carbs, .rescueCarbs: return "g"
        }
    }

    var confirmationDescription: String {
        switch self {
        case .insulin: return "U bolus (hurtigtvirkende) taget"
        case .carbs: return "g kulhydrat spist"
        case .rescueCarbs: return "g taget mod lavt blodsukker"
        case .basalInjection: return "U basal (langtidsvirkende) taget"
        }
    }

    var validationMessage: String {
        switch self {
        case .insulin: return "Angiv over 0 og højst 200 U"
        case .carbs, .rescueCarbs: return "Angiv over 0 og højst 500 g"
        case .basalInjection: return "Angiv hele enheder fra 1 til 200 U"
        }
    }

    func isValidAmount(_ amount: Double) -> Bool {
        guard amount.isFinite, amount > 0 else { return false }
        switch self {
        case .insulin: return amount <= 200
        case .carbs, .rescueCarbs: return amount <= 500
        case .basalInjection: return amount <= 200 && amount.rounded(.towardZero) == amount
        }
    }
}

struct WatchManualTreatment: Codable, Equatable, Identifiable {
    let id: UUID
    let recordedAt: Date
    let kind: WatchManualTreatmentKind
    let amount: Double

    func isValid(at now: Date = Date()) -> Bool {
        let timestamp = recordedAt.timeIntervalSince1970
        return kind.isValidAmount(amount) && timestamp.isFinite && timestamp >= 0 &&
            recordedAt <= now.addingTimeInterval(kind == .rescueCarbs ? 0 : 60 * 60)
    }

    var displayDescription: String { "\(amount.formatted()) \(kind.confirmationDescription)" }
}

/// A reminder is never a dosing clearance. Retain the original time across
/// offline delivery, receipt replay and reopening; only the phone can clear it.
struct WatchLowCheck: Codable, Equatable {
    let id: String
    let takenAt: Date
    let dueAt: Date
    let grams: Double

    static let legacyID = "xdrip.watch.pendingLowCheck"
    var notificationID: String { Self.legacyID + "." + id }
    var token: TimeInterval { dueAt.timeIntervalSinceReferenceDate }

    private static func ordered(_ checks: [Self]) -> [Self] {
        checks.sorted { $0.dueAt == $1.dueAt ? $0.id < $1.id : $0.dueAt < $1.dueAt }
    }

    private static func pendingChecks(_ pending: [WatchManualTreatment]) -> [Self] {
        pending.filter { $0.kind == .rescueCarbs }.map {
            Self(id: "watch:" + $0.id.uuidString, takenAt: $0.recordedAt,
                 dueAt: $0.recordedAt.addingTimeInterval(15 * 60), grams: $0.amount)
        }
    }

    static func next(in pending: [WatchManualTreatment], phone: Self?) -> Self? {
        ordered(pendingChecks(pending) + [phone].compactMap { $0 }).first
    }

    func isDue(at date: Date) -> Bool { date >= dueAt }

    /// A receipt for storing a treatment is not an acknowledgement of scheduling.
    /// Keep a separate deadline for every offline event, including while an older
    /// phone check is open. The phone owns only the exact accepted reminders.
    static func localReminders(in pending: [WatchManualTreatment], phone: WatchLowStatus?) -> [Self] {
        var local = [String: Self]()
        for item in pendingChecks(pending) { local[item.id] = item }
        if let phone {
            var remote = phone.watchReminders ?? []
            if let first = phone.check, first.id.hasPrefix("watch:") {
                remote.append(.init(check: first, scheduled: phone.reminderIsScheduled))
            }
            for item in remote where item.check.id.hasPrefix("watch:") {
                if let before = local[item.check.id], before.dueAt < item.check.dueAt { continue }
                local[item.check.id] = item.scheduled && !phone.unavailable ? nil : item.check
            }
        }
        return ordered(Array(local.values))
    }

    static func localReminder(in pending: [WatchManualTreatment], phone: WatchLowStatus?) -> Self? {
        localReminders(in: pending, phone: phone).first
    }

    /// Reconcile actual system requests on activation and after transfer. Never
    /// cancel before adding a replacement or move the deadline on a retry.
    @MainActor static func reconcile(_ checks: [Self], pending: [String: TimeInterval],
        now: () -> Date, add: (Self, TimeInterval) async throws -> Void, remove: ([String]) -> Void) async -> Bool {
        let desired = Set(checks.map(\.notificationID))
        var ok = true
        for check in checks {
            guard !Task.isCancelled else { return false }
            let remaining = check.dueAt.timeIntervalSince(now())
            guard remaining > 0, pending[check.notificationID] != check.token else { continue }
            do { try await add(check, remaining) } catch { ok = false }
        }
        guard !Task.isCancelled else { return false }
        let obsolete = pending.keys.filter {
            $0 == legacyID ? ok : ($0.hasPrefix(legacyID + ".") && !desired.contains($0))
        }
        if !obsolete.isEmpty { remove(obsolete) }
        return ok
    }
}

struct WatchLowReminder: Equatable, Codable {
    let check: WatchLowCheck
    let scheduled: Bool
}

struct WatchLowStatus: Codable, Equatable {
    static let key = "watchLowStatus.v1"
    let generatedAt: Date
    var check: WatchLowCheck?
    let unavailable: Bool
    let lowAt: Date?
    let lowMgdl: Double?
    var possibleDuplicate = false
    var reminderIsScheduled = false
    var watchReminders: [WatchLowReminder]? = nil

    /// Saving an intake and taking over its deadline are independent acknowledgements.
    /// A check may stay on the Watch when iPhone scheduling fails.
    func accountsFor(_ treatment: WatchManualTreatment, at now: Date) -> Bool {
        guard treatment.kind == .rescueCarbs else { return true }
        guard !unavailable else { return false }
        let deadline = treatment.recordedAt.addingTimeInterval(15 * 60)
        if now >= deadline { return true }
        let id = "watch:" + treatment.id.uuidString
        let checks = [check].compactMap { $0 } + (watchReminders ?? []).map(\.check)
        return checks.contains { $0.id == id && $0.dueAt <= deadline }
    }

    // Keep this aligned with the phone's raw-value threshold and freshness window.
    static func currentLow(_ mgdl: Double, measuredAt: Date, at now: Date) -> Bool {
        (20...600).contains(mgdl) && mgdl < 3.9 / ConstantsBloodGlucose.mgDlToMmoll &&
            (0...330).contains(now.timeIntervalSince(measuredAt))
    }

    func blocksSuggestion(at now: Date) -> Bool {
        unavailable || check != nil || possibleDuplicate ||
            lowAt.map { (0...330).contains(now.timeIntervalSince($0)) } == true
    }
    var encoded: String? { (try? JSONEncoder().encode(self))?.base64EncodedString() }

    static func decode(_ value: Any?, after prior: Self?, at now: Date = Date()) -> Self? {
        guard let string = value as? String, string.count < 4096,
              let data = Data(base64Encoded: string),
              let status = try? JSONDecoder().decode(Self.self, from: data),
              status.generatedAt <= now.addingTimeInterval(20),
              (status.lowAt == nil) == (status.lowMgdl == nil),
              status.generatedAt > (prior?.generatedAt ?? .distantPast) else { return nil }
        if let date = status.lowAt, let value = status.lowMgdl,
           !currentLow(value, measuredAt: date, at: status.generatedAt) { return nil }
        func valid(_ check: WatchLowCheck) -> Bool {
            !check.id.isEmpty && check.id.count <= 100 && check.takenAt <= status.generatedAt &&
                (1...3600).contains(check.dueAt.timeIntervalSince(check.takenAt)) &&
                WatchManualTreatmentKind.rescueCarbs.isValidAmount(check.grams)
        }
        if let check = status.check, !valid(check) { return nil }
        if let reminders = status.watchReminders {
            var seen = Set<String>()
            for item in reminders {
                guard valid(item.check), item.check.id.hasPrefix("watch:"),
                      seen.insert(item.check.id).inserted else { return nil }
                if let first = status.check, first.id == item.check.id,
                   (item.check != first || status.reminderIsScheduled != item.scheduled) { return nil }
            }
        }
        return status
    }
}

/// The durable queue fails closed on unknown/future types instead of silently dropping them.
/// A downgrade or interrupted write must never overwrite the only unacknowledged record.
enum WatchManualTreatmentQueue {
    private struct Contents: Codable {
        let version: Int
        var manualTreatments: [WatchManualTreatment]
        var bolusOperations: [WatchBolusOperation]

        init(manualTreatments: [WatchManualTreatment] = [], bolusOperations: [WatchBolusOperation] = []) {
            version = 2
            self.manualTreatments = manualTreatments
            self.bolusOperations = bolusOperations
        }
    }

    private static func readContents(from url: URL) throws -> Contents {
        guard FileManager.default.fileExists(atPath: url.path) else { return Contents() }
        let data = try Data(contentsOf: url)
        let object = try JSONSerialization.jsonObject(with: data, options: [])
        // The old top-level array can include basal injections. Decode it before any
        // migration, and never rewrite an unreadable or future queue.
        if object is [Any] {
            return Contents(manualTreatments: try JSONDecoder().decode([WatchManualTreatment].self, from: data))
        }
        guard let dictionary = object as? [String: Any],
              Set(dictionary.keys).isSubset(of: ["version", "manualTreatments", "bolusOperations"]) else {
            throw QueueError.unsupportedVersion
        }
        let contents = try JSONDecoder().decode(Contents.self, from: data)
        guard contents.version == 2 else { throw QueueError.unsupportedVersion }
        return contents
    }

    enum QueueError: Error { case unsupportedVersion, conflictingContents }

    struct RecoveredContents {
        let manualTreatments: [WatchManualTreatment]
        let bolusOperations: [WatchBolusOperation]
    }

    /// A failed atomic write can have left either the previous or the new file on disk.
    /// Reconcile both with the last acknowledged in-memory queue before resuming delivery.
    /// Unknown/corrupt formats and conflicting UUID contents stay blocked and untouched.
    static func recover(manualTreatments: [WatchManualTreatment],
                        bolusOperations: [WatchBolusOperation], from url: URL) throws -> RecoveredContents {
        let disk = try readContents(from: url)
        let manual = try merging(disk.manualTreatments, manualTreatments)
        let bolus = try merging(disk.bolusOperations, bolusOperations)
        try write(Contents(manualTreatments: manual, bolusOperations: bolus), to: url)
        return RecoveredContents(manualTreatments: manual, bolusOperations: bolus)
    }

    private static func merging<Entry: Identifiable & Equatable>(_ disk: [Entry],
                                                                  _ pending: [Entry]) throws -> [Entry] {
        var contents: [Entry] = []
        var byID: [Entry.ID: Entry] = [:]
        for entry in disk + pending {
            if let prior = byID[entry.id] {
                guard prior == entry else { throw QueueError.conflictingContents }
            } else {
                byID[entry.id] = entry
                contents.append(entry)
            }
        }
        return contents
    }

    static func load(from url: URL) throws -> [WatchManualTreatment] {
        try readContents(from: url).manualTreatments
    }

    static func persist(_ treatments: [WatchManualTreatment], to url: URL) throws {
        // Also re-read before a write: an unreadable/future queue remains intact even if it
        // changed after startup. Never replace such a file with an empty/current-version queue.
        var contents = try readContents(from: url)
        contents.manualTreatments = treatments
        try write(contents, to: url)
    }

    static func loadBolusOperations(from url: URL) throws -> [WatchBolusOperation] {
        try readContents(from: url).bolusOperations
    }

    static func persistBolusOperations(_ operations: [WatchBolusOperation], to url: URL) throws {
        var contents = try readContents(from: url)
        contents.bolusOperations = operations
        try write(contents, to: url)
    }

    private static func write(_ contents: Contents, to url: URL) throws {
        let data = try JSONEncoder().encode(contents.bolusOperations.isEmpty
            ? QueueEncoding.legacy(contents.manualTreatments) : .combined(contents))
        try data.write(to: url, options: .atomic)
        // A dose operation must survive termination even when a legacy receipt
        // rewrites the same queue file after it was first stored.
        let handle = try FileHandle(forWritingTo: url)
        handle.synchronizeFile()
        handle.closeFile()
    }

    private enum QueueEncoding: Encodable {
        case legacy([WatchManualTreatment])
        case combined(Contents)

        func encode(to encoder: Encoder) throws {
            switch self {
            case .legacy(let entries): try entries.encode(to: encoder)
            case .combined(let contents): try contents.encode(to: encoder)
            }
        }
    }

    static func applying(_ receipt: WatchManualTreatmentReceipt,
                         to pending: [WatchManualTreatment]) -> [WatchManualTreatment] {
        guard receipt.stored else { return pending }
        return pending.filter { $0.id != receipt.id }
    }
}


/// A transport acknowledgement alone is not a durable phone-storage receipt.
struct WatchManualTreatmentReceipt {
    let id: UUID
    let stored: Bool
    let error: String?

    init?(_ message: [String: Any]) {
        guard let rawID = message[WatchManualTreatmentMessageKey.treatmentID] as? String,
              let id = UUID(uuidString: rawID),
              let stored = message[WatchManualTreatmentMessageKey.stored] as? Bool else { return nil }
        self.id = id
        self.stored = stored
        self.error = message[WatchManualTreatmentMessageKey.error] as? String
    }

    var failureMessage: String {
        switch error {
        case "invalidTreatment", "unsupportedTreatmentKind":
            return "iPhone afviste behandlingstypen eller mængden · opdatér begge apps. Registreringen er bevaret på uret"
        default:
            return "iPhone kunne ikke gemme behandlingen endnu · prøver igen"
        }
    }
}

enum LibreWatchMessageKey {
    static let session = "libreWatchDirectSession"
    static let command = "libreWatchDirectCommand"
    static let sessionID = "libreWatchDirectSessionID"
    static let unlockCounter = "libreWatchDirectUnlockCounter"
    static let success = "libreWatchDirectSuccess"
    static let error = "libreWatchDirectError"
    static let ownership = "libreWatchDirectOwnership"
    static let reading = "libreWatchDirectReading"
    static let calibration = "libreWatchCalibrationSnapshot"
    static let diagnosticEvent = "libreWatchDiagnosticEvent"
    static let deliveryOutcome = "libreWatchDeliveryOutcome"
    static let releaseCutoff = "libreWatchReleaseCutoff"
    static let handoffSnapshot = "libreWatchHandoffSnapshot"
    static let persistedHandoffRevision = "libreWatchHandoffRevision.v1"
    static let deliveryItemID = "libreWatchDeliveryItemID"
    static let deliveryReceiptID = "libreWatchDeliveryReceiptID"
    static let durableReceipt = "libreWatchDurableReceipt"
    static let persistedInstallationID = "libreWatchInstallationID.v1"
    static let alarmSettings = "libreWatchAlarmSettings"
    static let alarmSettingsRevision = "libreWatchAlarmSettingsRevision"
    static let alarmsReady = "libreWatchAlarmsReady"
    static let alarmDelegation = "libreWatchAlarmDelegation"
    static let alarmState = "libreWatchAlarmState"
    static let offlineTakeover = "libreWatchOfflineTakeover"
    static let offlineTakeoverReceipt = "libreWatchOfflineTakeoverReceipt"

    static let persistedSession = "libreWatchDirectPersistedSession.v2"
    static let persistedOwnership = "libreWatchDirectPersistedOwnership.v2"
    static let persistedCalibration = "libreWatchCalibrationSnapshot.v1"
    static let persistedReading = "libreWatchDirectPersistedReading.v2"
    static let legacyPersistedReading = "libreWatchDirectPersistedReading.v1"
    static let persistedOutbox = "libreWatchConnectivityOutbox.v1"
    static let persistedDiagnosticReceipts = "libreWatchDiagnosticReceipts.v1"
    static let persistedDiagnosticJournal = "libreWatchDiagnosticJournal.v1"
    static let persistedRecoveryAttempt = "libreWatchRecoveryAttempt.v1"
    static let persistedReleaseReceipt = "libreWatchReleaseReceipt.v1"
    static let persistedPhoneReturn = "libreWatchPendingPhoneReturn.v1"
    static let persistedOfflineTakeover = "libreWatchOfflineTakeover.v1"
    static let persistedOfflineTakeoverReceipt = "libreWatchOfflineTakeoverReceipt.v1"
    static let persistedOfflineTakeoverOfferID = "libreWatchOfflineTakeoverOfferID.v1"
    static let persistedOwnershipRevision = "libreWatchOwnershipRevision.v1"
}

enum LibreWatchCommand: String, Codable {
    case acknowledgeSession
    case requestOwnership
    case claimOfflineOwnership
    case releaseOwnership
    case updateUnlockCounter
    case submitReading
    case reportDiagnostic
}

/// Exactly one device may own the Libre Bluetooth connection at a time.
enum LibreWatchOwnership: String, Codable, Equatable {
    case iphone
    case releasingToWatch
    case watch
    case releasingToPhone
    case recovery

    func canTransition(to next: LibreWatchOwnership) -> Bool {
        switch (self, next) {
        case (.iphone, .releasingToWatch),
             (.releasingToWatch, .watch),
             (.releasingToWatch, .iphone),
             (.watch, .releasingToPhone),
             (.releasingToPhone, .iphone),
             (.releasingToPhone, .watch),
             (_, .recovery),
             (.recovery, .iphone),
             (.recovery, .watch):
            return true
        default:
            return self == next
        }
    }
}

/// Resolves persisted ownership before the iPhone creates its Core Bluetooth central.
/// Interrupted transfers stay conservatively with Watch; only an explicit, completed
/// `.iphone` state or a proven sensor change permits the phone connection to start.
struct LibreWatchPhoneStartupDecision: Equatable {
    let session: LibreWatchDirectSession?
    let ownership: LibreWatchOwnership
    let phoneConnectionIsBlocked: Bool

    static func resolve(
        persistedOwnership: LibreWatchOwnership,
        persistedSession: LibreWatchDirectSession?,
        activeSensorUID: Data?,
        activePatchInfo: Data?
    ) -> LibreWatchPhoneStartupDecision {
        guard let persistedSession, persistedSession.isValid else {
            return LibreWatchPhoneStartupDecision(
                session: nil,
                ownership: .iphone,
                phoneConnectionIsBlocked: false
            )
        }

        let sensorIsKnownToDiffer = activeSensorUID.map { $0 != persistedSession.sensorUID } ?? false
            || activePatchInfo.map { $0 != persistedSession.patchInfo } ?? false
        guard !sensorIsKnownToDiffer else {
            return LibreWatchPhoneStartupDecision(
                session: persistedSession,
                ownership: .iphone,
                phoneConnectionIsBlocked: false
            )
        }

        guard persistedOwnership != .iphone else {
            return LibreWatchPhoneStartupDecision(
                session: persistedSession,
                ownership: .iphone,
                phoneConnectionIsBlocked: false
            )
        }

        return LibreWatchPhoneStartupDecision(
            session: persistedSession,
            ownership: .watch,
            phoneConnectionIsBlocked: true
        )
    }
}

enum LibreWatchDiagnosticEventKind: String, Codable, Equatable {
    case disconnected
    case recoveryStarted
    case recoverySucceeded
    case recoveryFailed
    case extendedRuntimeWillExpire
    case extendedRuntimeInvalidated
    case lifecycleChanged
    case bluetoothAction
    case coreBluetoothCallback
    case frameProgress
    case callbackRejected
    case journalRotated
}

/// Preserve a bounded Apple system error domain in runtime diagnostics without exporting
/// free-form NSError descriptions or accepting arbitrary strings from another process.
enum LibreWatchDiagnosticErrorDomain {
    private static let known: Set<String> = [
        "CBErrorDomain", "CBATTErrorDomain", "WKErrorDomain", "WCErrorDomain",
        "WKExtendedRuntimeSessionErrorDomain"
    ]
    private static let runtimeFoundationDomains: Set<String> = [
        "NSCocoaErrorDomain", "NSPOSIXErrorDomain", "NSOSStatusErrorDomain"
    ]
    private static let systemDomainCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-"
    )

    static func export(_ domain: String?, for kind: LibreWatchDiagnosticEventKind) -> String? {
        guard let domain else { return nil }
        if known.contains(domain) { return domain }
        guard kind == .extendedRuntimeInvalidated else { return "other" }
        if runtimeFoundationDomains.contains(domain) { return domain }
        guard domain.hasPrefix("com.apple."), domain.utf8.count <= 128,
              domain.count > "com.apple.".count,
              domain.unicodeScalars.allSatisfy({ systemDomainCharacters.contains($0) })
        else { return "other" }
        return domain
    }
}

/// Return diagnostics are not BLE recovery attempts. Keep the wire event kind compatible
/// with older phones; this optional, typed context adds no ownership or transport authority.
struct LibreWatchReturnDiagnostic: Codable, Equatable {
    enum Origin: String, Codable { case user, sensorChanged }
    enum Stage: String, Codable {
        case requested, preflightRejected, disconnectRequested, awaitingDisconnection
        case disconnectionConfirmed, releasePreparing, releaseSent
        case replyAccepted, replyRejected, snapshotRejected, transportFailed
        case completed, failed
    }

    enum Reason: String, Codable {
        case notWatchOwner, notActivated, phoneUnreachable, noSession
        case currentPeripheralConnected, retiredPeripheralConnected
        case staleSnapshot, phoneRejected, transportError, authoritativeSnapshot
    }

    let attemptID: UUID
    let startedAt: Date
    let initialGeneration: UUID
    let origin: Origin
    let stage: Stage
    // WCSessionActivationState raw value; no WatchConnectivity dependency in shared tests.
    let activationState: Int
    let reachable: Bool
    let reason: Reason?

    func summary(formatDate: (Date) -> String) -> String {
        ["returnAttempt=\(attemptID.uuidString)", "returnStarted=\(formatDate(startedAt))",
         "returnGeneration=\(initialGeneration.uuidString)", "returnOrigin=\(origin.rawValue)", "returnStage=\(stage.rawValue)",
         "wcActivation=\(activationState)", "wcReachable=\(reachable)",
         "returnReason=\(reason?.rawValue ?? "none")"].joined(separator: " ")
    }
}

struct LibreWatchReturnAttempt {
    let id: UUID
    let startedAt: Date
    let generation: UUID
    let sessionID: UUID?
    let origin: LibreWatchReturnDiagnostic.Origin

    init(id: UUID = UUID(), startedAt: Date, generation: UUID, sessionID: UUID?,
         origin: LibreWatchReturnDiagnostic.Origin = .user) {
        self.id = id
        self.startedAt = startedAt
        self.generation = generation
        self.sessionID = sessionID
        self.origin = origin
    }

    func diagnostic(
        _ stage: LibreWatchReturnDiagnostic.Stage,
        activationState: Int,
        reachable: Bool,
        reason: LibreWatchReturnDiagnostic.Reason? = nil
    ) -> LibreWatchReturnDiagnostic {
        LibreWatchReturnDiagnostic(attemptID: id, startedAt: startedAt,
            initialGeneration: generation, origin: origin, stage: stage, activationState: activationState,
            reachable: reachable, reason: reason)
    }

    /// The collector's actual preflight: persist intent even when no Bluetooth action is
    /// allowed. The injected action makes ordering/guard tests independent of a BLE radio.
    static func performPreflight(
        ownership: LibreWatchOwnership,
        activated: Bool,
        reachable: Bool,
        record: (LibreWatchReturnDiagnostic.Stage, LibreWatchReturnDiagnostic.Reason?) -> Void,
        disconnect: () -> Void
    ) -> LibreWatchReturnDiagnostic.Reason? {
        record(.requested, nil)
        let failure: LibreWatchReturnDiagnostic.Reason?
        if ownership != .watch { failure = .notWatchOwner }
        else if !activated { failure = .notActivated }
        else if !reachable { failure = .phoneUnreachable }
        else { failure = nil }
        if let failure {
            record(.preflightRejected, failure)
        } else {
            disconnect()
        }
        return failure
    }
}

enum LibreWatchApplicationState: String, Codable, Equatable {
    case active
    case inactive
    case background

    var applicationIsActive: Bool { self == .active }
}

enum LibreWatchRecoveryReconcileSource: String, Codable, Equatable {
    case initialPreparation
    case sceneActivation
    case sceneDeactivation
    case sceneInactive
    case sceneBackground
    case extendedRuntimeStarted
    case extendedRuntimeWillExpire
    case extendedRuntimeInvalidated
    case centralStateUpdate
    case stateRestoration
    case didConnect
    case didFailToConnect
    case didDisconnect
    case gattCallback
    case healthTimer
    case executionBudgetExpired
    case cancellationWatchdog
    case bleNotification

    var grantsEventDrivenBluetoothAction: Bool {
        switch self {
        case .centralStateUpdate, .stateRestoration, .didConnect, .didFailToConnect,
             .didDisconnect, .gattCallback, .bleNotification:
            return true
        default:
            return false
        }
    }
}

/// Records whether reconnect state came from Apple's modern callback or from the legacy
/// delegate's observation of `CBPeripheral.state`.
enum LibreWatchReconnectObservationSource: String, Codable, Equatable {
    case modernCallback
    case peripheralStateObservation
}

struct LibreWatchRecoveryAttemptContext: Codable, Equatable {
    let attemptID: UUID
    let originalTrigger: String
    let startedAt: Date
    let generation: UUID
    let sessionID: UUID
    let sensorIdentity: String

    init(
        attemptID: UUID = UUID(),
        originalTrigger: String,
        startedAt: Date,
        generation: UUID,
        sessionID: UUID,
        sensorIdentity: String
    ) {
        self.attemptID = attemptID
        self.originalTrigger = originalTrigger
        self.startedAt = startedAt
        self.generation = generation
        self.sessionID = sessionID
        self.sensorIdentity = sensorIdentity
    }
}

struct LibreWatchRecoveryAttemptState: Codable, Equatable {
    private(set) var context: LibreWatchRecoveryAttemptContext?
    private(set) var failureWasReported = false

    @discardableResult
    mutating func begin(_ candidate: LibreWatchRecoveryAttemptContext) -> LibreWatchRecoveryAttemptContext? {
        guard context == nil else { return nil }
        context = candidate
        failureWasReported = false
        return candidate
    }

    mutating func reportFailure() -> LibreWatchRecoveryAttemptContext? {
        guard let context, !failureWasReported else { return nil }
        failureWasReported = true
        return context
    }

    mutating func finishSuccess() -> LibreWatchRecoveryAttemptContext? {
        guard let context else { return nil }
        self.context = nil
        failureWasReported = false
        return context
    }

    mutating func invalidate() {
        context = nil
        failureWasReported = false
    }
}

/// Captured from the actual runtime session before the collector releases it. These are
/// observations, not a promise of execution time; an absent error differs from an old event.
struct LibreWatchRuntimeDiagnostic: Codable, Equatable {
    let state: Int
    let startedAt: Date?
    let expiresAt: Date?
    let errorPresent: Bool?
}

enum LibreWatchCallbackKind: String, Codable, Equatable {
    case centralState, restoration, discovery, connect, failedConnect
    case disconnectLegacy, disconnectModern, modifiedServices, services, characteristics
    case notifications, unlock, value, rssi
}

enum LibreWatchCallbackWorkStage: String, Codable, CaseIterable {
    case deliveryEvidence, outboxPersistence, localPublication, transport, other

    fileprivate var index: Int {
        switch self {
        case .deliveryEvidence: return 0
        case .outboxPersistence: return 1
        case .localPublication: return 2
        case .transport: return 3
        case .other: return 4
        }
    }
}

struct LibreWatchCallbackWorkStageTiming: Codable, Equatable {
    let stage: LibreWatchCallbackWorkStage
    let elapsedSeconds: TimeInterval
    /// Calls to the measured operation, not a count of physical writes or deliveries.
    let calls: Int

    static let maximumCalls = 1_000_000

    var isValid: Bool {
        elapsedSeconds.isFinite && elapsedSeconds >= 0 && calls >= 0 && calls <= Self.maximumCalls
    }
}

struct LibreWatchCallbackWorkBreakdown: Codable, Equatable {
    let decodedPayloadID: UUID?
    let stages: [LibreWatchCallbackWorkStageTiming]

    var totalSeconds: TimeInterval { stages.reduce(0) { $0 + $1.elapsedSeconds } }
    var isValid: Bool {
        !stages.isEmpty && stages.count <= LibreWatchCallbackWorkStage.allCases.count &&
            Set(stages.map(\.stage)).count == stages.count && stages.allSatisfy(\.isValid) &&
            totalSeconds.isFinite
    }
}

/// Only the owning main-thread callback may use this fixed-size accumulator. Nested
/// operations are exclusive: evidence written inside transport is charged to evidence.
/// No I/O, timers or per-stage diagnostic events are introduced by the measurements.
final class LibreWatchCallbackWorkProfiler {
    static let shared = LibreWatchCallbackWorkProfiler()

    private final class Sample {
        var lastUptime: TimeInterval
        var stageIndex = LibreWatchCallbackWorkStage.other.index
        var elapsed = Array(repeating: TimeInterval(0), count: LibreWatchCallbackWorkStage.allCases.count)
        var calls = Array(repeating: 0, count: LibreWatchCallbackWorkStage.allCases.count)
        var decodedPayloadID: UUID?
        var invalid = false

        init(at uptime: TimeInterval) {
            lastUptime = uptime
        }

        func advance(to uptime: TimeInterval) -> Bool {
            guard !invalid, uptime.isFinite, uptime >= lastUptime else {
                invalid = true
                return false
            }
            let updated = elapsed[stageIndex] + (uptime - lastUptime)
            guard updated.isFinite, updated >= 0 else {
                invalid = true
                return false
            }
            elapsed[stageIndex] = updated
            lastUptime = uptime
            return true
        }
    }

    private let clock: () -> TimeInterval
    private let isOwnerThread: () -> Bool
    private var active: Sample?

    init(clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         isOwnerThread: @escaping () -> Bool = { Thread.isMainThread }) {
        self.clock = clock
        self.isOwnerThread = isOwnerThread
    }

    func begin(at uptime: TimeInterval) {
        guard isOwnerThread() else { return }
        guard active == nil, uptime.isFinite, uptime >= 0 else { return }
        active = Sample(at: uptime)
    }

    func measure<T>(_ stage: LibreWatchCallbackWorkStage, _ body: () throws -> T) rethrows -> T {
        // The thread check must precede even reading `active`: other WCSession queues
        // share the instrumented store but must neither race nor affect this sample.
        guard isOwnerThread() else { return try body() }
        guard let sample = active, !sample.invalid else { return try body() }
        guard sample.advance(to: clock()) else { return try body() }
        let index = stage.index
        guard sample.calls[index] < LibreWatchCallbackWorkStageTiming.maximumCalls else {
            sample.invalid = true
            return try body()
        }
        let previousStage = sample.stageIndex
        sample.calls[index] += 1
        sample.stageIndex = index
        defer {
            // Identity fences a finish/reset performed by a reentrant body. Its defer
            // must never add time to a newly begun callback.
            if isOwnerThread(), active === sample, !sample.invalid {
                _ = sample.advance(to: clock())
                sample.stageIndex = previousStage
            }
        }
        return try body()
    }

    func correlate(decodedPayloadID: UUID) {
        guard isOwnerThread() else { return }
        active?.decodedPayloadID = decodedPayloadID
    }

    func finish(at uptime: TimeInterval) -> LibreWatchCallbackWorkBreakdown? {
        guard isOwnerThread() else { return nil }
        defer { active = nil }
        guard let sample = active, sample.advance(to: uptime) else { return nil }
        let result = LibreWatchCallbackWorkBreakdown(decodedPayloadID: sample.decodedPayloadID,
            stages: LibreWatchCallbackWorkStage.allCases.map {
                LibreWatchCallbackWorkStageTiming(stage: $0, elapsedSeconds: sample.elapsed[$0.index],
                    calls: sample.calls[$0.index])
            })
        return result.isValid ? result : nil
    }
}

/// Monotonic elapsed time inside a delivered delegate callback, not CPU time or time spent
/// waiting for watchOS to deliver it. No timer or additional diagnostic event is required.
struct LibreWatchCallbackTiming: Codable, Equatable {
    let kind: LibreWatchCallbackKind
    let startedAt: Date
    let workSeconds: TimeInterval
    let diagnosticFlushSeconds: TimeInterval
    let workBreakdown: LibreWatchCallbackWorkBreakdown?

    init(kind: LibreWatchCallbackKind, startedAt: Date, workSeconds: TimeInterval,
         diagnosticFlushSeconds: TimeInterval, workBreakdown: LibreWatchCallbackWorkBreakdown? = nil) {
        self.kind = kind
        self.startedAt = startedAt
        self.workSeconds = workSeconds
        self.diagnosticFlushSeconds = diagnosticFlushSeconds
        self.workBreakdown = workBreakdown
    }

    var elapsedSeconds: TimeInterval { workSeconds + diagnosticFlushSeconds }
    var isValid: Bool {
        workSeconds.isFinite && workSeconds >= 0 &&
            diagnosticFlushSeconds.isFinite && diagnosticFlushSeconds >= 0 && elapsedSeconds.isFinite &&
            (workBreakdown.map { $0.isValid && $0.totalSeconds - workSeconds <= 0.000001 } ?? true)
    }
}

struct LibreWatchCallbackTimingSummary: Codable, Equatable {
    let completedCount: UInt64
    let last: LibreWatchCallbackTiming
    let longest: LibreWatchCallbackTiming

    var isValid: Bool {
        completedCount > 0 && last.isValid && longest.isValid && longest.elapsedSeconds >= last.elapsedSeconds
    }
}

struct LibreWatchCallbackTimingTracker {
    private var active: (kind: LibreWatchCallbackKind, date: Date, uptime: TimeInterval)?
    private(set) var summary: LibreWatchCallbackTimingSummary?

    mutating func begin(_ kind: LibreWatchCallbackKind, at date: Date, uptime: TimeInterval) {
        guard active == nil, uptime.isFinite else { return }
        active = (kind, date, uptime)
    }

    func elapsed(at uptime: TimeInterval) -> TimeInterval? {
        guard let active, uptime.isFinite, uptime >= active.uptime else { return nil }
        return uptime - active.uptime
    }

    mutating func finish(workFinishedAt: TimeInterval, flushFinishedAt: TimeInterval,
                         workBreakdown: LibreWatchCallbackWorkBreakdown? = nil) {
        defer { active = nil }
        guard let active,
              workFinishedAt.isFinite, flushFinishedAt.isFinite,
              workFinishedAt >= active.uptime, flushFinishedAt >= workFinishedAt else { return }
        let timing = LibreWatchCallbackTiming(kind: active.kind, startedAt: active.date,
            workSeconds: workFinishedAt - active.uptime,
            diagnosticFlushSeconds: flushFinishedAt - workFinishedAt,
            workBreakdown: workBreakdown)
        guard timing.isValid else { return }
        let longest = summary.map { $0.longest.elapsedSeconds >= timing.elapsedSeconds ? $0.longest : timing } ?? timing
        summary = LibreWatchCallbackTimingSummary(completedCount: (summary?.completedCount ?? 0) + 1,
            last: timing, longest: longest)
    }
}

/// Diagnostic observations only. Request/callback times are distinct; receipt/export time
/// must never turn an old radio observation into a fresh sample.
struct LibreWatchRSSIDiagnostic: Codable, Equatable {
    enum Source: String, Codable { case discoveryRSSI, connectedRSSI }
    enum Outcome: String, Codable { case observed, requested, succeeded, failed, unavailable, stale }
    let source: Source
    let outcome: Outcome
    let rssi: Int?
    let observedAt: Date
    let observedContinuousSeconds: TimeInterval
    let requestID: UUID?
    let requestedAt: Date?
    let requestElapsedSeconds: TimeInterval?
    let decodedPayloadID: UUID?
    let sessionID: UUID
    let centralInstanceID: UUID
    let connectionInstanceID: UUID?
    let generation: UUID

    // Bluetooth Core, Vol 4, Part E, 7.5.4: LE RSSI is -127...+20 dBm;
    // 127 means unavailable. CoreBluetooth's current discovery header also reserves 127.
    // https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/Core-54/out/en/host-controller-interface/host-controller-interface-functional-specification.html
    static func validRSSI(_ value: Int) -> Int? {
        (-127 ... 20).contains(value) ? value : nil
    }

    var isValid: Bool {
        guard observedAt.timeIntervalSinceReferenceDate.isFinite,
              observedContinuousSeconds.isFinite, observedContinuousSeconds >= 0,
              rssi.map({ Self.validRSSI($0) != nil }) ?? true,
              requestedAt.map({ $0.timeIntervalSinceReferenceDate.isFinite }) ?? true,
              requestElapsedSeconds.map({ $0.isFinite && $0 >= 0 }) ?? true else { return false }
        switch source {
        case .discoveryRSSI:
            return (outcome == .observed || outcome == .unavailable) &&
                (outcome == .observed) == (rssi != nil) && requestID == nil &&
                requestedAt == nil && requestElapsedSeconds == nil && decodedPayloadID == nil &&
                connectionInstanceID == nil
        case .connectedRSSI:
            guard requestID != nil, requestedAt != nil, decodedPayloadID != nil,
                  connectionInstanceID != nil else { return false }
            switch outcome {
            case .requested: return rssi == nil && requestElapsedSeconds == nil
            case .succeeded: return rssi != nil && requestElapsedSeconds.map { $0 <= 60 } == true
            case .failed, .unavailable: return rssi == nil && requestElapsedSeconds.map { $0 <= 60 } == true
            case .stale: return requestElapsedSeconds != nil
            case .observed: return false
            }
        }
    }
}

/// No timer or recovery effects. A pending native request is retained across link/session
/// changes until its callback drains: Core Bluetooth supplies no request token, so clearing
/// it on disconnect could misattribute an old reply to a new request on the same object.
final class LibreWatchRSSIMonitor<Peripheral: AnyObject> {
    struct Context: Equatable {
        let sessionID: UUID
        let sensorUID: Data // comparison only; never exported
        let centralInstanceID: UUID
        let connectionInstanceID: UUID
        let generation: UUID
    }
    private struct Request {
        let peripheral: Peripheral
        let context: Context
        let diagnostic: LibreWatchRSSIDiagnostic
    }
    private var pending: Request?
    private var lastRequestContinuousSeconds: TimeInterval?
    var hasPendingRequest: Bool { pending != nil }

    func begin(peripheral: Peripheral, context: Context, payloadID: UUID,
               at: Date, continuousSeconds: TimeInterval) -> LibreWatchRSSIDiagnostic? {
        guard pending == nil, continuousSeconds.isFinite, continuousSeconds >= 0,
              lastRequestContinuousSeconds.map({ continuousSeconds - $0 >= 60 }) ?? true else { return nil }
        let diagnostic = LibreWatchRSSIDiagnostic(source: .connectedRSSI, outcome: .requested,
            rssi: nil, observedAt: at, observedContinuousSeconds: continuousSeconds, requestID: UUID(), requestedAt: at,
            requestElapsedSeconds: nil, decodedPayloadID: payloadID, sessionID: context.sessionID,
            centralInstanceID: context.centralInstanceID, connectionInstanceID: context.connectionInstanceID,
            generation: context.generation)
        guard diagnostic.isValid else { return nil }
        pending = Request(peripheral: peripheral, context: context, diagnostic: diagnostic)
        lastRequestContinuousSeconds = continuousSeconds
        return diagnostic
    }

    func complete(peripheral: Peripheral, currentContext: Context?, rssi: Int,
                  errorPresent: Bool, at: Date, continuousSeconds: TimeInterval) -> LibreWatchRSSIDiagnostic? {
        guard let request = pending, request.peripheral === peripheral,
              continuousSeconds.isFinite, continuousSeconds >= 0 else { return nil }
        pending = nil
        let original = request.diagnostic
        let elapsed = continuousSeconds - original.observedContinuousSeconds
        let validRSSI = LibreWatchRSSIDiagnostic.validRSSI(rssi)
        let outcome: LibreWatchRSSIDiagnostic.Outcome
        if currentContext != request.context || elapsed < 0 || elapsed > 60 {
            outcome = .stale
        } else if errorPresent {
            outcome = .failed
        } else {
            outcome = validRSSI == nil ? .unavailable : .succeeded
        }
        return LibreWatchRSSIDiagnostic(source: .connectedRSSI, outcome: outcome,
            rssi: errorPresent ? nil : validRSSI, observedAt: at, observedContinuousSeconds: continuousSeconds,
            requestID: original.requestID, requestedAt: original.requestedAt,
            requestElapsedSeconds: max(0, elapsed), decodedPayloadID: original.decodedPayloadID,
            sessionID: original.sessionID, centralInstanceID: original.centralInstanceID,
            connectionInstanceID: original.connectionInstanceID, generation: original.generation)
    }

    static func discovery(rssi: Int, peripheralName: String?, advertisedName: String?,
                          session: LibreWatchDirectSession?, centralInstanceID: UUID?, generation: UUID,
                          ownership: LibreWatchOwnership, bluetoothIsPoweredOn: Bool,
                          at: Date, continuousSeconds: TimeInterval) -> LibreWatchRSSIDiagnostic? {
        guard let session, session.isValid, let centralInstanceID,
              ownership == .watch, bluetoothIsPoweredOn,
              let name = peripheralName ?? advertisedName, session.matches(candidateName: name) else { return nil }
        let value = LibreWatchRSSIDiagnostic.validRSSI(rssi)
        let diagnostic = LibreWatchRSSIDiagnostic(source: .discoveryRSSI,
            outcome: value == nil ? .unavailable : .observed, rssi: value,
            observedAt: at, observedContinuousSeconds: continuousSeconds, requestID: nil, requestedAt: nil,
            requestElapsedSeconds: nil, decodedPayloadID: nil, sessionID: session.id,
            centralInstanceID: centralInstanceID, connectionInstanceID: nil, generation: generation)
        return diagnostic.isValid ? diagnostic : nil
    }
}

/// A bounded, privacy-safe Watch diagnostic. Sensor identity is derived on iPhone from
/// the validated session and never crosses as a raw peripheral identifier.
struct LibreWatchDiagnosticEvent: Codable, Equatable {
    var eventID: UUID?
    let kind: LibreWatchDiagnosticEventKind
    let isReconnecting: Bool?
    let errorCode: Int?
    // Optional so already queued events from older Watch builds still decode.
    let watchTimestamp: Date?
    let trigger: String?
    let applicationIsActive: Bool?
    let extendedRuntimeIsRunning: Bool?
    let runtimeKind: String?
    let batteryLevel: Double?
    let healthTimerTicks: Int?
    let peripheralState: String?
    let connectionPhase: String?
    let deadlinePhase: String?
    let deadlineAt: Date?
    let generation: UUID?
    let attemptID: UUID?
    let attemptStartedAt: Date?
    var sessionID: UUID?
    let sensorIdentity: String?
    let reconcileSource: LibreWatchRecoveryReconcileSource?
    let remainingExecutionBudget: TimeInterval?
    let runtimeInvalidationReason: Int?
    let runtimeError: String?
    let applicationState: LibreWatchApplicationState?
    let appVersion: String?
    let appBuild: String?
    let watchOSVersion: String?
    var sequenceNumber: UInt64?
    let bluetoothAction: String?
    let actionReason: String?
    let errorDomain: String?
    let technicalFrameAt: Date?
    let measurementAt: Date?
    let receivingBudgetDeadline: Date?
    var journalDroppedCount: UInt64?
    let bluetoothErrorClassification: String?
    let extendedRuntimeState: String?
    let extendedRuntimeStartRequested: Bool?
    let appCommit: String?
    let installationID: UUID?
    let ownership: LibreWatchOwnership?
    let unlockCounter: UInt16?
    let processID: UUID?
    let centralInstanceID: UUID?
    let connectionInstanceID: UUID?
    let reconnectObservationSource: LibreWatchReconnectObservationSource?
    var journalUnacknowledgedDropCount: UInt64?
    var alarmSettingsRevision: UInt64?
    var alarmEnabledKinds: [Int]?
    var alarmSnoozeAllUntil: Date?
    var alarmSnoozes: [Int: Date]?
    var alarmNotificationsAuthorized: Bool?
    var alarmDelegatedToWatch: Bool?
    var returnAttempt: LibreWatchReturnDiagnostic?
    var runtimeDiagnostic: LibreWatchRuntimeDiagnostic?
    var callbackElapsedSeconds: TimeInterval?
    var completedCallbackTiming: LibreWatchCallbackTimingSummary?
    var rssiDiagnostic: LibreWatchRSSIDiagnostic?

    var validatedRSSIDiagnostic: LibreWatchRSSIDiagnostic? {
        guard let rssiDiagnostic, rssiDiagnostic.isValid,
              sessionID == rssiDiagnostic.sessionID,
              centralInstanceID == rssiDiagnostic.centralInstanceID,
              connectionInstanceID == rssiDiagnostic.connectionInstanceID,
              generation == rssiDiagnostic.generation,
              watchTimestamp == rssiDiagnostic.observedAt else { return nil }
        return rssiDiagnostic
    }

    init(
        eventID: UUID? = UUID(),
        kind: LibreWatchDiagnosticEventKind,
        isReconnecting: Bool? = nil,
        errorCode: Int? = nil,
        watchTimestamp: Date? = Date(),
        trigger: String? = nil,
        applicationIsActive: Bool? = nil,
        extendedRuntimeIsRunning: Bool? = nil,
        runtimeKind: String? = nil,
        batteryLevel: Double? = nil,
        healthTimerTicks: Int? = nil,
        peripheralState: String? = nil,
        connectionPhase: String? = nil,
        deadlinePhase: String? = nil,
        deadlineAt: Date? = nil,
        generation: UUID? = nil,
        attemptID: UUID? = nil,
        attemptStartedAt: Date? = nil,
        sessionID: UUID? = nil,
        sensorIdentity: String? = nil,
        reconcileSource: LibreWatchRecoveryReconcileSource? = nil,
        remainingExecutionBudget: TimeInterval? = nil,
        runtimeInvalidationReason: Int? = nil,
        runtimeError: String? = nil,
        applicationState: LibreWatchApplicationState? = nil,
        appVersion: String? = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
        appBuild: String? = Bundle.main.infoDictionary?["CFBundleVersion"] as? String,
        watchOSVersion: String? = ProcessInfo.processInfo.operatingSystemVersionString,
        sequenceNumber: UInt64? = nil,
        bluetoothAction: String? = nil,
        actionReason: String? = nil,
        errorDomain: String? = nil,
        technicalFrameAt: Date? = nil,
        measurementAt: Date? = nil,
        receivingBudgetDeadline: Date? = nil,
        journalDroppedCount: UInt64? = nil,
        bluetoothErrorClassification: String? = nil,
        extendedRuntimeState: String? = nil,
        extendedRuntimeStartRequested: Bool? = nil,
        appCommit: String? = Bundle.main.infoDictionary?["XDripSourceCommit"] as? String,
        installationID: UUID? = LibreWatchSessionStore.installationID(),
        ownership: LibreWatchOwnership? = nil,
        unlockCounter: UInt16? = nil,
        processID: UUID? = nil,
        centralInstanceID: UUID? = nil,
        connectionInstanceID: UUID? = nil,
        reconnectObservationSource: LibreWatchReconnectObservationSource? = nil,
        journalUnacknowledgedDropCount: UInt64? = nil
    ) {
        self.eventID = eventID
        self.kind = kind
        self.isReconnecting = isReconnecting
        self.errorCode = errorCode
        self.watchTimestamp = watchTimestamp
        self.trigger = Self.bounded(trigger)
        self.applicationIsActive = applicationIsActive
        self.extendedRuntimeIsRunning = extendedRuntimeIsRunning
        self.runtimeKind = Self.bounded(runtimeKind)
        self.batteryLevel = batteryLevel
        self.healthTimerTicks = healthTimerTicks
        self.peripheralState = Self.bounded(peripheralState)
        self.connectionPhase = Self.bounded(connectionPhase)
        self.deadlinePhase = Self.bounded(deadlinePhase)
        self.deadlineAt = deadlineAt
        self.generation = generation
        self.attemptID = attemptID
        self.attemptStartedAt = attemptStartedAt
        self.sessionID = sessionID
        self.sensorIdentity = Self.bounded(sensorIdentity)
        self.reconcileSource = reconcileSource
        self.remainingExecutionBudget = remainingExecutionBudget
        self.runtimeInvalidationReason = runtimeInvalidationReason
        self.runtimeError = Self.bounded(runtimeError)
        self.applicationState = applicationState
        self.appVersion = Self.bounded(appVersion)
        self.appBuild = Self.bounded(appBuild)
        self.watchOSVersion = Self.bounded(watchOSVersion)
        self.sequenceNumber = sequenceNumber
        self.bluetoothAction = Self.bounded(bluetoothAction)
        self.actionReason = Self.bounded(actionReason)
        self.errorDomain = Self.bounded(errorDomain)
        self.technicalFrameAt = technicalFrameAt
        self.measurementAt = measurementAt
        self.receivingBudgetDeadline = receivingBudgetDeadline
        self.journalDroppedCount = journalDroppedCount
        self.bluetoothErrorClassification = Self.bounded(bluetoothErrorClassification)
        self.extendedRuntimeState = Self.bounded(extendedRuntimeState)
        self.extendedRuntimeStartRequested = extendedRuntimeStartRequested
        self.appCommit = Self.bounded(appCommit)
        self.installationID = installationID
        self.ownership = ownership
        self.unlockCounter = unlockCounter
        self.processID = processID
        self.centralInstanceID = centralInstanceID
        self.connectionInstanceID = connectionInstanceID
        self.reconnectObservationSource = reconnectObservationSource
        self.journalUnacknowledgedDropCount = journalUnacknowledgedDropCount
    }

    private static func bounded(_ value: String?, maximumLength: Int = 512) -> String? {
        guard let value, value.count > maximumLength else { return value }
        return String(value.prefix(maximumLength)) + "…"
    }
}

enum LibreWatchReadingTransport: String, Codable, Equatable {
    case interactiveMessage
    case queuedUserInfo
}

enum LibreWatchDeliveryOutcome: String, Codable, Equatable {
    case liveAccepted
    case historicalInserted
    case duplicate
    case outOfOrder
    case invalidPayload
    case tooOld
    case wrongSession
    case wrongSensor
    case wrongCalibration
    case wrongOwnership
    case missingReceipt
    case afterCutoff
    case historyNotInserted
    case collectorUnavailable
    case receiptCreated
    case receiptCompleted
    case receiptCancelled
    case receiptExpired
}

enum LibreWatchGlucoseProcessingMode: Equatable {
    case live
    case historicalBackfill

    var routing: LibreWatchGlucoseProcessingRouting {
        switch self {
        case .live:
            return LibreWatchGlucoseProcessingRouting(
                updatesCurrentValue: true,
                resetsMissedReadingState: true,
                triggersAlerts: true,
                exportsToIntegrations: true
            )
        case .historicalBackfill:
            return LibreWatchGlucoseProcessingRouting(
                updatesCurrentValue: false,
                resetsMissedReadingState: false,
                triggersAlerts: false,
                exportsToIntegrations: false
            )
        }
    }

    var permitsCurrentValueAndLiveSideEffects: Bool {
        let routing = routing
        return routing.updatesCurrentValue && routing.resetsMissedReadingState &&
            routing.triggersAlerts && routing.exportsToIntegrations
    }
}

struct LibreWatchGlucoseProcessingRouting: Equatable {
    let updatesCurrentValue: Bool
    let resetsMissedReadingState: Bool
    let triggersAlerts: Bool
    let exportsToIntegrations: Bool
}

enum LibreWatchQueuedReadingRoute: Equatable {
    case attemptLiveAcceptance
    case historicalBackfill
}

struct LibreWatchQueuedReadingRoutingPolicy {
    static func route(
        transportAge: TimeInterval,
        ownership: LibreWatchOwnership
    ) -> LibreWatchQueuedReadingRoute {
        guard ownership == .watch,
              transportAge >= 0,
              transportAge <= LibreWatchReadingAcceptancePolicy.maximumTransportAge
        else { return .historicalBackfill }
        return .attemptLiveAcceptance
    }
}

/// Authorizes delayed delivery only for readings that Watch acquired before an explicit
/// return to iPhone. It never authorizes a Bluetooth connection or an interactive/live value.
struct LibreWatchReleaseReceipt: Codable, Equatable {
    enum State: String, Codable {
        case pending
        case completed
    }

    let sessionID: UUID
    let sensorUID: Data
    let patchInfo: Data
    let calibration: LibreWatchCalibrationSnapshot
    let cutoff: Date
    let expiresAt: Date
    private(set) var state: State = .pending

    init?(
        session: LibreWatchDirectSession,
        calibration: LibreWatchCalibrationSnapshot,
        cutoff: Date,
        now: Date = Date()
    ) {
        guard session.isValid,
              calibration.matches(session: session),
              cutoff.timeIntervalSince1970.isFinite,
              cutoff >= session.createdAt,
              cutoff <= now.addingTimeInterval(5 * 60),
              now.timeIntervalSince(cutoff) < LibreWatchHistoryPolicy.maximumAge
        else { return nil }

        sessionID = session.id
        sensorUID = session.sensorUID
        patchInfo = session.patchInfo
        self.calibration = calibration
        self.cutoff = cutoff
        expiresAt = min(cutoff, now).addingTimeInterval(LibreWatchHistoryPolicy.maximumAge)
    }

    func matches(
        session: LibreWatchDirectSession,
        calibration: LibreWatchCalibrationSnapshot
    ) -> Bool {
        sessionID == session.id &&
            sensorUID == session.sensorUID &&
            patchInfo == session.patchInfo &&
            self.calibration.hasSameCalibration(as: calibration) &&
            self.calibration.revision == calibration.revision
    }

    mutating func complete() {
        state = .completed
    }
}

struct LibreWatchHistoryPolicy {
    static let collisionTolerance: TimeInterval = 10
    // Offline retention is independent of the unchanged three-minute live/alert limit.
    static let maximumAge: TimeInterval = 6 * 60 * 60

    static func rejection(
        reading: LibreWatchDirectReadingPayload,
        transport: LibreWatchReadingTransport,
        session: LibreWatchDirectSession,
        calibration: LibreWatchCalibrationSnapshot,
        ownership: LibreWatchOwnership,
        receipt: LibreWatchReleaseReceipt? = nil,
        now: Date = Date()
    ) -> LibreWatchDeliveryOutcome? {
        guard transport == .queuedUserInfo else { return .invalidPayload }
        guard reading.sessionID == session.id, session.isValid else { return .wrongSession }
        guard calibration.matches(session: session) else { return .wrongCalibration }
        guard reading.calibrationRevision == calibration.revision else { return .wrongCalibration }
        guard reading.isValid(for: calibration, at: now),
              reading.id != UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)),
              reading.sensorTimeInMinutes > 0,
              reading.receivedAt >= session.createdAt
        else { return .invalidPayload }
        let age = now.timeIntervalSince(reading.receivedAt)
        guard age >= 0, age <= maximumAge else { return .tooOld }

        if ownership == .watch {
            return nil
        }

        guard let receipt,
              receipt.expiresAt > now,
              receipt.matches(session: session, calibration: calibration)
        else { return .missingReceipt }
        guard reading.receivedAt <= receipt.cutoff else { return .afterCutoff }

        switch ownership {
        case .releasingToPhone:
            return nil
        case .iphone:
            return receipt.state == .completed ? nil : .missingReceipt
        case .watch:
            return nil
        case .releasingToWatch, .recovery:
            return .wrongOwnership
        }
    }

    static func collides(
        payloadID: String?,
        measuredAt: Date,
        sensorID: String,
        existingID: String,
        existingAt: Date,
        existingSensorID: String?,
        existingIsValid: Bool = true,
        tolerance: TimeInterval = LibreWatchHistoryPolicy.collisionTolerance
    ) -> Bool {
        guard existingSensorID == sensorID else { return false }
        if payloadID.map({ existingID == $0 }) ?? false { return true }
        return existingIsValid && abs(existingAt.timeIntervalSince(measuredAt)) <= tolerance
    }
}

enum LibreWatchOutboxKind: String, Codable, Equatable {
    case reading
    case command
}

struct LibreWatchOutboxItem: Codable, Equatable, Identifiable {
    let id: UUID
    let kind: LibreWatchOutboxKind
    let createdAt: Date
    let sessionID: UUID
    let reading: LibreWatchDirectReadingPayload?
    let command: LibreWatchCommand?
    let unlockCounter: UInt16?
    let diagnosticEvent: Data?

    var isStructurallyValid: Bool {
        switch kind {
        case .reading:
            return command == .submitReading && reading?.id == id &&
                reading?.sessionID == sessionID && diagnosticEvent == nil
        case .command:
            guard reading == nil, let command else { return false }
            switch command {
            case .updateUnlockCounter:
                return unlockCounter != nil && diagnosticEvent == nil
            case .reportDiagnostic:
                return unlockCounter == nil && diagnosticEvent != nil
            case .acknowledgeSession, .requestOwnership, .claimOfflineOwnership, .releaseOwnership, .submitReading:
                return false
            }
        }
    }

    static func reading(_ reading: LibreWatchDirectReadingPayload) -> LibreWatchOutboxItem {
        LibreWatchOutboxItem(
            id: reading.id, kind: .reading, createdAt: reading.receivedAt,
            sessionID: reading.sessionID, reading: reading,
            command: .submitReading, unlockCounter: nil, diagnosticEvent: nil
        )
    }

    static func command(
        _ command: LibreWatchCommand,
        sessionID: UUID,
        unlockCounter: UInt16? = nil,
        diagnosticEvent: Data? = nil,
        id: UUID = UUID(),
        createdAt: Date = Date()
    ) -> LibreWatchOutboxItem {
        LibreWatchOutboxItem(
            id: id, kind: .command, createdAt: createdAt, sessionID: sessionID,
            reading: nil, command: command, unlockCounter: unlockCounter,
            diagnosticEvent: diagnosticEvent
        )
    }
}

struct LibreWatchConnectivityOutbox: Codable, Equatable {
    // Six hours at one reading/minute, with room for bounded command/diagnostic traffic.
    static let maximumItems = 512
    static let maximumAge = LibreWatchHistoryPolicy.maximumAge
    static let maximumEncodedBytes = 512 * 1_024
    private(set) var items: [LibreWatchOutboxItem] = []
    // Optional for decoding the persisted v1 queue after an upgrade. Submission is not
    // storage acknowledgement; retain payloads until a receiver reports a terminal result.
    private(set) var lastSubmittedAt: [UUID: Date]?
    // Optional for legacy queues. Persist the one-off freshness promotion across retries
    // and process restoration; new arrivals must not repeatedly overtake this backlog.
    private(set) var didPrioritizeLatestReading: Bool?
    // Optional fields preserve decoding of the persisted v1 queue. Capacity loss is not
    // age expiry or acknowledgement; count evictions/refused admissions, not unique IDs.
    // A diagnostic dropped here can still be replayed from the separate journal.
    private(set) var capacityDroppedReadings: UInt64?
    private(set) var capacityDroppedDiagnostics: UInt64?
    private(set) var capacityDroppedCommands: UInt64?
    static let retryInterval: TimeInterval = 60
    // Ephemeral validation cache: unchanged BLE/health opportunities must not repeatedly
    // serialize a six-hour queue just to prune it. Decoding always starts unchecked.
    private var capacityIsValidated = false
    private enum CodingKeys: String, CodingKey {
        case items, lastSubmittedAt, didPrioritizeLatestReading
        case capacityDroppedReadings, capacityDroppedDiagnostics, capacityDroppedCommands
    }
    init() {}
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.items == rhs.items && lhs.lastSubmittedAt == rhs.lastSubmittedAt &&
            lhs.didPrioritizeLatestReading == rhs.didPrioritizeLatestReading &&
            lhs.capacityDroppedReadings == rhs.capacityDroppedReadings &&
            lhs.capacityDroppedDiagnostics == rhs.capacityDroppedDiagnostics &&
            lhs.capacityDroppedCommands == rhs.capacityDroppedCommands
    }

    /// Returns whether the stable payload is retained (including an existing duplicate).
    @discardableResult
    mutating func enqueue(_ item: LibreWatchOutboxItem, now: Date = Date()) -> Bool {
        prune(at: now)
        guard item.isStructurallyValid,
              now.timeIntervalSince(item.createdAt) <= Self.maximumAge else { return false }
        if items.contains(where: { $0.id == item.id }) { return true }
        if item.command == .reportDiagnostic, items.count >= Self.maximumItems {
            // A replayed journal event must not displace a submitted diagnostic and erase
            // its retry throttle. Leave this event pending in the journal until room opens.
            recordCapacityDrop(item)
            sortAndLimitCapacity()
            removeOrphanedSubmissionMetadata()
            return false
        }
        if item.command == .reportDiagnostic {
            var candidate = self
            candidate.items.append(item)
            // A byte-full queue has the same no-churn rule as a count-full queue.
            // Keep room for drop counters; replay must not erase another event's backoff.
            guard let data = try? JSONEncoder().encode(candidate),
                  data.count <= Self.maximumEncodedBytes - 1_024 else {
                recordCapacityDrop(item)
                sortAndLimitCapacity()
                removeOrphanedSubmissionMetadata()
                return false
            }
        }
        capacityIsValidated = false
        items.append(item)
        sortAndLimitCapacity()
        removeOrphanedSubmissionMetadata()
        return items.contains { $0.id == item.id }
    }

    mutating func remove(id: UUID) {
        items.removeAll { $0.id == id }
        lastSubmittedAt?.removeValue(forKey: id)
        removeOrphanedSubmissionMetadata()
    }

    mutating func retain(sessionID: UUID?) {
        guard let sessionID else {
            items.removeAll()
            removeOrphanedSubmissionMetadata()
            return
        }
        items.removeAll { $0.sessionID != sessionID && $0.command != .reportDiagnostic }
        removeOrphanedSubmissionMetadata()
    }

    mutating func prune(at date: Date = Date()) {
        let previousCount = items.count
        items.removeAll {
            !$0.isStructurallyValid || date.timeIntervalSince($0.createdAt) > Self.maximumAge
        }
        if items.count != previousCount { capacityIsValidated = false }
        removeOrphanedSubmissionMetadata()
        sortAndLimitCapacity()
        removeOrphanedSubmissionMetadata()
    }

    private mutating func sortAndLimitCapacity() {
        guard !capacityIsValidated else { return }
        items.sort {
            if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }
        while !items.isEmpty && (items.count > Self.maximumItems ||
            ((try? JSONEncoder().encode(self).count) ?? Int.max) > Self.maximumEncodedBytes) {
            // Readings win over diagnostics and counter updates. Within a kind preserve
            // the oldest pending payloads; delivery priority must not change retention.
            let index = items.lastIndex { $0.command == .reportDiagnostic }
                ?? items.lastIndex { $0.kind == .command }
                ?? items.index(before: items.endIndex)
            let removed = items.remove(at: index)
            lastSubmittedAt?.removeValue(forKey: removed.id)
            recordCapacityDrop(removed)
        }
        capacityIsValidated = true
    }

    private mutating func recordCapacityDrop(_ item: LibreWatchOutboxItem) {
        capacityIsValidated = false
        if item.kind == .reading {
            capacityDroppedReadings = (capacityDroppedReadings ?? 0) &+ 1
        } else if item.command == .reportDiagnostic {
            capacityDroppedDiagnostics = (capacityDroppedDiagnostics ?? 0) &+ 1
        } else {
            capacityDroppedCommands = (capacityDroppedCommands ?? 0) &+ 1
        }
    }

    private mutating func removeOrphanedSubmissionMetadata() {
        let retained = Set(items.map(\.id))
        lastSubmittedAt = lastSubmittedAt?.filter { retained.contains($0.key) }
        if items.isEmpty { didPrioritizeLatestReading = nil }
    }

    var next: LibreWatchOutboxItem? { items.first }

    func nextEligible(at date: Date = Date()) -> LibreWatchOutboxItem? {
        func isEligible(_ item: LibreWatchOutboxItem) -> Bool {
            guard let last = lastSubmittedAt?[item.id] else { return true }
            return date.timeIntervalSince(last) >= Self.retryInterval
        }
        // Submission order: newest eligible reading ONCE per nonempty queue, then
        // ascending (createdAt, stable ID) for every remaining eligible item. Reserve
        // the promotion before transport, even on failure. New arrivals/retries cannot
        // promote another reading over the same backlog. Backoff still skips submitted
        // items; this is not a guarantee of WatchConnectivity's remote arrival order.
        if didPrioritizeLatestReading != true,
           let latest = items.last(where: { $0.kind == .reading && isEligible($0) }) {
            return latest
        }
        return items.first(where: isEligible)
    }

    /// Reserve after acquiring the send gate, or when observing an existing OS transfer.
    /// Persist before initiating transport; eligibility checks alone never reserve it.
    mutating func markSelected(id: UUID) {
        guard items.contains(where: { $0.id == id && $0.kind == .reading }) else { return }
        guard didPrioritizeLatestReading != true else { return }
        didPrioritizeLatestReading = true
        capacityIsValidated = false
        sortAndLimitCapacity()
        removeOrphanedSubmissionMetadata()
    }

    /// Reuse an existing execution opportunity; never create a background polling loop.
    func retryIsDue(at date: Date, opportunity: LibreWatchOutboxDeliveryOpportunity,
                    hasInFlightItem: Bool) -> Bool {
        opportunity.allowsDelivery && !hasInFlightItem && nextEligible(at: date) != nil
    }

    mutating func markSubmitted(id: UUID, at date: Date = Date()) {
        guard items.contains(where: { $0.id == id }) else { return }
        markSelected(id: id)
        if lastSubmittedAt == nil { lastSubmittedAt = [:] }
        lastSubmittedAt?[id] = date
        capacityIsValidated = false
        sortAndLimitCapacity()
        removeOrphanedSubmissionMetadata()
    }

    mutating func retry(id: UUID) {
        lastSubmittedAt?.removeValue(forKey: id)
    }

    /// Only used after an initially unreadable store becomes readable. No transport has
    /// been started from the RAM-only queue; stable IDs also tolerate late OS receipts.
    mutating func mergePendingAfterReadFailure(_ pending: Self, at date: Date) {
        for item in pending.items { enqueue(item, now: date) }
        if pending.didPrioritizeLatestReading == true { didPrioritizeLatestReading = true }
        for (id, submittedAt) in pending.lastSubmittedAt ?? [:] {
            if lastSubmittedAt == nil { lastSubmittedAt = [:] }
            let latestSubmission = max(lastSubmittedAt?[id] ?? .distantPast, submittedAt)
            lastSubmittedAt?[id] = latestSubmission
        }
        capacityDroppedReadings = (capacityDroppedReadings ?? 0) &+ (pending.capacityDroppedReadings ?? 0)
        capacityDroppedDiagnostics = (capacityDroppedDiagnostics ?? 0) &+ (pending.capacityDroppedDiagnostics ?? 0)
        capacityDroppedCommands = (capacityDroppedCommands ?? 0) &+ (pending.capacityDroppedCommands ?? 0)
        capacityIsValidated = false
        prune(at: date)
    }
}

/// A delegate callback permits handing off already-persisted data, not arming timers or
/// starting Bluetooth work. Existing foreground opportunities also drain pre-return data.
enum LibreWatchOutboxDeliveryOpportunity {
    case existingExecution(isAvailable: Bool)
    case validatedBLENotification(ownership: LibreWatchOwnership)

    var allowsDelivery: Bool {
        switch self {
        case .existingExecution(let isAvailable):
            return isAvailable
        case .validatedBLENotification(let ownership):
            return LibreWatchLifecyclePolicy.eventDrivenRecoveryIsAllowed(ownership: ownership)
        }
    }
}

/// A payload keeps its ID across retries, but each interactive attempt has its own token.
/// Main-queue callers must match the captured attempt before callbacks mutate transport.
struct LibreWatchConnectivitySendAttemptGate {
    struct Attempt: Equatable {
        let payloadID: UUID
        let token: UUID
    }

    private(set) var activeAttempt: Attempt?
    var isIdle: Bool { activeAttempt == nil }

    mutating func begin(payloadID: UUID, token: UUID = UUID()) -> Attempt? {
        guard isIdle else { return nil }
        let attempt = Attempt(payloadID: payloadID, token: token)
        activeAttempt = attempt
        return attempt
    }

    func matches(_ attempt: Attempt) -> Bool { activeAttempt == attempt }

    @discardableResult
    mutating func finish(_ attempt: Attempt) -> Bool {
        guard matches(attempt) else { return false }
        activeAttempt = nil
        return true
    }

    /// Explicit transport/session invalidation revokes every callback from that attempt.
    mutating func invalidate() { activeAttempt = nil }
}

enum LibreWatchConnectivityDeliveryAction: Equatable {
    case activateAndQueue
    case sendMessage
    case transferUserInfo
}

struct LibreWatchConnectivityDeliveryPolicy {
    /// Shared dispatch boundary: callbacks can hand off existing data, but only an active
    /// WC session and a due, idle outbox may reach the real transport operation.
    static func retryPendingDelivery(
        outbox: LibreWatchConnectivityOutbox,
        at date: Date,
        opportunity: LibreWatchOutboxDeliveryOpportunity,
        sessionIsActivated: Bool,
        hasInFlightItem: Bool,
        deliver: () -> Void
    ) {
        guard sessionIsActivated,
              outbox.retryIsDue(at: date, opportunity: opportunity, hasInFlightItem: hasInFlightItem)
        else { return }
        deliver()
    }

    static func action(sessionIsActivated: Bool, phoneIsReachable: Bool) -> LibreWatchConnectivityDeliveryAction {
        guard sessionIsActivated else { return .activateAndQueue }
        return phoneIsReachable ? .sendMessage : .transferUserInfo
    }

    static func actionAfterSendError(
        sessionIsActivated: Bool
    ) -> LibreWatchConnectivityDeliveryAction {
        sessionIsActivated ? .transferUserInfo : .activateAndQueue
    }

    static func shouldRetryReadingAsQueued(
        after outcome: LibreWatchDeliveryOutcome?
    ) -> Bool {
        outcome == .tooOld || outcome == .wrongOwnership || outcome == .outOfOrder
    }

    static func isTerminal(_ outcome: LibreWatchDeliveryOutcome?) -> Bool {
        guard let outcome else { return false }
        switch outcome {
        case .liveAccepted, .historicalInserted, .duplicate, .invalidPayload, .tooOld,
             .wrongSession, .wrongSensor, .wrongCalibration, .missingReceipt, .afterCutoff:
            return true
        case .outOfOrder, .wrongOwnership, .historyNotInserted, .collectorUnavailable,
             .receiptCreated, .receiptCompleted, .receiptCancelled, .receiptExpired:
            return false
        }
    }

    static func shouldFinish(_ item: LibreWatchOutboxItem, success: Bool,
                             outcome: LibreWatchDeliveryOutcome?, durableReceipt: Bool = false) -> Bool {
        if success {
            // Older phones acknowledged transport/void callbacks without confirming storage.
            // Keep readings and diagnostics until a storage-aware receiver explicitly confirms.
            if item.kind == .reading || item.command == .reportDiagnostic {
                guard durableReceipt else { return false }
            }
            return item.kind == .command || outcome == .liveAccepted ||
                outcome == .historicalInserted || outcome == .duplicate
        }
        return isTerminal(outcome)
    }
}

struct LibreWatchDiagnosticReceiptLedger: Codable, Equatable {
    // Retain dedupe evidence longer than the bounded 24-hour Watch journal so a delayed
    // WatchConnectivity retry cannot recreate an already exported diagnostic event.
    static let maximumItems = 512
    static let maximumAge: TimeInterval = 48 * 60 * 60
    private(set) var receipts: [UUID: Date] = [:]

    mutating func accept(_ eventID: UUID?, at date: Date = Date()) -> Bool {
        prune(at: date)
        guard let eventID else { return true }
        guard receipts[eventID] == nil else { return false }
        receipts[eventID] = date
        if receipts.count > Self.maximumItems {
            let oldest = receipts.sorted { $0.value < $1.value }.prefix(receipts.count - Self.maximumItems)
            oldest.forEach { receipts.removeValue(forKey: $0.key) }
        }
        return true
    }

    mutating func prune(at date: Date = Date()) {
        receipts = receipts.filter { date.timeIntervalSince($0.value) <= Self.maximumAge }
    }
}

/// A small local Watch record independent of current WatchConnectivity reachability.
/// Entries remain after delivery so a physical test can be reconstructed from original
/// Watch timestamps; only redacted session context is stored.
struct LibreWatchDiagnosticJournal: Codable, Equatable {
    struct Entry: Codable, Equatable {
        var event: LibreWatchDiagnosticEvent
        /// Local insertion time is independent of an absent or skewed event timestamp.
        let recordedAt: Date?
        var handedToWatchConnectivityAt: Date?
        var acknowledgedByPhoneAt: Date?
        var terminalDeliveryOutcome: String?
    }

    struct AppendResult: Equatable {
        let event: LibreWatchDiagnosticEvent
        let rotated: Bool
        let inserted: Bool
    }

    static let maximumEntries = 128
    static let maximumAge: TimeInterval = 24 * 60 * 60
    static let maximumEncodedBytes = 64 * 1024

    private(set) var entries: [Entry] = []
    private(set) var nextSequenceNumber: UInt64 = 1
    private(set) var droppedCount: UInt64 = 0
    private(set) var unacknowledgedDropCount: UInt64?
    // Repeated prune/save/replay opportunities must not re-encode an unchanged journal
    // merely to validate its size. This is local execution state, never persisted evidence.
    private var encodedSizeIsValidated = false
    private enum CodingKeys: String, CodingKey {
        case entries, nextSequenceNumber, droppedCount, unacknowledgedDropCount
    }
    init() {}
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.entries == rhs.entries && lhs.nextSequenceNumber == rhs.nextSequenceNumber &&
            lhs.droppedCount == rhs.droppedCount &&
            lhs.unacknowledgedDropCount == rhs.unacknowledgedDropCount
    }

    mutating func append(
        _ sourceEvent: LibreWatchDiagnosticEvent,
        at date: Date = Date()
    ) -> AppendResult {
        let droppedBeforeAppend = droppedCount
        prune(at: date)

        if let eventID = sourceEvent.eventID,
           let existing = entries.first(where: { $0.event.eventID == eventID }) {
            return AppendResult(event: existing.event, rotated: false, inserted: false)
        }

        var event = sourceEvent
        if event.eventID == nil { event.eventID = UUID() }
        event.sequenceNumber = nextSequenceNumber
        nextSequenceNumber &+= 1
        encodedSizeIsValidated = false

        if entries.count >= Self.maximumEntries {
            let removalCount = entries.count - Self.maximumEntries + 1
            recordDropped(entries.prefix(removalCount))
            entries.removeFirst(removalCount)
            droppedCount &+= UInt64(removalCount)
        }
        event.journalDroppedCount = droppedCount
        event.journalUnacknowledgedDropCount = unacknowledgedDropCount ?? 0
        entries.append(Entry(
            event: event,
            recordedAt: date,
            handedToWatchConnectivityAt: nil
        ))
        trimToEncodedSize()
        // Rotation changes the counters embedded in the final event. Those updated digits
        // also consume bytes, so validate again until the retained event reports final counts.
        while var appended = entries.last, appended.event.eventID == event.eventID {
            guard appended.event.journalDroppedCount != droppedCount ||
                    appended.event.journalUnacknowledgedDropCount != (unacknowledgedDropCount ?? 0)
            else { break }
            appended.event.journalDroppedCount = droppedCount
            appended.event.journalUnacknowledgedDropCount = unacknowledgedDropCount ?? 0
            entries[entries.count - 1] = appended
            encodedSizeIsValidated = false
            trimToEncodedSize()
        }
        let inserted = entries.last?.event.eventID == event.eventID
        if inserted, let appended = entries.last { event = appended.event }
        return AppendResult(
            event: event,
            rotated: droppedCount != droppedBeforeAppend,
            inserted: inserted
        )
    }

    mutating func markHandedToWatchConnectivity(eventID: UUID?, at date: Date = Date()) {
        guard let eventID,
              let index = entries.firstIndex(where: { $0.event.eventID == eventID })
        else { return }
        guard entries[index].handedToWatchConnectivityAt != date else {
            trimToEncodedSize()
            return
        }
        entries[index].handedToWatchConnectivityAt = date
        encodedSizeIsValidated = false
        trimToEncodedSize()
    }

    mutating func markAcknowledgedByPhone(eventID: UUID?, outcome: String = "received", at date: Date = Date()) {
        guard let eventID,
              let index = entries.firstIndex(where: { $0.event.eventID == eventID })
        else { return }
        let boundedOutcome = String(outcome.prefix(64))
        guard entries[index].acknowledgedByPhoneAt != date ||
                entries[index].terminalDeliveryOutcome != boundedOutcome else {
            trimToEncodedSize()
            return
        }
        entries[index].acknowledgedByPhoneAt = date
        entries[index].terminalDeliveryOutcome = boundedOutcome
        encodedSizeIsValidated = false
        trimToEncodedSize()
    }

    func pendingEvents(for sessionID: UUID? = nil) -> [LibreWatchDiagnosticEvent] {
        entries
            .filter {
                $0.acknowledgedByPhoneAt == nil &&
                    (sessionID == nil || $0.event.sessionID == sessionID)
            }
            .map(\.event)
    }

    mutating func prune(at date: Date = Date()) {
        // Preserve the existing first-prune normalization of older journals.
        if unacknowledgedDropCount == nil {
            unacknowledgedDropCount = 0
            encodedSizeIsValidated = false
        }
        let retained = entries.filter {
            let timestamp = $0.recordedAt ?? $0.event.watchTimestamp ?? date
            return date.timeIntervalSince(timestamp) <= Self.maximumAge
        }
        let removed = entries.count - retained.count
        if removed > 0 {
            recordDropped(entries.filter {
                let timestamp = $0.recordedAt ?? $0.event.watchTimestamp ?? date
                return date.timeIntervalSince(timestamp) > Self.maximumAge
            })
            entries = retained
            droppedCount &+= UInt64(removed)
            encodedSizeIsValidated = false
        }
        if let highest = entries.compactMap({ $0.event.sequenceNumber }).max(),
           highest &+ 1 > nextSequenceNumber {
            nextSequenceNumber = highest &+ 1
            encodedSizeIsValidated = false
        }
        trimToEncodedSize()
    }

    private mutating func trimToEncodedSize() {
        guard !encodedSizeIsValidated else { return }
        while !entries.isEmpty {
            guard let byteCount = try? JSONEncoder().encode(self).count else { return }
            if byteCount <= Self.maximumEncodedBytes {
                encodedSizeIsValidated = true
                return
            }
            recordDropped(entries.prefix(1))
            entries.removeFirst()
            droppedCount &+= 1
        }
        encodedSizeIsValidated = true
    }

    private mutating func recordDropped<S: Sequence>(_ removed: S) where S.Element == Entry {
        let unconfirmed = removed.filter { $0.acknowledgedByPhoneAt == nil }.count
        unacknowledgedDropCount = (unacknowledgedDropCount ?? 0) &+ UInt64(unconfirmed)
        encodedSizeIsValidated = false
    }
}

/// Shared transition used by the Watch callback integration and deterministic tests. It stages
/// stable diagnostic IDs into the local journal and transport outbox without performing I/O;
/// the caller persists journal first, then outbox, and can replay the crash/write-failure gap.
struct LibreWatchDiagnosticBatch {
    @discardableResult
    static func stage(
        _ sourceEvents: [LibreWatchDiagnosticEvent],
        fallbackSessionID: UUID?,
        journal: inout LibreWatchDiagnosticJournal,
        outbox: inout LibreWatchConnectivityOutbox,
        at date: Date = Date()
    ) -> [UUID] {
        var stagedIDs: [UUID] = []
        for (index, sourceEvent) in sourceEvents.enumerated() {
            var event = sourceEvent
            if event.sessionID == nil { event.sessionID = fallbackSessionID }
            let result = journal.append(event, at: date)
            guard result.inserted,
                  let eventID = result.event.eventID,
                  let sessionID = result.event.sessionID,
                  let encoded = try? JSONEncoder().encode(result.event)
            else { continue }
            let item = LibreWatchOutboxItem.command(
                .reportDiagnostic,
                sessionID: sessionID,
                diagnosticEvent: encoded,
                id: eventID,
                createdAt: date.addingTimeInterval(Double(index) / 1_000)
            )
            if outbox.enqueue(item, now: date) { stagedIDs.append(eventID) }
        }
        return stagedIDs
    }

    @discardableResult
    static func replayPending(
        journal: LibreWatchDiagnosticJournal,
        outbox: inout LibreWatchConnectivityOutbox,
        at date: Date = Date()
    ) -> [UUID] {
        outbox.prune(at: date)
        var replayedIDs: [UUID] = []
        var queuedIDs = Set(outbox.items.map(\.id))
        for (index, event) in journal.pendingEvents().enumerated() {
            guard let eventID = event.eventID,
                  let sessionID = event.sessionID,
                  !queuedIDs.contains(eventID)
            else { continue }
            guard outbox.items.count < LibreWatchConnectivityOutbox.maximumItems else { break }
            guard let encoded = try? JSONEncoder().encode(event) else { continue }
            let admitted = outbox.enqueue(.command(
                .reportDiagnostic,
                sessionID: sessionID,
                diagnosticEvent: encoded,
                id: eventID,
                createdAt: date.addingTimeInterval(-1 + Double(index) / 1_000)
            ), now: date)
            if !admitted { break }
            queuedIDs.insert(eventID)
            replayedIDs.append(eventID)
        }
        return replayedIDs
    }
}

/// Main-context transport scheduling only. Callers commit journal and outbox synchronously
/// before requesting delivery; suspension may defer transport without deferring persistence.
final class LibreWatchDiagnosticDeliveryScheduler {
    private let schedule: (@escaping () -> Void) -> Void
    private var isPending = false

    init(schedule: @escaping (@escaping () -> Void) -> Void) {
        self.schedule = schedule
    }

    func request(_ deliver: @escaping () -> Void) {
        guard !isPending else { return }
        isPending = true
        schedule { [weak self] in
            guard let self else { return }
            self.isPending = false
            deliver()
        }
    }
}

enum LibreWatchNotificationErrorAction: Equatable {
    case preserveConnectionNearBackgroundLimit
    case preserveConnectionExceededBackgroundLimit
    case recoverBluetoothLink

    var diagnosticName: String {
        switch self {
        case .preserveConnectionNearBackgroundLimit: return "backgroundBudgetNear"
        case .preserveConnectionExceededBackgroundLimit: return "backgroundBudgetExceeded"
        case .recoverBluetoothLink: return "recoverBluetoothLink"
        }
    }
}

/// The quota callbacks describe watchOS background delivery, not corrupt Libre bytes.
/// CoreBluetooth-to-semantic mapping remains at the delegate boundary.
struct LibreWatchNotificationErrorPolicy {
    static func action(
        isNearBackgroundNotificationLimit: Bool,
        isExceededBackgroundNotificationLimit: Bool
    ) -> LibreWatchNotificationErrorAction {
        if isNearBackgroundNotificationLimit {
            return .preserveConnectionNearBackgroundLimit
        }
        if isExceededBackgroundNotificationLimit {
            return .preserveConnectionExceededBackgroundLimit
        }
        return .recoverBluetoothLink
    }
}

enum LibreWatchDisconnectRecoveryAction: Equatable {
    case finishDeliberateDisconnect
    case waitForSystemReconnect
    case reconnectManually
    case noAdditionalWork
}

enum LibreWatchReconnectFallbackAction: Equatable {
    case wait(TimeInterval)
    case restartConfirmedSensorScan
    case noAdditionalWork
}

/// Collects immutable snapshots during one Core Bluetooth delegate callback. The collector
/// performs state/GATT work first, then durably submits the snapshots before returning.
struct LibreWatchCallbackDiagnosticBuffer {
    private var events: [LibreWatchDiagnosticEvent]?

    mutating func begin() -> Bool {
        guard events == nil else { return false }
        events = []
        return true
    }

    /// Returns true when the caller must defer persistence until the owning callback ends.
    mutating func capture(_ event: LibreWatchDiagnosticEvent) -> Bool {
        guard events != nil else { return false }
        events?.append(event)
        return true
    }

    mutating func finish(owner: Bool) -> [LibreWatchDiagnosticEvent] {
        guard owner, let events else { return [] }
        self.events = nil
        return events
    }
}

/// Gives every observed link one process-local identity while keeping the recovery
/// attempt and the rotating GATT generation independent. A repeated restoration callback for
/// the same still-connected link must not make that link look new.
struct LibreWatchConnectionInstanceTracker {
    private(set) var currentID: UUID?

    mutating func acceptDidConnect(id: UUID = UUID()) {
        currentID = id
    }

    @discardableResult
    mutating func acceptConnectedRestoration(id: UUID = UUID()) -> Bool {
        guard currentID == nil else { return false }
        currentID = id
        return true
    }

    mutating func retire() {
        currentID = nil
    }
}

/// A `didDiscoverServices` callback carries no request or connection token. If `didConnect`
/// interrupts an in-flight service discovery on the same CBPeripheral object, one old callback
/// can otherwise advance the new setup generation. Fence exactly the first callback in that
/// narrow case and issue one fresh discovery; all ordinary setup paths remain single-shot.
struct LibreWatchServiceDiscoveryFence {
    private(set) var generation: UUID?
    private(set) var mustConfirmFirstCallback = false

    mutating func begin(generation: UUID, interruptedServiceDiscovery: Bool) {
        self.generation = generation
        mustConfirmFirstCallback = interruptedServiceDiscovery
    }

    mutating func mustRediscoverBeforeAcceptingCallback(generation: UUID) -> Bool {
        guard self.generation == generation, mustConfirmFirstCallback else { return false }
        mustConfirmFirstCallback = false
        return true
    }

    mutating func reset() {
        generation = nil
        mustConfirmFirstCallback = false
    }
}

/// The modern disconnect timestamp belongs to the same Core Bluetooth clock as the
/// callback. It must not retire a connected link accepted after that timestamp.
struct LibreWatchDisconnectTimestampPolicy {
    static func belongsToCurrentConnection(
        disconnectedAt: Date,
        currentConnectionAcceptedAt: Date?,
        observedPeripheralState: LibreWatchObservedPeripheralState
    ) -> Bool {
        guard let currentConnectionAcceptedAt else { return true }
        // Only reject a provably stale callback while the newly accepted link is still live.
        // If Core Bluetooth already reports it disconnected/connecting, handling recovery is
        // safer than suppressing the only callback for a very short-lived current connection.
        return disconnectedAt >= currentConnectionAcceptedAt || observedPeripheralState != .connected
    }
}

/// Accepts one disconnect transition per observed connection. Both legacy and modern
/// callbacks use the same gate; `reset` starts the next connect/cancel cycle.
struct LibreWatchDisconnectGate {
    private(set) var handled = false

    mutating func accept() -> Bool {
        guard !handled else { return false }
        handled = true
        return true
    }

    mutating func reset() {
        handled = false
    }
}

/// Hands one observed sensor advertisement across a pending native disconnection. The collector
/// uses these same transitions for discovery and retirement callbacks; no timer or second
/// advertisement is required. Only the supplied connect closure performs a Bluetooth operation.
final class LibreWatchDiscoveryHandoff<Peripheral: AnyObject> {
    struct Context {
        let session: LibreWatchDirectSession
        let centralInstanceID: UUID
        let generation: UUID
        let ownership: LibreWatchOwnership
        let bluetoothIsPoweredOn: Bool
        let selectionIsAllowed: Bool

        fileprivate var isEligible: Bool {
            ownership == .watch && bluetoothIsPoweredOn && selectionIsAllowed && session.isValid
        }
    }

    struct Candidate {
        let peripheral: Peripheral
        let observedName: String
        let rssi: Int
        fileprivate let context: Context
        fileprivate let discoveredAtMonotonic: TimeInterval
    }

    enum Outcome: Equatable {
        case ignored, deferred, duplicate, connectRequested
    }

    private(set) var pending: Candidate?
    private let now: () -> TimeInterval
    // A retained advertisement is not an indefinite identity lease. This is checked only in
    // an actual callback/execution opportunity, never by scheduling background work.
    private let maximumCandidateAge: TimeInterval

    init(maximumCandidateAge: TimeInterval = 120,
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.maximumCandidateAge = maximumCandidateAge
        self.now = now
    }

    @discardableResult
    func didDiscover(
        _ peripheral: Peripheral,
        peripheralName: String?,
        advertisedName: String?,
        rssi: Int,
        context: Context?,
        retiredPeripheralIsReleased: Bool,
        isDisconnected: (Peripheral) -> Bool,
        connect: (Candidate) -> Void
    ) -> Outcome {
        guard let context, context.isEligible else { invalidate(); return .ignored }
        if let pending, !belongsToContext(pending, context) { invalidate() }
        // Preserve the existing precedence: advertisement identity is used only if the
        // peripheral has no observed name. Never substitute the expected sensor name.
        guard let name = peripheralName ?? advertisedName,
              context.session.matches(candidateName: name) else { return .ignored }
        let candidate = Candidate(peripheral: peripheral, observedName: name, rssi: rssi,
            context: context, discoveredAtMonotonic: now())
        if !retiredPeripheralIsReleased {
            if let pending, pending.peripheral === peripheral, isFresh(pending) { return .duplicate }
            pending = candidate
            return .deferred
        }
        invalidate()
        guard isDisconnected(peripheral) else { return .ignored }
        connect(candidate)
        return .connectRequested
    }

    @discardableResult
    func retiredPeripheralWasReleased(
        context: Context?,
        isDisconnected: (Peripheral) -> Bool,
        connect: (Candidate) -> Void
    ) -> Outcome {
        // Remove before invoking the collector: connect rechecks native retirement and may
        // re-enter that path. Legacy/modern duplicate callbacks cannot consume this twice.
        let candidate = pending
        invalidate()
        guard let candidate, let context, context.isEligible,
              belongsToContext(candidate, context), isFresh(candidate),
              context.session.matches(candidateName: candidate.observedName),
              isDisconnected(candidate.peripheral) else { return .ignored }
        connect(candidate)
        return .connectRequested
    }

    func invalidate() { pending = nil }

    private func belongsToContext(_ candidate: Candidate, _ context: Context) -> Bool {
        candidate.context.centralInstanceID == context.centralInstanceID &&
            candidate.context.generation == context.generation &&
            candidate.context.session.id == context.session.id &&
            candidate.context.session.representsSameSensor(as: context.session)
    }

    private func isFresh(_ candidate: Candidate) -> Bool {
        let age = now() - candidate.discoveredAtMonotonic
        return age >= 0 && age <= maximumCandidateAge
    }
}

/// Allows one fresh attempt to the last frame-validated native peripheral after a stalled
/// system reconnect has been cancelled and its disconnection confirmed. A failed attempt
/// cannot replenish this opportunity; only another valid Libre frame can do that.
final class LibreWatchKnownPeripheralRecovery<Peripheral: AnyObject> {
    struct Context {
        let session: LibreWatchDirectSession
        let centralInstanceID: UUID
        let generation: UUID
        let ownership: LibreWatchOwnership
        let bluetoothIsPoweredOn: Bool
        let recoveryIsAllowed: Bool

        fileprivate var isEligible: Bool {
            ownership == .watch && bluetoothIsPoweredOn && recoveryIsAllowed && session.isValid
        }
    }

    struct Candidate {
        let peripheral: Peripheral
        let observedName: String
        fileprivate let context: Context
    }

    private var validated: Candidate?
    private var pending: (candidate: Candidate, cancellationGeneration: UUID)?

    func recordValidFrame(from peripheral: Peripheral, observedName: String?, context: Context?) {
        invalidate()
        guard let context, context.isEligible, let observedName,
              context.session.matches(candidateName: observedName) else { return }
        validated = Candidate(peripheral: peripheral, observedName: observedName, context: context)
    }

    @discardableResult
    func prepareForCancellation(of peripheral: Peripheral, context: Context?,
                                phase: LibreWatchConnectionTiming.Phase?,
                                systemReconnectIsActive: Bool) -> Bool {
        let candidate = validated
        invalidate()
        guard phase == .connection, systemReconnectIsActive,
              let candidate, let context, context.isEligible,
              candidate.peripheral === peripheral, belongsToSensor(candidate, context) else { return false }
        // Recovery intentionally has a different generation from the last receiving phase.
        // The cancellation itself must then finish within this exact new generation.
        pending = (candidate, context.generation)
        return true
    }

    func consumeAfterCancellation(of peripheral: Peripheral, context: Context?,
                                  outcome: LibreWatchConnectionTiming.CancellationResult,
                                  peripheralIsDisconnected: Bool,
                                  retiredPeripheralIsReleased: Bool) -> Candidate? {
        let attempt = pending
        invalidate()
        guard outcome == .confirmedDisconnected, peripheralIsDisconnected, retiredPeripheralIsReleased,
              let attempt, let context, context.isEligible,
              attempt.cancellationGeneration == context.generation,
              attempt.candidate.peripheral === peripheral,
              belongsToSensor(attempt.candidate, context) else { return nil }
        // Consume before the collector performs any side effect. A duplicate cancel callback
        // cannot start another connection or manufacture a fresh retry budget.
        return attempt.candidate
    }

    func invalidate() {
        validated = nil
        pending = nil
    }

    private func belongsToSensor(_ candidate: Candidate, _ context: Context) -> Bool {
        candidate.context.centralInstanceID == context.centralInstanceID &&
            candidate.context.session.id == context.session.id &&
            candidate.context.session.representsSameSensor(as: context.session) &&
            context.session.matches(candidateName: candidate.observedName)
    }
}

/// Connection/setup/technical-liveness timing; Bluetooth operations remain in the collector.
struct LibreWatchConnectionTiming {
    enum Phase: String, Equatable {
        case connection, services, characteristics, notifications, unlock, receiving, cancelling
    }

    enum CancellationResult: Equatable {
        case confirmedDisconnected, retireForScan, awaitConfirmedDisconnection
    }

    enum FailedConnectionAction: Equatable {
        case retryConfirmedPeripheral, scanConfirmedSensor, waitForBluetooth
    }

    struct Deadline: Equatable {
        let phase: Phase
        let token: UUID
        let expiresAt: Date
        let monotonicExpiresAt: TimeInterval?
    }

    struct ExecutionBudget: Equatable {
        let phase: Phase
        let token: UUID
        private(set) var armToken: UUID
        private(set) var remaining: TimeInterval
        private(set) var armedAt: Date?
        private(set) var armedAtMonotonic: TimeInterval?
        private(set) var expiresAt: Date?
        private(set) var monotonicExpiresAt: TimeInterval?

        // A qualifying partial frame can finish across the receiving deadline. The
        // absolute cutoff survives pauses but is discarded along with this budget.
        fileprivate var partialFrameDeadline: ContinuousClock.Instant?

        init(
            phase: Phase,
            duration: TimeInterval,
            at date: Date,
            executionIsAvailable: Bool,
            monotonicTime: TimeInterval? = nil
        ) {
            self.phase = phase
            token = UUID()
            armToken = UUID()
            remaining = duration
            armedAt = executionIsAvailable ? date : nil
            let instant = monotonicTime ?? date.timeIntervalSinceReferenceDate
            armedAtMonotonic = executionIsAvailable ? instant : nil
            expiresAt = executionIsAvailable ? date.addingTimeInterval(duration) : nil
            monotonicExpiresAt = executionIsAvailable ? instant + duration : nil
        }

        mutating func setExecutionAvailable(
            _ available: Bool,
            at date: Date,
            monotonicTime: TimeInterval? = nil
        ) {
            let instant = monotonicTime ?? date.timeIntervalSinceReferenceDate
            if available {
                guard armedAt == nil else { return }
                armToken = UUID()
                armedAt = date
                armedAtMonotonic = instant
                expiresAt = date.addingTimeInterval(remaining)
                monotonicExpiresAt = instant + remaining
            } else {
                guard armedAt != nil, let armedAtMonotonic else { return }
                remaining = max(0, remaining - max(0, instant - armedAtMonotonic))
                self.armedAt = nil
                self.armedAtMonotonic = nil
                expiresAt = nil
                monotonicExpiresAt = nil
            }
        }

        func remainingExecutionTime(
            at date: Date,
            monotonicTime: TimeInterval? = nil
        ) -> TimeInterval {
            guard let armedAtMonotonic else { return remaining }
            let instant = monotonicTime ?? date.timeIntervalSinceReferenceDate
            return max(0, remaining - max(0, instant - armedAtMonotonic))
        }

        var activeDeadline: Deadline? {
            guard let expiresAt, let monotonicExpiresAt else { return nil }
            return Deadline(
                phase: phase,
                token: armToken,
                expiresAt: expiresAt,
                monotonicExpiresAt: monotonicExpiresAt
            )
        }
    }

    private(set) var phase: Phase?
    private(set) var executionBudget: ExecutionBudget?
    private(set) var cancellationDeadline: Deadline?
    private(set) var dataExpectedSince: Date?
    private(set) var connectionStartedAtContinuous: ContinuousClock.Instant?
    private(set) var generation = UUID()
    private(set) var cancellationWatchdogDidFire = false

    var deadline: Deadline? {
        phase == .cancelling ? cancellationDeadline : executionBudget?.activeDeadline
    }

    func remainingExecutionTime(
        at date: Date,
        monotonicTime: TimeInterval? = nil
    ) -> TimeInterval? {
        executionBudget?.remainingExecutionTime(at: date, monotonicTime: monotonicTime)
    }

    // One bounded cancellation observation, using the collector's existing one-shot work item.
    static let cancellationTimeout: TimeInterval = 5

    /// An unchanged native `.connecting` attempt may outlive its paused execution budget.
    /// This age is checked only when foreground/runtime execution is available; it does not
    /// request background execution or change receiving/GATT liveness budgets.
    static let pendingConnectionMaximumAge: TimeInterval = 3 * 60

    func pendingConnectionAge(continuousNow: ContinuousClock.Instant = .now) -> TimeInterval? {
        guard phase == .connection, let connectionStartedAtContinuous,
              continuousNow >= connectionStartedAtContinuous else { return nil }
        let duration = connectionStartedAtContinuous.duration(to: continuousNow)
        return Double(duration.components.seconds) +
            Double(duration.components.attoseconds) / 1_000_000_000_000_000_000
    }

    func pendingConnectionIsOverdue(
        generation: UUID,
        peripheralState: LibreWatchObservedPeripheralState,
        ownership: LibreWatchOwnership,
        executionIsAvailable: Bool,
        cancellationIsActive: Bool,
        continuousNow: ContinuousClock.Instant = .now
    ) -> Bool {
        guard self.generation == generation, ownership == .watch,
              executionIsAvailable, !cancellationIsActive, peripheralState == .connecting,
              let age = pendingConnectionAge(continuousNow: continuousNow) else { return false }
        return age >= Self.pendingConnectionMaximumAge
    }

    var setupInProgress: Bool {
        switch phase {
        case .services, .characteristics, .notifications, .unlock: return true
        default: return false
        }
    }

    var canStartBluetoothOperation: Bool { phase == nil }

    mutating func beginConnection(
        at date: Date,
        applicationIsActive: Bool,
        executionIsAvailable: Bool = true,
        monotonicTime: TimeInterval? = nil,
        continuousNow: ContinuousClock.Instant = .now
    ) {
        // Retries belong to the same logical generation until it is explicitly retired.
        guard phase == nil else { return }
        generation = UUID()
        connectionStartedAtContinuous = continuousNow
        dataExpectedSince = nil
        cancellationDeadline = nil
        cancellationWatchdogDidFire = false
        phase = .connection
        executionBudget = ExecutionBudget(
            phase: .connection,
            duration: applicationIsActive ? 60 : 90,
            at: date,
            executionIsAvailable: executionIsAvailable,
            monotonicTime: monotonicTime
        )
    }

    /// Marks a delivered didConnect as an observed connection boundary unless it completes the
    /// already tracked `.connection` attempt. This retires stale setup/stream callbacks even when
    /// a disconnect transition was never delivered or never got execution time.
    @discardableResult
    mutating func acceptDidConnect(
        at date: Date,
        applicationIsActive: Bool,
        executionIsAvailable: Bool = true,
        monotonicTime: TimeInterval? = nil
    ) -> Bool {
        guard phase != .cancelling, phase != .connection else { return false }
        invalidate()
        beginConnection(
            at: date,
            applicationIsActive: applicationIsActive,
            executionIsAvailable: executionIsAvailable,
            monotonicTime: monotonicTime
        )
        return true
    }

    mutating func beginSetup(
        at date: Date,
        startingAt setupPhase: Phase = .services,
        retiringCurrentGeneration: Bool = false,
        executionIsAvailable: Bool = true,
        monotonicTime: TimeInterval? = nil
    ) {
        guard phase != .cancelling else { return }
        switch setupPhase {
        case .services, .characteristics, .notifications, .unlock:
            break
        case .connection, .receiving, .cancelling:
            return
        }
        if retiringCurrentGeneration { invalidate() }
        connectionStartedAtContinuous = nil
        executionBudget = nil
        cancellationDeadline = nil
        dataExpectedSince = nil
        phase = setupPhase
        refreshSetupBudget(
            at: date,
            executionIsAvailable: executionIsAvailable,
            monotonicTime: monotonicTime
        )
    }

    func acceptsSetup(_ expected: Phase) -> Bool {
        setupInProgress && phase == expected
    }

    @discardableResult
    mutating func setupProgress(
        _ completed: Phase,
        at date: Date,
        executionIsAvailable: Bool = true,
        monotonicTime: TimeInterval? = nil
    ) -> Bool {
        guard acceptsSetup(completed) else { return false }
        switch completed {
        case .services: phase = .characteristics
        case .characteristics: phase = .notifications
        case .notifications: phase = .unlock
        case .unlock:
            receivedPacketOrEnabledNotifications(at: date)
            return true
        default: return false
        }
        refreshSetupBudget(
            at: date,
            executionIsAvailable: executionIsAvailable,
            monotonicTime: monotonicTime
        )
        return true
    }

    mutating func receivedPacketOrEnabledNotifications(at date: Date) {
        guard phase != .cancelling else { return }
        connectionStartedAtContinuous = nil
        executionBudget = nil
        cancellationDeadline = nil
        phase = .receiving
        dataExpectedSince = date
    }

    /// Starts or refreshes the technical BLE liveness budget without changing the timestamp
    /// of the most recently accepted clinical reading. Suspension never consumes this budget.
    mutating func recordReceivingProgress(
        at date: Date,
        timeout: TimeInterval,
        executionIsAvailable: Bool,
        monotonicTime: TimeInterval? = nil
    ) {
        guard phase == .receiving else { return }
        dataExpectedSince = date
        executionBudget = ExecutionBudget(
            phase: .receiving,
            duration: timeout,
            at: date,
            executionIsAvailable: executionIsAvailable,
            monotonicTime: monotonicTime
        )
    }

    /// Migration/safety path for a healthy notification state created before a liveness budget.
    /// It is deliberately one-shot and therefore cannot be refilled by lifecycle churn.
    mutating func ensureReceivingBudget(
        at date: Date,
        timeout: TimeInterval,
        executionIsAvailable: Bool,
        monotonicTime: TimeInterval? = nil
    ) {
        guard phase == .receiving, executionBudget == nil else { return }
        recordReceivingProgress(
            at: date,
            timeout: timeout,
            executionIsAvailable: executionIsAvailable,
            monotonicTime: monotonicTime
        )
    }

    /// Execution budgets consume only foreground or valid extended-runtime time.
    /// Pausing and resuming preserve phase, token, generation and the exact remainder.
    @discardableResult
    mutating func setExecutionAvailable(
        _ available: Bool,
        at date: Date,
        monotonicTime: TimeInterval? = nil
    ) -> Bool {
        guard phase != .cancelling, var budget = executionBudget else { return false }
        let previous = budget
        budget.setExecutionAvailable(available, at: date, monotonicTime: monotonicTime)
        executionBudget = budget
        return budget != previous
    }

    /// Observing .connecting must not fabricate a *new* attempt on every lifecycle event.
    /// The true receiving-without-deadline case enters here with its timing still absent.
    @discardableResult
    mutating func observeLink(
        connected: Bool, connecting: Bool, hasReceptionState: Bool,
        at date: Date, applicationIsActive: Bool, executionIsAvailable: Bool = true,
        monotonicTime: TimeInterval? = nil
    ) -> Bool {
        guard !connected, phase != .cancelling else { return false }
        let staleReception = hasReceptionState || setupInProgress || phase == .receiving
        let missingConnection = connecting && phase != .connection
        guard staleReception || missingConnection else { return false }
        if phase != .connection {
            invalidate()
            if connecting {
                beginConnection(
                    at: date,
                    applicationIsActive: applicationIsActive,
                    executionIsAvailable: executionIsAvailable,
                    monotonicTime: monotonicTime
                )
            }
        }
        return true
    }

    /// Remember only a frame that was already in progress before this receiving
    /// budget expired. Neither a fragment nor a resume may replenish the budget.
    mutating func notePartialFrame(until cutoff: ContinuousClock.Instant?, at date: Date,
                                   monotonicTime: TimeInterval) {
        guard phase == .receiving, let budget = executionBudget,
              budget.remainingExecutionTime(at: date, monotonicTime: monotonicTime) > 0 else { return }
        executionBudget?.partialFrameDeadline = cutoff
    }

    /// The assembler owns the deadline. Replacement bytes, new budgets and clock
    /// changes cannot move the cutoff once the original deadline has elapsed.
    func remainingFrameGrace(until cutoff: ContinuousClock.Instant?,
                             now: ContinuousClock.Instant = .now) -> TimeInterval {
        guard phase == .receiving, let cutoff, executionBudget?.partialFrameDeadline == cutoff,
              now < cutoff else { return 0 }
        let delta = now.duration(to: cutoff).components
        return Double(delta.seconds) + Double(delta.attoseconds) / 1e18
    }

    func timeoutIsCurrent(_ captured: Deadline, ownership: LibreWatchOwnership,
                          cancelling: Bool, at date: Date,
                          monotonicTime: TimeInterval? = nil) -> Bool {
        let instant = monotonicTime ?? date.timeIntervalSinceReferenceDate
        return ownership == .watch && !cancelling && deadline == captured &&
            phase == captured.phase &&
            captured.monotonicExpiresAt.map { instant >= $0 } == true
    }

    func noDataIsOverdue(lastPacketAt: Date?, at date: Date, timeout: TimeInterval) -> Bool {
        guard phase == .receiving, let dataExpectedSince else { return false }
        let lastActivity = max(dataExpectedSince, lastPacketAt ?? dataExpectedSince)
        return date.timeIntervalSince(lastActivity) >= timeout
    }

    func canConnect(at date: Date, peripheralIsDisconnected: Bool,
                    retiredPeripheralIsReleased: Bool,
                    monotonicTime: TimeInterval? = nil) -> Bool {
        phase == .connection && executionBudget.map {
            $0.remainingExecutionTime(at: date, monotonicTime: monotonicTime) > 0
        } == true &&
            peripheralIsDisconnected && retiredPeripheralIsReleased
    }

    func failedConnectionAction(
        at date: Date,
        bluetoothIsPoweredOn: Bool,
        monotonicTime: TimeInterval? = nil
    ) -> FailedConnectionAction {
        guard bluetoothIsPoweredOn else { return .waitForBluetooth }
        guard phase == .connection,
              executionBudget.map({
                  $0.remainingExecutionTime(at: date, monotonicTime: monotonicTime) > 0
              }) == true
        else { return .scanConfirmedSensor }
        return .retryConfirmedPeripheral
    }

    mutating func beginCancellation(at date: Date) {
        guard phase != .cancelling else { return }
        connectionStartedAtContinuous = nil
        dataExpectedSince = nil
        executionBudget = nil
        phase = .cancelling
        cancellationWatchdogDidFire = false
        cancellationDeadline = Deadline(
            phase: .cancelling,
            token: UUID(),
            expiresAt: date.addingTimeInterval(Self.cancellationTimeout),
            monotonicExpiresAt: nil
        )
    }

    /// Timeout may retire a cancelled attempt for scanning, never grant iPhone ownership.
    mutating func finishCancellation(_ captured: Deadline, ownership: LibreWatchOwnership,
                                     returningToPhone: Bool, peripheralIsDisconnected: Bool,
                                     at date: Date) -> CancellationResult? {
        guard phase == .cancelling, cancellationDeadline == captured else { return nil }
        if peripheralIsDisconnected {
            invalidate()
            return .confirmedDisconnected
        }
        guard date >= captured.expiresAt, !cancellationWatchdogDidFire else { return nil }
        cancellationWatchdogDidFire = true
        guard ownership == .watch, !returningToPhone else { return .awaitConfirmedDisconnection }
        invalidate()
        return .retireForScan
    }

    mutating func invalidate() {
        phase = nil
        connectionStartedAtContinuous = nil
        executionBudget = nil
        cancellationDeadline = nil
        dataExpectedSince = nil
        generation = UUID()
        cancellationWatchdogDidFire = false
    }

    private mutating func refreshSetupBudget(
        at date: Date,
        executionIsAvailable: Bool,
        monotonicTime: TimeInterval? = nil
    ) {
        guard let phase else { return }
        executionBudget = ExecutionBudget(
            phase: phase,
            duration: 60,
            at: date,
            executionIsAvailable: executionIsAvailable,
            monotonicTime: monotonicTime
        )
    }
}

/// Tracks one restored Core Bluetooth object graph without weakening the normal identity gates.
/// The collector executes these actions against the exact restored peripheral/service/characteristics.
struct LibreWatchRestorationState: Equatable {
    enum Action: Equatable {
        case stop
        case waitForBluetooth
        case waitForConnection
        case waitForCurrentOperation
        case discoverServices
        case discoverCharacteristics
        case enableNotifications
        case awaitExistingStream
        case preserveActiveStream
    }

    let token: UUID
    let sessionID: UUID
    let sensorIdentity: String
    private(set) var generation: UUID
    private(set) var awaitingStreamEvidence = false
    private(set) var unlockWasRequested = false
    private(set) var streamEvidenceWasReceived = false
    private(set) var mayReuseRestoredObjectGraph: Bool

    init(
        token: UUID = UUID(),
        sessionID: UUID,
        sensorIdentity: String,
        generation: UUID,
        mayReuseRestoredObjectGraph: Bool = true
    ) {
        self.token = token
        self.sessionID = sessionID
        self.sensorIdentity = sensorIdentity
        self.generation = generation
        self.mayReuseRestoredObjectGraph = mayReuseRestoredObjectGraph
    }

    mutating func bind(to generation: UUID) {
        self.generation = generation
    }

    mutating func beginConnectionGeneration(_ generation: UUID) {
        self.generation = generation
        discardRestoredObjectGraph()
    }

    mutating func discardRestoredObjectGraph() {
        awaitingStreamEvidence = false
        unlockWasRequested = false
        streamEvidenceWasReceived = false
        // Services, characteristics and descriptors from the disconnected link are invalid.
        mayReuseRestoredObjectGraph = false
    }

    func belongsTo(
        sessionID: UUID?,
        sensorIdentity: String?,
        ownership: LibreWatchOwnership
    ) -> Bool {
        ownership == .watch && self.sessionID == sessionID &&
            self.sensorIdentity == sensorIdentity
    }

    mutating func nextAction(
        centralIsPoweredOn: Bool,
        peripheralState: LibreWatchObservedPeripheralState,
        hasService: Bool,
        hasWriteCharacteristic: Bool,
        hasReceiveCharacteristic: Bool,
        receiveIsNotifying: Bool,
        connectionPhase: LibreWatchConnectionTiming.Phase?,
        currentGeneration: UUID,
        sessionID: UUID?,
        sensorIdentity: String?,
        ownership: LibreWatchOwnership,
        cancellationIsActive: Bool
    ) -> Action {
        guard belongsTo(
            sessionID: sessionID,
            sensorIdentity: sensorIdentity,
            ownership: ownership
        ), generation == currentGeneration, !cancellationIsActive else {
            return .stop
        }
        guard centralIsPoweredOn else { return .waitForBluetooth }
        guard peripheralState == .connected else { return .waitForConnection }

        if streamEvidenceWasReceived || connectionPhase == .receiving {
            return .preserveActiveStream
        }
        switch connectionPhase {
        case .some(.services), .some(.characteristics), .some(.notifications), .some(.unlock):
            return .waitForCurrentOperation
        case .some(.cancelling):
            return .stop
        case .some(.connection), .none:
            break
        case .some(.receiving):
            return .preserveActiveStream
        }

        guard mayReuseRestoredObjectGraph, hasService else { return .discoverServices }
        guard hasWriteCharacteristic, hasReceiveCharacteristic else {
            return .discoverCharacteristics
        }
        guard receiveIsNotifying else { return .enableNotifications }

        awaitingStreamEvidence = true
        return .awaitExistingStream
    }

    mutating func recordStreamEvidence() {
        streamEvidenceWasReceived = true
        awaitingStreamEvidence = false
    }

    mutating func beginAwaitingStreamEvidence() {
        guard !streamEvidenceWasReceived, !unlockWasRequested else { return }
        awaitingStreamEvidence = true
    }

    mutating func markUnlockRequested() {
        unlockWasRequested = true
        awaitingStreamEvidence = false
    }

    mutating func claimUnknownUnlockRecovery(
        capturedToken: UUID?,
        currentGeneration: UUID,
        phase: LibreWatchConnectionTiming.Phase?,
        sessionID: UUID?,
        sensorIdentity: String?,
        ownership: LibreWatchOwnership,
        cancellationIsActive: Bool
    ) -> Bool {
        guard capturedToken == token,
              belongsTo(
                  sessionID: sessionID,
                  sensorIdentity: sensorIdentity,
                  ownership: ownership
              ),
              generation == currentGeneration,
              phase == .notifications,
              awaitingStreamEvidence,
              !streamEvidenceWasReceived,
              !unlockWasRequested,
              !cancellationIsActive
        else { return false }
        markUnlockRequested()
        return true
    }
}

/// Restoration may contain peripherals whose names are unavailable or no longer belong to the
/// NFC-confirmed session. Never turn the expected name into an observed identity.
struct LibreWatchRestoredPeripheralSelection {
    enum Result: Equatable {
        case match(index: Int)
        case unresolved
        case mismatch
        case ambiguous
    }

    static func select(
        observedNames: [String?],
        expectedSession: LibreWatchDirectSession
    ) -> Result {
        let matches = observedNames.enumerated().compactMap { index, name in
            expectedSession.matches(candidateName: name) ? index : nil
        }
        if matches.count == 1, let index = matches.first {
            return .match(index: index)
        }
        if matches.count > 1 { return .ambiguous }
        return observedNames.contains(where: { $0 == nil }) ? .unresolved : .mismatch
    }

    static func unselectedIndices(count: Int, selectedIndex: Int) -> [Int] {
        guard count > 0, (0 ..< count).contains(selectedIndex) else { return [] }
        return (0 ..< count).filter { $0 != selectedIndex }
    }
}

/// Object identity, rather than a matching characteristic UUID, defines the current GATT graph.
struct LibreWatchRestoredObjectIdentity {
    static func isCurrent(_ candidate: AnyObject, expected: AnyObject?) -> Bool {
        candidate === expected
    }

    static func containsCurrent<T: AnyObject>(_ candidates: [T], expected: AnyObject?) -> Bool {
        guard let expected else { return false }
        return candidates.contains { $0 === expected }
    }
}

/// Per notification stream: tolerate a corrupt frame, recover once after three in a row.
struct LibreWatchFrameLiveness {
    static let invalidFrameLimit = 3
    private(set) var consecutiveInvalidFrames = 0
    private(set) var recoveryRequested = false
    private(set) var lastValidBLEFrameAt: Date?

    mutating func invalidFrame() -> Bool {
        guard !recoveryRequested else { return false }
        consecutiveInvalidFrames += 1
        guard consecutiveInvalidFrames >= Self.invalidFrameLimit else { return false }
        recoveryRequested = true
        return true
    }

    mutating func validFrame(at date: Date = Date()) {
        consecutiveInvalidFrames = 0
        recoveryRequested = false
        lastValidBLEFrameAt = date
    }
}

/// Pure lifecycle policy shared by the Watch collector and deterministic iPhone tests.
/// Timed recovery requires foreground/runtime execution, while Core Bluetooth delegate events
/// may finish one already-established operation whenever Watch still owns the sensor.
/// A single source of truth for the execution granted by a user-initiated
/// Watch takeover. The physical-therapy session is a fallback, never a peer
/// running alongside a workout.
struct LibreWatchRuntimePolicy {
    enum RuntimeKind: String, Codable, Equatable {
        case none, startingWorkout, workout, pausedWorkout, startingExtended, extended
    }

    enum StartAction: Equatable {
        case none, workout, extended
    }

    static func preferredStart(
        userInitiatedTakeover: Bool,
        applicationIsActive: Bool,
        ownership: LibreWatchOwnership,
        healthKitAuthorized: Bool,
        workoutFailed: Bool,
        hasWorkout: Bool,
        hasExtended: Bool
    ) -> StartAction {
        guard userInitiatedTakeover, applicationIsActive, ownership == .watch,
              !hasWorkout, !hasExtended else { return .none }
        return healthKitAuthorized && !workoutFailed ? .workout : .extended
    }

    static func executionIsAvailable(kind: RuntimeKind) -> Bool {
        kind == .workout || kind == .extended
    }

    static func workoutNonRunningIsOverdue(
        sinceUptime: TimeInterval?,
        nowUptime: TimeInterval
    ) -> Bool {
        guard let sinceUptime, sinceUptime.isFinite, nowUptime.isFinite,
              nowUptime >= sinceUptime else { return false }
        // systemUptime pauses while the Watch sleeps, unlike ContinuousClock.
        return nowUptime - sinceUptime >= 30
    }

    static func shouldStop(
        ownership: LibreWatchOwnership,
        sensorChanged: Bool = false,
        watchSessionEnded: Bool = false,
        batteryLevel: Double? = nil
    ) -> Bool {
        ownership != .watch || sensorChanged || watchSessionEnded ||
            // WKInterfaceDevice reports Float; 0.15 can widen just above 0.15.
            (batteryLevel.map { $0 >= 0 && $0 <= 0.15 + 0.000_001 } ?? false)
    }

    static func mayRestartWorkout(
        afterCompetingWorkout: Bool,
        applicationIsActive: Bool,
        ownership: LibreWatchOwnership
    ) -> Bool {
        !afterCompetingWorkout && applicationIsActive && ownership == .watch
    }
}

struct LibreWatchLifecyclePolicy {
    static let foregroundNoDataRecoveryDelay: TimeInterval = 2 * 60
    static let extendedRuntimeNoDataRecoveryDelay: TimeInterval = 3 * 60

    /// @Published sends in willSet. Apply only the still-current value after the complete
    /// session/ownership transaction has returned on main, including delayed handoff replies.
    static func observeCommittedOwnership(
        _ publisher: Published<LibreWatchOwnership>.Publisher,
        current: @escaping () -> LibreWatchOwnership?,
        receive: @escaping (LibreWatchOwnership) -> Void
    ) -> AnyCancellable {
        publisher.dropFirst().receive(on: DispatchQueue.main).sink { ownership in
            guard current() == ownership else { return }
            receive(ownership)
        }
    }

    static func recoveryIsAllowed(
        applicationIsActive: Bool,
        extendedRuntimeIsRunning: Bool,
        ownership: LibreWatchOwnership
    ) -> Bool {
        recoveryIsAllowed(
            applicationState: applicationIsActive ? .active : .background,
            extendedRuntimeIsRunning: extendedRuntimeIsRunning,
            ownership: ownership
        )
    }

    static func recoveryIsAllowed(
        applicationState: LibreWatchApplicationState,
        extendedRuntimeIsRunning: Bool,
        ownership: LibreWatchOwnership
    ) -> Bool {
        ownership == .watch &&
            (applicationState == .active || extendedRuntimeIsRunning)
    }

    static func eventDrivenRecoveryIsAllowed(ownership: LibreWatchOwnership) -> Bool {
        ownership == .watch
    }

    static func shouldHandleDisconnect(alreadyHandled: Bool) -> Bool {
        !alreadyHandled
    }

    static func shouldStartExtendedRuntime(
        userInitiatedTakeover: Bool,
        applicationIsActive: Bool,
        ownership: LibreWatchOwnership,
        alreadyHasSession: Bool
    ) -> Bool {
        userInitiatedTakeover &&
            applicationIsActive &&
            ownership == .watch &&
            !alreadyHasSession
    }

    static func shouldStopExtendedRuntime(
        ownership: LibreWatchOwnership,
        sensorChanged: Bool = false,
        watchSessionEnded: Bool = false
    ) -> Bool {
        ownership != .watch || sensorChanged || watchSessionEnded
    }

    static func disconnectRecoveryAction(
        isDeliberate: Bool,
        systemIsReconnecting: Bool,
        ownership: LibreWatchOwnership
    ) -> LibreWatchDisconnectRecoveryAction {
        if isDeliberate {
            return .finishDeliberateDisconnect
        }
        guard eventDrivenRecoveryIsAllowed(ownership: ownership) else {
            return .noAdditionalWork
        }
        return systemIsReconnecting ? .waitForSystemReconnect : .reconnectManually
    }

    static func reconnectFallbackAction(
        deadline: Date,
        now: Date,
        applicationIsActive: Bool,
        extendedRuntimeIsRunning: Bool,
        ownership: LibreWatchOwnership
    ) -> LibreWatchReconnectFallbackAction {
        guard recoveryIsAllowed(
            applicationIsActive: applicationIsActive,
            extendedRuntimeIsRunning: extendedRuntimeIsRunning,
            ownership: ownership
        ) else {
            return .noAdditionalWork
        }

        let remaining = deadline.timeIntervalSince(now)
        return remaining <= 0 ? .restartConfirmedSensorScan : .wait(remaining)
    }

    static func noDataRecoveryDelay(
        applicationIsActive: Bool,
        extendedRuntimeIsRunning: Bool,
        ownership: LibreWatchOwnership
    ) -> TimeInterval? {
        noDataRecoveryDelay(
            applicationState: applicationIsActive ? .active : .background,
            extendedRuntimeIsRunning: extendedRuntimeIsRunning,
            ownership: ownership
        )
    }

    static func noDataRecoveryDelay(
        applicationState: LibreWatchApplicationState,
        extendedRuntimeIsRunning: Bool,
        ownership: LibreWatchOwnership
    ) -> TimeInterval? {
        guard recoveryIsAllowed(
            applicationState: applicationState,
            extendedRuntimeIsRunning: extendedRuntimeIsRunning,
            ownership: ownership
        ) else { return nil }

        return applicationState == .active
            ? foregroundNoDataRecoveryDelay
            : extendedRuntimeNoDataRecoveryDelay
    }

    /// Chooses one finite liveness budget when notification reception begins. If no continuous
    /// timer execution is currently available, the background-sized budget is created paused.
    static func receivingExecutionBudget(
        applicationState: LibreWatchApplicationState,
        extendedRuntimeIsRunning: Bool
    ) -> TimeInterval {
        applicationState == .active
            ? foregroundNoDataRecoveryDelay
            : extendedRuntimeNoDataRecoveryDelay
    }
}

enum LibreWatchExpiredPhaseAction: Equatable {
    case beginGATTSetup
    case reconcileObservedLink
    case beginControlledRecovery
    case noAdditionalWork
}

enum LibreWatchObservedPeripheralState: String, Codable, Equatable {
    case disconnected
    case connecting
    case connected
    case disconnecting
    case unknown
}

/// A receiving/setup deadline cancels only a still-connected phase that made no newer progress.
/// Native link transitions are reconciled first; once the current connection phase itself has
/// exhausted its immutable budget, every non-connected state is retired through one controlled
/// recovery instead of rescheduling the same expired deadline.
struct LibreWatchExpiredPhasePolicy {
    static func action(
        phase: LibreWatchConnectionTiming.Phase?,
        peripheralState: LibreWatchObservedPeripheralState,
        ownership: LibreWatchOwnership,
        cancellationIsActive: Bool
    ) -> LibreWatchExpiredPhaseAction {
        guard ownership == .watch, !cancellationIsActive, let phase else {
            return .noAdditionalWork
        }
        if phase == .connection {
            switch peripheralState {
            case .connected: return .beginGATTSetup
            case .disconnected, .connecting, .disconnecting, .unknown:
                // This connection generation has consumed its immutable execution budget.
                // Retire it once before returning to the exact-sensor scan; merely reconciling
                // a disconnected auto-reconnect would reschedule the same expired deadline.
                return .beginControlledRecovery
            }
        }
        return peripheralState == .connected
            ? .beginControlledRecovery
            : .reconcileObservedLink
    }
}

struct LibreWatchAlgorithmParameters: Codable, Equatable {
    let slopeSlope: Double
    let slopeOffset: Double
    let offsetSlope: Double
    let offsetOffset: Double
    let extraSlope: Double
    let extraOffset: Double
    let sensorSerialNumber: String

    var isFinite: Bool {
        [slopeSlope, slopeOffset, offsetSlope, offsetOffset, extraSlope, extraOffset]
            .allSatisfy(\.isFinite)
    }
}

enum LibreWatchSessionValidationError: String, Equatable {
    case unsupportedVersion = "Unsupported Watch-session version"
    case invalidSensorUID = "Sensor UID must contain exactly 8 bytes"
    case invalidPatchInfo = "Patch info must contain at least 6 bytes"
    case unsupportedSensorType = "Direct Watch reception supports Libre 2 Plus C6/7F only"
    case missingSensorSerialNumber = "Sensor serial number is missing"
    case invalidExpectedPeripheralName = "Expected Bluetooth identity is invalid"
    case invalidAlgorithmParameters = "Libre algorithm parameters are invalid"
    case algorithmSerialMismatch = "Algorithm parameters belong to another sensor"
}

/// Everything the Watch needs to reconnect to one NFC-authenticated sensor.
struct LibreWatchDirectSession: Codable, Equatable, Identifiable {
    static let currentVersion = 2
    static let supportedSensorTypes: Set<String> = ["C6", "7F"]

    let version: Int
    let id: UUID
    let createdAt: Date
    let sensorUID: Data
    let patchInfo: Data
    let sensorSerialNumber: String
    let sensorTypeRawValue: String
    let expectedPeripheralName: String
    let unlockCode: UInt32
    var unlockCount: UInt16
    let algorithmParameters: LibreWatchAlgorithmParameters

    init(
        version: Int = Self.currentVersion,
        id: UUID = UUID(),
        createdAt: Date = Date(),
        sensorUID: Data,
        patchInfo: Data,
        sensorSerialNumber: String,
        sensorTypeRawValue: String,
        expectedPeripheralName: String,
        unlockCode: UInt32,
        unlockCount: UInt16,
        algorithmParameters: LibreWatchAlgorithmParameters
    ) {
        self.version = version
        self.id = id
        self.createdAt = createdAt
        self.sensorUID = sensorUID
        self.patchInfo = patchInfo
        self.sensorSerialNumber = sensorSerialNumber
        self.sensorTypeRawValue = sensorTypeRawValue.uppercased()
        self.expectedPeripheralName = expectedPeripheralName.uppercased()
        self.unlockCode = unlockCode
        self.unlockCount = unlockCount
        self.algorithmParameters = algorithmParameters
    }

    var validationError: LibreWatchSessionValidationError? {
        guard version == Self.currentVersion else { return .unsupportedVersion }
        guard sensorUID.count == 8 else { return .invalidSensorUID }
        guard patchInfo.count >= 6 else { return .invalidPatchInfo }
        guard Self.supportedSensorTypes.contains(sensorTypeRawValue) else {
            return .unsupportedSensorType
        }
        guard !sensorSerialNumber.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .missingSensorSerialNumber
        }
        guard expectedIdentityIsValid else { return .invalidExpectedPeripheralName }
        guard algorithmParameters.isFinite else { return .invalidAlgorithmParameters }
        guard algorithmParameters.sensorSerialNumber.caseInsensitiveCompare(sensorSerialNumber) == .orderedSame else {
            return .algorithmSerialMismatch
        }
        return nil
    }

    var isValid: Bool { validationError == nil }

    func matches(candidateName: String?) -> Bool {
        guard isValid,
              let candidateName,
              !candidateName.isEmpty
        else { return false }

        return candidateName.uppercased() == expectedPeripheralName
    }

    func representsSameSensor(as other: LibreWatchDirectSession) -> Bool {
        sensorUID == other.sensorUID &&
            patchInfo == other.patchInfo &&
            sensorSerialNumber.caseInsensitiveCompare(other.sensorSerialNumber) == .orderedSame &&
            expectedPeripheralName.caseInsensitiveCompare(other.expectedPeripheralName) == .orderedSame
    }

    func redactedIdentity(salt: UInt64 = 0x4C_32_50_57) -> String {
        var digest = UInt64(14_695_981_039_346_656_037) ^ salt
        for byte in sensorUID {
            digest ^= UInt64(byte)
            digest &*= 1_099_511_628_211
        }
        return String(format: "Libre-%06X", digest & 0xFF_FFFF)
    }

    private var expectedIdentityIsValid: Bool {
        if sensorTypeRawValue == "C6" {
            return expectedPeripheralName == "ABBOTT" + sensorSerialNumber.uppercased()
        }

        guard sensorTypeRawValue == "7F", expectedPeripheralName.count == 12 else {
            return false
        }

        let hexadecimal = CharacterSet(charactersIn: "0123456789ABCDEF")
        return expectedPeripheralName.unicodeScalars.allSatisfy { hexadecimal.contains($0) }
    }
}

enum LibreWatchValueDomain: String, Codable, Equatable {
    case factoryNativeMGDL
    case xDripRawGlucose
}

/// A versioned Watch reading keeps both Libre value domains. `valueDomain` records which
/// one was selected by the matching iPhone calibration snapshot when the frame arrived.
struct LibreWatchDirectReadingPayload: Codable, Equatable, Identifiable {
    static let currentVersion = 2

    let version: Int
    let id: UUID
    let sessionID: UUID
    let valueDomain: LibreWatchValueDomain
    let nativeGlucoseMGDL: Double
    let previousNativeGlucoseMGDL: Double
    let rawGlucose: UInt16
    let previousRawGlucose: UInt16
    let sensorTimeInMinutes: UInt16
    let receivedAt: Date
    let calibrationRevision: UInt64

    init(
        version: Int = Self.currentVersion,
        id: UUID = UUID(),
        sessionID: UUID,
        valueDomain: LibreWatchValueDomain,
        nativeGlucoseMGDL: Double,
        previousNativeGlucoseMGDL: Double,
        rawGlucose: UInt16,
        previousRawGlucose: UInt16,
        sensorTimeInMinutes: UInt16,
        receivedAt: Date,
        calibrationRevision: UInt64
    ) {
        self.version = version
        self.id = id
        self.sessionID = sessionID
        self.valueDomain = valueDomain
        self.nativeGlucoseMGDL = nativeGlucoseMGDL
        self.previousNativeGlucoseMGDL = previousNativeGlucoseMGDL
        self.rawGlucose = rawGlucose
        self.previousRawGlucose = previousRawGlucose
        self.sensorTimeInMinutes = sensorTimeInMinutes
        self.receivedAt = receivedAt
        self.calibrationRevision = calibrationRevision
    }

    var isValid: Bool {
        isValid(at: Date())
    }

    func isValid(at date: Date) -> Bool {
        version == Self.currentVersion &&
            nativeGlucoseMGDL.isFinite &&
            nativeGlucoseMGDL > 0 &&
            nativeGlucoseMGDL <= 3_000 &&
            previousNativeGlucoseMGDL.isFinite &&
            previousNativeGlucoseMGDL > 0 &&
            previousNativeGlucoseMGDL <= 3_000 &&
            rawGlucose > 0 &&
            rawGlucose <= 0x3FFF &&
            previousRawGlucose > 0 &&
            previousRawGlucose <= 0x3FFF &&
            calibrationRevision > 0 &&
            receivedAt <= date.addingTimeInterval(5 * 60)
    }

    var xDripCalibrationInput: Double {
        Double(rawGlucose) * ConstantsBloodGlucose.libreMultiplier
    }

    var previousXDripCalibrationInput: Double {
        Double(previousRawGlucose) * ConstantsBloodGlucose.libreMultiplier
    }

    func sourceValue(for domain: LibreWatchValueDomain) -> Double {
        switch domain {
        case .factoryNativeMGDL:
            return nativeGlucoseMGDL
        case .xDripRawGlucose:
            return xDripCalibrationInput
        }
    }

    func previousSourceValue(for domain: LibreWatchValueDomain) -> Double {
        switch domain {
        case .factoryNativeMGDL:
            return previousNativeGlucoseMGDL
        case .xDripRawGlucose:
            return previousXDripCalibrationInput
        }
    }

    func sourceTrendPerMinute(for domain: LibreWatchValueDomain) -> Double {
        (sourceValue(for: domain) - previousSourceValue(for: domain)) / 2
    }

    func isValid(for snapshot: LibreWatchCalibrationSnapshot) -> Bool {
        isValid(for: snapshot, at: Date())
    }

    func isValid(for snapshot: LibreWatchCalibrationSnapshot, at date: Date) -> Bool {
        isValid(at: date) &&
            snapshot.isValid &&
            sessionID == snapshot.watchSessionID &&
            valueDomain == snapshot.requiredValueDomain &&
            calibrationRevision <= snapshot.revision
    }

    func isCurrent(
        at date: Date,
        freshnessInterval: TimeInterval = 3 * 60
    ) -> Bool {
        isValid(at: date) && date.timeIntervalSince(receivedAt) <= freshnessInterval
    }
}

/// Shared ordering and freshness gate for direct Watch readings. It deliberately does not
/// inspect glucose values, so a fresh physiological LOW is treated exactly like any other value.
struct LibreWatchReadingAcceptancePolicy {
    static let maximumTransportAge: TimeInterval = 3 * 60

    private(set) var sessionID: UUID?
    private(set) var acceptedPayloadIDs = Set<UUID>()
    private(set) var lastSensorTimeInMinutes: UInt16?
    private(set) var lastReceivedAt: Date?

    mutating func reset(
        for sessionID: UUID? = nil,
        seeding reading: LibreWatchDirectReadingPayload? = nil
    ) {
        self.sessionID = sessionID
        acceptedPayloadIDs.removeAll(keepingCapacity: true)
        lastSensorTimeInMinutes = nil
        lastReceivedAt = nil

        guard let sessionID,
              let reading,
              reading.isValid,
              reading.sessionID == sessionID
        else { return }

        acceptedPayloadIDs.insert(reading.id)
        lastSensorTimeInMinutes = reading.sensorTimeInMinutes
        lastReceivedAt = reading.receivedAt
    }

    mutating func accept(
        _ reading: LibreWatchDirectReadingPayload,
        for expectedSessionID: UUID,
        now: Date = Date(),
        maximumAge: TimeInterval = LibreWatchReadingAcceptancePolicy.maximumTransportAge
    ) -> Bool {
        guard reading.isValid(at: now),
              reading.sessionID == expectedSessionID,
              now.timeIntervalSince(reading.receivedAt) <= maximumAge
        else { return false }

        if sessionID != expectedSessionID {
            reset(for: expectedSessionID)
        }

        guard !acceptedPayloadIDs.contains(reading.id),
              lastSensorTimeInMinutes.map({ reading.sensorTimeInMinutes > $0 }) ?? true,
              lastReceivedAt.map({ reading.receivedAt > $0 }) ?? true
        else { return false }

        acceptedPayloadIDs.insert(reading.id)
        lastSensorTimeInMinutes = reading.sensorTimeInMinutes
        lastReceivedAt = reading.receivedAt
        return true
    }
}

/// The production acceptance boundary: write the delivery queue before publishing the
/// local reading. No inout access remains open while local display/alarms run.
enum LibreWatchReadingSubmission {
    enum Persistence: String {
        case durable, pendingWrite, notRetained

        var issue: String? {
            switch self {
            case .durable: return nil
            case .pendingWrite: return "Målinger afventer sikker lokal lagring"
            case .notRetained: return "En måling kunne ikke gemmes i leveringskøen"
            }
        }
    }

    struct Commit {
        let acceptance: LibreWatchReadingAcceptancePolicy
        let outbox: LibreWatchConnectivityOutbox
        let persistence: Persistence
    }

    @discardableResult
    static func receive(
        _ reading: LibreWatchDirectReadingPayload,
        sessionID: UUID,
        acceptance: LibreWatchReadingAcceptancePolicy,
        outbox: LibreWatchConnectivityOutbox,
        at date: Date,
        persist: (inout LibreWatchConnectivityOutbox) -> Bool,
        publishLocally: (Commit) -> Void
    ) -> Bool {
        var candidateAcceptance = acceptance
        guard candidateAcceptance.accept(reading, for: sessionID, now: date) else { return false }
        var pending = outbox
        let admitted = pending.enqueue(.reading(reading), now: date)
        let saved = admitted && persist(&pending)
        let retained = pending.items.contains { $0.id == reading.id }
        let persistence: Persistence = !retained ? .notRetained : (saved ? .durable : .pendingWrite)
        // Local clinical acceptance is not a phone receipt, nor a claim that a failed
        // disk write succeeded. Keep local display/alarms available during storage failure.
        publishLocally(Commit(acceptance: candidateAcceptance, outbox: pending, persistence: persistence))
        return true
    }

    struct Restoration {
        let reading: LibreWatchDirectReadingPayload
        let outbox: LibreWatchConnectivityOutbox
        let persistence: Persistence
    }

    static func restore(
        cached: LibreWatchPersistedDirectReading?,
        outbox: LibreWatchConnectivityOutbox,
        session: LibreWatchDirectSession,
        calibration: LibreWatchCalibrationSnapshot,
        at date: Date,
        persist: (inout LibreWatchConnectivityOutbox) -> Bool
    ) -> Restoration? {
        guard calibration.matches(session: session) else { return nil }
        let cached = cached.flatMap { $0.isValid(for: session, calibration: calibration) ? $0 : nil }
        var pending = outbox
        pending.retain(sessionID: session.id)
        pending.prune(at: date)
        if let cached, cached.queuePersistenceConfirmed != true,
           cached.sourceReading.calibrationRevision == calibration.revision {
            // Repair an old-version accept-before-enqueue window or a failed queue write.
            // Stable IDs make repair idempotent; enqueue still enforces age/size bounds.
            pending.enqueue(.reading(cached.sourceReading), now: date)
        }
        // A previous file read may have failed. Persistence can merge a newer
        // on-disk reading into pending, so select the displayed reading afterward.
        let saved = persist(&pending)
        let queued = pending.items.compactMap(\.reading).filter {
            $0.sessionID == session.id && $0.calibrationRevision == calibration.revision &&
                $0.isValid(for: calibration, at: date)
        }.max { $0.receivedAt < $1.receivedAt }
        // A process may stop after the queue commit but before the display cache commit.
        let reading: LibreWatchDirectReadingPayload
        if let queued, cached.map({ queued.receivedAt > $0.sourceReading.receivedAt }) ?? true {
            reading = queued
        } else if let cached {
            reading = cached.sourceReading
        } else { return nil }
        let retained = pending.items.contains { $0.id == reading.id }
        let previouslyCommitted = cached?.sourceReading.id == reading.id && cached?.queuePersistenceConfirmed == true
        let persistence: Persistence = previouslyCommitted || (retained && saved) ? .durable
            : (retained ? .pendingWrite : .notRetained)
        return Restoration(reading: reading, outbox: pending, persistence: persistence)
    }
}

struct LibreWatchDirectDeltaPolicy {
    static let maximumGap: TimeInterval = 3 * 60

    static func sourceDelta(
        current: LibreWatchDirectReadingPayload,
        previous: LibreWatchDirectReadingPayload,
        calibration: LibreWatchCalibrationSnapshot
    ) -> Double? {
        guard current.sessionID == previous.sessionID,
              current.valueDomain == previous.valueDomain,
              current.calibrationRevision == previous.calibrationRevision,
              current.isValid(for: calibration),
              previous.isValid(for: calibration),
              previous.sensorTimeInMinutes < current.sensorTimeInMinutes,
              previous.receivedAt < current.receivedAt,
              current.receivedAt.timeIntervalSince(previous.receivedAt) <= maximumGap
        else { return nil }
        return current.sourceValue(for: calibration.requiredValueDomain) -
            previous.sourceValue(for: calibration.requiredValueDomain)
    }
}

enum LibreWatchCalibrationType: String, Codable, Equatable {
    case factoryCalibrated
    case fixedSlope
    case nonFixedSlope

    var usesXDripCalibration: Bool {
        self != .factoryCalibrated
    }

    var requiredValueDomain: LibreWatchValueDomain {
        usesXDripCalibration ? .xDripRawGlucose : .factoryNativeMGDL
    }
}

struct LibreWatchDirectPresentation: Equatable {
    let glucoseMGDL: Double
    let trendMGDLPerMinute: Double?
    let deltaMGDL: Double?
    let isStale: Bool
}

/// Versioned snapshot of the iPhone calibration needed to render direct readings on Watch.
/// The original direct value is still sent to iPhone and calibrated there exactly once.
struct LibreWatchCalibrationSnapshot: Codable, Equatable {
    static let currentVersion = 1

    let version: Int
    let activeSensorID: String
    let sensorUID: Data
    let sensorSerialNumber: String
    let watchSessionID: UUID
    let calibrationType: LibreWatchCalibrationType
    let slope: Double
    let intercept: Double
    let rawValueDivider: Double
    let calibratedAt: Date
    let revision: UInt64

    init(
        version: Int = Self.currentVersion,
        activeSensorID: String,
        sensorUID: Data,
        sensorSerialNumber: String,
        watchSessionID: UUID,
        calibrationType: LibreWatchCalibrationType,
        slope: Double,
        intercept: Double,
        rawValueDivider: Double,
        calibratedAt: Date,
        revision: UInt64
    ) {
        self.version = version
        self.activeSensorID = activeSensorID
        self.sensorUID = sensorUID
        self.sensorSerialNumber = sensorSerialNumber
        self.watchSessionID = watchSessionID
        self.calibrationType = calibrationType
        self.slope = slope
        self.intercept = intercept
        self.rawValueDivider = rawValueDivider
        self.calibratedAt = calibratedAt
        self.revision = revision
    }

    var isValid: Bool {
        let dividerIsValid = calibrationType.usesXDripCalibration
            ? rawValueDivider == 1_000
            : rawValueDivider == 1

        return version == Self.currentVersion &&
            !activeSensorID.isEmpty &&
            sensorUID.count == 8 &&
            !sensorSerialNumber.isEmpty &&
            slope.isFinite &&
            intercept.isFinite &&
            rawValueDivider.isFinite &&
            dividerIsValid &&
            revision > 0
    }

    var requiredValueDomain: LibreWatchValueDomain {
        calibrationType.requiredValueDomain
    }

    func matches(session: LibreWatchDirectSession) -> Bool {
        isValid &&
            watchSessionID == session.id &&
            sensorUID == session.sensorUID &&
            sensorSerialNumber.caseInsensitiveCompare(session.sensorSerialNumber) == .orderedSame
    }

    func hasSameCalibration(as other: LibreWatchCalibrationSnapshot) -> Bool {
        activeSensorID == other.activeSensorID &&
            sensorUID == other.sensorUID &&
            sensorSerialNumber.caseInsensitiveCompare(other.sensorSerialNumber) == .orderedSame &&
            watchSessionID == other.watchSessionID &&
            calibrationType == other.calibrationType &&
            slope == other.slope &&
            intercept == other.intercept &&
            rawValueDivider == other.rawValueDivider &&
            calibratedAt == other.calibratedAt
    }

    func displayedGlucose(for reading: LibreWatchDirectReadingPayload) -> Double? {
        guard reading.isValid(for: self), reading.sessionID == watchSessionID else { return nil }

        if calibrationType == .factoryCalibrated {
            // Mirrors NoCalibrator: factory values are already mg/dL and are only capped.
            return min(600, reading.nativeGlucoseMGDL)
        }

        // Mirrors Libre2BLEUtilities + Libre1Calibrator exactly: the 14-bit Libre value is
        // multiplied first, then Calibrator divides that input by 1000 before applying slope.
        let calibrated = slope * (reading.xDripCalibrationInput / rawValueDivider) + intercept
        guard calibrated.isFinite else { return nil }

        // Calibrator uses 38 as an internal failure sentinel when the calculation never
        // produced a usable value. It must not become a physiological LOW on Watch or be
        // forwarded to iPhone. A completed low calculation is clamped to 39 below.
        guard calibrated >= 10 else { return nil }
        return min(400, max(39, calibrated))
    }

    func displayedTrend(for reading: LibreWatchDirectReadingPayload) -> Double? {
        guard reading.isValid(for: self), reading.sessionID == watchSessionID else { return nil }

        let sourceTrend = reading.sourceTrendPerMinute(for: requiredValueDomain)
        let displayedTrend = calibrationType.usesXDripCalibration
            ? slope * sourceTrend / rawValueDivider
            : sourceTrend
        return displayedTrend.isFinite ? displayedTrend : nil
    }

    func displayedDelta(sourceDelta: Double?) -> Double? {
        guard let sourceDelta, sourceDelta.isFinite else { return nil }
        if calibrationType == .factoryCalibrated {
            return sourceDelta
        }
        let calibratedDelta = slope * sourceDelta / rawValueDivider
        return calibratedDelta.isFinite ? calibratedDelta : nil
    }

    func presentation(
        for reading: LibreWatchDirectReadingPayload,
        sourceDelta: Double?,
        at date: Date
    ) -> LibreWatchDirectPresentation? {
        guard let glucose = displayedGlucose(for: reading) else { return nil }
        let isStale = !reading.isCurrent(at: date)
        return LibreWatchDirectPresentation(
            glucoseMGDL: glucose,
            trendMGDLPerMinute: isStale ? nil : displayedTrend(for: reading),
            deltaMGDL: isStale ? nil : displayedDelta(sourceDelta: sourceDelta),
            isStale: isStale
        )
    }
}

/// Last direct reading as rendered on Watch. Source values are retained so a newer
/// calibration snapshot can immediately recompute the display without waiting for Libre.
struct LibreWatchPersistedDirectReading: Codable, Equatable {
    static let currentVersion = 2

    let version: Int
    let sessionID: UUID
    let sensorIdentity: String
    let sourceReading: LibreWatchDirectReadingPayload
    let sourceDelta: Double?
    let displayedGlucoseMGDL: Double
    let displayedTrendMGDLPerMinute: Double?
    let displayedDeltaMGDL: Double?
    let calibrationRevision: UInt64?
    // Optional for existing v2 caches. Unknown legacy commits get one idempotent repair.
    var queuePersistenceConfirmed: Bool?

    init(
        version: Int = Self.currentVersion,
        sessionID: UUID,
        sensorIdentity: String,
        sourceReading: LibreWatchDirectReadingPayload,
        sourceDelta: Double? = nil,
        displayedGlucoseMGDL: Double,
        displayedTrendMGDLPerMinute: Double?,
        displayedDeltaMGDL: Double? = nil,
        calibrationRevision: UInt64?,
        queuePersistenceConfirmed: Bool? = nil
    ) {
        self.version = version
        self.sessionID = sessionID
        self.sensorIdentity = sensorIdentity
        self.sourceReading = sourceReading
        self.sourceDelta = sourceDelta
        self.displayedGlucoseMGDL = displayedGlucoseMGDL
        self.displayedTrendMGDLPerMinute = displayedTrendMGDLPerMinute
        self.displayedDeltaMGDL = displayedDeltaMGDL
        self.calibrationRevision = calibrationRevision
        self.queuePersistenceConfirmed = queuePersistenceConfirmed
    }

    func isValid(
        for session: LibreWatchDirectSession,
        calibration: LibreWatchCalibrationSnapshot
    ) -> Bool {
        version == Self.currentVersion &&
            sessionID == session.id &&
            sourceReading.sessionID == session.id &&
            sensorIdentity == session.redactedIdentity() &&
            calibration.matches(session: session) &&
            sourceReading.isValid(for: calibration) &&
            displayedGlucoseMGDL.isFinite &&
            displayedGlucoseMGDL > 0 &&
            displayedGlucoseMGDL <= 600 &&
            (sourceDelta?.isFinite ?? true) &&
            (displayedTrendMGDLPerMinute?.isFinite ?? true) &&
            (displayedDeltaMGDL?.isFinite ?? true)
    }
}

/// Main-context store for the delivery queue, not a second reading/clinical pipeline.
/// Every changed snapshot is atomically written before transport. No RAM batching window:
/// a completed write survives process termination; an interrupted replacement leaves the
/// previous file. Identical *successfully persisted* snapshots do not encode/write again.
final class LibreWatchOutboxFileStore {
    enum StoreError: Error { case unavailableLocation, notLoaded, exceedsBounds }
    typealias Writer = (Data, URL) throws -> Void
    typealias Reader = (URL) throws -> Data
    private let fileURL: URL?
    private let defaults: UserDefaults
    private let writer: Writer
    private let reader: Reader
    private var didLoad = false
    private var durableSnapshot: LibreWatchConnectivityOutbox?

    init(fileURL: URL? = nil, defaults: UserDefaults = .standard,
         reader: @escaping Reader = { try Data(contentsOf: $0) },
         writer: @escaping Writer = { try $0.write(to: $1, options: .atomic) }) {
        self.fileURL = fileURL ?? FileManager.default.urls(for: .applicationSupportDirectory,
            in: .userDomainMask).first?.appendingPathComponent("LibreWatch/outbox-v2.json")
        self.defaults = defaults
        self.writer = writer
        self.reader = reader
    }

    func load(at date: Date = Date()) throws -> LibreWatchConnectivityOutbox {
        didLoad = false
        durableSnapshot = nil
        guard let fileURL else { throw StoreError.unavailableLocation }
        let data: Data?
        do {
            data = try reader(fileURL)
        } catch let error as NSError where error.domain == NSCocoaErrorDomain &&
            error.code == CocoaError.fileReadNoSuchFile.rawValue {
            data = nil
        }
        // An unreadable/corrupt existing file must NOT become an empty queue that a
        // subsequent flush overwrites. Only a successful load authorizes saves.
        let stored: LibreWatchConnectivityOutbox
        if let data {
            stored = try JSONDecoder().decode(LibreWatchConnectivityOutbox.self, from: data)
            durableSnapshot = stored // cache BEFORE pruning; changes still require a write
        } else if let legacy = defaults.data(forKey: LibreWatchMessageKey.persistedOutbox) {
            stored = try JSONDecoder().decode(LibreWatchConnectivityOutbox.self, from: legacy)
            durableSnapshot = nil // migration is not complete until the first file commit
        } else {
            stored = LibreWatchConnectivityOutbox()
            durableSnapshot = nil
        }
        didLoad = true
        var outbox = stored
        outbox.prune(at: date)
        return outbox
    }

    func save(_ outbox: LibreWatchConnectivityOutbox) throws {
        guard didLoad else { throw StoreError.notLoaded }
        guard let fileURL else { throw StoreError.unavailableLocation }
        if durableSnapshot != outbox {
            let data = try JSONEncoder().encode(outbox)
            // Never silently trim a different queue from the one the sender owns.
            guard outbox.items.count <= LibreWatchConnectivityOutbox.maximumItems,
                  data.count <= LibreWatchConnectivityOutbox.maximumEncodedBytes
            else { throw StoreError.exceedsBounds }
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try writer(data, fileURL)
            durableSnapshot = outbox // only a successful write may suppress an identical retry
        }
        // File (including an EMPTY snapshot) is authoritative if a process dies here.
        // Never remove the legacy queue on a failed migration write.
        defaults.removeObject(forKey: LibreWatchMessageKey.persistedOutbox)
    }

    func clear() throws {
        if !didLoad { _ = try load() }
        try save(LibreWatchConnectivityOutbox()) // durable tombstone, not file deletion
    }

    func prepareForDelivery(_ pending: inout LibreWatchConnectivityOutbox,
                            sessionID: UUID?, at date: Date = Date()) throws {
        if !didLoad {
            var restored = try load(at: date)
            restored.mergePendingAfterReadFailure(pending, at: date)
            restored.retain(sessionID: sessionID)
            pending = restored
        }
        try save(pending)
    }
}

enum LibreWatchSessionStore {
    #if os(watchOS)
    private static let outboxFileStore = LibreWatchOutboxFileStore()
    private static var outboxPersistenceFailureLogged = false

    private static func reportOutboxPersistenceFailure(_ error: Error) {
        guard !outboxPersistenceFailureLogged else { return }
        outboxPersistenceFailureLogged = true
        let error = error as NSError
        // Do not recursively enqueue a diagnostic about an outbox write failure.
        os_log("Libre outbox storage failed, domain=%{public}@ code=%{public}ld; retaining memory and previous file",
            log: .default, type: .error, error.domain, error.code)
    }
    #endif
    static func loadSession(defaults: UserDefaults = .standard) -> LibreWatchDirectSession? {
        guard let data = defaults.data(forKey: LibreWatchMessageKey.persistedSession),
              let session = try? JSONDecoder().decode(LibreWatchDirectSession.self, from: data),
              session.isValid
        else { return nil }
        return session
    }

    static func saveSession(_ session: LibreWatchDirectSession, defaults: UserDefaults = .standard) {
        guard session.isValid, let data = try? JSONEncoder().encode(session) else { return }
        if let previous = loadSession(defaults: defaults),
           previous.id != session.id || !previous.representsSameSensor(as: session) {
            clearReleaseReceipt(defaults: defaults)
        }
        defaults.set(data, forKey: LibreWatchMessageKey.persistedSession)
    }

    static func loadOwnership(defaults: UserDefaults = .standard) -> LibreWatchOwnership {
        guard let rawValue = defaults.string(forKey: LibreWatchMessageKey.persistedOwnership),
              let ownership = LibreWatchOwnership(rawValue: rawValue)
        else { return .iphone }
        return ownership
    }

    static func saveOwnership(_ ownership: LibreWatchOwnership, defaults: UserDefaults = .standard) {
        defaults.set(ownership.rawValue, forKey: LibreWatchMessageKey.persistedOwnership)
    }

    static func loadCalibration(defaults: UserDefaults = .standard) -> LibreWatchCalibrationSnapshot? {
        guard let data = defaults.data(forKey: LibreWatchMessageKey.persistedCalibration),
              let snapshot = try? JSONDecoder().decode(LibreWatchCalibrationSnapshot.self, from: data),
              snapshot.isValid
        else { return nil }
        return snapshot
    }

    static func saveCalibration(
        _ snapshot: LibreWatchCalibrationSnapshot,
        defaults: UserDefaults = .standard
    ) {
        guard snapshot.isValid, let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: LibreWatchMessageKey.persistedCalibration)
    }

    static func clearCalibration(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: LibreWatchMessageKey.persistedCalibration)
    }

    static func loadReading(defaults: UserDefaults = .standard) -> LibreWatchPersistedDirectReading? {
        defaults.removeObject(forKey: LibreWatchMessageKey.legacyPersistedReading)
        guard let data = defaults.data(forKey: LibreWatchMessageKey.persistedReading),
              let reading = try? JSONDecoder().decode(LibreWatchPersistedDirectReading.self, from: data),
              reading.version == LibreWatchPersistedDirectReading.currentVersion
        else {
            defaults.removeObject(forKey: LibreWatchMessageKey.persistedReading)
            return nil
        }
        return reading
    }

    static func saveReading(
        _ reading: LibreWatchPersistedDirectReading,
        defaults: UserDefaults = .standard
    ) {
        guard let data = try? JSONEncoder().encode(reading) else { return }
        defaults.set(data, forKey: LibreWatchMessageKey.persistedReading)
    }

    static func clearReading(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: LibreWatchMessageKey.persistedReading)
        defaults.removeObject(forKey: LibreWatchMessageKey.legacyPersistedReading)
    }

    static func loadOutbox(defaults: UserDefaults = .standard) -> LibreWatchConnectivityOutbox {
        #if os(watchOS)
        if defaults === UserDefaults.standard {
            do {
                let outbox = try outboxFileStore.load()
                _ = saveOutbox(outbox, defaults: defaults)
                return outbox
            } catch {
                reportOutboxPersistenceFailure(error)
                return LibreWatchConnectivityOutbox()
            }
        }
        #endif
        guard let data = defaults.data(forKey: LibreWatchMessageKey.persistedOutbox),
              var outbox = try? JSONDecoder().decode(LibreWatchConnectivityOutbox.self, from: data)
        else { return LibreWatchConnectivityOutbox() }
        outbox.prune()
        return outbox
    }

    @discardableResult
    static func saveOutbox(
        _ outbox: LibreWatchConnectivityOutbox,
        defaults: UserDefaults = .standard
    ) -> Bool {
        #if os(watchOS)
        if defaults === UserDefaults.standard {
            return LibreWatchCallbackWorkProfiler.shared.measure(.outboxPersistence) {
                do {
                    try outboxFileStore.save(outbox)
                    outboxPersistenceFailureLogged = false
                    return true
                } catch {
                    reportOutboxPersistenceFailure(error)
                    return false
                }
            }
        }
        #endif
        guard let data = try? JSONEncoder().encode(outbox) else { return false }
        defaults.set(data, forKey: LibreWatchMessageKey.persistedOutbox)
        return true
    }

    /// Retry a failed initial read only while already executing; never replace newer RAM
    /// readings with an old file, cross a replaced session, or schedule a background timer.
    static func prepareOutboxForDelivery(_ outbox: inout LibreWatchConnectivityOutbox,
                                        sessionID: UUID?, at date: Date = Date()) -> Bool {
        #if os(watchOS)
        return LibreWatchCallbackWorkProfiler.shared.measure(.outboxPersistence) {
            do {
                try outboxFileStore.prepareForDelivery(&outbox, sessionID: sessionID, at: date)
                outboxPersistenceFailureLogged = false
                return true
            } catch {
                reportOutboxPersistenceFailure(error)
                return false
            }
        }
        #else
        return saveOutbox(outbox)
        #endif
    }

    static func loadDiagnosticReceipts(
        defaults: UserDefaults = .standard
    ) -> LibreWatchDiagnosticReceiptLedger {
        guard let data = defaults.data(forKey: LibreWatchMessageKey.persistedDiagnosticReceipts),
              var ledger = try? JSONDecoder().decode(LibreWatchDiagnosticReceiptLedger.self, from: data)
        else { return LibreWatchDiagnosticReceiptLedger() }
        ledger.prune()
        return ledger
    }

    static func saveDiagnosticReceipts(
        _ ledger: LibreWatchDiagnosticReceiptLedger,
        defaults: UserDefaults = .standard
    ) {
        guard let data = try? JSONEncoder().encode(ledger) else { return }
        defaults.set(data, forKey: LibreWatchMessageKey.persistedDiagnosticReceipts)
    }

    static func loadDiagnosticJournal(
        defaults: UserDefaults = .standard,
        at date: Date = Date()
    ) -> LibreWatchDiagnosticJournal {
        guard let data = defaults.data(forKey: LibreWatchMessageKey.persistedDiagnosticJournal),
              var journal = try? JSONDecoder().decode(LibreWatchDiagnosticJournal.self, from: data)
        else { return LibreWatchDiagnosticJournal() }
        journal.prune(at: date)
        return journal
    }

    static func saveDiagnosticJournal(
        _ journal: LibreWatchDiagnosticJournal,
        defaults: UserDefaults = .standard,
        at date: Date = Date()
    ) {
        var boundedJournal = journal
        boundedJournal.prune(at: date)
        guard let data = try? JSONEncoder().encode(boundedJournal) else { return }
        defaults.set(data, forKey: LibreWatchMessageKey.persistedDiagnosticJournal)
    }

    static func loadRecoveryAttempt(
        defaults: UserDefaults = .standard
    ) -> LibreWatchRecoveryAttemptState {
        guard let data = defaults.data(forKey: LibreWatchMessageKey.persistedRecoveryAttempt),
              let state = try? JSONDecoder().decode(LibreWatchRecoveryAttemptState.self, from: data)
        else { return LibreWatchRecoveryAttemptState() }
        return state
    }

    static func saveRecoveryAttempt(
        _ state: LibreWatchRecoveryAttemptState,
        defaults: UserDefaults = .standard
    ) {
        guard state.context != nil else {
            defaults.removeObject(forKey: LibreWatchMessageKey.persistedRecoveryAttempt)
            return
        }
        guard let data = try? JSONEncoder().encode(state) else { return }
        defaults.set(data, forKey: LibreWatchMessageKey.persistedRecoveryAttempt)
    }

    static func loadReleaseReceipt(
        defaults: UserDefaults = .standard
    ) -> LibreWatchReleaseReceipt? {
        guard let data = defaults.data(forKey: LibreWatchMessageKey.persistedReleaseReceipt) else {
            return nil
        }
        return try? JSONDecoder().decode(LibreWatchReleaseReceipt.self, from: data)
    }

    static func saveReleaseReceipt(
        _ receipt: LibreWatchReleaseReceipt,
        defaults: UserDefaults = .standard
    ) {
        guard let data = try? JSONEncoder().encode(receipt) else { return }
        defaults.set(data, forKey: LibreWatchMessageKey.persistedReleaseReceipt)
    }

    static func clearReleaseReceipt(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: LibreWatchMessageKey.persistedReleaseReceipt)
    }

    static func clear(defaults: UserDefaults = .standard) {
        #if os(watchOS)
        if defaults === UserDefaults.standard {
            do { try outboxFileStore.clear() }
            catch { reportOutboxPersistenceFailure(error); return }
        }
        #endif
        defaults.removeObject(forKey: LibreWatchMessageKey.persistedSession)
        defaults.removeObject(forKey: LibreWatchMessageKey.persistedOwnership)
        defaults.removeObject(forKey: LibreWatchMessageKey.persistedCalibration)
        defaults.removeObject(forKey: LibreWatchMessageKey.persistedReading)
        defaults.removeObject(forKey: LibreWatchMessageKey.legacyPersistedReading)
        defaults.removeObject(forKey: LibreWatchMessageKey.persistedOutbox)
        defaults.removeObject(forKey: LibreWatchMessageKey.persistedDiagnosticReceipts)
        defaults.removeObject(forKey: LibreWatchMessageKey.persistedRecoveryAttempt)
        defaults.removeObject(forKey: LibreWatchMessageKey.persistedReleaseReceipt)
        defaults.removeObject(forKey: LibreWatchMessageKey.persistedPhoneReturn)
        defaults.removeObject(forKey: LibreWatchMessageKey.persistedOfflineTakeover)
        defaults.removeObject(forKey: LibreWatchMessageKey.persistedOfflineTakeoverReceipt)
        defaults.removeObject(forKey: LibreWatchMessageKey.persistedOfflineTakeoverOfferID)
        defaults.removeObject(forKey: LibreWatchMessageKey.persistedOwnershipRevision)
    }
}

extension Notification.Name {
    static let libreWatchDirectSessionPrepared = Notification.Name("libreWatchDirectSessionPrepared")
    static let libreWatchDirectOwnershipForcedToPhone = Notification.Name("libreWatchDirectOwnershipForcedToPhone")
}

/// A transport error after submission is not proof that iPhone rejected ownership.
/// Persist the same cutoff through retries/restart, only after confirmed Watch disconnection.
struct LibreWatchPhoneReturnTransaction: Codable, Equatable {
    enum Response { case accepted, rejectedByWatchOwner, notSent, unknown }
    enum Resolution: Equatable { case pending, phone, watch, obsolete }
    let id: UUID
    let session: LibreWatchDirectSession
    let cutoff: Date
    let startingRevision: UInt64
    var wasSubmitted = false

    init(session: LibreWatchDirectSession, cutoff: Date, startingRevision: UInt64, id: UUID = UUID()) {
        self.id = id
        self.session = session
        self.cutoff = cutoff
        self.startingRevision = startingRevision
    }

    func matches(_ current: LibreWatchDirectSession?) -> Bool {
        guard let current, current.isValid else { return false }
        return current.id == session.id && current.representsSameSensor(as: session)
    }

    static func response(success: Bool, owner: LibreWatchOwnership?,
                         outcome: LibreWatchDeliveryOutcome?) -> Response {
        if success, owner == .iphone { return .accepted }
        if !success, owner == .watch, outcome == .wrongOwnership || outcome == .invalidPayload {
            return .rejectedByWatchOwner
        }
        // Wrong session, malformed replies and transport errors cannot authorize reclaim.
        return .unknown
    }

    func resolution(for response: Response, currentSession: LibreWatchDirectSession?,
                    ownership: LibreWatchOwnership, acceptedRevision: UInt64) -> Resolution {
        guard matches(currentSession) else { return .obsolete }
        if ownership == .iphone, acceptedRevision > startingRevision { return .phone }
        guard ownership == .releasingToPhone else { return .obsolete }
        switch response {
        case .accepted: return .phone
        case .rejectedByWatchOwner: return .watch
        case .notSent: return wasSubmitted ? .pending : .watch
        case .unknown: return .pending
        }
    }
}

extension LibreWatchSessionStore {
    static func loadPhoneReturn(defaults: UserDefaults = .standard) -> LibreWatchPhoneReturnTransaction? {
        guard let data = defaults.data(forKey: LibreWatchMessageKey.persistedPhoneReturn),
              let pending = try? JSONDecoder().decode(LibreWatchPhoneReturnTransaction.self, from: data),
              pending.session.isValid, pending.cutoff.timeIntervalSince1970.isFinite
        else { return nil }
        return pending
    }

    static func savePhoneReturn(_ pending: LibreWatchPhoneReturnTransaction?, defaults: UserDefaults = .standard) {
        guard let pending else {
            defaults.removeObject(forKey: LibreWatchMessageKey.persistedPhoneReturn)
            return
        }
        guard let data = try? JSONEncoder().encode(pending) else { return }
        defaults.set(data, forKey: LibreWatchMessageKey.persistedPhoneReturn)
    }
}

/// Frozen user intent. The phone-issued offer binds this claim to one ownership epoch;
/// the request UUID and Watch installation distinguish retries from a later user action.
/// The collector's actual counters travel separately, never by mutating this identity.
struct LibreWatchOfflineTakeoverTransaction: Codable, Equatable, Identifiable {
    static let currentVersion = 1
    let version: Int
    let requestID: UUID
    let originInstallationID: UUID
    let offerID: UUID
    let session: LibreWatchDirectSession
    let calibration: LibreWatchCalibrationSnapshot
    let alarmSettings: LibreWatchAlarmSettings
    let startingRevision: UInt64
    let createdAt: Date

    var id: UUID { requestID }

    init(version: Int = Self.currentVersion, requestID: UUID = UUID(), originInstallationID: UUID,
         offerID: UUID, session: LibreWatchDirectSession, calibration: LibreWatchCalibrationSnapshot,
         alarmSettings: LibreWatchAlarmSettings, startingRevision: UInt64, createdAt: Date) {
        self.version = version
        self.requestID = requestID
        self.originInstallationID = originInstallationID
        self.offerID = offerID
        self.session = session
        self.calibration = calibration
        self.alarmSettings = alarmSettings
        self.startingRevision = startingRevision
        self.createdAt = createdAt
    }

    var isValid: Bool {
        version == Self.currentVersion && session.isValid && startingRevision > 0 &&
            calibration.matches(session: session) && alarmSettings.matches(session) &&
            createdAt.timeIntervalSince1970.isFinite && createdAt.timeIntervalSince1970 > 0 &&
            alarmSettings.generatedAt.timeIntervalSince1970.isFinite
    }

    func matches(session current: LibreWatchDirectSession?) -> Bool {
        guard let current, current.isValid else { return false }
        return current.id == session.id && current.representsSameSensor(as: session) &&
            current.unlockCode == session.unlockCode && current.algorithmParameters == session.algorithmParameters
    }
}

/// Retain the retired receipt as a tombstone: delayed claims must never reactivate a
/// completed manual return. Persist `.releasing` before asking native BLE to disconnect.
struct LibreWatchOfflineTakeoverReceipt: Codable, Equatable {
    enum State: String, Codable { case releasing, accepted, retired }
    let transaction: LibreWatchOfflineTakeoverTransaction
    var acceptedRevision: UInt64
    var state: State

    var isValid: Bool {
        transaction.isValid && (state == .releasing || acceptedRevision > transaction.startingRevision)
    }

    func matches(_ transaction: LibreWatchOfflineTakeoverTransaction) -> Bool {
        isValid && self.transaction == transaction
    }

    /// The explicit revocation epoch is written before the receipt and owner. A crash
    /// between those writes must not let the old accepted receipt become a fresh grant.
    func isConsistent(withOwnershipRevision revision: UInt64) -> Bool {
        guard isValid else { return false }
        switch state {
        case .releasing: return revision <= transaction.startingRevision
        case .accepted: return revision <= acceptedRevision
        case .retired: return true
        }
    }
}

/// This Watch-only record survives transport loss and process restart. A Bluetooth
/// connection or unlock write is not evidence of reception; only a decoded frame is.
struct LibreWatchOfflineTakeoverState: Codable, Equatable {
    let transaction: LibreWatchOfflineTakeoverTransaction
    var attemptedUnlockCounter: UInt16? = nil
    var confirmedAt: Date? = nil
    var initialAttemptFailed = false
    var receipt: LibreWatchOfflineTakeoverReceipt? = nil

    var isValid: Bool {
        transaction.isValid &&
            (attemptedUnlockCounter.map {
                $0 > transaction.session.unlockCount && (confirmedAt != nil || isReconciled ||
                    (transaction.session.unlockCount < UInt16.max && $0 == transaction.session.unlockCount + 1))
            } ?? true) &&
            (confirmedAt.map { attemptedUnlockCounter != nil && $0.timeIntervalSince1970.isFinite &&
                $0 >= transaction.createdAt } ?? true) &&
            (receipt.map { $0.matches(transaction) } ?? true)
    }

    var isReconciled: Bool { receipt?.state == .accepted && receipt?.matches(transaction) == true }

    /// Before the first frame, allow only the ordinary next counter once. A failed or
    /// interrupted attempt requires phone reconciliation, never an increment search.
    func canAttemptInitialUnlock(counter: UInt16, currentSession: LibreWatchDirectSession? = nil) -> Bool {
        guard isValid, confirmedAt == nil else { return false }
        if isReconciled {
            guard let currentSession, transaction.matches(session: currentSession),
                  currentSession.unlockCount < UInt16.max else { return false }
            return counter == currentSession.unlockCount + 1
        }
        return !initialAttemptFailed && attemptedUnlockCounter == nil &&
            transaction.session.unlockCount < UInt16.max && counter == transaction.session.unlockCount + 1
    }

    @discardableResult
    mutating func confirmReceivedFrame(_ reading: LibreWatchDirectReadingPayload,
                                      currentCalibration: LibreWatchCalibrationSnapshot? = nil, at now: Date) -> Bool {
        let calibration = isReconciled ? (currentCalibration ?? transaction.calibration) : transaction.calibration
        guard isValid, attemptedUnlockCounter != nil,
              reading.sessionID == transaction.session.id,
              calibration.matches(session: transaction.session), reading.calibrationRevision == calibration.revision,
              reading.isValid(for: calibration, at: now),
              reading.isCurrent(at: now), reading.receivedAt >= transaction.createdAt else { return false }
        if confirmedAt == nil { confirmedAt = reading.receivedAt }
        initialAttemptFailed = false
        return true
    }
}

enum LibreWatchOfflineTakeoverPolicy {
    enum PhoneDecision: Equatable {
        case accept, resume, duplicate, invalid, wrongSession, wrongCalibration
        case wrongAlarmSettings, staleOwnership, conflictingRequest
    }

    static func phoneDecision(transaction: LibreWatchOfflineTakeoverTransaction,
                              currentSession: LibreWatchDirectSession?,
                              currentCalibration: LibreWatchCalibrationSnapshot?,
                              currentAlarmSettings: LibreWatchAlarmSettings?, activeOfferID: UUID?,
                              ownership: LibreWatchOwnership, ownershipRevision: UInt64,
                              receipt: LibreWatchOfflineTakeoverReceipt?, at now: Date = Date()) -> PhoneDecision {
        guard transaction.isValid, transaction.createdAt <= now.addingTimeInterval(60 * 60) else { return .invalid }
        guard transaction.matches(session: currentSession) else { return .wrongSession }
        if let receipt, receipt.isValid, receipt.transaction.matches(session: currentSession),
           receipt.transaction.requestID != transaction.requestID, receipt.state != .retired,
           ownershipRevision <= (receipt.state == .releasing ? receipt.transaction.startingRevision : receipt.acceptedRevision) {
            return .conflictingRequest
        }
        var isResuming = false
        if let receipt, receipt.transaction.requestID == transaction.requestID {
            guard receipt.matches(transaction) else { return .conflictingRequest }
            switch receipt.state {
            case .retired: return .staleOwnership
            case .accepted:
                guard receipt.isConsistent(withOwnershipRevision: ownershipRevision) else { return .staleOwnership }
                return [.watch, .releasingToPhone].contains(ownership) ? .duplicate : .staleOwnership
            case .releasing:
                guard receipt.isConsistent(withOwnershipRevision: ownershipRevision) else { return .staleOwnership }
                let interruptedBeforeOwnerWrite = ownership == .iphone && activeOfferID == transaction.offerID &&
                    ownershipRevision <= transaction.startingRevision
                guard [.releasingToWatch, .watch].contains(ownership) || interruptedBeforeOwnerWrite
                else { return .staleOwnership }
                isResuming = true
            }
        }
        if !isResuming {
            guard ownership == .iphone, activeOfferID == transaction.offerID,
                  ownershipRevision <= transaction.startingRevision else { return .staleOwnership }
        }
        guard let currentCalibration, currentCalibration.matches(session: transaction.session),
              currentCalibration.revision == transaction.calibration.revision,
              currentCalibration.hasSameCalibration(as: transaction.calibration) else { return .wrongCalibration }
        guard let currentAlarmSettings, currentAlarmSettings.matches(transaction.session),
              currentAlarmSettings.revision == transaction.alarmSettings.revision,
              currentAlarmSettings.sameConfiguration(as: transaction.alarmSettings) else { return .wrongAlarmSettings }
        return isResuming ? .resume : .accept
    }

    /// Capability and configuration must have arrived together in a modern phone
    /// snapshot. Notification readiness is the existing permission check, including
    /// the existing all-alarms-disabled behavior.
    static func canBegin(snapshot: LibreWatchHandoffSnapshot?, session: LibreWatchDirectSession?,
                         calibration: LibreWatchCalibrationSnapshot?, alarmSettings: LibreWatchAlarmSettings?,
                         notificationsAuthorized: Bool) -> Bool {
        guard let snapshot, snapshot.isValid, snapshot.ownership == .iphone,
              snapshot.offlineTakeoverOfferID != nil, let session, let calibration, let alarmSettings,
              snapshot.session.id == session.id, snapshot.session.representsSameSensor(as: session),
              snapshot.session.unlockCode == session.unlockCode,
              snapshot.session.algorithmParameters == session.algorithmParameters,
              snapshot.calibration == calibration, snapshot.alarmSettings == alarmSettings,
              calibration.matches(session: session), alarmSettings.matches(session),
              alarmSettings.readinessRevision(notificationsAuthorized: notificationsAuthorized) != nil
        else { return false }
        return true
    }

    /// Unknown pending bytes may include an already-consumed counter. A periodic
    /// context cannot clear that guard; require a new ownership epoch or a new sensor.
    static func allowsCorruptRecordRecovery(snapshot: LibreWatchHandoffSnapshot, acceptedRevision: UInt64,
                                           currentSession: LibreWatchDirectSession?) -> Bool {
        guard snapshot.canApply(after: acceptedRevision) else { return false }
        if let currentSession, snapshot.session.id != currentSession.id ||
            !snapshot.session.representsSameSensor(as: currentSession) { return true }
        guard (snapshot.ownershipRevision ?? 0) > acceptedRevision else { return false }
        if snapshot.ownership == .iphone { return snapshot.offlineTakeoverOfferID != nil }
        // A native online handoff advances this explicit epoch; offline reconciliation
        // does not. The grant remains sufficient after its reply or local process is lost.
        return snapshot.ownership == .watch
    }
}

extension LibreWatchSessionStore {
    static func hasOfflineTakeoverRecord(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: LibreWatchMessageKey.persistedOfflineTakeover) != nil
    }

    static func loadOfflineTakeover(defaults: UserDefaults = .standard) -> LibreWatchOfflineTakeoverState? {
        guard let data = defaults.data(forKey: LibreWatchMessageKey.persistedOfflineTakeover),
              let state = try? JSONDecoder().decode(LibreWatchOfflineTakeoverState.self, from: data), state.isValid
        else { return nil }
        return state
    }

    @discardableResult
    static func saveOfflineTakeover(_ state: LibreWatchOfflineTakeoverState?, defaults: UserDefaults = .standard) -> Bool {
        guard let state else {
            defaults.removeObject(forKey: LibreWatchMessageKey.persistedOfflineTakeover)
            return defaults.object(forKey: LibreWatchMessageKey.persistedOfflineTakeover) == nil
        }
        guard state.isValid, let data = try? JSONEncoder().encode(state) else { return false }
        // A newer app or interrupted write may own the only durable intent. Preserve
        // those bytes and block another counter attempt rather than starting over.
        guard !hasOfflineTakeoverRecord(defaults: defaults) || loadOfflineTakeover(defaults: defaults) != nil
        else { return false }
        defaults.set(data, forKey: LibreWatchMessageKey.persistedOfflineTakeover)
        return defaults.data(forKey: LibreWatchMessageKey.persistedOfflineTakeover) == data
    }

    static func loadOfflineTakeoverReceipt(defaults: UserDefaults = .standard) -> LibreWatchOfflineTakeoverReceipt? {
        guard let data = defaults.data(forKey: LibreWatchMessageKey.persistedOfflineTakeoverReceipt),
              let receipt = try? JSONDecoder().decode(LibreWatchOfflineTakeoverReceipt.self, from: data), receipt.isValid
        else { return nil }
        return receipt
    }

    @discardableResult
    static func saveOfflineTakeoverReceipt(_ receipt: LibreWatchOfflineTakeoverReceipt?, defaults: UserDefaults = .standard) -> Bool {
        guard let receipt else {
            defaults.removeObject(forKey: LibreWatchMessageKey.persistedOfflineTakeoverReceipt)
            return defaults.object(forKey: LibreWatchMessageKey.persistedOfflineTakeoverReceipt) == nil
        }
        guard receipt.isValid, let data = try? JSONEncoder().encode(receipt) else { return false }
        defaults.set(data, forKey: LibreWatchMessageKey.persistedOfflineTakeoverReceipt)
        return defaults.data(forKey: LibreWatchMessageKey.persistedOfflineTakeoverReceipt) == data
    }

    static func loadOfflineTakeoverOfferID(defaults: UserDefaults = .standard) -> UUID? {
        defaults.string(forKey: LibreWatchMessageKey.persistedOfflineTakeoverOfferID).flatMap(UUID.init(uuidString:))
    }

    static func saveOfflineTakeoverOfferID(_ id: UUID?, defaults: UserDefaults = .standard) {
        if let id { defaults.set(id.uuidString, forKey: LibreWatchMessageKey.persistedOfflineTakeoverOfferID) }
        else { defaults.removeObject(forKey: LibreWatchMessageKey.persistedOfflineTakeoverOfferID) }
    }

    static func loadOwnershipRevision(defaults: UserDefaults = .standard) -> UInt64 {
        defaults.string(forKey: LibreWatchMessageKey.persistedOwnershipRevision).flatMap(UInt64.init) ?? 0
    }

    static func saveOwnershipRevision(_ revision: UInt64, defaults: UserDefaults = .standard) {
        defaults.set(String(revision), forKey: LibreWatchMessageKey.persistedOwnershipRevision)
    }
}

/// One phone-authored transaction: connection ownership is applied only after its exact
/// sensor session, highest used unlock counter and calibration have been installed on Watch.
struct LibreWatchHandoffSnapshot: Codable, Equatable {
    let session: LibreWatchDirectSession
    let calibration: LibreWatchCalibrationSnapshot?
    let ownership: LibreWatchOwnership
    let revision: UInt64
    var alarmSettings: LibreWatchAlarmSettings? = nil
    var alarmDelegation: LibreWatchAlarmDelegation? = nil
    /// A phone-issued capability for this explicit ownership epoch. Periodic status and
    /// counter snapshots retain it; a legacy snapshot cannot authorize offline takeover.
    var offlineTakeoverOfferID: UUID? = nil
    /// Changes only for explicit ownership actions, unlike the snapshot revision.
    var ownershipRevision: UInt64? = nil
    var offlineTakeoverReceipt: LibreWatchOfflineTakeoverReceipt? = nil

    var isValid: Bool {
        session.isValid && revision > 0 &&
            (alarmSettings == nil || alarmSettings?.matches(session) == true) &&
            (calibration == nil || calibration?.matches(session: session) == true) &&
            (ownership != .watch || calibration?.matches(session: session) == true) &&
            (ownershipRevision.map { $0 > 0 && $0 <= revision } ?? true) &&
            (offlineTakeoverOfferID == nil ||
                (ownership == .iphone && calibration?.matches(session: session) == true &&
                    alarmSettings?.matches(session) == true && ownershipRevision != nil)) &&
            (offlineTakeoverReceipt.map {
                $0.isConsistent(withOwnershipRevision: ownershipRevision ?? 0) &&
                    $0.acceptedRevision <= revision && $0.transaction.matches(session: session)
            } ?? true)
    }

    func canApply(after acceptedRevision: UInt64) -> Bool {
        isValid && revision > acceptedRevision
    }
}

enum LibreWatchUnlockCounterPolicy {
    static func highest(
        incoming: UInt16,
        session: LibreWatchDirectSession,
        storedSession: LibreWatchDirectSession?,
        activeSensorUID: Data?,
        activePatchInfo: Data?,
        activeCounter: UInt16
    ) -> UInt16 {
        var value = max(incoming, session.unlockCount)
        if let storedSession, storedSession.id == session.id,
           storedSession.representsSameSensor(as: session) {
            value = max(value, storedSession.unlockCount)
        }
        if activeSensorUID == session.sensorUID, activePatchInfo == session.patchInfo {
            value = max(value, activeCounter)
        }
        return value
    }
}

extension LibreWatchSessionStore {
    static func installationID(defaults: UserDefaults = .standard) -> UUID {
        if let stored = defaults.string(forKey: LibreWatchMessageKey.persistedInstallationID),
           let id = UUID(uuidString: stored) { return id }
        let id = UUID()
        defaults.set(id.uuidString, forKey: LibreWatchMessageKey.persistedInstallationID)
        return id
    }

    static func loadHandoffRevision(defaults: UserDefaults = .standard) -> UInt64 {
        defaults.string(forKey: LibreWatchMessageKey.persistedHandoffRevision).flatMap(UInt64.init) ?? 0
    }

    static func saveHandoffRevision(_ revision: UInt64, defaults: UserDefaults = .standard) {
        defaults.set(String(revision), forKey: LibreWatchMessageKey.persistedHandoffRevision)
    }

    static func nextHandoffRevision(at date: Date = Date(), defaults: UserDefaults = .standard) -> UInt64 {
        let previous = loadHandoffRevision(defaults: defaults)
        let revision = max(UInt64(max(1, date.timeIntervalSince1970 * 1_000)),
                           previous == UInt64.max ? previous : previous + 1)
        saveHandoffRevision(revision, defaults: defaults)
        return revision
    }
}
