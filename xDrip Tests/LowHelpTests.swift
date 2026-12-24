import XCTest
@testable import xdrip

final class LowHelpTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 700_000_000)

    private func facts(_ sensor: Double?, age: TimeInterval = 0, manual: Double? = nil,
                       due: Date? = nil, unavailable: Bool = false) -> LowHelpFacts {
        LowHelpFacts(sensor: sensor.map { LowHelpReading(date: now.addingTimeInterval(-age), mgdl: $0, manual: false) },
                     manual: manual.map { LowHelpReading(date: now, mgdl: $0, manual: true) },
                     due: due, unavailable: unavailable, now: now)
    }

    func testUsesRawBoundaryRegardlessOfRoundingOrPredictionAvailability() {
        XCTAssertTrue(facts(70).priority)
        XCTAssertFalse(facts(71).priority)
        XCTAssertFalse(facts(LowSoonAlertPolicy.currentMinimumMgdl).low)
        XCTAssertTrue(facts(nil, manual: 65).low)
        for age in [29, 31, 45, 61] { XCTAssertTrue(facts(64, age: Double(age)).low) }
    }

    func testNeverHideAConflictingLow() {
        for (sensor, check) in [(65.0, 100.0), (100.0, 65.0)] {
            let result = facts(sensor, age: 20, manual: check)
            XCTAssertTrue(result.conflicting)
            XCTAssertTrue(result.low)
            XCTAssertEqual(result.reading?.manual, check < sensor)
        }
        XCTAssertFalse(facts(65, age: GlucoseForecastEngine.maximumGlucoseAge + 1, manual: 100).conflicting)
    }

    func testOldOrInvalidDataDoesNotBecomeACurrentReading() {
        XCTAssertNil(facts(68, age: GlucoseForecastEngine.maximumGlucoseAge + 1).reading)
        XCTAssertNil(facts(68, age: -1).reading)
        for invalid in [0.0, .nan, .infinity, 700] { XCTAssertNil(facts(invalid).reading) }
        XCTAssertTrue(facts(nil, unavailable: true).priority)
        XCTAssertTrue(facts(nil, due: now.addingTimeInterval(-1)).priority)
        XCTAssertTrue(facts(100, due: now.addingTimeInterval(1)).priority)
    }

    @MainActor func testFingerCheckFailureDoesNotDismissOrAllowDuplicateSave() {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let editor = TreatmentEditorViewModel(coreDataManager: core, treatmentToEdit: nil, initialType: .BgCheck,
                                               localSaveOverride: { false })
        editor.enteredValue = "800"
        XCTAssertFalse(editor.canSaveTreatment)
        XCTAssertFalse(editor.saveTreatment())
        editor.enteredValue = UserDefaults.standard.bloodGlucoseUnitIsMgDl ? "88" : "4,9"
        XCTAssertTrue(editor.canSaveTreatment)
        XCTAssertFalse(editor.saveTreatment())
        XCTAssertNotNil(editor.alertMessage)
        XCTAssertFalse(editor.canSaveTreatment)
        XCTAssertFalse(editor.saveTreatment())
    }
}
