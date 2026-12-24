import XCTest
@testable import xdrip

final class WalkPlanTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1755000000)

    func testUnknownWalkStateNeverEnablesAutomaticSuggestions() {
        XCTAssertTrue(WalkPlan.pausesSuggestions(known: false, plan: nil, at: now))
        XCTAssertFalse(WalkPlan.pausesSuggestions(known: true, plan: nil, at: now))
        let item = WalkPlan(start: now, minutes: 20, started: true)
        XCTAssertFalse(item.needsEndCheck(at: now.addingTimeInterval(1199)))
        XCTAssertTrue(item.needsEndCheck(at: now.addingTimeInterval(1200)))
        XCTAssertTrue(WalkPlan.pausesSuggestions(known: true, plan: item, at: now.addingTimeInterval(1300)))
        XCTAssertFalse(item.needsEndCheck(at: now.addingTimeInterval(21601)))
    }

    func testWatchMirrorRequiresFreshMatchingSessionAndWriterOnlyAccess() throws {
        let session = UUID()
        let channel = WatchMirror.channel(for: session)
        let value = WatchMirror.Sample(channel: channel, mgdl: 101, time: Int(now.timeIntervalSince1970))
        XCTAssertTrue(value.valid(for: session, at: now))
        XCTAssertFalse(value.valid(for: UUID(), at: now))
        XCTAssertFalse(value.valid(for: session, at: now.addingTimeInterval(181)))
        XCTAssertFalse(value.valid(for: session, at: now.addingTimeInterval(-16)))
        let access = WatchMirror.Access(host: "example.invalid", write: String(repeating: "a", count: 64),
                                        read: String(repeating: "b", count: 64))
        XCTAssertTrue(access.valid)
        XCTAssertNil(access.writer.read)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(access.writer), as: UTF8.self).contains(try XCTUnwrap(access.read)))
        XCTAssertEqual(WatchMirror.endpoint(access.host)?.absoluteString, "https://example.invalid/v1/watch")
        for host in ["example.org?x", "host@evil.invalid", "host:80", "127.0.0.1", "localhost", "example.io/other"] {
            XCTAssertNil(WatchMirror.endpoint(host))
        }
        XCTAssertFalse(WatchMirror.validKey("x"))
    }

    func testPastWalkNeverStartsAPauseOrOverwritesCurrentPlan() {
        var diary = WalkDiary()
        let start = now.addingTimeInterval(-1200)
        XCTAssertTrue(diary.recordPastWalk(start: start, end: now, now: now))
        XCTAssertNil(diary.plan)
        XCTAssertFalse(diary.recordPastWalk(start: start, end: now, now: now))
        let plan = WalkPlan(start: now, minutes: 20, started: true)
        diary.plan = plan
        XCTAssertTrue(diary.recordPastWalk(start: start.addingTimeInterval(-600), end: start, now: now))
        XCTAssertEqual(diary.plan, plan)
        XCTAssertFalse(diary.recordPastWalk(start: now, end: now.addingTimeInterval(60), now: now))
        XCTAssertFalse(diary.recordPastWalk(start: now, end: now.addingTimeInterval(60), now: now.addingTimeInterval(120)))
    }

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
