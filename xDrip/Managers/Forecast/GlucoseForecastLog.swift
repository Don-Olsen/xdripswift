// Local, prospective evidence only. Never feeds glucose storage, alarms or therapy.
import Foundation
import CryptoKit
import CoreData
import os

struct GlucoseForecastLogContext: Sendable {
    let appVersion: String
    let appBuild: String
    let sourceIdentity: String
    let sensorIdentity: String?
    let knownReference: GlucoseForecastSample?
    let computedAt: Date
    let horizonMinutes: Int
    let insulinModel: String?
    let treatmentWindowStart: Date?
    let treatmentWindowEnd: Date?

    init(appVersion: String, appBuild: String, sourceIdentity: String,
         sensorIdentity: String? = nil, knownReference: GlucoseForecastSample? = nil,
         computedAt: Date, horizonMinutes: Int, insulinModel: String? = nil,
         treatmentWindowStart: Date? = nil, treatmentWindowEnd: Date? = nil) {
        self.appVersion = appVersion; self.appBuild = appBuild
        self.sourceIdentity = sourceIdentity; self.sensorIdentity = sensorIdentity
        self.knownReference = knownReference; self.computedAt = computedAt
        self.horizonMinutes = horizonMinutes; self.insulinModel = insulinModel
        self.treatmentWindowStart = treatmentWindowStart; self.treatmentWindowEnd = treatmentWindowEnd
    }
}

/// Value-only snapshot, constructed at completion. File writing never reads defaults,
/// Core Data or mutable forecast state. JSON dates and the fingerprint use UTC.
struct GlucoseForecastLogSnapshot: Codable, Sendable {
    enum RecordType: String, Codable, Sendable { case forecast, unavailable, presentation }
    struct Point: Codable, Sendable { let offsetMinutes: Int; let glucoseMgdl: Double }
    /// Inference output already includes the existing correction clamp. Only the
    /// low-glucose presentation cap separates mlBeforeCapPoints from displayedPoints.
    struct Presentation: Codable, Sendable {
        let modelID: String?
        let mlBeforeCapPoints: [Point]?
        let displayedPoints: [Point]
        let presentedAt: Date?
    }
    struct Sample: Codable, Sendable { let date: Date; let glucoseMgdl: Double; let sensorIdentity: String? }
    struct Treatment: Codable, Sendable {
        let date: Date
        let amount: Double
        let kind: String
        let unit: String
        let carbohydrateDurationMinutes: Double?
    }
    struct Inputs: Codable, Sendable {
        let calculationDate: Date
        let glucose: [Sample]
        let treatments: [Treatment]
    }
    struct Parameters: Codable, Sendable {
        let sensitivityMgdlPerUnit: Double?
        let carbohydrateRatioGramsPerUnit: Double?
        let insulinModel: String?
        let insulinPeakMinutes: Double?
        let insulinDurationMinutes: Double?
        let carbohydrateDurationMinutes: Double?
    }
    struct TreatmentSummary: Codable, Sendable {
        let windowStart: Date?
        let windowEnd: Date?
        let bolusCount: Int?
        let bolusUnits: Double?
        let carbohydrateCount: Int?
        let carbohydrateGrams: Double?
    }
    let schemaVersion: Int
    let engineVersion: String
    let recordType: RecordType
    let appVersion: String
    let appBuild: String
    let sourceIdentity: String
    let sensorIdentity: String?
    let referenceIdentity: String?
    let referenceDate: Date?
    let computedAt: Date
    let horizonMinutes: Int
    let referenceGlucoseMgdl: Double?
    let points: [Point]
    let reason: String?
    let parameters: Parameters
    let constants: GlucoseForecastEngineConfiguration
    let treatmentSummary: TreatmentSummary
    let inputs: Inputs?
    let inputFingerprint: String?
    private(set) var presentation: Presentation?
    /// Optional provenance outside the existing engine fingerprint. Written only at
    /// a fresh local meal anchor; indexes refer to the exact sorted inputs below.
    private(set) var mealCourseInputIndices: [String: Int]?

    static func make(input: GlucoseForecastInput?, result: GlucoseForecastResult,
                     context: GlucoseForecastLogContext,
                     capturesPresentation: Bool = false,
                     mlBeforeCap: GlucoseForecastMLForecast? = nil) throws -> Self {
        let config = GlucoseForecastEngine.configuration
        let referenceDate = result.referenceDate ?? context.knownReference?.date
        let referenceSample = context.knownReference ?? input?.glucose.last(where: { $0.date == referenceDate })
        let sensorIdentity = context.sensorIdentity ?? result.referenceSensorID ?? referenceSample?.sensorID
        let referenceIdentity = try referenceDate.map {
            try digest([context.sourceIdentity, sensorIdentity ?? "", isoDate($0)])
        }
        let valid = result.reason == nil && !result.points.isEmpty
        if valid {
            guard let input, let referenceDate, referenceIdentity != nil,
                  !context.sourceIdentity.isEmpty,
                  input.horizonMinutes == context.horizonMinutes,
                  result.points.count == context.horizonMinutes / Int(config.integrationStepMinutes) + 1,
                  result.points.enumerated().allSatisfy({ index, point in
                      point.glucoseMgdl.isFinite &&
                      abs(point.date.timeIntervalSince(referenceDate) - Double(index) * config.integrationStepMinutes * 60) < 0.001
                  }) else { throw GlucoseForecastLogFailure.invalidSnapshot }
        }
        var presentation: Presentation?
        if capturesPresentation {
            guard valid, let referenceDate else { throw GlucoseForecastLogFailure.invalidSnapshot }
            let displayed = GlucoseForecastMLPresentation.points(in: result)
            func validPoints(_ points: [GlucoseForecastPoint]) -> Bool {
                points.count == result.points.count && points.enumerated().allSatisfy { index, point in
                    point.glucoseMgdl.isFinite &&
                    (config.minimumGlucoseMgdl...config.maximumGlucoseMgdl).contains(point.glucoseMgdl) &&
                    abs(point.date.timeIntervalSince(referenceDate) - Double(index) * config.integrationStepMinutes * 60) < 0.001
                }
            }
            guard validPoints(displayed) else { throw GlucoseForecastLogFailure.invalidSnapshot }
            if let selected = result.mlForecast {
                guard let mlBeforeCap, !selected.modelID.isEmpty,
                      selected.modelID == mlBeforeCap.modelID,
                      validPoints(mlBeforeCap.points),
                      mlBeforeCap.points.first?.glucoseMgdl == result.points.first?.glucoseMgdl,
                      displayed.first?.glucoseMgdl == result.points.first?.glucoseMgdl,
                      zip(mlBeforeCap.points, displayed).enumerated().allSatisfy({ index, pair in
                          pair.1.glucoseMgdl == pair.0.glucoseMgdl ||
                          pair.1.glucoseMgdl == min(pair.0.glucoseMgdl, result.points[index].glucoseMgdl)
                      }) else { throw GlucoseForecastLogFailure.invalidSnapshot }
            } else if mlBeforeCap != nil {
                throw GlucoseForecastLogFailure.invalidSnapshot
            }
            func copies(_ points: [GlucoseForecastPoint]) -> [Point] {
                points.enumerated().map { Point(offsetMinutes: $0.offset * Int(config.integrationStepMinutes),
                    glucoseMgdl: $0.element.glucoseMgdl) }
            }
            presentation = Presentation(modelID: result.mlForecast?.modelID,
                mlBeforeCapPoints: mlBeforeCap.map { copies($0.points) },
                displayedPoints: copies(displayed), presentedAt: nil)
        }
        // Invalid/unavailable inputs must remain diagnosable as missing fields, not
        // become zero or make JSON serialization fail on NaN/infinity.
        func finite(_ value: Double?) -> Double? { value.flatMap { $0.isFinite ? $0 : nil } }
        let parameters = Parameters(
            sensitivityMgdlPerUnit: finite(input?.sensitivityMgdlPerUnit),
            carbohydrateRatioGramsPerUnit: finite(input?.carbohydrateRatioGramsPerUnit),
            insulinModel: context.insulinModel,
            insulinPeakMinutes: finite(input?.settings.insulinPeak),
            insulinDurationMinutes: finite(input?.settings.insulinDuration),
            carbohydrateDurationMinutes: finite(input?.settings.carbDuration))
        // Mirror only the engine's explicit input selection. Preserve actual sample timing,
        // therapy amounts and duplicate doses, rather than reconstructing them during export.
        var mealCourseInputIndices: [String: Int]?
        let inputs: Inputs? = input.map { value in
            let reference = referenceDate
            let cutoff = reference?.addingTimeInterval(-config.historyWindowMinutes * 60 - config.cadenceToleranceSeconds)
            var samples = [Sample]()
            for sample in value.glucose.sorted(by: { $0.date < $1.date }) where
                sample.date <= value.now && sample.glucoseMgdl.isFinite &&
                (config.minimumGlucoseMgdl...config.maximumGlucoseMgdl).contains(sample.glucoseMgdl) &&
                (cutoff == nil || sample.date >= cutoff!) {
                let copy = Sample(date: sample.date, glucoseMgdl: sample.glucoseMgdl, sensorIdentity: sample.sensorID)
                if samples.last?.date == sample.date { samples[samples.count - 1] = copy }
                else { samples.append(copy) }
            }
            let ordered = value.treatments.filter {
                $0.amount.isFinite && $0.amount > 0 && reference != nil && $0.date <= reference!
            }.sorted { a, b in
                if a.date != b.date { return a.date < b.date }
                if a.isIOB != b.isIOB { return a.isIOB } // "bolus" precedes "carbohydrate" in the wire format.
                return a.amount < b.amount
            }
            if valid, let reference, ordered.contains(where: {
                !$0.isIOB && $0.stableIdentity?.hasPrefix("local:") == true &&
                    reference.timeIntervalSince($0.date) <= config.maximumGlucoseAgeSeconds
            }) {
                var indices = [String: Int]()
                var repeated = Set<String>()
                for (index, row) in ordered.enumerated() {
                    guard let identity = row.stableIdentity, identity.hasPrefix("local:") else { continue }
                    let uuid = String(identity.dropFirst("local:".count))
                    guard UUID(uuidString: uuid) != nil else { continue }
                    if indices.updateValue(index, forKey: uuid) != nil { repeated.insert(uuid) }
                }
                for uuid in repeated { indices.removeValue(forKey: uuid) }
                if !indices.isEmpty { mealCourseInputIndices = indices }
            }
            let treatments = ordered.map { Treatment(date: $0.date, amount: $0.amount,
                kind: $0.isIOB ? "bolus" : "carbohydrate", unit: $0.isIOB ? "U" : "g",
                carbohydrateDurationMinutes: $0.isIOB ? nil : $0.carbohydrateDuration(or: value.settings.carbDuration)) }
            return Inputs(calculationDate: value.now, glucose: samples, treatments: treatments)
        }
        let bolus = inputs?.treatments.filter { $0.kind == "bolus" }
        let carbs = inputs?.treatments.filter { $0.kind == "carbohydrate" }
        let summary = TreatmentSummary(windowStart: context.treatmentWindowStart, windowEnd: context.treatmentWindowEnd,
            bolusCount: bolus?.count, bolusUnits: bolus?.reduce(0) { $0 + $1.amount },
            carbohydrateCount: carbs?.count, carbohydrateGrams: carbs?.reduce(0) { $0 + $1.amount })
        struct Fingerprint: Encodable {
            let source: String; let sensor: String?; let horizon: Int
            let inputs: Inputs; let parameters: Parameters; let constants: GlucoseForecastEngineConfiguration
        }
        let fingerprint = try inputs.map { try digest(Fingerprint(source: context.sourceIdentity,
            sensor: sensorIdentity, horizon: context.horizonMinutes, inputs: $0, parameters: parameters, constants: config)) }
        return Self(schemaVersion: capturesPresentation ? 3 : 2, engineVersion: GlucoseForecastEngine.engineVersion,
            recordType: capturesPresentation ? .presentation : (valid ? .forecast : .unavailable),
            appVersion: context.appVersion, appBuild: context.appBuild,
            sourceIdentity: context.sourceIdentity, sensorIdentity: sensorIdentity,
            referenceIdentity: referenceIdentity, referenceDate: referenceDate,
            computedAt: context.computedAt, horizonMinutes: context.horizonMinutes,
            referenceGlucoseMgdl: finite(valid ? result.points.first?.glucoseMgdl : referenceSample?.glucoseMgdl),
            points: valid ? result.points.enumerated().map {
                Point(offsetMinutes: $0.offset * Int(config.integrationStepMinutes), glucoseMgdl: $0.element.glucoseMgdl)
            } : [], reason: valid ? nil : (result.reason?.rawValue ?? "dataUnavailable"),
            parameters: parameters, constants: config, treatmentSummary: summary,
            inputs: inputs, inputFingerprint: fingerprint, presentation: presentation,
            mealCourseInputIndices: mealCourseInputIndices)
    }

    /// A cheap value-copy at the UI boundary. The caller supplies the SAME result
    /// passed through Home's chart/source/freshness gates, never newly read settings.
    func confirmingPresentation(of result: GlucoseForecastResult?, at date: Date) -> Self? {
        guard recordType == .presentation, let presentation, let result,
              result.reason == nil, result.referenceDate == referenceDate,
              result.referenceSensorID == sensorIdentity,
              result.mlForecast?.modelID == presentation.modelID,
              date.timeIntervalSince1970.isFinite, date >= computedAt,
              result.points.count == points.count,
              zip(result.points, points).allSatisfy({ $0.glucoseMgdl == $1.glucoseMgdl }),
              GlucoseForecastMLPresentation.points(in: result).count == presentation.displayedPoints.count,
              zip(GlucoseForecastMLPresentation.points(in: result), presentation.displayedPoints)
                .allSatisfy({ $0.glucoseMgdl == $1.glucoseMgdl &&
                    $0.date == referenceDate?.addingTimeInterval(Double($1.offsetMinutes * 60)) })
        else { return nil }
        var copy = self
        copy.presentation = Presentation(modelID: presentation.modelID,
            mlBeforeCapPoints: presentation.mlBeforeCapPoints,
            displayedPoints: presentation.displayedPoints, presentedAt: date)
        return copy
    }

    private static func digest<T: Encodable>(_ value: T) throws -> String {
        SHA256.hash(data: try encoder().encode(value)).map { String(format: "%02x", $0) }.joined()
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        // Each codec owns its formatter; snapshot construction and log IO use different workers.
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer(); try container.encode(formatter.string(from: date))
        }
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = formatter.date(from: text) else { throw GlucoseForecastLogFailure.invalidSnapshot }
            return date
        }
        return decoder
    }

    static func isoDate(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    static func parseDate(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value)
    }

    /// Valid dedup deliberately excludes settings and computedAt. First finished forecast
    /// wins permanently for this reference, horizon and engine, even across app restarts.
    var deduplicationKey: String {
        let base = [recordType.rawValue, sourceIdentity, sensorIdentity ?? "", referenceIdentity ?? "none",
                    String(horizonMinutes), engineVersion].joined(separator: "|")
        if recordType == .forecast { return base }
        if recordType == .presentation {
            return base + "|" + (presentation?.modelID.map { "model:" + $0 } ?? "engineOnly")
        }
        // Repeated identical failures are retained at most once per ten-minute UTC bucket.
        return base + "|" + (reason ?? "") + "|" + String(Int(computedAt.timeIntervalSince1970 / 600))
    }
}

enum GlucoseForecastLogFailure: String, Error { case invalidSnapshot, io, corruptRecord, oversizedRecord }

/// An explicit local export. No destination is selected and nothing is transmitted here.
struct ForecastEvaluationExport: Sendable {
    let urls: [URL]
    let coverageSummary: String
}

/// Keeps only one bounding interval per sensor, never the forecast or glucose history.
private struct ForecastEvaluationCoverage {
    struct Interval {
        var start: Date
        var end: Date
        mutating func include(_ other: Self) {
            start = min(start, other.start); end = max(end, other.end)
        }
    }
    var intervals = [String: Interval]()
    var forecastRecords = 0
    var unavailableRecords = 0
    var unidentifiedForecastRecords = 0
    var corruptForecastRecords = 0
    var alertOpportunities = 0
    var corruptAlertRecords = 0
    var exportedRows = 0
    var invalidRows = 0
    var unidentifiedRows = 0
    var unrelatedRows = 0
    var actualIntervals = [String: Interval]()
    var actualCounts = [String: Int]()

    var interval: Interval? {
        intervals.values.reduce(nil as Interval?) { result, next in
            guard var result else { return next }
            result.include(next); return result
        }
    }

    mutating func include(_ snapshot: GlucoseForecastLogSnapshot, through cutoff: Date) {
        guard snapshot.recordType != .unavailable, snapshot.reason == nil,
              let reference = snapshot.referenceDate,
              reference.timeIntervalSince1970.isFinite else {
            unavailableRecords += 1; return
        }
        let offsets = snapshot.points.filter {
            $0.offsetMinutes >= 0 && $0.offsetMinutes <= snapshot.horizonMinutes &&
                $0.glucoseMgdl.isFinite && (20...600).contains($0.glucoseMgdl)
        }.map(\.offsetMinutes)
        guard let first = offsets.min(), let last = offsets.max() else {
            unavailableRecords += 1; return
        }
        forecastRecords += 1
        guard let sensor = snapshot.sensorIdentity, !sensor.isEmpty,
              snapshot.sourceIdentity == "sensor:" + sensor else {
            unidentifiedForecastRecords += 1; return
        }
        // Include all exported point offsets (also zero), plus the evaluator's matching
        // tolerance. Never manufacture follow-up beyond this export's fixed clock time.
        let range = Interval(start: reference.addingTimeInterval(Double(first) * 60 - 150),
            end: min(cutoff, reference.addingTimeInterval(Double(last) * 60 + 150)))
        guard range.start <= range.end else { return }
        if var previous = intervals[sensor] { previous.include(range); intervals[sensor] = previous }
        else { intervals[sensor] = range }
    }

    mutating func includeAlert(_ observation: ForecastAlertObservation, through cutoff: Date) {
        guard observation.recordType == .alertObservation, let sensor = observation.sensorID, !sensor.isEmpty,
              (0...330).contains(observation.at.timeIntervalSince(observation.reference)),
              observation.at <= cutoff else { return }
        alertOpportunities += 1
        // Outcomes are evaluated against actual sensor readings, even for a missing
        // forecast or a skipped alert. Never import these future values into a decision.
        let range = Interval(start: observation.reference.addingTimeInterval(-330),
                             end: min(cutoff, observation.at.addingTimeInterval(3600 + 330)))
        if var previous = intervals[sensor] { previous.include(range); intervals[sensor] = previous }
        else { intervals[sensor] = range }
    }

    mutating func recordActual(sensor: String, date: Date) {
        exportedRows += 1; actualCounts[sensor, default: 0] += 1
        let range = Interval(start: date, end: date)
        if var previous = actualIntervals[sensor] { previous.include(range); actualIntervals[sensor] = previous }
        else { actualIntervals[sensor] = range }
    }

    func summary() -> String {
        "Eksporterede glukoserækker: \(exportedRows). " +
        "Udeladt: ugyldige glukoserækker: \(invalidRows). " +
        "Udeladt: manglende sensor-ID: \(unidentifiedRows). " +
        "Udeladt: uden matchende prognoseidentitet/periode: \(unrelatedRows). " +
        "Oversprungne ulæselige prognoseposter: \(corruptForecastRecords). " +
        "Dækningen kan have huller; se coverage.txt. Der er ikke beregnet en præcisionsscore."
    }

    func report(exportedAt: Date, formatter: ISO8601DateFormatter) -> String {
        func span(_ range: Interval?) -> String {
            guard let range else { return "Ingen" }
            return formatter.string(from: range.start) + " til " + formatter.string(from: range.end)
        }
        var lines = [
            "Lokal prognose- og glukoseeksport",
            "Eksporttid (UTC): \(formatter.string(from: exportedAt))",
            "Samlet måleperiode for prognoser og alarmobservationer (UTC, højst eksporttid): \(span(interval))",
            "Gyldige prognose-/visningsposter: \(forecastRecords)",
            "Utilgængelige prognoseposter uden måleperiode: \(unavailableRecords)",
            "Prognoseposter uden matchende kilde-/sensoridentitet: \(unidentifiedForecastRecords)",
            "Oversprungne ulæselige prognoseposter: \(corruptForecastRecords)",
            "Aktuelle alarmobservationer i måleperioden: \(alertOpportunities)",
            "Oversprungne ulæselige alarmobservationer: \(corruptAlertRecords)",
            "Eksporterede glukoserækker: \(exportedRows)",
            "Udeladt: ugyldige glukoserækker: \(invalidRows)",
            "Udeladt: manglende sensor-ID: \(unidentifiedRows)",
            "Udeladt: uden matchende prognoseidentitet/periode: \(unrelatedRows)",
            "",
            "Dækning pr. sensor (antal rækker og første/sidste måling; ingen garanti for ubrudt dækning):"
        ]
        for sensor in intervals.keys.sorted() {
            // Quote unusual sensor IDs consistently with their CSV representation.
            lines.append("Sensor \(GlucoseForecastCSV.escape(sensor)): \(actualCounts[sensor, default: 0]) rækker; " +
                "ønsket \(span(intervals[sensor])); målinger \(span(actualIntervals[sensor]))")
        }
        lines += ["", "Begrænsninger:",
            "Kun allerede gemte glukosemålinger i et fast databasesnapshot er med. Ventende ugemte ændringer og senere målinger indgår ikke. Eksporten ændrer ikke databasen.",
            "Glukose er den gemte finalValue i mg/dL: udglattet værdi, ellers justeret værdi, ellers beregnet værdi. Det er ikke en ny rå eller uafhængig reference-måling.",
            "Kun downstream-gyldige, endelige værdier mellem 20 og 600 mg/dL med kendt sensor-ID eksporteres. Målinger skjult af visningens femminuttersregel kan være med. Udeladte rækker tælles i den samlede afledte måleperiode.",
            "Sensor-ID kopieres fra hver måling. source_identity er sensor: efterfulgt af samme ID. Der tildeles aldrig en sensor til en måling uden identitet.",
            "Dubletter og modstridende gyldige værdier bevares. Analyseværktøjet tæller dubletter og udelukker konflikter på samme kilde/sensor/tid; eksportens rækkeantal er derfor ikke antal analyserbare par.",
            "Prognoseloggen opbevares i op til 400 UTC-dage. Glukosehistorikkens valgte opbevaring (7/30/90/180/365 dage), oprydning, gendannelse og manglende sensor-ID kan give kortere dækning. Manglende historik rekonstrueres ikke, og ingen opbevaringsindstilling ændres.",
            "Første og sidste måling beviser ikke fuld dækning. Home-prognoser er ikke døgnkontinuerlige. Nyeste prognoser kan stadig mangle fremtidige målinger. Der udføres ingen interpolation eller sammenkobling på tværs af sensorer.",
            "Filerne indeholder helbredsdata. De forbliver lokale, indtil du selv vælger en destination i delingsarket.",
            "Lokal analyse: python3 -B scripts/evaluate-glucose-forecast.py --forecast-csv forecast.csv --glucose-csv actual-glucose.csv --output-json forecast-report.json"
        ]
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Paired evidence for a *verified* iPhone pen registration. Never used by the
/// calculator, safety forecast, alarm evaluator, ML or treatment synchronizers.
struct PenDoseObservation: Codable, Sendable {
    enum Status: String, Codable, Sendable {
        case matched, differentDose, plannedMeal, unavailable, stale, noSuggestion, manualGlucose, blocked
    }

    /// Memory only, captured at Log before saving invalidates the treatment revision.
    /// The journal worker must not consult mutable UI, settings or the database.
    struct Capture: Sendable {
        let draft: PenDoseLogDraft
        let status: Status
        let suggestedNowUnits: Double?
        let iobUnits: Double?
        let cobUsedGrams: Double?
        let context: CarbohydrateAdviceContext?
    }

    let recordType: String
    let schemaVersion: Int
    let appBuild: String
    let engineVersion: String
    let bolusUUID: String
    let loggedAt: Date
    let committedAt: Date
    let insulinUnits: Double
    let carbohydrateGrams: Double
    let mealUUID: String?
    let mealKind: String?
    let mealDate: Date?
    let referenceDate: Date?
    let sensorID: String?
    let suggestedNowUnits: Double?
    let matchesSuggestion: Bool
    let iobUnits: Double?
    let cobUsedGrams: Double?
    private(set) var status: Status
    private(set) var baseline = [GlucoseForecastLogSnapshot.Point]()
    private(set) var scenario = [GlucoseForecastLogSnapshot.Point]()

    init(_ capture: Capture, committedAt: Date, appBuild: String) {
        let draft = capture.draft
        recordType = "penObservation"
        schemaVersion = 1
        self.appBuild = appBuild
        engineVersion = GlucoseForecastEngine.engineVersion
        bolusUUID = draft.operation.bolusUUID
        loggedAt = draft.loggedAt
        self.committedAt = committedAt
        insulinUnits = draft.insulinUnits
        carbohydrateGrams = draft.carbohydrateGrams
        mealUUID = carbohydrateGrams > 0 ? draft.operation.mealUUID : nil
        mealKind = carbohydrateGrams > 0 ? draft.mealKind.rawValue : nil
        mealDate = carbohydrateGrams > 0 ? (draft.plannedDate ?? loggedAt) : nil
        referenceDate = capture.context?.forecast.referenceDate
        sensorID = capture.context?.forecast.referenceSensorID
        suggestedNowUnits = capture.suggestedNowUnits
        matchesSuggestion = capture.suggestedNowUnits.map { abs($0 - draft.insulinUnits) < 1e-8 } ?? false
        iobUnits = capture.iobUnits
        cobUsedGrams = capture.cobUsedGrams
        status = capture.status
        guard status == .matched else { return }
        guard matchesSuggestion else { status = .differentDose; return }
        guard let context = capture.context, let referenceDate,
              let sensitivity = context.sensitivityMgdlPerUnit,
              let ratio = context.carbohydrateRatioGramsPerUnit else { status = .unavailable; return }
        guard (0...GlucoseForecastEngine.maximumGlucoseAge).contains(loggedAt.timeIntervalSince(referenceDate)),
              context.computedAt <= loggedAt, committedAt >= loggedAt else { status = .stale; return }
        // Reapply only the committed quantities at their exact onset, never the earlier
        // chart preview time, an already logged pizza, or the remainder of a split dose.
        var added = [TherapyTreatment(date: loggedAt, amount: insulinUnits, isIOB: true)]
        if carbohydrateGrams > 0 {
            added.append(TherapyTreatment(date: loggedAt, amount: carbohydrateGrams,
                isIOB: false, carbohydrateDurationMinutes: draft.mealKind.durationMinutes))
        }
        guard let points = GlucoseForecastEngine.scenarioPoints(base: context.forecast, proposed: added,
            sensitivityMgdlPerUnit: sensitivity, carbohydrateRatioGramsPerUnit: ratio,
            settings: context.snapshot.therapySettings) else { status = .unavailable; return }
        // The overlay inserts extra onset points. Pair only the original 5-minute grid.
        let dates = Set(context.forecast.points.map(\.date))
        let paired = points.filter { dates.contains($0.date) }
        guard paired.count == context.forecast.points.count else { status = .unavailable; return }
        func grid(_ curve: [GlucoseForecastPoint]) -> [GlucoseForecastLogSnapshot.Point] {
            curve.map { .init(offsetMinutes: Int(($0.date.timeIntervalSince(referenceDate) / 60).rounded()),
                              glucoseMgdl: $0.glucoseMgdl) }
        }
        baseline = grid(context.forecast.points)
        scenario = grid(paired)
    }
}

/// Serial, bounded-memory IO. One daily file is indexed lazily; at most four indexes
/// are kept. A normal minute append never re-reads the previous 400 days.
final class GlucoseForecastLog: @unchecked Sendable {
    struct AlertMLProvider {
        let model: () -> ForecastAlertMLModel
        let infer: (GlucoseForecastInput, GlucoseForecastResult, String) -> GlucoseForecastMLForecast?
        static let live = Self(model: { GlucoseForecastMLManager.shared.alertModel },
                               infer: { GlucoseForecastMLManager.shared.infer(input: $0, result: $1, sourceSignature: $2) })
    }

    static let shared = GlucoseForecastLog(directory: FileManager.default.urls(for: .applicationSupportDirectory,
        in: .userDomainMask)[0].appendingPathComponent("GlucoseForecastLog", isDirectory: true), alertML: .live)
    #if os(iOS) || os(watchOS)
    static let fileProtection = FileProtectionType.completeUntilFirstUserAuthentication
    #endif
    static let retentionDays = 400
    static let maximumLineBytes = 4 * 1024 * 1024
    private let directory: URL
    private let worker = DispatchQueue(label: "glucose.forecast.log", qos: .utility)
    private let clock: () -> Date
    private let alertML: AlertMLProvider?
    private let mlWorker = DispatchQueue(label: "glucose.forecast.alert.model", qos: .utility)
    // Only the journal worker mutates these fields. Never enqueue an inference backlog.
    private var mlInFlight: (key: String, reference: Date, current: Double?, source: String,
                             revision: Int?, model: ForecastAlertMLModel, superseded: Bool)?
    private let diagnostic: (GlucoseForecastLogFailure) -> Void
    // These codecs and their date formatters are used exclusively by the journal worker.
    private lazy var journalEncoder = GlucoseForecastLogSnapshot.encoder()
    private lazy var journalDecoder = GlucoseForecastLogSnapshot.decoder()
    private var indexes = [String: Set<String>]()
    private var indexOrder = [String]()
    // Access only on worker. A restart simply leaves the residual trial without a
    // prior until two actual readings follow a newly archived prospective curve.
    private var priorAlertCurves = [ForecastAlertObservation.Prior]()
    private let alertBuild = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
    private var lastCleanupDay: String?
    private var lastDiagnostic: GlucoseForecastLogFailure?

    init(directory: URL, clock: @escaping () -> Date = Date.init,
         alertML: AlertMLProvider? = nil,
         diagnostic: @escaping (GlucoseForecastLogFailure) -> Void = { failure in
             // Only a fixed category: never health data, filesystem paths, raw NSError or record contents.
             Logger(subsystem: "xDrip", category: "ForecastLog").error("Local forecast evidence failure: \(failure.rawValue, privacy: .public)")
         }) {
        self.directory = directory; self.clock = clock; self.diagnostic = diagnostic
        self.alertML = alertML
    }

    func enqueue(_ snapshot: GlucoseForecastLogSnapshot) {
        worker.async { [self] in
            do { try append(snapshot); lastDiagnostic = nil }
            catch { indexes.removeAll(); indexOrder.removeAll(); report(error as? GlucoseForecastLogFailure ?? .io) }
        }
    }

    func observeCommittedPenDose(_ capture: PenDoseObservation.Capture, committedAt: Date) {
        guard capture.draft.insulinUnits > 0 else { return }
        worker.async { [self] in
            do {
                let row = PenDoseObservation(capture, committedAt: committedAt, appBuild: alertBuild)
                try prepare()
                guard row.loggedAt >= earliestDay(clock()) else { return }
                let decoder = journalDecoder
                _ = try appendRecord(row, key: row.bolusUUID, name: Self.day(row.loggedAt) + ".pen.jsonl",
                                     durable: true, backedUp: false) {
                    try decoder.decode(PenDoseObservation.self, from: $0).bolusUUID
                }
                lastDiagnostic = nil
            } catch {
                indexes.removeAll(); indexOrder.removeAll()
                report(error as? GlucoseForecastLogFailure ?? .io)
            }
        }
    }

    /// Optional research writes never run on the sensor, alarm or notification callback queue.
    func observeAlert(readingID: String, sensorID: String?, reference: Date, currentMgdl: Double,
                      at: Date, highLimitMgdl: Double?, outcome: GlucoseForecastSafetyOutcome?,
                      sharedSkipReason: String? = nil) {
        worker.async { [self] in
            var record = ForecastAlertObservation(recordType: .alertObservation, appBuild: alertBuild,
                readingID: readingID, sensorID: sensorID, reference: reference, decisionAt: at, at: at)
            record.currentMgdl = currentMgdl.isFinite ? currentMgdl : nil
            record.highLimitMgdl = highLimitMgdl.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            if let sharedSkipReason {
                record.reason = sharedSkipReason
                _ = appendAlert(record)
                return
            }
            priorAlertCurves.removeAll { at.timeIntervalSince($0.decidedAt) > 1800 }
            let prior = record.evaluate(outcome: outcome, prior: priorAlertCurves)
            guard appendAlert(record) else { return }
            if let prior {
                priorAlertCurves.append(prior)
                if priorAlertCurves.count > 40 { priorAlertCurves.removeFirst(priorAlertCurves.count - 40) }
            }
            observePersonalModel(record, outcome: outcome)
        }
    }

    /// Called only on the journal worker after the existing high/low gates. The model
    /// queue never owns the writer or a live alarm queue during inference.
    private func observePersonalModel(_ record: ForecastAlertObservation, outcome: GlucoseForecastSafetyOutcome?) {
        guard let provider = alertML else { return }
        let model = provider.model()
        let key = record.personalModelAnchorKey
        if let flight = mlInFlight {
            let sameInput = flight.key == key && record.currentMgdl == flight.current &&
                flight.revision == outcome?.observationTreatmentRevision &&
                flight.source == outcome?.observationSourceSignature && flight.model == model
            if sameInput && !flight.superseded { return }
            if record.reference >= flight.reference { mlInFlight?.superseded = true }
        }
        let partition = Self.day(record.reference) + ".alerts.jsonl"
        if indexes[partition]?.contains(key) == true { return }
        func skip(_ reason: String) {
            _ = appendAlert(record.personalModelObservation(model: model, at: clock(), unavailable: reason))
        }
        guard let outcome, let count = record.curveMgdl?.count, let source = outcome.observationSourceSignature,
              !source.isEmpty, let current = outcome.observationMLInputsAreCurrent else {
            skip(record.reason ?? "missingFrozenInput"); return
        }
        guard model.id != nil else { skip("missingModel"); return }
        guard model.availableSince <= record.decisionAt, let trained = model.trainedAt,
              trained <= record.decisionAt else { skip("modelChanged"); return }
        guard mlInFlight == nil else { skip("mlBusy"); return }
        // evaluate() accepted the longer engine curve only if it had the same complete
        // prefix, sensor and reference. Pair it with its own immutable model input.
        let extended = count > outcome.result.points.count
        let selected = extended ? outcome.highAdvisory?.safetyForecast : outcome.result
        let frozenInput = extended ? outcome.observationMLExtendedInput : outcome.observationMLInput
        guard let engine = selected, let input = frozenInput,
              engine.points.count == count else { skip("missingFrozenInput"); return }
        mlInFlight = (key, record.reference, record.currentMgdl, source,
                      outcome.observationTreatmentRevision, model, false)
        mlWorker.async { [self] in
            var failure: String?
            var points = [GlucoseForecastPoint]()
            if !(0...330).contains(clock().timeIntervalSince(record.reference)) { failure = "staleAtMLDecision" }
            else if provider.model() != model { failure = "modelChanged" }
            else if !current() { failure = "changedMLInputs" }
            else if let forecast = provider.infer(input, engine, source), forecast.modelID == model.id {
                points = forecast.points
            } else { failure = "inferenceUnavailable" }
            if provider.model() != model { failure = "modelChanged" }
            else if !current() { failure = "changedMLInputs" }
            let finished = clock()
            let completed = record.personalModelObservation(model: model, at: finished, points: points, unavailable: failure)
            worker.async { [self] in
                let superseded = mlInFlight?.superseded == true
                mlInFlight = nil
                let row = superseded ? record.personalModelObservation(model: model, at: finished,
                    unavailable: "supersededMLReading") : completed
                _ = appendAlert(row)
            }
        }
    }

    func alertStage(readingID: String, sensorID: String?, reference: Date, direction: ForecastAlertDirection,
                    stage: ForecastAlertStage, reason: String? = nil, decisionAt: Date, at: Date = .now,
                    snooze: LowSoonSnoozeEvidence? = nil) {
        worker.async { [self] in
            var record = ForecastAlertObservation(recordType: .alertStage, appBuild: alertBuild, readingID: readingID,
                sensorID: sensorID, reference: reference, decisionAt: decisionAt, at: at)
            record.direction = direction
            record.stage = stage
            record.reason = reason
            record.snooze = snooze
            _ = appendAlert(record)
        }
    }

    private func appendAlert(_ record: ForecastAlertObservation) -> Bool {
        guard record.reference.timeIntervalSince1970.isFinite, record.at.timeIntervalSince1970.isFinite,
              record.decisionAt.timeIntervalSince1970.isFinite else { return false }
        do {
            // Partition by actual opportunity, including after midnight and delayed backfill.
            let name = Self.day(record.recordType == .alertML ? record.reference : record.decisionAt) + ".alerts.jsonl"
            if indexes[name] == nil { try prepare() }
            guard record.decisionAt >= earliestDay(clock()) else { return false }
            let decoder = journalDecoder
            return try appendRecord(record, key: record.deduplicationKey, name: name, durable: false) {
                try decoder.decode(ForecastAlertObservation.self, from: $0).deduplicationKey
            }
        } catch {
            indexes.removeAll(); indexOrder.removeAll()
            report(error as? GlucoseForecastLogFailure ?? .io)
            return false
        }
    }

    func captureFailure() { worker.async { [self] in report(.invalidSnapshot) } }

    /// Read the calculator's *then* active insulin for a previously committed
    /// meal. Never reconstruct it from today's therapy settings or the bolus amount.
    func recordedMealIOB(mealID: String, grams: Double, kind: TreatmentMealKind, date: Date,
                         bolusID: String, units: Double) async -> Double? {
        guard UUID(uuidString: mealID) != nil, UUID(uuidString: bolusID) != nil else { return nil }
        let file = directory.appendingPathComponent(Self.day(date) + ".pen.jsonl")
        let decoder = GlucoseForecastLogSnapshot.decoder()
        var match: PenDoseObservation?
        do {
            try readLines(file, ignoreUnfinishedTail: true) { line in
                try Task.checkCancellation()
                let row = try decoder.decode(PenDoseObservation.self, from: line)
                guard row.mealUUID == mealID || row.bolusUUID == bolusID else { return }
                guard match == nil else { throw GlucoseForecastLogFailure.corruptRecord }
                match = row
            }
        } catch { return nil }
        guard let row = match, row.schemaVersion == 1, row.recordType == "penObservation",
              row.mealUUID == mealID, row.bolusUUID == bolusID,
              row.status == .matched || row.status == .differentDose || row.status == .noSuggestion,
              row.insulinUnits == units, row.carbohydrateGrams == grams, row.mealKind == kind.rawValue,
              row.mealDate == row.loggedAt, abs(row.loggedAt.timeIntervalSince(date)) < 0.001,
              row.committedAt >= row.loggedAt, let reference = row.referenceDate,
              (0...GlucoseForecastEngine.maximumGlucoseAge).contains(row.loggedAt.timeIntervalSince(reference)),
              let amount = row.iobUnits, amount.isFinite, amount >= 0 else { return nil }
        return amount
    }

    /// User-initiated read of at most two UTC partitions. The forecast writer keeps
    /// its own queue. Decode only UUID matches or the exact historical CGM references.
    /// A partial last line during a concurrent append provides no evidence.
    func mealCourseSnapshot(uuid: String, from start: Date, through end: Date,
                            legacyAnchors: [Date],
                            accepting: (GlucoseForecastLogSnapshot) -> Bool) async -> GlucoseForecastLogSnapshot? {
        guard UUID(uuidString: uuid) != nil, end >= start,
              end.timeIntervalSince(start) <= GlucoseForecastEngine.maximumGlucoseAge else { return nil }
        let needle = Data(uuid.utf8)
        let referenceKey = Data(#""referenceDate":""#.utf8)
        let legacyStamps = Set(legacyAnchors.map { Data(GlucoseForecastLogSnapshot.isoDate($0).utf8) })
        func hasLegacyAnchor(_ line: Data) -> Bool {
            guard !legacyStamps.isEmpty, let keyEnd = line.range(of: referenceKey)?.upperBound,
                  let end = line[keyEnd...].firstIndex(of: 34) else { return false }
            return legacyStamps.contains(line[keyEnd..<end])
        }
        let decoder = GlucoseForecastLogSnapshot.decoder()
        var best: GlucoseForecastLogSnapshot?
        var conflictingLegacyAnchor = false
        for day in Set([Self.day(start), Self.day(end)]) {
            let file = directory.appendingPathComponent(day + ".jsonl")
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            do {
                try readLines(file, ignoreUnfinishedTail: true) { line in
                    try Task.checkCancellation()
                    guard line.range(of: needle) != nil || hasLegacyAnchor(line),
                          let snapshot = try? decoder.decode(GlucoseForecastLogSnapshot.self, from: line),
                          let reference = snapshot.referenceDate, accepting(snapshot) else { return }
                    if let previous = best, let previousDate = previous.referenceDate {
                        if previousDate < reference { return }
                        if reference < previousDate { conflictingLegacyAnchor = false }
                        if previousDate == reference, previous.mealCourseInputIndices == nil,
                           snapshot.mealCourseInputIndices == nil,
                           !zip(previous.points, snapshot.points).allSatisfy({ $0.offsetMinutes == $1.offsetMinutes &&
                                                                             $0.glucoseMgdl == $1.glucoseMgdl }) {
                            conflictingLegacyAnchor = true
                        }
                        if previousDate == reference, previous.horizonMinutes > snapshot.horizonMinutes { return }
                        if previousDate == reference, previous.horizonMinutes == snapshot.horizonMinutes,
                           previous.computedAt <= snapshot.computedAt { return }
                    }
                    best = snapshot
                }
            } catch { return nil }
        }
        return conflictingLegacyAnchor && best?.mealCourseInputIndices == nil ? nil : best
    }

    /// A separate user-initiated CSV copy. Completion is on main, with no history
    /// accumulation in memory and no transmission by this component.
    func exportCSV(completion: @escaping (Result<URL, Error>) -> Void) {
        worker.async { [self] in
            let exportDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("xdrip-forecast-exports", isDirectory: true)
            let destination = exportDirectory.appendingPathComponent("xdrip-forecast-\(UUID().uuidString).csv")
            let outcome: Result<URL, Error>
            do {
                try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
                try protect(exportDirectory, backedUp: false)
                for file in try FileManager.default.contentsOfDirectory(at: exportDirectory, includingPropertiesForKeys: [.contentModificationDateKey]) where file.pathExtension == "csv" && file.lastPathComponent.hasPrefix("xdrip-forecast-") {
                    if let modified = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                       clock().timeIntervalSince(modified) > 24 * 60 * 60 { try FileManager.default.removeItem(at: file) }
                }
                try export(to: destination); outcome = .success(destination)
            }
            catch { report(.io); outcome = .failure(GlucoseForecastLogFailure.io) }
            DispatchQueue.main.async { completion(outcome) }
        }
    }

    /// Writes all three files before returning any shareable URL. The log worker freezes
    /// the forecast stream; a separate pinned Core Data context reads committed actuals.
    func exportEvaluation(coreDataManager: CoreDataManager,
                          completion: @escaping (Result<ForecastEvaluationExport, Error>) -> Void) {
        let parent = coreDataManager.privateManagedObjectContext
        worker.async { [self] in
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("xdrip-forecast-evaluation-exports", isDirectory: true)
            let outcome: Result<ForecastEvaluationExport, Error>
            do {
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                try protect(root, backedUp: false)
                try pruneEvaluationExports(in: root)
                let destination = root.appendingPathComponent("evaluation-\(UUID().uuidString)", isDirectory: true)
                outcome = .success(try exportEvaluation(parent: parent, to: destination, pageSize: 500))
            } catch {
                report(.io); outcome = .failure(GlucoseForecastLogFailure.io)
            }
            DispatchQueue.main.async { completion(outcome) }
        }
    }

    private func pruneEvaluationExports(in root: URL) throws {
        for file in try FileManager.default.contentsOfDirectory(at: root,
            includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey, .isSymbolicLinkKey]) {
            guard file.lastPathComponent.hasPrefix("evaluation-") ||
                    file.lastPathComponent.hasPrefix(".pending-") else { continue }
            let values = try file.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey, .isSymbolicLinkKey])
            if values.isDirectory == true, values.isSymbolicLink != true,
               let modified = values.contentModificationDate,
               clock().timeIntervalSince(modified) > 24 * 60 * 60 {
                try FileManager.default.removeItem(at: file)
            }
        }
    }

    private func exportEvaluation(parent: NSManagedObjectContext, to destination: URL,
                                  pageSize: Int,
                                  pageRead: ((Int, NSManagedObjectContext) throws -> Void)? = nil) throws -> ForecastEvaluationExport {
        guard pageSize > 0, !FileManager.default.fileExists(atPath: destination.path) else {
            throw GlucoseForecastLogFailure.io
        }
        let exportedAt = clock()
        let staging = destination.deletingLastPathComponent()
            .appendingPathComponent(".pending-\(UUID().uuidString)", isDirectory: true)
        var completed = false
        defer { if !completed { try? FileManager.default.removeItem(at: staging) } }
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
        try protect(staging, backedUp: false)
        var coverage = ForecastEvaluationCoverage()
        try export(to: staging.appendingPathComponent("forecast.csv"),
            snapshotExported: { coverage.include($0, through: exportedAt) },
            corruptRecord: { coverage.corruptForecastRecords += 1 })
        let alertName = "alert-observations.jsonl"
        let hasAlerts = try exportAlerts(to: staging.appendingPathComponent(alertName),
                                         coverage: &coverage, cutoff: exportedAt)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        try exportActualGlucose(parent: parent, to: staging.appendingPathComponent("actual-glucose.csv"),
            coverage: &coverage, formatter: formatter, pageSize: pageSize, pageRead: pageRead)
        let report = staging.appendingPathComponent("coverage.txt")
        try Data(coverage.report(exportedAt: exportedAt, formatter: formatter).utf8).write(to: report, options: .atomic)
        try protect(report, backedUp: false)
        try FileManager.default.moveItem(at: staging, to: destination)
        completed = true
        let names = ["forecast.csv", "actual-glucose.csv", "coverage.txt"] + (hasAlerts ? [alertName] : [])
        return ForecastEvaluationExport(urls: names.map {
            destination.appendingPathComponent($0)
        }, coverageSummary: coverage.summary())
    }

    private func exportAlerts(to destination: URL, coverage: inout ForecastEvaluationCoverage,
                              cutoff: Date) throws -> Bool {
        let files = try dailyFiles(alertFiles: true)
        guard !files.isEmpty else { return false }
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw GlucoseForecastLogFailure.io
        }
        try protect(destination, backedUp: false)
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }
        let decoder = GlucoseForecastLogSnapshot.decoder()
        for file in files {
            var corrupt = 0
            try readLines(file, corruptRecord: { corrupt += 1 }) { line in
                guard let row = try? decoder.decode(ForecastAlertObservation.self, from: line) else {
                    corrupt += 1; return
                }
                guard row.at <= cutoff else { return }
                coverage.includeAlert(row, through: cutoff)
                try handle.write(contentsOf: line)
                try handle.write(contentsOf: Data([10]))
            }
            coverage.corruptAlertRecords += corrupt
        }
        return true
    }

    private func exportActualGlucose(parent: NSManagedObjectContext, to destination: URL,
                                    coverage: inout ForecastEvaluationCoverage,
                                    formatter: ISO8601DateFormatter, pageSize: Int,
                                    pageRead: ((Int, NSManagedObjectContext) throws -> Void)?) throws {
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw GlucoseForecastLogFailure.io
        }
        try protect(destination, backedUp: false)
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }
        try handle.write(contentsOf: Data("date_utc,glucose_mgdl,source_identity,sensor_identity\r\n".utf8))
        if let interval = coverage.interval {
            var coordinator: NSPersistentStoreCoordinator?
            parent.performAndWait { coordinator = parent.persistentStoreCoordinator }
            guard let coordinator, !coordinator.persistentStores.isEmpty,
                  coordinator.persistentStores.allSatisfy({ $0.type == NSSQLiteStoreType }) else {
                throw GlucoseForecastLogFailure.io
            }
            let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
            context.persistentStoreCoordinator = coordinator
            context.undoManager = nil
            try context.performAndWait {
                defer { context.reset(); try? context.setQueryGenerationFrom(nil) }
                try context.setQueryGenerationFrom(.current)
                let request: NSFetchRequest<BgReading> = BgReading.fetchRequest()
                request.predicate = NSPredicate(format: "timeStamp >= %@ AND timeStamp <= %@",
                    interval.start as NSDate, interval.end as NSDate)
                request.sortDescriptors = [NSSortDescriptor(key: #keyPath(BgReading.timeStamp), ascending: true),
                    NSSortDescriptor(key: #keyPath(BgReading.id), ascending: true)]
                request.includesPendingChanges = false
                request.relationshipKeyPathsForPrefetching = ["sensor"]
                request.fetchLimit = pageSize
                // Resolve .current to an actual generation before any page hook or concurrent
                // writer. reset() can advance a context, so reapply THIS token after each page.
                let countRequest = BgReading.fetchRequest()
                countRequest.predicate = request.predicate
                countRequest.includesPendingChanges = false
                let count = try context.count(for: countRequest)
                guard let generation = context.queryGenerationToken else { throw GlucoseForecastLogFailure.io }
                var offset = 0
                while offset < count {
                    try autoreleasepool {
                        try context.setQueryGenerationFrom(generation)
                        try pageRead?(offset / pageSize, context)
                        request.fetchOffset = offset
                        let readings = try context.fetch(request)
                        guard !readings.isEmpty else { throw GlucoseForecastLogFailure.io }
                        for reading in readings {
                            let value = reading.finalValue
                            guard reading.isValidForDownstream, value.isFinite, (20...600).contains(value) else {
                                coverage.invalidRows += 1; continue
                            }
                            guard let sensor = reading.sensor?.id, !sensor.isEmpty else {
                                coverage.unidentifiedRows += 1; continue
                            }
                            guard let range = coverage.intervals[sensor],
                                  reading.timeStamp >= range.start, reading.timeStamp <= range.end else {
                                coverage.unrelatedRows += 1; continue
                            }
                            let fields = [formatter.string(from: reading.timeStamp), String(value), "sensor:" + sensor, sensor]
                            let row = fields.map(GlucoseForecastCSV.escape).joined(separator: ",") + "\r\n"
                            try handle.write(contentsOf: Data(row.utf8))
                            coverage.recordActual(sensor: sensor, date: reading.timeStamp)
                        }
                        offset += readings.count
                        context.reset()
                    }
                }
            }
        }
        try handle.synchronize()
    }

    // Internal synchronization seams for deterministic unit tests only. Production
    // forecast and UI paths exclusively use the asynchronous APIs above.
    func waitUntilIdle() { worker.sync {} }
    func waitForAlertMLForTesting() { worker.sync {}; mlWorker.sync {}; worker.sync {} }
    func exportCSVForTesting(to url: URL) throws { try worker.sync { try export(to: url) } }
    func exportEvaluationForTesting(coreDataManager: CoreDataManager, to destination: URL,
                                    pageSize: Int = 500,
                                    pageRead: ((Int, NSManagedObjectContext) throws -> Void)? = nil) throws -> ForecastEvaluationExport {
        let parent = coreDataManager.privateManagedObjectContext
        return try worker.sync {
            try exportEvaluation(parent: parent, to: destination, pageSize: pageSize, pageRead: pageRead)
        }
    }

    private func report(_ failure: GlucoseForecastLogFailure) {
        if failure != lastDiagnostic { diagnostic(failure); lastDiagnostic = failure }
    }

    private static func day(_ date: Date) -> String { String(GlucoseForecastLogSnapshot.isoDate(date).prefix(10)) }
    private static func dayDate(_ name: String) -> Date? {
        guard (name.count == 16 && name.hasSuffix(".jsonl")) ||
                (name.count == 23 && name.hasSuffix(".alerts.jsonl")) ||
                (name.count == 20 && name.hasSuffix(".pen.jsonl")) else { return nil }
        return GlucoseForecastLogSnapshot.parseDate(String(name.prefix(10)) + "T00:00:00.000Z")
    }
    private func earliestDay(_ date: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.date(byAdding: .day, value: -(Self.retentionDays - 1), to: calendar.startOfDay(for: date))!
    }

    private func prepare() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try protect(directory, backedUp: true)
        let now = clock(); let today = Self.day(now)
        if lastCleanupDay != today {
            for file in try dailyFiles(alertFiles: nil) {
                if let day = Self.dayDate(file.lastPathComponent), day < earliestDay(now) {
                    try FileManager.default.removeItem(at: file)
                    indexes.removeValue(forKey: file.lastPathComponent)
                    indexOrder.removeAll { $0 == file.lastPathComponent }
                }
            }
            lastCleanupDay = today
        }
    }

    private func dailyFiles(alertFiles: Bool? = false) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            .filter { file in
                guard Self.dayDate(file.lastPathComponent) != nil,
                      // Only the all-partitions cleanup pass includes pen evidence.
                      alertFiles == nil || !file.lastPathComponent.hasSuffix(".pen.jsonl"),
                      alertFiles.map({ file.lastPathComponent.hasSuffix(".alerts.jsonl") == $0 }) ?? true
                else { return false }
                let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                return values.isRegularFile == true && values.isSymbolicLink != true
            }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func protect(_ url: URL, backedUp: Bool) throws {
        #if os(iOS) || os(watchOS)
        try FileManager.default.setAttributes([.protectionKey: Self.fileProtection],
                                              ofItemAtPath: url.path)
        #endif
        var mutable = url
        var values = URLResourceValues(); values.isExcludedFromBackup = !backedUp
        try mutable.setResourceValues(values)
    }

    private func append(_ snapshot: GlucoseForecastLogSnapshot) throws {
        if snapshot.recordType == .presentation, snapshot.presentation?.presentedAt == nil {
            throw GlucoseForecastLogFailure.invalidSnapshot
        }
        try prepare()
        // Reference-day partitioning makes valid dedup stable even when computedAt crosses
        // midnight/restarts. Failures with no usable reference are partitioned by attempt day.
        let partitionDate = snapshot.recordType != .unavailable ? snapshot.referenceDate ?? snapshot.computedAt : snapshot.computedAt
        guard partitionDate >= earliestDay(clock()) else { return }
        let name = Self.day(partitionDate) + ".jsonl"
        let decoder = journalDecoder
        _ = try appendRecord(snapshot, key: snapshot.deduplicationKey, name: name, durable: true) {
            try decoder.decode(GlucoseForecastLogSnapshot.self, from: $0).deduplicationKey
        }
    }

    private func appendRecord<T: Encodable>(_ record: T, key: String, name: String, durable: Bool,
                                            backedUp: Bool = true,
                                            existingKey: (Data) throws -> String) throws -> Bool {
        let url = directory.appendingPathComponent(name)
        let opening = indexes[name] == nil
        if indexes[name] == nil {
            var keys = Set<String>()
            if FileManager.default.fileExists(atPath: url.path) {
                try recoverTail(url)
                try readLines(url) { [self] line in
                    do { keys.insert(try existingKey(line)) }
                    catch { report(.corruptRecord) }
                }
            }
            indexes[name] = keys; indexOrder.append(name)
            if indexOrder.count > 4 { indexes.removeValue(forKey: indexOrder.removeFirst()) }
        }
        guard indexes[name]?.contains(key) != true else { return false }
        var line = try journalEncoder.encode(record)
        // xDrip has a generic Data.append(integer) overload; an untyped 10 writes
        // all eight bytes of Int. Append exactly one JSON Lines delimiter.
        line.append(contentsOf: [UInt8(10)])
        guard line.count <= Self.maximumLineBytes else { throw GlucoseForecastLogFailure.oversizedRecord }
        if !FileManager.default.fileExists(atPath: url.path) {
            guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw GlucoseForecastLogFailure.io }
        }
        if opening || durable { try protect(url, backedUp: backedUp) }
        // Opening an index repairs its tail, including after a write failure.
        if durable { try recoverTail(url) }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd(); try handle.write(contentsOf: line)
        // Research samples tolerate loss of the last incomplete line on power failure.
        // Do not demand a synchronous disk flush for every CGM opportunity or callback.
        if durable { try handle.synchronize() }
        indexes[name]?.insert(key)
        return true
    }

    /// Only the unfinished tail can be truncated. All newline-terminated records remain
    /// byte-for-byte, even if a particular old schema cannot be decoded by this version.
    private func recoverTail(_ url: URL) throws {
        let handle = try FileHandle(forUpdating: url); defer { try? handle.close() }
        let size = try handle.seekToEnd(); guard size > 0 else { return }
        try handle.seek(toOffset: size - 1)
        if try handle.read(upToCount: 1) == Data([10]) { return }
        var offset = size; var suffix = Data()
        while offset > 0 && suffix.count <= Self.maximumLineBytes {
            let count = min(UInt64(64 * 1024), offset); offset -= count
            try handle.seek(toOffset: offset)
            suffix.insert(contentsOf: try handle.read(upToCount: Int(count)) ?? Data(), at: 0)
            if let index = suffix.lastIndex(of: 10) {
                let tail = suffix.suffix(from: suffix.index(after: index))
                guard !tail.isEmpty else { return }
                if (try? JSONSerialization.jsonObject(with: Data(tail))) != nil {
                    try handle.seekToEnd(); try handle.write(contentsOf: Data([10]))
                } else { try handle.truncate(atOffset: size - UInt64(tail.count)); report(.corruptRecord) }
                return
            }
        }
        guard suffix.count <= Self.maximumLineBytes else { throw GlucoseForecastLogFailure.oversizedRecord }
        if (try? JSONSerialization.jsonObject(with: suffix)) != nil {
            try handle.seekToEnd(); try handle.write(contentsOf: Data([10]))
        } else { try handle.truncate(atOffset: 0); report(.corruptRecord) }
    }

    private func readLines(_ url: URL, corruptRecord: (() -> Void)? = nil, ignoreUnfinishedTail: Bool = false,
                           body: (Data) throws -> Void) throws {
        let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
        var pending = Data()
        while let chunk = try handle.read(upToCount: 64 * 1024), !chunk.isEmpty {
            pending.append(chunk)
            while let end = pending.firstIndex(of: 10) {
                let line = Data(pending[..<end]); pending.removeSubrange(...end)
                if !line.isEmpty { try body(line) }
            }
            guard pending.count <= Self.maximumLineBytes else { throw GlucoseForecastLogFailure.oversizedRecord }
        }
        if !pending.isEmpty && !ignoreUnfinishedTail {
            // Export can read a complete final JSON record even if its newline was not yet
            // written. Partial data is skipped diagnostically, never merged into prior data.
            if (try? JSONSerialization.jsonObject(with: pending)) != nil {
                try body(pending)
            } else { report(.corruptRecord); corruptRecord?() }
        }
    }

    private func export(to destination: URL,
                        snapshotExported: ((GlucoseForecastLogSnapshot) -> Void)? = nil,
                        corruptRecord: (() -> Void)? = nil) throws {
        try prepare()
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else { throw GlucoseForecastLogFailure.io }
        try protect(destination, backedUp: false)
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }
        try handle.write(contentsOf: Data((GlucoseForecastCSV.columns.joined(separator: ",") + "\r\n").utf8))
        do {
            for file in try dailyFiles() {
                try readLines(file, corruptRecord: corruptRecord) { [self] line in
                    let snapshot: GlucoseForecastLogSnapshot
                    do { snapshot = try GlucoseForecastLogSnapshot.decoder().decode(GlucoseForecastLogSnapshot.self, from: line) }
                    catch { report(.corruptRecord); corruptRecord?(); return }
                    for row in try GlucoseForecastCSV.rows(snapshot) { try handle.write(contentsOf: Data(row.utf8)) }
                    snapshotExported?(snapshot)
                }
            }
            try handle.synchronize()
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }
}

/// Only past Home presentations are evaluated. The base curve was logged alongside
/// the displayed one, before the observation. Neither is recomputed using today's data.
struct HomeForecastAccuracy: Sendable {
    struct Row: Identifiable, Sendable {
        let minutes: Int
        var id: Int { minutes }
        private(set) var count = 0
        private(set) var pairCount = 0
        private var days = Set<Date>()
        var pairDays: Int { days.count }
        private var shownSum = 0.0
        private var personalSum = 0.0
        private var standardSum = 0.0
        private var unchangedSum = 0.0

        init(minutes: Int) { self.minutes = minutes }
        var maeMgdl: Double? { count == 0 ? nil : shownSum / Double(count) }
        var personalMAE: Double? { pairCount == 0 ? nil : personalSum / Double(pairCount) }
        var standardMAE: Double? { pairCount == 0 ? nil : standardSum / Double(pairCount) }
        var unchangedMAE: Double? { pairCount == 0 ? nil : unchangedSum / Double(pairCount) }

        mutating func add(displayed: Double, standard: Double?, reference: Double?, actual: Double, day: Date) {
            count += 1
            shownSum += abs(displayed - actual)
            // All three scores share one set of outcomes. Use the original logged
            // reference, never a later reconstruction of the starting glucose.
            if let standard, let reference {
                pairCount += 1
                days.insert(day)
                personalSum += abs(displayed - actual)
                standardSum += abs(standard - actual)
                unchangedSum += abs(reference - actual)
            }
        }
    }

    /// One appearance of a drop, identified by its first measured low on
    /// the same sensor. Repeated predictions cannot multiply the hit count.
    private struct Onset: Hashable, Sendable {
        let sensor: String
        let time: Date
    }

    struct LowScore: Sendable {
        private var leadByOnset = [Onset: TimeInterval]()
        private(set) var unconfirmed = 0
        var falls: Int { leadByOnset.count }
        var missed: Int { leadByOnset.values.filter { $0 == 0 }.count }
        var medianLeadMinutes: Int? {
            let leads = leadByOnset.values.filter { $0 > 0 }.sorted()
            guard !leads.isEmpty else { return nil }
            let mean = (leads[(leads.count - 1) / 2] + leads[leads.count / 2]) / 2
            return Int(mean / 60)
        }

        fileprivate mutating func add(predicted: Bool, sensor: String, shown: Date, onset: Date?) {
            if let onset {
                let key = Onset(sensor: sensor, time: onset)
                let lead = predicted ? onset.timeIntervalSince(shown) : 0
                leadByOnset[key] = max(leadByOnset[key] ?? 0, lead)
            } else if predicted {
                // Count unconfirmed *windows*. No claim about alerts being sent.
                unconfirmed += 1
            }
        }
    }

    struct LowReview: Sendable {
        private(set) var eligible = 0
        private(set) var covered = 0
        private(set) var displayed = LowScore()
        private(set) var pairedCount = 0
        private(set) var personal = LowScore()
        private(set) var standard = LowScore()

        fileprivate mutating func observe(_ record: Record, paired: Bool, shown: Date, times: [Date],
                                          glucose: [Date: Double]) {
            let threshold = LowSoonAlertPolicy.currentMinimumMgdl
            let points = record.presentation.displayedPoints
            guard let first = points.first, first.glucoseMgdl >= threshold,
                  shown.timeIntervalSince(record.referenceDate) <= GlucoseForecastEngine.maximumGlucoseAge
            else { return }
            eligible += 1
            // A missing interval is never evidence that glucose stayed in range.
            // Include conflicting readings in this scan so they disqualify the window.
            let finish = record.referenceDate.addingTimeInterval(30 * 60)
            var cursor = HomeForecastAccuracy.lowerBound(times, shown)
            if cursor < times.count, times[cursor] == shown { cursor += 1 }
            guard cursor > 0 else { return }
            var previous = times[cursor - 1]
            guard shown.timeIntervalSince(previous) <= GlucoseForecastEngine.maximumGlucoseAge,
                  let start = glucose[previous], start.isFinite, start >= threshold else { return }
            var onset: Date?
            while cursor < times.count, times[cursor] <= finish {
                let date = times[cursor]
                guard date.timeIntervalSince(previous) <= GlucoseForecastEngine.maximumGlucoseAge,
                      let value = glucose[date], value.isFinite else { return }
                if value < threshold, onset == nil { onset = date }
                previous = date
                cursor += 1
            }
            guard finish.timeIntervalSince(previous) <= 150 else { return }
            covered += 1
            func predictsLow(_ curve: [GlucoseForecastLogSnapshot.Point]) -> Bool {
                curve.contains { point in
                    point.offsetMinutes <= 30 && point.glucoseMgdl < threshold &&
                        record.referenceDate.addingTimeInterval(Double(point.offsetMinutes) * 60) > shown
                }
            }
            let predicted = predictsLow(points)
            displayed.add(predicted: predicted, sensor: record.sensorIdentity, shown: shown, onset: onset)
            if paired {
                pairedCount += 1
                personal.add(predicted: predicted, sensor: record.sensorIdentity, shown: shown, onset: onset)
                standard.add(predicted: predictsLow(record.points), sensor: record.sensorIdentity, shown: shown, onset: onset)
            }
        }
    }

    struct Review: Sendable {
        var rows = [30, 60, 120].map { Row(minutes: $0) }
        var lows = LowReview()
        var hasPairs: Bool { rows.contains { $0.pairCount > 0 } || lows.pairedCount > 0 }
    }

    /// Decode the two curves only, never the treatment history in the same journal.
    struct Record: Decodable, Sendable {
        let recordType: GlucoseForecastLogSnapshot.RecordType
        let sourceIdentity: String
        let sensorIdentity: String
        let referenceDate: Date
        let referenceGlucoseMgdl: Double?
        let computedAt: Date
        let horizonMinutes: Int
        let points: [GlucoseForecastLogSnapshot.Point]
        let presentation: GlucoseForecastLogSnapshot.Presentation

        func validGrid(_ curve: [GlucoseForecastLogSnapshot.Point]) -> Bool {
            (horizonMinutes == 60 || horizonMinutes == 120) && curve.count == horizonMinutes / 5 + 1 &&
                curve.enumerated().allSatisfy { index, point in
                    point.offsetMinutes == index * 5 && (20...600).contains(point.glucoseMgdl)
                }
        }

        var hasPersonalPair: Bool {
            guard let id = presentation.modelID, !id.isEmpty, validGrid(presentation.displayedPoints),
                  let raw = presentation.mlBeforeCapPoints, validGrid(raw), validGrid(points),
                  let referenceGlucoseMgdl, referenceGlucoseMgdl == points[0].glucoseMgdl,
                  raw[0].glucoseMgdl == referenceGlucoseMgdl else { return false }
            return presentation.displayedPoints.enumerated().allSatisfy { index, point in
                point.glucoseMgdl == raw[index].glucoseMgdl ||
                point.glucoseMgdl == min(raw[index].glucoseMgdl, points[index].glucoseMgdl)
            }
        }
    }

    private(set) var all = Review()
    private(set) var walking = Review()
    private(set) var other = Review()
    let completedWalkCount: Int
    var rows: [Row] { all.rows }

    private static func lowerBound(_ times: [Date], _ target: Date) -> Int {
        var lo = 0, hi = times.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if times[mid] < target { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    init(records: [Record], readings: [GlucoseForecastSample], from start: Date, through end: Date,
         completedWalks: [DateInterval] = []) {
        // Group by what actually happened between display and target, retrospectively.
        // Never feed eventual completion, duration or intensity into an earlier estimate.
        let walks = Set(completedWalks.filter { $0.duration > 0 && $0.end > start && $0.end <= end })
        completedWalkCount = walks.count
        // A conflicting time cannot be treated as ground truth. Never cross sensors.
        var index = [String: [Date: Double]]()
        for sample in readings {
            guard let sensor = sample.sensorID, !sensor.isEmpty, (start...end).contains(sample.date),
                  (20...600).contains(sample.glucoseMgdl) else { continue }
            if let old = index[sensor]?[sample.date], old != sample.glucoseMgdl {
                index[sensor]?[sample.date] = .nan
            } else {
                index[sensor, default: [:]][sample.date] = sample.glucoseMgdl
            }
        }
        let allTimes = index.mapValues { $0.keys.sorted() }
        let times = index.mapValues { $0.filter { $0.value.isFinite }.keys.sorted() }
        let calendar = Calendar.current
        var seen = [String: [Int: Set<Date>]]()
        for record in records.sorted(by: { ($0.presentation.presentedAt ?? .distantFuture)
                                           < ($1.presentation.presentedAt ?? .distantFuture) }) {
            let sensor = record.sensorIdentity
            guard record.recordType == .presentation, !sensor.isEmpty, record.sourceIdentity == "sensor:" + sensor,
                  record.referenceDate >= start, record.computedAt >= record.referenceDate,
                  let shown = record.presentation.presentedAt, shown >= record.computedAt,
                  record.validGrid(record.presentation.displayedPoints) else { continue }
            let dates = times[sensor] ?? []
            let paired = record.hasPersonalPair
            let day = calendar.startOfDay(for: shown)
            for (rowIndex, offset) in [30, 60, 120].enumerated() where offset <= record.horizonMinutes {
                let target = record.referenceDate.addingTimeInterval(Double(offset) * 60)
                guard target > shown, target <= end,
                      seen[sensor, default: [:]][offset, default: []].insert(record.referenceDate).inserted
                else { continue }
                let walked = walks.contains { $0.start < target && $0.end > shown }
                if offset == 30 {
                    let samples = index[sensor] ?? [:], timeline = allTimes[sensor] ?? []
                    all.lows.observe(record, paired: paired, shown: shown, times: timeline, glucose: samples)
                    if !walks.isEmpty {
                        if walked {
                            walking.lows.observe(record, paired: paired, shown: shown, times: timeline, glucose: samples)
                        } else {
                            other.lows.observe(record, paired: paired, shown: shown, times: timeline, glucose: samples)
                        }
                    }
                }
                // Nearest within 150 seconds, preferring the earlier reading on ties.
                let lo = Self.lowerBound(dates, target)
                let nearest = dates[max(0, lo - 1)..<min(dates.count, lo + 1)].min {
                    abs($0.timeIntervalSince(target)) < abs($1.timeIntervalSince(target))
                }
                guard let date = nearest, date > shown, abs(date.timeIntervalSince(target)) <= 150,
                      let actual = index[sensor]?[date] else { continue }
                let displayed = record.presentation.displayedPoints[offset / 5].glucoseMgdl
                let base = paired ? record.points[offset / 5].glucoseMgdl : nil
                all.rows[rowIndex].add(displayed: displayed, standard: base, reference: record.referenceGlucoseMgdl, actual: actual, day: day)
                if walked {
                    walking.rows[rowIndex].add(displayed: displayed, standard: base, reference: record.referenceGlucoseMgdl, actual: actual, day: day)
                } else if !walks.isEmpty {
                    other.rows[rowIndex].add(displayed: displayed, standard: base, reference: record.referenceGlucoseMgdl, actual: actual, day: day)
                }
            }
        }
        if walks.isEmpty { other = all }
    }
}

extension GlucoseForecastLog {
    /// Only requested by the user. Work on a private reader, outside the live log queue.
    func homeAccuracy(parent: NSManagedObjectContext, now: Date) async throws -> HomeForecastAccuracy {
        let start = now.addingTimeInterval(-7 * 86400)
        let decoder = GlucoseForecastLogSnapshot.decoder()
        var records = [HomeForecastAccuracy.Record]()
        let needle = Data(#""recordType":"presentation""#.utf8)
        for day in 0...7 {
            try Task.checkCancellation()
            let filename = Self.day(now.addingTimeInterval(-Double(day) * 86400)) + ".jsonl"
            let file = directory.appendingPathComponent(filename)
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            try readLines(file, ignoreUnfinishedTail: true) { line in
                try Task.checkCancellation()
                if line.range(of: needle) != nil,
                   let record = try? decoder.decode(HomeForecastAccuracy.Record.self, from: line),
                   record.referenceDate >= start {
                    records.append(record)
                }
            }
        }
        let walks = WalkPlanStore.completedIntervals()
        guard !records.isEmpty else {
            return .init(records: [], readings: [], from: start, through: now, completedWalks: walks)
        }
        var source: NSPersistentStoreCoordinator?
        parent.performAndWait { source = parent.persistentStoreCoordinator }
        guard let coordinator = source else { throw GlucoseForecastLogFailure.io }
        let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        context.undoManager = nil
        let samples: [GlucoseForecastSample] = try await context.perform {
            let request: NSFetchRequest<BgReading> = BgReading.fetchRequest()
            request.predicate = NSPredicate(format: "timeStamp >= %@ AND timeStamp <= %@", start as NSDate, now as NSDate)
            request.fetchBatchSize = 500
            request.includesPendingChanges = false
            request.relationshipKeyPathsForPrefetching = ["sensor"]
            return try context.fetch(request).compactMap { reading in
                guard reading.isValidForDownstream, let sensor = reading.sensor?.id else { return nil }
                return GlucoseForecastSample(date: reading.timeStamp, glucoseMgdl: reading.finalValue, sensorID: sensor)
            }
        }
        try Task.checkCancellation()
        return HomeForecastAccuracy(records: records, readings: samples, from: start, through: now, completedWalks: walks)
    }
}

enum GlucoseForecastCSV {
    static let columns = ["schema_version", "record_type", "engine_version", "app_version", "app_build",
        "source_identity", "sensor_identity", "reference_identity", "reference_date_utc", "computed_at_utc",
        "horizon_minutes", "reference_glucose_mgdl", "offset_minutes", "prediction_mgdl", "reason",
        "isf_mgdl_per_unit", "carb_ratio_grams_per_unit", "insulin_model", "insulin_peak_minutes",
        "insulin_duration_minutes", "carb_duration_minutes", "treatment_window_start_utc", "treatment_window_end_utc",
        "bolus_count", "bolus_units", "carb_count", "carb_grams", "input_fingerprint", "engine_constants_json",
        "model_id", "ml_prediction_mgdl", "displayed_prediction_mgdl", "low_glucose_cap_applied", "presented_at_utc"]

    static func rows(_ snapshot: GlucoseForecastLogSnapshot) throws -> [String] {
        func number(_ value: Double?) -> String { value.flatMap { $0.isFinite ? String($0) : nil } ?? "" }
        func integer(_ value: Int?) -> String { value.map(String.init) ?? "" }
        func date(_ value: Date?) -> String { value.map(GlucoseForecastLogSnapshot.isoDate) ?? "" }
        if snapshot.recordType == .presentation, snapshot.presentation?.presentedAt == nil {
            throw GlucoseForecastLogFailure.invalidSnapshot
        }
        let parameters = snapshot.parameters; let summary = snapshot.treatmentSummary
        let constants = String(decoding: try GlucoseForecastLogSnapshot.encoder().encode(snapshot.constants), as: UTF8.self)
        // Only offset and prediction vary between a snapshot's rows. Format and escape
        // the shared cells once, including the four UTC dates and constants JSON.
        let prefix = [String(snapshot.schemaVersion), snapshot.recordType.rawValue, snapshot.engineVersion, snapshot.appVersion,
            snapshot.appBuild, snapshot.sourceIdentity, snapshot.sensorIdentity ?? "", snapshot.referenceIdentity ?? "",
            date(snapshot.referenceDate), date(snapshot.computedAt), String(snapshot.horizonMinutes),
            number(snapshot.referenceGlucoseMgdl)].map(escape).joined(separator: ",")
        let suffix = [snapshot.reason ?? "", number(parameters.sensitivityMgdlPerUnit),
            number(parameters.carbohydrateRatioGramsPerUnit), parameters.insulinModel ?? "",
            number(parameters.insulinPeakMinutes), number(parameters.insulinDurationMinutes), number(parameters.carbohydrateDurationMinutes),
            date(summary.windowStart), date(summary.windowEnd), integer(summary.bolusCount), number(summary.bolusUnits),
            integer(summary.carbohydrateCount), number(summary.carbohydrateGrams), snapshot.inputFingerprint ?? "", constants]
            .map(escape).joined(separator: ",")
        let points: [GlucoseForecastLogSnapshot.Point?] = snapshot.recordType != .unavailable ? snapshot.points.map { Optional($0) } : [nil]
        return points.map { point in
            let presentation = snapshot.presentation
            let raw = presentation?.mlBeforeCapPoints?.first { $0.offsetMinutes == point?.offsetMinutes }?.glucoseMgdl
            let displayed = presentation?.displayedPoints.first { $0.offsetMinutes == point?.offsetMinutes }?.glucoseMgdl
            let cap = raw.flatMap { raw in displayed.map { $0 != raw ? "true" : "false" } } ?? ""
            let extra = [presentation?.modelID ?? "", number(raw), number(displayed), cap,
                date(presentation?.presentedAt)].map(escape).joined(separator: ",")
            return prefix + "," + escape(integer(point?.offsetMinutes)) + "," + escape(number(point?.glucoseMgdl)) + "," + suffix + "," + extra + "\r\n"
        }
    }

    static func escape(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }
}
