import Foundation
import HealthKit

/// Descriptive Health statistics for a user-selected period. The caller handles
/// opt-in. No observations, background jobs, treatment imports or persistence.
enum HealthDailyQuantities {
    struct Row: Identifiable, Sendable {
        let id: String
        let title: String
        let value: String
        let group: String
    }

    enum Summary {
        case total, mean, latest

        var option: HKStatisticsOptions {
            switch self {
            case .total: return .cumulativeSum
            case .mean: return .discreteAverage
            case .latest: return .mostRecent
            }
        }

        func quantity(_ statistics: HKStatistics) -> HKQuantity? {
            switch self {
            case .total: return statistics.sumQuantity()
            case .mean: return statistics.averageQuantity()
            case .latest: return statistics.mostRecentQuantity()
            }
        }

        var label: String {
            switch self {
            case .total: return ""
            case .mean: return " · gns."
            case .latest: return " · seneste"
            }
        }
    }

    struct Metric {
        let identifier: HKQuantityTypeIdentifier
        let name: String
        let group: String
        let summary: Summary
        let unit: HKUnit
        let symbol: String
        let digits: Int

        func row(_ quantity: HKQuantity?, locale: Locale = .current) -> Row? {
            guard let quantity, quantity.is(compatibleWith: unit) else { return nil }
            let number = quantity.doubleValue(for: unit) * (symbol == "%" ? 100 : 1)
            guard number.isFinite else { return nil }
            let value = number.formatted(.number.locale(locale).precision(.fractionLength(0...digits)))
            return Row(id: identifier.rawValue, title: name + summary.label,
                       value: symbol.isEmpty ? value : value + " " + symbol, group: group)
        }
    }

    static func catalog(isMgDl: Bool) -> [Metric] {
        let perMinute = HKUnit.count().unitDivided(by: .minute())
        let kg = HKUnit.gramUnit(with: .kilo)
        let ml = HKUnit.literUnit(with: .milli)
        let km = HKUnit.meterUnit(with: .kilo)
        let glucose = isMgDl ? HKUnit.gramUnit(with: .milli).unitDivided(by: .literUnit(with: .deci))
            : HKUnit.moleUnit(with: .milli, molarMass: HKUnitMolarMassBloodGlucose).unitDivided(by: .liter())
        var metrics = [Metric]()
        var group = "Blodsukker"
        func add(_ id: HKQuantityTypeIdentifier, _ name: String, _ summary: Summary,
                 _ unit: HKUnit, _ symbol: String, _ digits: Int = 0) {
            metrics.append(Metric(identifier: id, name: name, group: group, summary: summary,
                                  unit: unit, symbol: symbol, digits: digits))
        }

        add(.bloodGlucose, "Blodsukker", .mean, glucose, isMgDl ? "mg/dL" : "mmol/L", isMgDl ? 0 : 1)

        group = "Hjerte og vejrtrækning"
        add(.heartRate, "Puls", .mean, perMinute, "slag/min")
        add(.restingHeartRate, "Hvilepuls", .mean, perMinute, "slag/min")
        add(.walkingHeartRateAverage, "Puls ved gang", .mean, perMinute, "slag/min")
        add(.heartRateVariabilitySDNN, "Pulsvariation (SDNN)", .mean, .secondUnit(with: .milli), "ms", 1)
        if #available(iOS 27, *) {
            add(.heartRateVariabilityRMSSD, "Pulsvariation (RMSSD)", .mean, .secondUnit(with: .milli), "ms", 1)
        }
        add(.bloodPressureSystolic, "Systolisk blodtryk", .mean, .millimeterOfMercury(), "mmHg")
        add(.bloodPressureDiastolic, "Diastolisk blodtryk", .mean, .millimeterOfMercury(), "mmHg")
        add(.respiratoryRate, "Åndedræt", .mean, perMinute, "åndedrag/min", 1)
        add(.oxygenSaturation, "Iltmætning", .mean, .percent(), "%", 1)

        group = "Bevægelse"
        add(.stepCount, "Skridt", .total, .count(), "")
        add(.distanceWalkingRunning, "Gang og løb", .total, km, "km", 2)
        add(.distanceCycling, "Cykling", .total, km, "km", 2)
        add(.flightsClimbed, "Etager op", .total, .count(), "")
        add(.walkingSpeed, "Ganghastighed", .mean, km.unitDivided(by: .hour()), "km/t", 1)
        add(.walkingStepLength, "Skridtlængde", .mean, .meterUnit(with: .centi), "cm", 1)
        add(.appleMoveTime, "Bevægelse", .total, .minute(), "min")
        add(.appleExerciseTime, "Motion", .total, .minute(), "min")
        add(.appleStandTime, "Ståtid", .total, .minute(), "min")
        add(.activeEnergyBurned, "Aktiv energi", .total, .kilocalorie(), "kcal")
        add(.basalEnergyBurned, "Hvileenergi", .total, .kilocalorie(), "kcal")
        if #available(iOS 17, *) {
            add(.timeInDaylight, "Tid i dagslys", .total, .minute(), "min")
        }

        group = "Træning"
        add(.vo2Max, "Kondital", .latest, ml.unitDivided(by: kg).unitDivided(by: .minute()), "ml/kg/min", 1)
        add(.heartRateRecoveryOneMinute, "Pulsfald efter ét minut", .mean, perMinute, "slag/min")
        if #available(iOS 17, *) {
            add(.physicalEffort, "Fysisk intensitet", .mean,
                HKUnit.kilocalorie().unitDivided(by: kg).unitDivided(by: .hour()), "kcal/kg/t", 1)
        }
        if #available(iOS 18, *) {
            add(.workoutEffortScore, "Træningsindsats", .latest, .appleEffortScore(), "point", 1)
            add(.estimatedWorkoutEffortScore, "Anslået indsats", .latest, .appleEffortScore(), "point", 1)
        }

        group = "Krop"
        add(.bodyMass, "Vægt", .latest, kg, "kg", 1)
        add(.bodyFatPercentage, "Fedtprocent", .latest, .percent(), "%", 1)
        add(.leanBodyMass, "Fedtfri masse", .latest, kg, "kg", 1)
        add(.bodyMassIndex, "BMI", .latest, .count(), "", 1)
        add(.waistCircumference, "Taljemål", .latest, .meterUnit(with: .centi), "cm", 1)
        add(.bodyTemperature, "Kropstemperatur", .latest, .degreeCelsius(), "°C", 1)
        add(.appleSleepingWristTemperature, "Håndled under søvn", .mean, .degreeCelsius(), "°C", 1)

        group = "Mad og drikke"
        add(.dietaryCarbohydrates, "Kulhydrat", .total, .gram(), "g", 1)
        add(.dietarySugar, "Heraf sukkerarter", .total, .gram(), "g", 1)
        add(.dietaryFiber, "Kostfibre", .total, .gram(), "g", 1)
        add(.dietaryProtein, "Protein", .total, .gram(), "g", 1)
        add(.dietaryFatTotal, "Fedt", .total, .gram(), "g", 1)
        add(.dietaryEnergyConsumed, "Energiindtag", .total, .kilocalorie(), "kcal")
        add(.dietaryWater, "Vand", .total, ml, "ml")
        add(.dietaryCaffeine, "Koffein", .total, .gramUnit(with: .milli), "mg")
        return metrics
    }

    static var readTypes: Set<HKObjectType> {
        Set(catalog(isMgDl: true).map { HKQuantityType($0.identifier) })
    }

    /// A caller changing the date range or display units must request a full refresh.
    static func load(store: HKHealthStore, from: Date, to: Date, changes: Set<String>? = nil,
                     prior: [Row] = []) async throws -> (rows: [Row], partial: Bool) {
        try Task.checkCancellation()
        guard from < to else { return ([], false) }
        let period = HKQuery.predicateForSamples(withStart: from, end: to, options: .strictStartDate)
        let metrics = catalog(isMgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)
        return try await refresh(metrics: metrics, changes: changes, prior: prior) { type, summary in
            // Let HealthKit merge sources. Never add per-device totals or raw samples.
            let query = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: type, predicate: period),
                                                     options: summary.option)
            guard let stats = try await query.result(for: store) else { return nil }
            return summary.quantity(stats)
        }
    }

    /// Rebuild in catalogue order. An updated field is never filled by a stale row,
    /// including when Health returns no value, access was revoked or a query fails.
    static func refresh(metrics: [Metric], changes: Set<String>?, prior: [Row],
                        read: (HKQuantityType, Summary) async throws -> HKQuantity?)
        async throws -> (rows: [Row], partial: Bool) {
        var rows = [Row]()
        var partial = false
        for metric in metrics {
            try Task.checkCancellation()
            let id = metric.identifier.rawValue
            if let changes, !changes.contains(id) {
                if let cached = prior.first(where: { $0.id == id }) { rows.append(cached) }
                continue
            }
            let type = HKQuantityType(metric.identifier)
            guard type.is(compatibleWith: metric.unit),
                  (type.aggregationStyle == .cumulative) == (metric.summary == .total) else {
                partial = true
                continue
            }
            do {
                guard let quantity = try await read(type, metric.summary) else { continue }
                if let row = metric.row(quantity) { rows.append(row) }
                else { partial = true }
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as HKError where error.code == .errorUserCanceled {
                throw CancellationError()
            } catch let error as HKError where error.code == .errorNoData ||
                error.code == .errorAuthorizationDenied || error.code == .errorAuthorizationNotDetermined ||
                error.code == .errorRequiredAuthorizationDenied {
                // Missing and private data must not appear as zero or hide other categories.
                continue
            } catch {
                partial = true
            }
        }
        try Task.checkCancellation()
        return (rows, partial)
    }
}
