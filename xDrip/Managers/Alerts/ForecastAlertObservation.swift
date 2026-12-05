import Foundation

enum ForecastAlertDirection: String, Codable, Sendable {
    case high, low
    func isOutside(_ glucose: Double, threshold: Double) -> Bool {
        self == .high ? glucose > threshold : glucose < threshold
    }
}

enum ForecastAlertStage: String, Codable, Sendable {
    case skipped, eligible, requested, accepted, failed, withdrawn
}

/// Linear interpolation on an already validated, ordered engine grid. A touch that
/// turns back, a threshold already passed at the start, and an extrapolation have no ETA.
enum ForecastAlertCrossing {
    static func value(in points: [GlucoseForecastPoint], at date: Date) -> Double? {
        LowSoonAlertPolicy.interpolated(points, at: date)?.glucoseMgdl
    }

    static func first(in points: [GlucoseForecastPoint], from start: Date, through end: Date,
                      threshold: Double, direction: ForecastAlertDirection) -> Date? {
        guard start < end, threshold.isFinite,
              let left = value(in: points, at: start), let right = value(in: points, at: end),
              !direction.isOutside(left, threshold: threshold) else { return nil }
        var previous = GlucoseForecastPoint(date: start, glucoseMgdl: left)
        for point in points where point.date > start {
            let next = point.date < end ? point : .init(date: end, glucoseMgdl: right)
            if direction.isOutside(next.glucoseMgdl, threshold: threshold) {
                let fraction = (threshold - previous.glucoseMgdl) / (next.glucoseMgdl - previous.glucoseMgdl)
                return previous.date.addingTimeInterval(next.date.timeIntervalSince(previous.date) * fraction)
            }
            if next.date == end { break }
            previous = next
        }
        return nil
    }
}

/// The active, locally accepted package at the original decision. Checking this token
/// does not load a model, read its files or run inference.
struct ForecastAlertMLModel: Sendable, Equatable {
    let id: String?
    let version: String?
    let trainedAt: Date?
    let generation: Int
    let availableSince: Date
}

/// A value-only JSONL entry. The existing journal serializes it after the alarm path.
/// Times are decision-time observations, including when a callback arrives much later.
struct ForecastAlertObservation: Codable, Sendable {
    enum RecordType: String, Codable, Sendable { case alertObservation, alertStage, alertML }

    struct Window: Codable, Sendable {
        let minutes: Int
        let covered: Bool
        var high: Date?
        var low: Date?
        var hypo: Date?
        var residualHigh: Date?
        var residualLow: Date?
        var residualHypo: Date?
        var residualAvailable = false
    }

    var schemaVersion = 1
    let recordType: RecordType
    let appBuild: String
    let readingID: String
    let sensorID: String?
    let reference: Date
    let decisionAt: Date
    let at: Date
    var direction: ForecastAlertDirection?
    var stage: ForecastAlertStage?
    var reason: String?
    var snooze: LowSoonSnoozeEvidence?
    var currentMgdl: Double?
    var highLimitMgdl: Double?
    var activeInsulinUnits: Double?
    var windows: [Window]?
    var highAlready: Bool?
    var lowAlready: Bool?
    var hypoAlready: Bool?
    var appliedResidualMgdl: Double?
    var residualReference: Date?
    var mlModelID: String?
    var mlModelVersion: String?
    var mlTrainedAt: Date?
    // Raw reference +30/+45/+60 mg/dL; +45 uses the existing model's interpolated correction.
    var mlReferenceHorizonMgdl: [Double]?
    var lastFood: Date?
    var lastBolus: Date?
    var slowMeal2To5h: Bool?
    var treatmentsKnown: Bool?
    // The original sampled values are kept once so a generation is a saved
    // prospective forecast. Times are reference + n * the five-minute engine step.
    var curveMgdl: [Double]?

    var personalModelAnchorKey: String {
        let ref = String((reference.timeIntervalSince1970 * 1000).rounded())
        return [RecordType.alertML.rawValue, sensorID ?? readingID, ref].joined(separator: "|")
    }

    var deduplicationKey: String {
        // The on-disk UTC codec preserves milliseconds. Rebuild exactly the same key
        // after restart without constructing date formatters for each stage.
        let ref = String((reference.timeIntervalSince1970 * 1000).rounded())
        if recordType == .alertML {
            let key = personalModelAnchorKey
            // A failed opportunity stays linked to its own gate snapshot. A later legal
            // retry may succeed; a successful curve is unique for the saved sensor anchor.
            return reason == nil ? key : key + "|unavailable|" + String((decisionAt.timeIntervalSince1970 * 1000).rounded())
        }
        let decision = String((decisionAt.timeIntervalSince1970 * 1000).rounded())
        return [readingID, sensorID ?? "", ref, decision, recordType.rawValue, direction?.rawValue ?? "",
         stage?.rawValue ?? "", reason ?? ""].joined(separator: "|")
    }

    struct Prior: Sendable {
        let sensor: String
        let source: String
        let treatmentRevision: Int
        let decidedAt: Date
        let points: [GlucoseForecastPoint]
    }

    /// The caller retains a short, in-process buffer of previously saved observations.
    /// After restart, insufficient prior evidence is explicit; nothing is backdated.
    mutating func evaluate(outcome: GlucoseForecastSafetyOutcome?, prior: [Prior]) -> Prior? {
        let low = LowSoonAlertPolicy.predictedLimitMgdl, hypo = LowSoonAlertPolicy.currentMinimumMgdl
        let limits = GlucoseForecastEngine.configuration
        let range = limits.minimumGlucoseMgdl...limits.maximumGlucoseMgdl
        let step = limits.integrationStepMinutes * 60
        let cuts = [30, 45, 60]
        windows = cuts.map { Window(minutes: $0, covered: false) }
        guard let outcome else { reason = "missingOutcome"; return nil }
        let treatments = outcome.observationTreatments
        treatmentsKnown = treatments != nil
        if let treatments {
            let known = treatments.filter { $0.amount.isFinite && $0.amount > 0 && !$0.isDeletedCurrentRevision &&
                $0.date <= at && ($0.knownAt ?? $0.date) <= at }
            lastFood = known.filter { !$0.isIOB }.map(\.date).max()
            lastBolus = known.filter(\.isIOB).map(\.date).max()
            slowMeal2To5h = known.contains {
                !$0.isIOB && $0.carbohydrateDurationMinutes == TreatmentMealKind.slow.durationMinutes &&
                    (2 * 3600...5 * 3600).contains(at.timeIntervalSince($0.date))
            }
        }
        if let iob = outcome.activeInsulinUnits, iob.isFinite, iob >= 0 { activeInsulinUnits = iob }
        guard let sensor = sensorID, !sensor.isEmpty else { reason = "missingSensorIdentity"; return nil }
        guard let current = currentMgdl, range.contains(current), outcome.referenceGlucoseMgdl == current,
              (0...330).contains(at.timeIntervalSince(reference)),
              outcome.result.referenceDate == reference, outcome.result.referenceSensorID == sensor,
              outcome.result.reason == nil else {
            reason = outcome.inputUnavailableReason ?? outcome.result.reason?.rawValue ?? "staleOrMismatchedInput"
            return nil
        }
        func valid(_ p: [GlucoseForecastPoint]) -> Bool {
            p.count >= 2 && p.first?.date == reference && p.first?.glucoseMgdl == current &&
                p.enumerated().allSatisfy {
                    range.contains($1.glucoseMgdl) &&
                        abs($1.date.timeIntervalSince(reference) - Double($0) * step) < 0.001
                } && p.last!.date >= at
        }
        var points = outcome.result.points
        guard valid(points) else { reason = "invalidGrid"; return nil }
        // When correction safety already produced an identical longer prefix, use the
        // actual available suffix. Never ask the live engine to wait for a longer grid.
        if let longer = outcome.highAdvisory?.safetyForecast, longer.reason == nil,
           longer.referenceDate == reference, longer.referenceSensorID == sensor,
           longer.points.count > points.count, longer.points.prefix(points.count).elementsEqual(points),
           valid(longer.points) { points = longer.points }

        curveMgdl = points.map(\.glucoseMgdl)
        guard let nowValue = ForecastAlertCrossing.value(in: points, at: at) else { return nil }
        highAlready = highLimitMgdl.map { nowValue > $0 }
        lowAlready = nowValue < low
        hypoAlready = nowValue < hypo
        let candidate = residual(outcome: outcome, prior: prior, sensor: sensor)
        appliedResidualMgdl = candidate?.offset
        residualReference = candidate?.reference
        // Ramp only after the actual decision. Keep the two knots even when the
        // decision time falls between grid points, so the hypothetical shift is zero now.
        var adjusted = [GlucoseForecastPoint]()
        if let offset = candidate?.offset {
            let rampEnd = at.addingTimeInterval(15 * 60)
            adjusted = [.init(date: at, glucoseMgdl: nowValue)]
            for point in points where point.date > at {
                if let last = adjusted.last, last.date < rampEnd, point.date > rampEnd,
                   let g = ForecastAlertCrossing.value(in: points, at: rampEnd) {
                    adjusted.append(.init(date: rampEnd, glucoseMgdl: g + offset))
                }
                let weight = min(1, point.date.timeIntervalSince(at) / (15 * 60))
                adjusted.append(.init(date: point.date, glucoseMgdl: point.glucoseMgdl + weight * offset))
            }
        }
        windows = cuts.map { minutes in
            let end = at.addingTimeInterval(Double(minutes) * 60)
            var window = Window(minutes: minutes, covered: end <= points.last!.date)
            // Partial coverage can still contain an observed crossing. Its absence
            // cannot rule out a crossing in the unobserved suffix.
            let observedEnd = min(end, points.last!.date)
            func first(_ curve: [GlucoseForecastPoint], _ threshold: Double, _ direction: ForecastAlertDirection) -> Date? {
                ForecastAlertCrossing.first(in: curve, from: at, through: observedEnd, threshold: threshold, direction: direction)
            }
            window.high = highLimitMgdl.flatMap { first(points, $0, .high) }
            window.low = first(points, low, .low)
            window.hypo = first(points, hypo, .low)
            window.residualAvailable = candidate != nil
            if candidate != nil {
                window.residualHigh = highLimitMgdl.flatMap { first(adjusted, $0, .high) }
                window.residualLow = first(adjusted, low, .low)
                window.residualHypo = first(adjusted, hypo, .low)
            }
            return window
        }
        guard let signature = outcome.observationSourceSignature, !signature.isEmpty,
              let revision = outcome.observationTreatmentRevision else { return nil }
        return .init(sensor: sensor, source: signature, treatmentRevision: revision, decidedAt: at, points: points)
    }

    /// Same first-crossing definition as the engine, measured from the instant raw ML
    /// became usable. The trained 30/60-minute knots are interpolated on the model grid.
    func personalModelObservation(model: ForecastAlertMLModel, at finished: Date,
                                  points: [GlucoseForecastPoint] = [], unavailable: String? = nil)
        -> ForecastAlertObservation {
        var row = Self(recordType: .alertML, appBuild: appBuild, readingID: readingID, sensorID: sensorID,
            reference: reference, decisionAt: decisionAt, at: finished, currentMgdl: currentMgdl,
            highLimitMgdl: highLimitMgdl, mlModelID: model.id, mlModelVersion: model.version,
            mlTrainedAt: model.trainedAt)
        let minutes = [30, 45, 60]
        row.windows = minutes.map { Window(minutes: $0, covered: false) }
        if let unavailable { row.reason = unavailable; return row }
        guard finished >= decisionAt, (0...330).contains(finished.timeIntervalSince(reference)) else {
            row.reason = "staleAtMLDecision"; return row
        }
        guard let last = points.last, points.count == curveMgdl?.count,
              points.first?.glucoseMgdl == currentMgdl,
              points.enumerated().allSatisfy({ index, point in
                  point.glucoseMgdl.isFinite &&
                      abs(point.date.timeIntervalSince(reference) -
                          Double(index) * GlucoseForecastEngine.configuration.integrationStepMinutes * 60) < 0.001
              }), let now = ForecastAlertCrossing.value(in: points, at: finished) else {
            row.reason = "invalidMLGrid"; return row
        }
        let low = LowSoonAlertPolicy.predictedLimitMgdl
        let hypo = LowSoonAlertPolicy.currentMinimumMgdl
        let horizonValues = minutes.compactMap {
            ForecastAlertCrossing.value(in: points, at: reference.addingTimeInterval(Double($0) * 60))
        }
        if horizonValues.count == minutes.count { row.mlReferenceHorizonMgdl = horizonValues }
        row.highAlready = highLimitMgdl.map { now > $0 }
        row.lowAlready = now < low
        row.hypoAlready = now < hypo
        row.windows = minutes.map { minute in
            let end = finished.addingTimeInterval(Double(minute) * 60)
            let coveredEnd = min(end, last.date)
            var window = Window(minutes: minute, covered: end <= last.date)
            func crossing(_ limit: Double, _ direction: ForecastAlertDirection) -> Date? {
                ForecastAlertCrossing.first(in: points, from: finished, through: coveredEnd,
                                            threshold: limit, direction: direction)
            }
            window.high = highLimitMgdl.flatMap { crossing($0, .high) }
            window.low = crossing(low, .low)
            window.hypo = crossing(hypo, .low)
            return window
        }
        return row
    }

    private func residual(outcome: GlucoseForecastSafetyOutcome, prior: [Prior], sensor: String)
        -> (offset: Double, reference: Date)? {
        let samples = outcome.observationSamples
        guard let latest = samples.last, latest.date == reference, latest.sensorID == sensor,
              latest.glucoseMgdl == currentMgdl,
              let preceding = samples.dropLast().last, preceding.sensorID == sensor,
              preceding.date < reference, reference.timeIntervalSince(preceding.date) <= 330,
              let slope = outcome.slope15MgdlPerMinute, slope.isFinite,
              let earlier = samples.filter({
                  $0.sensorID == sensor && (270...330).contains(reference.timeIntervalSince($0.date))
              }).min(by: { abs(reference.timeIntervalSince($0.date) - 300) < abs(reference.timeIntervalSince($1.date) - 300) }),
              let saved = prior.last(where: {
                  $0.sensor == sensor && $0.source == outcome.observationSourceSignature &&
                      $0.treatmentRevision == outcome.observationTreatmentRevision &&
                      $0.decidedAt < earlier.date && (0...1800).contains(at.timeIntervalSince($0.decidedAt))
              }),
              let expected1 = ForecastAlertCrossing.value(in: saved.points, at: earlier.date),
              let expected2 = ForecastAlertCrossing.value(in: saved.points, at: latest.date),
              let savedReference = saved.points.first?.date else { return nil }
        let first = earlier.glucoseMgdl - expected1
        let second = latest.glucoseMgdl - expected2
        let delta = latest.glucoseMgdl - earlier.glucoseMgdl
        let offset: Double
        let lastChange = latest.glucoseMgdl - preceding.glucoseMgdl
        if lastChange > 0, delta > 0, slope > 0, first >= 9, second >= 9 { offset = min(first, second) }
        else if lastChange < 0, delta < 0, slope < 0, first <= -9, second <= -9 { offset = max(first, second) }
        else { offset = 0 }
        return (offset, savedReference)
    }
}
