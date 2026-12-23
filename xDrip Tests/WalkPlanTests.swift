import XCTest
@testable import xdrip

final class WalkPlanTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1755000000)

    func testPlanNeverCountsAsAMeasuredOrCompletedWalk() throws {
        let plan = WalkPlan(start: now, minutes: 20)
        var diary = WalkDiary(plan: plan)
        XCTAssertFalse(diary.finish(at: now, now: now))
        XCTAssertTrue(diary.completed(at: now.addingTimeInterval(3600)).isEmpty)
        XCTAssertEqual(try JSONDecoder().decode(WalkDiary.self, from: JSONEncoder().encode(diary)), diary)
        XCTAssertTrue(diary.apply(requestID: plan.requestID, action: WalkNotification.cancel, at: now))
        XCTAssertNil(diary.plan)
        XCTAssertFalse(diary.apply(requestID: plan.requestID, action: WalkNotification.go, at: now))
    }

    func testEachReminderCanOnlyBeUsedOnce() throws {
        let plan = WalkPlan(start: now, minutes: 30)
        var diary = WalkDiary(plan: plan)
        XCTAssertTrue(diary.apply(requestID: plan.requestID, action: WalkNotification.later, at: now))
        let replacement = try XCTUnwrap(diary.plan)
        XCTAssertEqual(replacement.start, now.addingTimeInterval(900))
        XCTAssertNotEqual(replacement.requestID, plan.requestID)
        XCTAssertFalse(diary.apply(requestID: plan.requestID, action: WalkNotification.cancel, at: now))
        XCTAssertFalse(diary.apply(requestID: replacement.requestID, action: WalkNotification.go, at: now))
        let actual = now.addingTimeInterval(970)
        XCTAssertTrue(diary.apply(requestID: replacement.requestID, action: WalkNotification.go, at: actual))
        XCTAssertFalse(diary.apply(requestID: replacement.requestID, action: WalkNotification.go, at: actual))
        XCTAssertEqual(diary.plan?.start, actual)
        XCTAssertTrue(diary.recorded.isEmpty)
        XCTAssertFalse(diary.finish(at: actual, now: actual))
        let end = actual.addingTimeInterval(720)
        XCTAssertFalse(diary.finish(at: end, now: actual))
        XCTAssertTrue(diary.finish(at: end, now: end))
        XCTAssertFalse(diary.finish(at: end, now: end))
        XCTAssertEqual(diary.completed(at: end), [DateInterval(start: actual, end: end)])
    }

    func testExpiredWalkRequiresExplicitCorrection() {
        let plan = WalkPlan(start: now, minutes: 10)
        var diary = WalkDiary(plan: plan)
        let nextDay = now.addingTimeInterval(86400)
        XCTAssertFalse(diary.apply(requestID: plan.requestID, action: WalkNotification.go, at: nextDay))
        diary.plan = WalkPlan(start: now, minutes: 10, started: true)
        XCTAssertFalse(diary.finish(at: nextDay, now: nextDay))
        XCTAssertTrue(diary.finish(at: now.addingTimeInterval(1800), now: nextDay))
    }

    func testImportedWorkoutDoesNotDuplicateManualEntryAndCanBeExcluded() {
        let manual = DateInterval(start: now.addingTimeInterval(-1200), end: now)
        let same = DateInterval(start: now.addingTimeInterval(-1150), end: now)
        let earlier = DateInterval(start: now.addingTimeInterval(-3600), duration: 900)
        let future = DateInterval(start: now, duration: 900)
        let old = DateInterval(start: now.addingTimeInterval(-91 * 86400), duration: 900)
        let diary = WalkDiary(recorded: [manual], imported: [same, earlier, earlier, future, old])
        XCTAssertEqual(diary.completed(at: now, includeHealth: true), [earlier, manual])
        XCTAssertEqual(diary.completed(at: now, includeHealth: false), [manual])
    }

    func testNightscoutPreservesCarbsAndExerciseWithCommonRemoteID() throws {
        let rows = TreatmentNSResponse.fromNightscout(dictionary: [
            "_id": "test", "created_at": "2026-01-01T10:00:00Z", "eventType": "exercise",
            "duration": 23.0, "carbs": 12.0
        ])
        let walk = try XCTUnwrap(rows.first { $0.eventType == .Exercise })
        let carbs = try XCTUnwrap(rows.first { $0.eventType == .Carbs })
        XCTAssertNotEqual(walk.id, carbs.id)
        XCTAssertEqual(walk.legacyExerciseID, carbs.id)
        XCTAssertNil(carbs.legacyExerciseID)
        XCTAssertEqual(TreatmentNSResponse.canonicalID(carbs.id, type: .Exercise), walk.id)
        XCTAssertEqual(TreatmentNSResponse.canonicalID(carbs.id, type: .Carbs), carbs.id)
        XCTAssertEqual(TreatmentNSResponse.canonicalID(walk.id, type: .Exercise), walk.id)
    }
}
