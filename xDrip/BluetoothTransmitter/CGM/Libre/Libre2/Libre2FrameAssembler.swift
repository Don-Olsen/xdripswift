//
//  Libre2FrameAssembler.swift
//  xdrip
//
//  Created by Paul Plant on 31/8/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import Foundation

/// Reassembles the three CoreBluetooth notifications that normally make up one Libre 2 frame.
///
/// A completed buffer is cleared immediately. This allows a following frame to start without
/// waiting for the normal three-second inter-frame gap.
struct Libre2FrameAssembler: Equatable {
    enum Result: Equatable {
        case incomplete
        case complete(frame: Data, assemblyDuration: TimeInterval)
        case oversized(receivedByteCount: Int)
    }

    struct TimedOutPartialFrame: Equatable {
        let discardedByteCount: Int
        let assemblyDuration: TimeInterval
    }

    /// Reports frame assembly and any timeout that occurred while accepting the new fragment.
    /// Keeping both results means the fragment that reveals a timeout can immediately become the
    /// first fragment of the next frame instead of being thrown away for diagnostic convenience.
    struct AppendResult: Equatable {
        let frameResult: Result
        let timedOutPartialFrame: TimedOutPartialFrame?
    }

    private let expectedByteCount: Int
    private let assemblyTimeout: Duration
    private let timeoutBetweenFragments: Bool
    private(set) var buffer = Data()
    private var firstFragmentArrival: ContinuousClock.Instant?
    private var lastArrival: ContinuousClock.Instant?
    private var extended = false

    // A plausible start may overlap the end of a damaged, fast frame. Keep at most
    // two fragments, and only reuse that prefix after an explicit validation failure.
    private struct Prefix: Equatable {
        static let maximumDuration: Duration = .seconds(8)
        let start: ContinuousClock.Instant
        var bytes: Data
        var deadline: ContinuousClock.Instant { start.advanced(by: Self.maximumDuration) }
    }
    private var prefix: Prefix?
    private var rejectedFallback: Prefix?
    var pendingDeadline: ContinuousClock.Instant? { prefix?.deadline }

    init(expectedByteCount: Int = 46, assemblyTimeout: Duration = .seconds(3),
         timeoutBetweenFragments: Bool = false) {
        self.expectedByteCount = expectedByteCount
        self.assemblyTimeout = assemblyTimeout
        self.timeoutBetweenFragments = timeoutBetweenFragments
    }

    mutating func append(_ fragment: Data, arrival: ContinuousClock.Instant) -> AppendResult {
        rejectedFallback = nil
        if let lastArrival, arrival < lastArrival { reset() }
        guard !fragment.isEmpty else {
            reset()
            return AppendResult(frameResult: .incomplete, timedOutPartialFrame: nil)
        }

        // Fast formats retain their original timing. Only three whole notifications
        // of 20, 18 and 8 bytes can use the extended window from the FIRST byte.
        let followsPrefix = prefix.map {
            arrival <= $0.deadline &&
                (($0.bytes.count == 20 && fragment.count == 18) ||
                 ($0.bytes.count == 38 && fragment.count == 8))
        } ?? false
        var timedOut: TimedOutPartialFrame?
        if let first = firstFragmentArrival {
            let since = timeoutBetweenFragments ? (lastArrival ?? first) : first
            let elapsed = first.duration(to: arrival)
            let expired = extended || since.duration(to: arrival) > assemblyTimeout || elapsed > Prefix.maximumDuration
            let wouldOverflow = buffer.count + fragment.count > expectedByteCount
            if followsPrefix, let prefix, expired || wouldOverflow {
                extended = expired
                buffer = prefix.bytes
                firstFragmentArrival = prefix.start
            } else if expired {
                timedOut = TimedOutPartialFrame(discardedByteCount: buffer.count, assemblyDuration: elapsed.timeInterval)
                reset()
            }
        }

        // A complete single notification is independent. A new 20-byte start
        // that would overflow an incomplete packet can still begin the next one.
        if expectedByteCount == 46 && (fragment.count == 46 ||
            (fragment.count == 20 && buffer.count + fragment.count > expectedByteCount)) {
            reset()
        }
        if expectedByteCount == 46 && fragment.count == 20 {
            prefix = Prefix(start: arrival, bytes: fragment)
        } else if followsPrefix && fragment.count == 18 {
            prefix?.bytes.append(fragment)
        } else {
            prefix = nil
        }

        if firstFragmentArrival == nil { firstFragmentArrival = arrival }
        lastArrival = arrival
        buffer.append(fragment)
        guard buffer.count >= expectedByteCount else {
            return AppendResult(frameResult: .incomplete, timedOutPartialFrame: timedOut)
        }
        guard buffer.count == expectedByteCount else {
            let count = buffer.count
            reset()
            return AppendResult(frameResult: .oversized(receivedByteCount: count), timedOutPartialFrame: timedOut)
        }

        let frame = buffer
        let elapsed = firstFragmentArrival?.duration(to: arrival).timeInterval ?? 0
        let tail = prefix
        reset()
        rejectedFallback = tail
        return AppendResult(frameResult: .complete(frame: frame, assemblyDuration: elapsed),
                            timedOutPartialFrame: timedOut)
    }

    /// Synchronous, only following rejection of the just-returned candidate.
    @discardableResult
    mutating func recoverRejectedFramePrefix() -> Bool {
        guard let tail = rejectedFallback else { return false }
        rejectedFallback = nil
        prefix = tail
        buffer = tail.bytes
        firstFragmentArrival = tail.start
        lastArrival = tail.start
        return true
    }

    mutating func reset() {
        buffer.removeAll(keepingCapacity: true)
        firstFragmentArrival = nil
        lastArrival = nil
        extended = false
        prefix = nil
        rejectedFallback = nil
    }
}

private extension Duration {
    var timeInterval: TimeInterval {
        let components = self.components
        return TimeInterval(components.seconds) + TimeInterval(components.attoseconds) / 1_000_000_000_000_000_000
    }
}
