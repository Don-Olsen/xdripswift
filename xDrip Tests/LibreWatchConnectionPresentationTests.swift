import XCTest
@testable import xdrip

final class LibreWatchConnectionPresentationTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testOnlyNewLibreTakeoverShowsTemporaryBigNumberAndKeepsChosenPage() {
        let start = WatchAppPage.showsTakeover(from: .releasingToWatch, to: .watch, current: false)
        XCTAssertTrue(start)
        XCTAssertEqual(WatchAppPage.visible(preferred: 1, duringTakeover: start), .bigNumber)
        let returned = WatchAppPage.showsTakeover(from: .releasingToPhone, to: .iphone, current: start)
        XCTAssertEqual(WatchAppPage.visible(preferred: 1, duringTakeover: returned), .agp)
        for previous in [LibreWatchOwnership.watch, .recovery, .releasingToPhone] {
            let afterSwipe = WatchAppPage.showsTakeover(from: previous, to: .watch, current: false)
            XCTAssertFalse(afterSwipe)
            XCTAssertEqual(WatchAppPage.visible(preferred: 0, duringTakeover: afterSwipe), .main)
            XCTAssertEqual(WatchAppPage.visible(preferred: 1, duringTakeover: afterSwipe), .agp)
        }
        XCTAssertEqual(WatchAppPage.visible(preferred: 4, duringTakeover: false), .main)
        XCTAssertEqual(WatchAppPage.visible(preferred: 2, duringTakeover: false), .bigNumber)
    }

    func testOlderPhoneAndStaleCapabilityCannotArmNewWatchTakeover() {
        let session = UUID()
        let marker = LibrePhoneReturnCheck.capability(session: session, revision: 23)
        XCTAssertFalse(LibrePhoneReturnCheck.supportsReturn(nil, session: session, revision: 23))
        XCTAssertFalse(LibrePhoneReturnCheck.supportsReturn(marker, session: UUID(), revision: 23))
        XCTAssertFalse(LibrePhoneReturnCheck.supportsReturn(marker, session: session, revision: 24))
        XCTAssertTrue(LibrePhoneReturnCheck.supportsReturn(marker, session: session, revision: 23))
    }

    func testReturnAcknowledgementAndHistoricalBackfillDoNotProveFreshPhoneMeasurement() {
        let session = UUID()
        var check = LibrePhoneReturnCheck(sessionID: session, requestID: UUID(), startedAt: now)
        let frame = now.addingTimeInterval(60)
        XCTAssertFalse(check.matchesProof(check, currentSession: session, now: frame))
        for (sensor, received, accepted, checked) in [
            (UUID(), frame, frame, frame),
            (session, now, now, frame),
            (session, frame, now.addingTimeInterval(-60), frame),
            (session, frame, frame, now),
            (session, frame, frame, frame.addingTimeInterval(180))
        ] {
            XCTAssertFalse(check.confirm(session: sensor, frameAt: received, acceptedAt: accepted,
                                         notificationsEnabled: true, now: checked))
            XCTAssertNil(check.confirmedAt)
        }
        XCTAssertTrue(check.confirm(session: session, frameAt: frame, acceptedAt: frame,
                                    notificationsEnabled: false, now: frame))
        XCTAssertEqual(check.confirmedAt, frame)
        XCTAssertEqual(check.notificationsEnabled, false)
    }

    func testOnlyMatchingPhoneProofCanClearWarningAcrossRestartAndLostResponse() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = UUID(), id = UUID()
        let intent = LibrePhoneReturnCheck(sessionID: session, requestID: id, startedAt: now)
        LibrePhoneReturnCheck.save(intent, defaults: defaults)
        let restored = try XCTUnwrap(LibrePhoneReturnCheck.load(defaults: defaults))
        let frame = now.addingTimeInterval(60)
        var proof = LibrePhoneReturnCheck(sessionID: session, requestID: id, startedAt: now.addingTimeInterval(2))
        XCTAssertTrue(proof.confirm(session: session, frameAt: frame, acceptedAt: frame,
                                    notificationsEnabled: true, now: frame))
        let newer = LibrePhoneReturnCheck(sessionID: session, requestID: UUID(), startedAt: frame)
        XCTAssertNotEqual(restored.warningID, newer.warningID)
        XCTAssertFalse(newer.matchesProof(proof, currentSession: session, now: frame))
        XCTAssertFalse(restored.matchesProof(proof, currentSession: UUID(), now: frame))
        XCTAssertTrue(restored.matchesProof(proof, currentSession: session, now: frame))
        LibrePhoneReturnCheck.save(proof, defaults: defaults)
        XCTAssertEqual(LibrePhoneReturnCheck.load(defaults: defaults), proof)
        LibrePhoneReturnCheck.save(nil, defaults: defaults)
        XCTAssertNil(LibrePhoneReturnCheck.load(defaults: defaults))
    }

    func testDelayedReturnProofCannotCancelWarningButFreshDirectFrameCan() {
        let session = UUID(), frame = now.addingTimeInterval(60)
        let intent = LibrePhoneReturnCheck(sessionID: session, requestID: UUID(), startedAt: now)
        var proof = intent
        XCTAssertTrue(proof.confirm(session: session, frameAt: frame, acceptedAt: frame,
                                    notificationsEnabled: true, now: frame))
        let delayed = frame.addingTimeInterval(180)
        XCTAssertFalse(intent.matchesProof(proof, currentSession: session, now: now))
        XCTAssertTrue(intent.matchesProof(proof, currentSession: session, now: delayed.addingTimeInterval(-1)))
        XCTAssertFalse(intent.matchesProof(proof, currentSession: session, now: delayed))
        XCTAssertFalse(proof.confirm(session: session, frameAt: delayed, acceptedAt: delayed,
                                     notificationsEnabled: true, now: delayed))
        XCTAssertTrue(proof.confirm(session: session, frameAt: delayed, acceptedAt: delayed,
                                    notificationsEnabled: true, now: delayed, requestedRefresh: true))
        XCTAssertTrue(intent.matchesProof(proof, currentSession: session, now: delayed))
    }

    func testNotificationRecoveryRequiresNewReadingAndPublishesOnlyOnce() {
        let session = UUID(), frame = now.addingTimeInterval(60)
        var proof = LibrePhoneReturnCheck(sessionID: session, requestID: UUID(), startedAt: now)
        XCTAssertTrue(proof.confirm(session: session, frameAt: frame, acceptedAt: frame,
                                    notificationsEnabled: false, now: frame))
        let disabled = proof
        let next = frame.addingTimeInterval(60)
        XCTAssertFalse(proof.confirm(session: session, frameAt: next, acceptedAt: next,
                                     notificationsEnabled: false, now: next))
        XCTAssertFalse(proof.confirm(session: session, frameAt: frame, acceptedAt: frame,
                                     notificationsEnabled: true, now: next))
        XCTAssertTrue(proof.confirm(session: session, frameAt: next, acceptedAt: next,
                                    notificationsEnabled: true, now: next))
        XCTAssertTrue(disabled.matchesProof(proof, currentSession: session, now: next))
        XCTAssertFalse(proof.matchesProof(disabled, currentSession: session, now: next))
        XCTAssertFalse(proof.matchesProof(proof, currentSession: session, now: next))
    }

    func testReturnTapExpiresBeforeReleaseWithoutTimingOutAnAlreadySubmittedHandoff() {
        let session = UUID()
        let intent = LibrePhoneReturnCheck(sessionID: session, requestID: UUID(), startedAt: now)
        XCTAssertTrue(intent.isCurrentIntent(session: session, at: now.addingTimeInterval(19)))
        XCTAssertFalse(intent.isCurrentIntent(session: UUID(), at: now))
        XCTAssertFalse(intent.isCurrentIntent(session: nil, at: now))
        XCTAssertFalse(intent.isCurrentIntent(session: session, at: now.addingTimeInterval(-1)))
        XCTAssertFalse(intent.isCurrentIntent(session: session, at: now.addingTimeInterval(20)))
        XCTAssertNil(intent.confirmedAt)
    }

    private func presentation(ownership: LibreWatchOwnership = .watch,
                              stage: LibreWatchDirectStage = .receiving,
                              age: TimeInterval? = 60,
                              isCurrent: Bool = true) -> LibreWatchConnectionPresentation {
        LibreWatchConnectionPresentation(ownership: ownership, stage: stage,
            directReadingAt: age.map { now.addingTimeInterval(-$0) },
            directReadingIsCurrent: isCurrent, at: now)
    }

    private func timedPresentation(measuredAt: Date, renderedAt: Date,
                                   stage: LibreWatchDirectStage = .receiving) -> LibreWatchConnectionPresentation {
        LibreWatchConnectionPresentation(ownership: .watch, stage: stage,
            directReadingAt: measuredAt,
            directReadingIsCurrent: ComplicationReadingSource.directLibre.canPresent(measuredAt: measuredAt, at: renderedAt),
            at: renderedAt)
    }

    func testFreshReadingAfterSuspendedDisplayTickUsesActualRenderTime() {
        let suspendedTick = now.addingTimeInterval(-99)
        let measuredAt = now.addingTimeInterval(-39)
        // Reproduce the old view's stale timestamp, then compose the actual policy at render time.
        let old = timedPresentation(measuredAt: measuredAt, renderedAt: suspendedTick)
        XCTAssertEqual(old.reading, .stale)
        XCTAssertEqual(old.readingAge, 0)

        let current = timedPresentation(measuredAt: measuredAt, renderedAt: now)
        XCTAssertEqual(current.connection, .connected)
        XCTAssertEqual(current.reading, .current)
        XCTAssertEqual(current.readingAge, 39)
        XCTAssertEqual(current.emphasis, .healthy)
    }

    func testActualRenderTimeStillExpiresDirectReadingAfterThreeMinutes() {
        let measuredAt = now.addingTimeInterval(-180)
        XCTAssertEqual(timedPresentation(measuredAt: measuredAt, renderedAt: now).reading, .current)
        let expired = timedPresentation(measuredAt: measuredAt, renderedAt: now.addingTimeInterval(0.001))
        XCTAssertEqual(expired.connection, .connected)
        XCTAssertEqual(expired.reading, .stale)
        XCTAssertEqual(expired.readingAge ?? -1, 180.001, accuracy: 0.0001)
        XCTAssertEqual(expired.emphasis, .attention)
    }

    func testTransportClockToleranceDoesNotMarkAFutureReadingHealthy() {
        for offset in [0.001, 10, 20, 20.001] {
            let stamp = now.addingTimeInterval(offset)
            XCTAssertEqual(ComplicationReadingSource.directLibre.isCurrent(measuredAt: stamp, at: now), offset <= 20)
            let future = timedPresentation(measuredAt: stamp, renderedAt: now)
            XCTAssertEqual(future.connection, .connected)
            XCTAssertEqual(future.reading, .stale)
            XCTAssertEqual(future.emphasis, .attention)
            XCTAssertEqual(timedPresentation(measuredAt: stamp, renderedAt: stamp).emphasis, .healthy)
        }
    }

    func testClockRollbackMustNotSubstituteLaterDisplayTickForActualTime() {
        let actualNow = now.addingTimeInterval(-60)
        XCTAssertEqual(timedPresentation(measuredAt: now, renderedAt: now).reading, .current)
        XCTAssertEqual(timedPresentation(measuredAt: now, renderedAt: actualNow).reading, .stale)
    }

    func testFreshReadingAtActualRenderTimeDoesNotHideReconnection() {
        let value = timedPresentation(measuredAt: now.addingTimeInterval(-39), renderedAt: now, stage: .reconnecting)
        XCTAssertEqual(value.connection, .reconnecting)
        XCTAssertEqual(value.reading, .current)
        XCTAssertEqual(value.readingAge, 39)
        XCTAssertEqual(value.emphasis, .attention)
    }

    func testNormalMinuteOldReadingRemainsConnectedAndHealthy() {
        let value = presentation(age: 61)
        XCTAssertEqual(value.connection, .connected)
        XCTAssertEqual(value.reading, .current)
        XCTAssertEqual(value.readingAge, 61)
        XCTAssertEqual(value.emphasis, .healthy)
    }

    func testStaleMeasurementDoesNotInventBluetoothReconnection() {
        let value = presentation(age: 8 * 60, isCurrent: false)
        XCTAssertEqual(value.connection, .connected)
        XCTAssertEqual(value.reading, .stale)
        XCTAssertEqual(value.readingAge, 8 * 60)
        XCTAssertEqual(value.emphasis, .attention)
    }

    func testPendingReconnectionIsVisibleEvenWhenLastReadingIsStillCurrent() {
        let value = presentation(stage: .reconnecting, age: 30)
        XCTAssertEqual(value.connection, .reconnecting)
        XCTAssertEqual(value.reading, .current)
        XCTAssertEqual(value.emphasis, .attention)
    }

    func testSevenMinuteReconnectionKeepsLastMeasurementAge() {
        let first = presentation(stage: .reconnecting, age: 60)
        let later = LibreWatchConnectionPresentation(ownership: .watch, stage: .reconnecting,
            directReadingAt: now.addingTimeInterval(-60), directReadingIsCurrent: false,
            at: now.addingTimeInterval(7 * 60))
        XCTAssertEqual(first.connection, later.connection)
        XCTAssertEqual(later.readingAge, 8 * 60)
        XCTAssertEqual(later.reading, .stale)
        XCTAssertEqual(later.emphasis, .attention)
    }

    func testConnectedWithoutFinalReadingIsWaitingAndNeverHealthy() {
        // A phone reading or uncalibrated native frame is not a final direct Watch reading.
        let value = presentation(age: nil)
        XCTAssertEqual(value.connection, .connected)
        XCTAssertEqual(value.reading, .waiting)
        XCTAssertNil(value.readingAge)
        XCTAssertEqual(value.emphasis, .attention)
    }

    func testFreshReadingCannotHideFailedOrReturningConnection() {
        XCTAssertEqual(presentation(stage: .failed).connection, .failed)
        XCTAssertEqual(presentation(stage: .failed).emphasis, .failure)
        XCTAssertEqual(presentation(stage: .returningToPhone).connection, .returningToPhone)
        XCTAssertEqual(presentation(stage: .returningToPhone).emphasis, .attention)
    }

    func testPhoneOwnershipDiscardsRetainedCollectorAndDirectReadingState() {
        for stage in [LibreWatchDirectStage.receiving, .reconnecting, .failed] {
            let value = presentation(ownership: .iphone, stage: stage, age: 8 * 60, isCurrent: false)
            XCTAssertEqual(value.connection, .phone)
            XCTAssertEqual(value.reading, .notDirect)
            XCTAssertNil(value.readingAge)
            XCTAssertEqual(value.emphasis, .neutral)
        }
    }

    func testOwnershipTransitionsOverrideCollectorState() {
        for (ownership, expected) in [
            (LibreWatchOwnership.releasingToWatch, LibreWatchConnectionPresentation.Connection.takingOver),
            (.releasingToPhone, .returningToPhone), (.recovery, .failed)
        ] {
            let value = presentation(ownership: ownership)
            XCTAssertEqual(value.connection, expected)
            XCTAssertEqual(value.reading, .notDirect)
            XCTAssertNil(value.readingAge)
        }
    }

    func testUnconfiguredSessionDoesNotClaimPhoneHasSensor() {
        let value = presentation(ownership: .iphone, stage: .unavailable, age: nil)
        XCTAssertEqual(value.connection, .unavailable)
        XCTAssertEqual(value.reading, .notDirect)
        XCTAssertNil(value.readingAge)
    }

    func testNewTakeoverDistinguishesFirstConnectionFromRecovery() {
        XCTAssertEqual(presentation(stage: .scanning, age: nil).connection, .searching)
        XCTAssertEqual(presentation(stage: .connecting, age: nil).connection, .connecting)
        XCTAssertEqual(presentation(stage: .scanning, age: 120).connection, .reconnecting)
        XCTAssertEqual(presentation(stage: .connecting, age: 120).connection, .reconnecting)
        XCTAssertEqual(presentation(stage: .unavailable, age: nil).connection, .unavailable)
    }
}
