import HealthKit
import XCTest
@testable import xdrip

/// Synthetic intervals only. Tests neither open a Health store nor change permission state.
final class HealthRestAndTrainingTests: XCTestCase {
    private typealias Subject = HealthRestAndTraining
    private func time(_ minute: Int) -> Date {
        Date(timeIntervalSince1970: 1_800_000_000 + Double(minute) * 60)
    }

    private func sleep(_ stage: HKCategoryValueSleepAnalysis, _ start: Int, _ end: Int) -> HKCategorySample {
        HKCategorySample(type: .init(.sleepAnalysis), value: stage.rawValue, start: time(start), end: time(end))
    }

    private func workout(_ type: HKWorkoutActivityType, _ start: Int, _ end: Int) -> Subject.Workout {
        Subject.Workout(type: type, start: time(start), end: time(end), duration: Double(end - start) * 60)
    }

    func testReadSetAndMissingData() {
        XCTAssertEqual(Subject.readTypes, [HKCategoryType(.sleepAnalysis), HKObjectType.workoutType()])
        let result = Subject.summarize(from: time(0), to: time(60),
            sleep: [sleep(.inBed, 0, 60), sleep(.awake, 3, 5)],
            workouts: [workout(.other, 0, 60), workout(.cycling, -30, 0), workout(.running, 60, 90)])
        XCTAssertNil(result.sleepMinutes)
        XCTAssertNil(result.workoutCount)
        XCTAssertNil(result.workoutMinutes)
        XCTAssertTrue(result.details.isEmpty)
    }

    func testOneFailedReadPreservesTheOtherCategory() async throws {
        let exercise = try await Subject.read(from: time(0), to: time(60),
            sleep: { throw CocoaError(.fileReadUnknown) }, workouts: { [self.workout(.walking, 0, 15)] })
        XCTAssertTrue(exercise.partial)
        XCTAssertNil(exercise.sleepMinutes)
        XCTAssertEqual(exercise.workoutMinutes, 15)

        let rest = try await Subject.read(from: time(0), to: time(60),
            sleep: { [self.sleep(.asleepCore, 0, 20)] }, workouts: { throw CocoaError(.fileReadUnknown) })
        XCTAssertTrue(rest.partial)
        XCTAssertEqual(rest.sleepMinutes, 20)
        XCTAssertNil(rest.workoutCount)
    }

    func testPrivateOrMissingDoesNotMarkSummaryAsFailed() async throws {
        let result = try await Subject.read(from: time(0), to: time(60),
            sleep: { throw HKError(.errorAuthorizationDenied) }, workouts: { throw HKError(.errorNoData) })
        XCTAssertFalse(result.partial)
        XCTAssertNil(result.sleepMinutes)
        XCTAssertNil(result.workoutCount)
    }

    func testOtherWorkoutsFromExternalAppsCountButTechnicalSessionsDoNot() throws {
        let app = try XCTUnwrap(Bundle.main.bundleIdentifier)
        let sources: [String?] = [nil, "  ", app, app + ".watchkitapp", "com.example.training"]
        let workouts = sources.enumerated().map { index, source in
            Subject.Workout(type: .other, start: time(index * 10), end: time(index * 10 + 5),
                            duration: 300, sourceBundleID: source)
        }
        let result = Subject.summarize(from: time(0), to: time(60), sleep: [], workouts: workouts)
        XCTAssertEqual(result.workoutCount, 1)
        XCTAssertEqual(result.workoutMinutes, 5)
    }

    func testSleepAcrossMidnightAndOverlappingStagesCountOnce() {
        let result = Subject.summarize(from: time(0), to: time(120), sleep: [
            sleep(.inBed, -30, 130), sleep(.asleepCore, -15, 20), sleep(.asleepDeep, 20, 45),
            sleep(.asleepUnspecified, -15, 45), sleep(.awake, 45, 70), sleep(.asleepREM, 70, 130)
        ], workouts: [])
        XCTAssertEqual(result.sleepMinutes, 95)
        XCTAssertNil(result.workoutMinutes)
    }

    func testWorkoutUnionWithDuplicatesClipsAndKeepsAdjacentSessions() {
        let walk = workout(.walking, -15, 15)
        let result = Subject.summarize(from: time(0), to: time(60), sleep: [],
            workouts: [workout(.running, 30, 90), walk, workout(.walking, 10, 30), walk])
        XCTAssertEqual(result.workoutCount, 2)
        XCTAssertEqual(result.workoutMinutes, 60)
        XCTAssertEqual(result.details.count, 2)
        XCTAssertTrue(result.details.first?.contains("Gåtur") == true)
        XCTAssertTrue(result.details.last?.contains("Løb") == true)
    }

    func testPauseAcrossDayBoundaryDoesNotCountAsExercise() {
        let ride = Subject.Workout(type: .cycling, start: time(-20), end: time(45), duration: 45 * 60,
            events: [(.resume, time(10)), (.pause, time(-10))])
        let result = Subject.summarize(from: time(0), to: time(60), sleep: [], workouts: [ride])
        XCTAssertEqual(result.workoutCount, 1)
        XCTAssertEqual(result.workoutMinutes, 35)
        let paused = Subject.summarize(from: time(0), to: time(10), sleep: [], workouts: [ride])
        XCTAssertNil(paused.workoutMinutes)
        XCTAssertNil(paused.workoutCount)
    }

    func testMissingPauseTimesLeaveClippedDurationUnknown() {
        let workout = Subject.Workout(type: .walking, start: time(-10), end: time(10), duration: 14 * 60)
        let result = Subject.summarize(from: time(0), to: time(60), sleep: [], workouts: [workout])
        XCTAssertNil(result.workoutMinutes)
        XCTAssertEqual(result.workoutCount, 1)
    }
}
