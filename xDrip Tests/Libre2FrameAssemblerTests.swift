//
//  Libre2FrameAssemblerTests.swift
//  xdripTests
//
//  Created by Paul Plant on 31/8/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import XCTest
@testable import xdrip

final class LibreNFCScanReadTests: XCTestCase {
    private final class Receiver: LibreNFCDelegate {
        var events = [String]()
        var frame: Data?
        func received(sensorUID: Data, patchInfo: Data) { events.append("identity") }
        func received(fram: Data) { frame = fram; events.append("data") }
        func streamingEnabled(successful: Bool) { events.append(successful ? "ready" : "failed") }
        func nfcScanResult(_ result: LibreNFCScanResult) {}
        func startBLEScanning() {}
        func nfcScanExpectedDevice(serialNumber: String, macAddress: String) {}
    }

    private let uid = Data(repeating: 1, count: 8)
    private let patch = Data(repeating: 2, count: 6)
    private let blocks = (0..<43).map { Data(repeating: UInt8($0), count: 8) }

    func testMissingOrMalformedLastBlockNeverReplacesTheSensor() throws {
        var scan = LibreNFCScanRead()
        let receiver = Receiver()
        for start in stride(from: 0, to: 42, by: 3) {
            let range = try XCTUnwrap(scan.nextRange)
            XCTAssertEqual(range, NSRange(location: start, length: 3))
            XCTAssertTrue(scan.append(Array(blocks[start..<(start + 3)]), for: range))
        }
        let last = try XCTUnwrap(scan.nextRange)
        XCTAssertEqual(last, NSRange(location: 42, length: 1))
        for batch in [[], [Data(repeating: 0, count: 7)], [blocks[42], blocks[42]]] {
            XCTAssertFalse(scan.append(batch, for: last))
            XCTAssertFalse(scan.publish(sensorUID: uid, patchInfo: patch, streamingEnabled: true, to: receiver))
        }
        XCTAssertTrue(receiver.events.isEmpty)
    }

    func testCompleteReadWaitsForStreamingAndKeepsSameSensorRescanOrder() throws {
        let receiver = Receiver()
        for _ in 0..<2 {
            var scan = LibreNFCScanRead()
            while let range = scan.nextRange {
                let batch = Array(blocks[range.location..<NSMaxRange(range)])
                guard scan.append(batch, for: range) else { return XCTFail("Unexpected request") }
            }
            XCTAssertFalse(scan.publish(sensorUID: uid, patchInfo: patch, streamingEnabled: false, to: receiver))
            XCTAssertTrue(receiver.events.isEmpty)
            XCTAssertTrue(scan.publish(sensorUID: uid, patchInfo: patch, streamingEnabled: true, to: receiver))
            XCTAssertEqual(receiver.events, ["identity", "data", "ready"])
            XCTAssertEqual(receiver.frame, Data(blocks.joined()))
            receiver.events.removeAll()
        }
    }
}

final class Libre2FrameAssemblerTests: XCTestCase {
    func testStandardFrameHasOneFixedDeadlineForBothCollectors() throws {
        let start = ContinuousClock.now
        let date = Date(timeIntervalSinceReferenceDate: 0)
        let bytes = Data(repeating: 3, count: 46)
        for x in stride(from: 0, through: 8000, by: 100) {
            for y in stride(from: 0, through: 8000, by: 100) {
                var phone = Libre2FrameAssembler()
                var watch = Libre2WatchDirectFrameAssembler()
                var phoneFrame: Data?
                var watchFrame: Data?
                for (offset, count) in [(0, 20), (x, 18), (x + y, 8)] {
                    let arrival = start.advanced(by: .milliseconds(offset))
                    let part = Data(repeating: 3, count: count)
                    if case let .complete(frame, _) = phone.append(part, arrival: arrival).frameResult {
                        phoneFrame = frame
                    }
                    watchFrame = try watch.append(fragment: part, at: date, arrival: arrival)
                }
                let expected = x + y <= 8000 ? bytes : nil
                guard phoneFrame == expected && watchFrame == expected else {
                    return XCTFail("Unexpected assembly at \(x) + \(y) ms")
                }
            }
        }
    }

    func testOnlyExactNotificationBoundariesCanExtendAssembly() {
        let start = ContinuousClock.now
        for onWatch in [false, true] {
            for parts in [[(0, 10), (100, 10), (3200, 18), (6300, 8)],
                          [(0, 20), (3100, 20), (6200, 6)],
                          [(0, 20), (3100, 18), (3200, 4), (3300, 4)],
                          [(0, 20), (3100, 18), (8001, 8)],
                          [(0, 20), (100, 0), (200, 18), (300, 8)]] {
                var collector = Libre2FrameAssembler(timeoutBetweenFragments: onWatch)
                for (offset, length) in parts {
                    let part = Data(repeating: 1, count: length)
                    let result = collector.append(part, arrival: start.advanced(by: .milliseconds(offset)))
                    XCTAssertEqual(result.frameResult, .incomplete)
                }
                let full = Data(repeating: 2, count: 46)
                let independent = collector.append(full, arrival: start.advanced(by: .seconds(9)))
                XCTAssertEqual(independent.frameResult, .complete(frame: full, assemblyDuration: 0))
            }
        }
    }

    func testRejectedCandidateCanRecoverOnlyItsTrailingStartOnce() {
        var collector = Libre2FrameAssembler()
        let start = ContinuousClock.now
        let next = Data(repeating: 2, count: 46)
        for length in [18, 8] {
            _ = collector.append(Data(repeating: 1, count: length), arrival: start)
        }
        let mixed = collector.append(next.prefix(20), arrival: start)
        guard case .complete = mixed.frameResult else { return XCTFail("Expected candidate for validation") }
        XCTAssertTrue(collector.recoverRejectedFramePrefix())
        XCTAssertFalse(collector.recoverRejectedFramePrefix())
        _ = collector.append(next.prefix(18), arrival: start.advanced(by: .seconds(4)))
        let final = collector.append(next.prefix(8), arrival: start.advanced(by: .seconds(7)))
        XCTAssertEqual(final.frameResult, .complete(frame: next, assemblyDuration: 7))
        XCTAssertNil(collector.pendingDeadline)
        XCTAssertFalse(collector.recoverRejectedFramePrefix())
    }

    func testNewStartAndExplicitResetCannotRecycleAnOlderPrefix() {
        var collector = Libre2FrameAssembler()
        let start = ContinuousClock.now
        let new = Data(repeating: 2, count: 46)
        _ = collector.append(Data(repeating: 1, count: 20), arrival: start)
        _ = collector.append(new.prefix(20), arrival: start.advanced(by: .seconds(1)))
        _ = collector.append(new.prefix(18), arrival: start.advanced(by: .seconds(2)))
        let result = collector.append(new.prefix(8), arrival: start.advanced(by: .seconds(3)))
        XCTAssertEqual(result.frameResult, .complete(frame: new, assemblyDuration: 2))
        _ = collector.append(new.prefix(20), arrival: start)
        collector.reset()
        XCTAssertNil(collector.pendingDeadline)
        _ = collector.append(new.prefix(18), arrival: start)
        XCTAssertEqual(collector.append(new.prefix(8), arrival: start).frameResult, .incomplete)
    }

    func testStartupWaitsOnlyForRemainderOfPendingDeadline() {
        var collector = Libre2FrameAssembler()
        let start = ContinuousClock.now
        let check = start.advanced(by: .seconds(4))
        XCTAssertNil(Libre2StreamStartup.retryDelay(deadline: collector.pendingDeadline, now: check))
        _ = collector.append(Data(repeating: 1, count: 20), arrival: start)
        let deadline = collector.pendingDeadline
        _ = collector.append(Data(repeating: 1, count: 18), arrival: check)
        XCTAssertEqual(deadline, collector.pendingDeadline)
        XCTAssertEqual(Libre2StreamStartup.retryDelay(deadline: deadline, now: check), 4)
        XCTAssertNil(Libre2StreamStartup.retryDelay(deadline: deadline, now: start.advanced(by: .seconds(8))))
    }

    func testRadioResetAllowsFinalFrameOnlyForSameReceiverAndSensor() throws {
        let session = Libre2DeliverySession()
        let current = try XCTUnwrap(session.phoneGeneration)
        let uid = Data(repeating: 1, count: 8)
        var assembler = Libre2FrameAssembler()
        let data = Data(repeating: 1, count: 46)
        guard case .complete = assembler.append(data, arrival: .now).frameResult else {
            return XCTFail("Missing last packet")
        }
        _ = assembler.append(data.prefix(20), arrival: .now)
        assembler.reset()
        XCTAssertNil(assembler.pendingDeadline)
        XCTAssertTrue(session.accepts(current, sensorUID: uid, currentUID: uid))
        XCTAssertFalse(session.accepts(current, sensorUID: uid, currentUID: nil))
        XCTAssertFalse(session.accepts(current, sensorUID: uid, currentUID: Data(repeating: 2, count: 8)))
        session.watchID = UUID()
        session.watchID = nil
        XCTAssertFalse(session.accepts(current, sensorUID: uid, currentUID: uid))
    }

    func testHandoffAndTeardownInvalidatePreviouslyQueuedPhoneFrames() throws {
        let session = Libre2DeliverySession()
        let initial = try XCTUnwrap(session.phoneGeneration)
        session.watchID = nil
        XCTAssertEqual(session.phoneGeneration, initial)
        session.watchID = UUID()
        XCTAssertNil(session.phoneGeneration)
        session.watchID = nil
        let reclaimed = try XCTUnwrap(session.phoneGeneration)
        XCTAssertNotEqual(initial, reclaimed)
        session.invalidate()
        XCTAssertNotEqual(reclaimed, session.phoneGeneration)
    }

    func testConsecutiveFramesCompleteWithoutWaitingForTimeout() {
        var assembler = Libre2FrameAssembler(expectedByteCount: 6)
        let start = ContinuousClock.now

        XCTAssertEqual(assembler.append(Data([0, 1]), arrival: start).frameResult, .incomplete)
        XCTAssertEqual(assembler.append(Data([2, 3]), arrival: start).frameResult, .incomplete)
        XCTAssertEqual(
            assembler.append(Data([4, 5]), arrival: start).frameResult,
            .complete(frame: Data([0, 1, 2, 3, 4, 5]), assemblyDuration: 0)
        )

        XCTAssertEqual(assembler.append(Data([6, 7, 8]), arrival: start).frameResult, .incomplete)
        XCTAssertEqual(
            assembler.append(Data([9, 10, 11]), arrival: start).frameResult,
            .complete(frame: Data([6, 7, 8, 9, 10, 11]), assemblyDuration: 0)
        )
    }

    func testPartialFrameIsDiscardedAfterAssemblyTimeout() {
        var assembler = Libre2FrameAssembler(expectedByteCount: 6, assemblyTimeout: .seconds(3))
        let start = ContinuousClock.now

        XCTAssertEqual(assembler.append(Data([0, 1, 2]), arrival: start).frameResult, .incomplete)

        let resultAfterTimeout = assembler.append(
            Data([3, 4, 5]),
            arrival: start.advanced(by: .seconds(4))
        )

        XCTAssertEqual(resultAfterTimeout.frameResult, .incomplete)
        XCTAssertEqual(
            resultAfterTimeout.timedOutPartialFrame,
            Libre2FrameAssembler.TimedOutPartialFrame(discardedByteCount: 3, assemblyDuration: 4)
        )

        // The fragment that exposed the timeout must remain as the start of the next frame.
        XCTAssertEqual(
            assembler.append(Data([6, 7, 8]), arrival: start.advanced(by: .seconds(5))).frameResult,
            .complete(frame: Data([3, 4, 5, 6, 7, 8]), assemblyDuration: 1)
        )
    }

    func testOversizedFrameIsDiscardedAndNextFrameCanComplete() {
        var assembler = Libre2FrameAssembler(expectedByteCount: 6)
        let start = ContinuousClock.now

        XCTAssertEqual(
            assembler.append(Data([0, 1, 2, 3, 4, 5, 6]), arrival: start).frameResult,
            .oversized(receivedByteCount: 7)
        )
        XCTAssertEqual(
            assembler.append(Data([7, 8, 9, 10, 11, 12]), arrival: start).frameResult,
            .complete(frame: Data([7, 8, 9, 10, 11, 12]), assemblyDuration: 0)
        )
    }
}

/// Synthetic identities only. No radio, UI queue, sensor clock or medical data required.
final class Libre2StreamStartupTests: XCTestCase {
    private let uid = Data(repeating: 1, count: 8)
    private let patch = Data([0x7F, 0x0E, 0x31, 1, 0, 0])

    private func expire(_ attempt: Libre2StreamStartup.Attempt, on state: inout Libre2StreamStartup,
                        owner: LibreWatchOwnership = .iphone, active: Bool = true, suppressed: Bool = false) -> Bool {
        state.takeRetry(attempt, sensorUID: uid, patch: patch, counter: 1,
                        owner: owner, phoneActive: active, suppressed: suppressed)
    }

    func testOnlySupportedPlusSensorsCanArm() {
        var state = Libre2StreamStartup()
        XCTAssertEqual(Libre2StreamStartup.timeout, .seconds(120))
        XCTAssertTrue(Libre2StreamStartup.supports(patch))
        XCTAssertTrue(Libre2StreamStartup.supports(Data([0xC6, 0, 0, 0, 0, 0])))
        for other in [Data(), Data([0x7F]), Data([0x7F, 0x0E, 0x30, 1, 0, 0]), Data([0x9D, 0, 0, 0, 0, 0])] {
            XCTAssertNil(state.begin(sensorUID: uid, patch: other, counter: 1))
        }
        XCTAssertNil(state.begin(sensorUID: uid, patch: patch, counter: .max))
    }

    func testSilentReconnectCanRetryOnlyOnceUntilVerifiedFrame() throws {
        var state = Libre2StreamStartup()
        let attempt = try XCTUnwrap(state.begin(sensorUID: uid, patch: patch, counter: 1))
        XCTAssertTrue(expire(attempt, on: &state))
        XCTAssertFalse(expire(attempt, on: &state))
        state.invalidate()
        XCTAssertNil(state.begin(sensorUID: uid, patch: patch, counter: 2))
        state.receivedFrame(sensorUID: Data([9]))
        XCTAssertNil(state.begin(sensorUID: uid, patch: patch, counter: 3))
        state.receivedFrame(sensorUID: uid)
        XCTAssertNotNil(state.begin(sensorUID: uid, patch: patch, counter: 4))
    }

    func testFrameBeforeMainQueueProcessingDefeatsLateCheck() throws {
        var state = Libre2StreamStartup()
        let attempt = try XCTUnwrap(state.begin(sensorUID: uid, patch: patch, counter: 1))
        state.receivedFrame(sensorUID: uid)
        XCTAssertFalse(expire(attempt, on: &state))
        XCTAssertNil(state.pending)
    }

    func testLateCallbacksCannotCancelNewAttemptEvenWithSameMetadata() throws {
        var state = Libre2StreamStartup()
        let old = try XCTUnwrap(state.begin(sensorUID: uid, patch: patch, counter: 1))
        state.invalidate()
        let current = try XCTUnwrap(state.begin(sensorUID: uid, patch: patch, counter: 1))
        XCTAssertFalse(expire(old, on: &state))
        XCTAssertEqual(state.pending, current)
        state.invalidate()
        XCTAssertFalse(expire(current, on: &state))
    }

    func testFrameFromPreviousSensorDoesNotClearActiveCheck() throws {
        var state = Libre2StreamStartup()
        let previous = Data(repeating: 3, count: 8)
        let old = try XCTUnwrap(state.begin(sensorUID: previous, patch: patch, counter: 1))
        let current = try XCTUnwrap(state.begin(sensorUID: uid, patch: patch, counter: 1))
        state.receivedFrame(sensorUID: previous)
        XCTAssertFalse(expire(old, on: &state))
        XCTAssertTrue(expire(current, on: &state))
    }

    func testNoRetryDuringWatchTransferOrUncertainOwnership() throws {
        for owner in [LibreWatchOwnership.releasingToWatch, .watch, .releasingToPhone, .recovery] {
            var state = Libre2StreamStartup()
            let attempt = try XCTUnwrap(state.begin(sensorUID: uid, patch: patch, counter: 1))
            XCTAssertFalse(expire(attempt, on: &state, owner: owner))
            XCTAssertFalse(expire(attempt, on: &state))
        }
    }

    func testNoRetryAfterRemovalOrPassiveModeOrCounterChange() throws {
        var state = Libre2StreamStartup()
        let removed = try XCTUnwrap(state.begin(sensorUID: uid, patch: patch, counter: 1))
        XCTAssertFalse(expire(removed, on: &state, active: false))
        let passive = try XCTUnwrap(state.begin(sensorUID: uid, patch: patch, counter: 1))
        XCTAssertFalse(expire(passive, on: &state, suppressed: true))
        for (sensor, info, count) in [(nil, patch, 1), (uid, nil, 1), (uid, patch, 2), (Data([9]), patch, 1)]
            as [(Data?, Data?, UInt16)] {
            let attempt = try XCTUnwrap(state.begin(sensorUID: uid, patch: patch, counter: 1))
            XCTAssertFalse(state.takeRetry(attempt, sensorUID: sensor, patch: info, counter: count,
                                           owner: .iphone, phoneActive: true, suppressed: false))
        }
    }
}
