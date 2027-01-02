import Combine
import CoreBluetooth
import Foundation
import HealthKit
import WatchKit

/// Maintains the direct Libre connection while Watch owns the sensor.
/// Ownership is explicit and persistent; leaving the view does not stop reception.
final class LibreWatchDirectCollector: NSObject, ObservableObject {
    private static let processID = UUID()
    private static weak var recoveryCollector: LibreWatchDirectCollector?
    private static let workoutRecoveryStore = HKHealthStore()
    private static var pendingWorkoutRecovery: (session: HKWorkoutSession?, error: Error?)?

    static func requestActiveWorkoutRecovery() {
        // Apple requires this request from handleActiveWorkoutRecovery. Keep the
        // result until the collector has restored ownership and sensor identity.
        workoutRecoveryStore.recoverActiveWorkoutSession { session, error in
            DispatchQueue.main.async {
                pendingWorkoutRecovery = (session, error)
                recoveryCollector?.recoverActiveWorkoutIfRequested()
            }
        }
    }

    @Published private(set) var state = LibreWatchDirectState()
    @Published private(set) var bluetoothStateText = "UNKNOWN"

    private weak var watchState: WatchStateModel?
    private var preparedSession: LibreWatchDirectSession?
    private var centralManager: CBCentralManager?
    private var centralInstanceID: UUID?
    private var sensorPeripheral: CBPeripheral?
    private var currentConnectionAcceptedAt: Date?
    private var connectionInstance = LibreWatchConnectionInstanceTracker()
    // A timed-out cancellation is retired from our generation, but retained until Core
    // Bluetooth confirms disconnection. No subsequent connect or phone handoff may race it.
    private var retiredPeripheral: CBPeripheral?
    private let discoveryHandoff = LibreWatchDiscoveryHandoff<CBPeripheral>()
    private let knownPeripheralRecovery = LibreWatchKnownPeripheralRecovery<CBPeripheral>()
    private var matchedPeripheralName: String?
    private var writeCharacteristic: CBCharacteristic?
    private var receiveCharacteristic: CBCharacteristic?
    private var frameAssembler = Libre2WatchDirectFrameAssembler()
    private var frameGapTracker = LibreWatchFrameGapTracker()
    private var frameLiveness = LibreWatchFrameLiveness()
    private var scanIsPending = false
    private var deliberatelyDisconnecting = false
    private var returnAfterDisconnect: (() -> Void)?
    private var pendingReturnDiagnosticAttempt: LibreWatchReturnAttempt?
    private var connectionTiming = LibreWatchConnectionTiming()
    private var setupService: CBService?
    private var setupGeneration: UUID?
    private var restoredPeripheral: CBPeripheral?
    private var restorationState: LibreWatchRestorationState?
    private var healthTimer: Timer?
    private var watchStateObservers = Set<AnyCancellable>()
    private var reconnectFallbackWorkItem: DispatchWorkItem?
    private var systemAutoReconnectIsActive = false
    private var applicationState: LibreWatchApplicationState = .background
    private let healthStore = HKHealthStore()
    private var workoutSession: HKWorkoutSession?
    private var workoutIdentity: (sessionID: UUID, sensorUID: Data)?
    private var workoutStoppingReason: String?
    private var workoutNonRunningSinceUptime: TimeInterval?
    private var workoutStartFailed = false
    private var competingWorkoutStarted = false
    private var workoutRestartPending = false
    private var extendedInvalidationForWorkoutRestartPending = false
    private var runtimeKind: LibreWatchRuntimePolicy.RuntimeKind = .none
    private var extendedRuntimeSession: WKExtendedRuntimeSession?
    private var extendedRuntimeStartedAt: Date?
    private var userInitiatedRuntimeStart = false
    private var lastBatteryLogAt: Date?
    private var healthTickWindowStartedAt: Date?
    private var healthTicksInWindow = 0
    private var disconnectGate = LibreWatchDisconnectGate()
    private var serviceDiscoveryFence = LibreWatchServiceDiscoveryFence()
    private var scanAfterReconnectCancellation = false
    private var recoveryAttemptState = LibreWatchSessionStore.loadRecoveryAttempt()
    private var callbackDiagnosticBuffer = LibreWatchCallbackDiagnosticBuffer()
    private var callbackTiming = LibreWatchCallbackTimingTracker()
    private var pendingRecoveryDiagnostic: (trigger: String, startedAt: Date)?
    private var currentReconcileSource: LibreWatchRecoveryReconcileSource = .initialPreparation
    private var lastFrameProgressDiagnosticAt: Date?
    private let rssiMonitor = LibreWatchRSSIMonitor<CBPeripheral>()
    private var rssiReadIsScheduled = false
    private let rssiClockEpoch: ContinuousClock.Instant = .now
    // Unlike systemUptime, this clock includes Watch sleep. A delayed reply must remain
    // stale after suspension even when the recovery execution-budget clock did not advance.
    private var rssiMonotonicNow: TimeInterval {
        let duration = rssiClockEpoch.duration(to: .now)
        return Double(duration.components.seconds) +
            Double(duration.components.attoseconds) / 1_000_000_000_000_000_000
    }

    private var applicationIsActive: Bool { applicationState.applicationIsActive }
    private var monotonicNow: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var runtimeIsRunning: Bool {
        LibreWatchRuntimePolicy.executionIsAvailable(kind: runtimeKind)
    }

    private func observedState(of peripheral: CBPeripheral) -> LibreWatchObservedPeripheralState {
        switch peripheral.state {
        case .disconnected: return .disconnected
        case .connecting: return .connecting
        case .connected: return .connected
        case .disconnecting: return .disconnecting
        @unknown default: return .unknown
        }
    }

    private var connectionOptions: [String: Any] {
        [CBConnectPeripheralOptionEnableAutoReconnect: true]
    }

    private var timedRecoveryIsAllowed: Bool {
        watchState?.offlineTakeoverInitialAttemptFailed != true && LibreWatchLifecyclePolicy.recoveryIsAllowed(
            applicationState: applicationState,
            extendedRuntimeIsRunning: runtimeIsRunning,
            ownership: watchState?.libreWatchOwnership ?? .iphone
        )
    }

    private var eventDrivenRecoveryIsAllowed: Bool {
        watchState?.offlineTakeoverInitialAttemptFailed != true && LibreWatchLifecyclePolicy.eventDrivenRecoveryIsAllowed(
            ownership: watchState?.libreWatchOwnership ?? .iphone
        )
    }

    func prepare(with watchState: WatchStateModel) {
        Self.recoveryCollector = self
        if self.watchState !== watchState {
            self.watchState = watchState
            watchStateObservers.removeAll()

            watchState.$libreWatchDirectSession
                .dropFirst()
                .sink { [weak self] session in self?.updateSession(session) }
                .store(in: &watchStateObservers)

            LibreWatchLifecyclePolicy.observeCommittedOwnership(
                watchState.$libreWatchOwnership,
                current: { [weak watchState] in watchState?.libreWatchOwnership },
                receive: { [weak self] ownership in self?.ownershipDidChange(ownership) }
            )
                .store(in: &watchStateObservers)
        }

        updateSession(watchState.libreWatchDirectSession)
        startHealthMonitoring()
        recoverActiveWorkoutIfRequested()

        if centralManager == nil {
            centralInstanceID = UUID()
            centralManager = CBCentralManager(
                delegate: self,
                queue: .main,
                options: [
                    CBCentralManagerOptionRestoreIdentifierKey: "com.xdrip.watch.libre-direct-central",
                    CBCentralManagerOptionShowPowerAlertKey: true
                ]
            )
            reportBluetoothAction("centralCreated", reason: "collectorPreparation")
        }

        if watchState.libreWatchOwnership == .watch {
            resumeDirectReceptionIfOwned()
        } else if watchState.libreWatchOwnership == .releasingToPhone {
            state.beginReturn(awaitingConfirmation: watchState.hasPendingLibrePhoneReturn)
        }
    }

    func updateSession(_ session: LibreWatchDirectSession?) {
        let previousSensorUID = preparedSession?.sensorUID
        let previousSessionID = preparedSession?.id
        var resolvedSession = session

        // A phone context may arrive with an older unlock counter than the Watch has already used.
        // Preserve the highest counter for the same sensor so a context refresh cannot roll it back.
        if var incoming = session,
           let current = preparedSession,
           current.representsSameSensor(as: incoming),
           current.unlockCount > incoming.unlockCount {
            incoming.unlockCount = current.unlockCount
            resolvedSession = incoming
        }

        preparedSession = resolvedSession
        if previousSessionID != resolvedSession?.id || previousSensorUID != resolvedSession?.sensorUID {
            frameAssembler.reset()
            frameLiveness = LibreWatchFrameLiveness()
            frameGapTracker.reset()
            discoveryHandoff.invalidate()
            knownPeripheralRecovery.invalidate()
            cancelReconnectFallback()
            connectionTiming.invalidate()
            invalidateRestoration()
        }
        if let context = recoveryAttemptState.context {
            let contextMatches = resolvedSession.map {
                watchState?.libreWatchOwnership == .watch &&
                    context.sessionID == $0.id &&
                    context.sensorIdentity == $0.redactedIdentity()
            } ?? false
            if !contextMatches {
                invalidateRecoveryAttempt()
            }
        }
        let sensorChanged: Bool
        if let previousSensorUID, let nextSensorUID = resolvedSession?.sensorUID {
            sensorChanged = previousSensorUID != nextSensorUID
        } else {
            sensorChanged = false
        }

        let sessionChanged = previousSessionID != nil && previousSessionID != resolvedSession?.id
        let watchSessionEnded = resolvedSession == nil || sessionChanged
        if LibreWatchRuntimePolicy.shouldStop(
            ownership: watchState?.libreWatchOwnership ?? .iphone,
            sensorChanged: sensorChanged,
            watchSessionEnded: watchSessionEnded
        ) {
            stopRuntime(reason: sensorChanged ? "sensorChanged" :
                (sessionChanged ? "sessionChanged" :
                    (watchSessionEnded ? "sessionEnded" : "ownershipChanged")))
        }

        if sensorChanged, watchState?.libreWatchOwnership == .watch {
            returnLibreToPhone(origin: .sensorChanged)
            return
        }
        state.sessionAvailable(
            resolvedSession,
            preserveRuntimeState: watchState?.libreWatchOwnership == .watch
        )
        if watchState?.libreWatchOwnership == .releasingToPhone {
            state.beginReturn(awaitingConfirmation: watchState?.hasPendingLibrePhoneReturn == true)
        }
    }

    func ownershipDidChange(_ ownership: LibreWatchOwnership) {
        if ownership != .watch {
            frameAssembler.reset()
            frameLiveness = LibreWatchFrameLiveness()
            frameGapTracker.reset()
            discoveryHandoff.invalidate()
            knownPeripheralRecovery.invalidate()
        }
        switch ownership {
        case .watch:
            reconcileRecoveryState(at: Date(), source: .initialPreparation)
        case .iphone:
            stopRuntime(reason: "returnedToPhone")
            deliberatelyDisconnecting = true
            scanAfterReconnectCancellation = false
            systemAutoReconnectIsActive = false
            connectionTiming.invalidate()
            invalidateRestoration()
            invalidateRecoveryAttempt()
            returnAfterDisconnect = nil
            cancelReconnectFallback()
            scanIsPending = false
            centralManager?.stopScan()
            if let peripheral = peripheralToRelease() {
                beginCancellation(of: peripheral)
                return
            }
            finishStoppingForPhoneOwnership()
        case .releasingToWatch:
            break
        case .releasingToPhone, .recovery:
            stopRuntime(reason: "ownershipTransition")
            cancelReconnectFallback()
            connectionTiming.invalidate()
            invalidateRestoration()
            invalidateRecoveryAttempt()
            if ownership == .releasingToPhone {
                state.beginReturn(awaitingConfirmation: watchState?.hasPendingLibrePhoneReturn == true)
            }
        }
    }

    func takeOverLibre() {
        guard let preparedSession, preparedSession.isValid else {
            state.sessionAvailable(nil)
            return
        }
        guard watchState?.libreWatchOwnership == .iphone || watchState?.libreWatchPreparationNeedsRecovery == true else {
            resumeDirectReceptionIfOwned()
            return
        }

        requestWorkoutAuthorizationIfNeeded { [weak self] in
            self?.beginUserInitiatedTakeover()
        }
    }

    private func beginUserInitiatedTakeover() {
        guard (watchState?.libreWatchOwnership == .iphone || watchState?.libreWatchPreparationNeedsRecovery == true),
              preparedSession?.isValid == true else { return }
        state.beginHandoff()
        watchState?.requestLibreWatchOwnership { [weak self] success, error in
            guard let self else { return }
            guard success, self.watchState?.libreWatchOwnership == .watch else {
                self.userInitiatedRuntimeStart = false
                self.state.fail(
                    error == LibreWatchDirectFailure.phoneUnavailable.rawValue ? .phoneUnavailable : .ownershipFailed,
                    error: error
                )
                return
            }
            self.userInitiatedRuntimeStart = true
            self.workoutStartFailed = false
            self.competingWorkoutStarted = false
            self.workoutRestartPending = false
            self.healthTickWindowStartedAt = Date()
            self.healthTicksInWindow = 0
            self.logBattery(reason: "watchTakeover")
            self.reportDiagnostic(.lifecycleChanged, trigger: "healthKitWorkoutAuthorization",
                                  actionReason: self.workoutIsAuthorized ? "granted" : "notGranted")
            self.startPreferredRuntimeIfEligible()
            self.reconcileRecoveryState(at: Date(), source: .initialPreparation)
        }
    }

    func resumeDirectReceptionIfOwned(allowsEventDrivenStart: Bool = false) {
        if watchState?.offlineTakeoverInitialAttemptFailed == true {
            state.fail(.unlockWriteFailed, error: Self.offlineTakeoverFailure)
            return
        }
        guard watchState?.libreWatchOwnership == .watch,
              preparedSession?.isValid == true,
              !systemAutoReconnectIsActive,
              !scanAfterReconnectCancellation,
              (timedRecoveryIsAllowed || allowsEventDrivenStart)
        else { return }

        if centralManager?.isScanning == true { return }
        if let sensorPeripheral, sensorPeripheral.state != .disconnected {
            return
        }

        deliberatelyDisconnecting = false
        scanIsPending = true
        beginScanningIfPossible(allowsEventDrivenStart: allowsEventDrivenStart)
    }

    func returnLibreToPhone(origin: LibreWatchReturnDiagnostic.Origin = .user) {
        guard let watchState else { return }
        guard watchState.returnPreparation == nil,
              !deliberatelyDisconnecting || watchState.libreWatchOwnership == .releasingToPhone else { return }
        if watchState.phoneIsReachable,
           watchState.reconcileOfflineTakeoverBeforeReturn({ [weak self] in self?.returnLibreToPhone(origin: origin) }) {
            return
        }
        if watchState.libreWatchOwnership == .releasingToPhone {
            state.beginReturn(awaitingConfirmation: watchState.hasPendingLibrePhoneReturn)
            if watchState.hasPendingLibrePhoneReturn {
                watchState.retryPendingPhoneReturn(force: true)
            } else {
                guard returnAfterDisconnect == nil else { return }
                // Recover an interrupted pre-upgrade return only through the same native
                // disconnection/retired-peripheral gates, never by assuming Watch ownership.
                let attempt = LibreWatchReturnAttempt(startedAt: Date(),
                    generation: connectionTiming.generation, sessionID: preparedSession?.id, origin: origin)
                beginReturnToPhone(attempt: attempt)
            }
            return
        }
        let attempt = LibreWatchReturnAttempt(startedAt: Date(),
            generation: connectionTiming.generation, sessionID: preparedSession?.id, origin: origin)
        let failure = LibreWatchReturnAttempt.performPreflight(
            ownership: watchState.libreWatchOwnership,
            activated: watchState.libreWatchConnectivityIsActivated,
            reachable: watchState.libreWatchConnectivityIsReachable,
            record: { stage, reason in
                self.reportReturnDiagnostic(attempt, stage: stage, reason: reason)
            },
            disconnect: {
                watchState.preparePhoneReturn(attempt) { [weak self] in
                    guard let self, self.preparedSession?.id == attempt.sessionID else { return }
                    self.beginReturnToPhone(attempt: attempt)
                }
            }
        )
        if failure == .notWatchOwner {
            ownershipDidChange(.iphone)
        } else if failure != nil {
            watchState.reportReturnIssue("Ingen kontakt til iPhone. Åbn xDrip på iPhone og prøv skiftet igen.")
        }
    }

    private func beginReturnToPhone(attempt: LibreWatchReturnAttempt) {
        discoveryHandoff.invalidate()
        pendingReturnDiagnosticAttempt = attempt
        state.beginReturn()
        deliberatelyDisconnecting = true
        scanAfterReconnectCancellation = false
        logBattery(reason: "returnToPhone")
        stopRuntime(reason: "returnToPhone")
        cancelReconnectFallback()
        connectionTiming.invalidate()
        invalidateRestoration()
        scanIsPending = false
        centralManager?.stopScan()
        if let peripheral = peripheralToRelease() {
            returnAfterDisconnect = { [weak self] in self?.completeReturnToPhone(attempt: attempt) }
            beginCancellation(of: peripheral)
        } else {
            completeReturnToPhone(attempt: attempt)
        }
    }

    private func completeReturnToPhone(attempt: LibreWatchReturnAttempt) {
        guard let watchState, preparedSession?.id == attempt.sessionID,
              watchState.libreWatchDirectSession?.id == attempt.sessionID,
              pendingReturnDiagnosticAttempt?.id == attempt.id else { return }
        guard sensorPeripheral == nil || sensorPeripheral?.state == .disconnected else {
            reportReturnDiagnostic(attempt, stage: .awaitingDisconnection, reason: .currentPeripheralConnected)
            return
        }
        guard releaseRetiredPeripheralIfDisconnected() else {
            reportReturnDiagnostic(attempt, stage: .awaitingDisconnection, reason: .retiredPeripheralConnected)
            return
        }
        reportReturnDiagnostic(attempt, stage: .disconnectionConfirmed)
        watchState.releaseLibreWatchOwnership(
            unlockCounter: preparedSession?.unlockCount,
            diagnostic: { [weak self] stage, reason, error in
                self?.reportReturnDiagnostic(attempt, stage: stage, reason: reason, error: error)
            }
        ) { [weak self] success, error in
            guard let self, self.preparedSession?.id == attempt.sessionID,
                  self.pendingReturnDiagnosticAttempt?.id == attempt.id else { return }
            if !success, self.watchState?.libreWatchOwnership == .releasingToPhone {
                // The phone may already own the sensor. Keep native Bluetooth stopped until
                // an authoritative reply/snapshot resolves this same persisted transaction.
                self.deliberatelyDisconnecting = true
                self.state.beginReturn(awaitingConfirmation: true)
                return
            }
            if self.pendingReturnDiagnosticAttempt?.id == attempt.id {
                self.pendingReturnDiagnosticAttempt = nil
            }
            if success {
                self.clearTransientBluetoothState()
                self.state.returnedToPhone(session: self.preparedSession)
                self.deliberatelyDisconnecting = false
            } else {
                self.deliberatelyDisconnecting = false
                self.state.fail(.ownershipFailed, error: error)
                self.resumeDirectReceptionIfOwned()
            }
        }
    }

    private func finishPendingReturnAfterDisconnect() {
        let completion = returnAfterDisconnect
        returnAfterDisconnect = nil
        completion?()
    }

    private func finishStoppingForPhoneOwnership() {
        clearTransientBluetoothState()
        invalidateRecoveryAttempt()
        if watchState?.offlineTakeoverInitialAttemptFailed == true {
            state.fail(.unlockWriteFailed, error: Self.offlineTakeoverFailure)
        } else {
            state.returnedToPhone(session: preparedSession)
        }
        deliberatelyDisconnecting = false
    }

    func nativeGlucoseText(isMgDl: Bool) -> String {
        guard let reading = state.directReading else { return "—" }
        if isMgDl {
            return String(format: "%.0f", reading.nativeGlucoseMGDL)
        }
        return String(format: "%.1f", reading.nativeGlucoseMGDL / ConstantsBloodGlucose.mmollToMgdl)
    }

    private static let workoutSessionIDKey = "libreWatchWorkoutSessionID"
    private static let workoutSensorUIDKey = "libreWatchWorkoutSensorUID"

    private func requestWorkoutAuthorizationIfNeeded(completion: @escaping () -> Void) {
        guard HKHealthStore.isHealthDataAvailable(),
              healthStore.authorizationStatus(for: HKObjectType.workoutType()) == .notDetermined
        else {
            completion()
            return
        }
        healthStore.requestAuthorization(toShare: [HKObjectType.workoutType()], read: []) { [weak self] _, error in
            DispatchQueue.main.async {
                if let error {
                    self?.reportDiagnostic(.lifecycleChanged, trigger: "workoutAuthorizationFailed",
                                           errorDomain: (error as NSError).domain,
                                           errorCode: (error as NSError).code)
                }
                completion()
            }
        }
    }

    private var workoutIsAuthorized: Bool {
        HKHealthStore.isHealthDataAvailable() &&
            healthStore.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized
    }

    private func setRuntimeKind(_ next: LibreWatchRuntimePolicy.RuntimeKind, reason: String) {
        guard runtimeKind != next else { return }
        let previous = runtimeKind
        runtimeKind = next
        reportDiagnostic(.lifecycleChanged, trigger: "runtimeTransition",
                         actionReason: "\(previous.rawValue)>\(next.rawValue):\(reason)")
    }

    private func startPreferredRuntimeIfEligible() {
        guard !workoutRestartPending else { return }
        let action = LibreWatchRuntimePolicy.preferredStart(
            userInitiatedTakeover: userInitiatedRuntimeStart,
            applicationIsActive: applicationIsActive,
            ownership: watchState?.libreWatchOwnership ?? .iphone,
            healthKitAuthorized: workoutIsAuthorized,
            workoutFailed: workoutStartFailed || competingWorkoutStarted,
            hasWorkout: workoutSession != nil,
            hasExtended: extendedRuntimeSession != nil
        )
        switch action {
        case .none: break
        case .workout: startWorkout()
        case .extended: startExtendedRuntimeIfEligible()
        }
    }

    private func startWorkout() {
        guard workoutSession == nil, extendedRuntimeSession == nil,
              applicationIsActive, watchState?.libreWatchOwnership == .watch,
              let preparedSession, preparedSession.isValid else { return }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .other
        configuration.locationType = .indoor
        do {
            let session = try HKWorkoutSession(healthStore: healthStore, configuration: configuration)
            session.delegate = self
            workoutIdentity = (preparedSession.id, preparedSession.sensorUID)
            UserDefaults.standard.set(preparedSession.id.uuidString, forKey: Self.workoutSessionIDKey)
            UserDefaults.standard.set(preparedSession.sensorUID.base64EncodedString(),
                                      forKey: Self.workoutSensorUIDKey)
            workoutSession = session
            workoutStoppingReason = nil
            workoutNonRunningSinceUptime = monotonicNow
            workoutRestartPending = false
            setRuntimeKind(.startingWorkout, reason: "watchTakeover")
            reportDiagnostic(.lifecycleChanged, trigger: "workoutStartRequested")
            session.startActivity(with: Date())
        } catch {
            let nsError = error as NSError
            workoutStartFailed = true
            if nsError.domain == HKErrorDomain &&
                nsError.code == HKError.Code.errorAnotherWorkoutSessionStarted.rawValue {
                competingWorkoutStarted = true
            }
            reportDiagnostic(.lifecycleChanged, trigger: "workoutStartFailed",
                             errorDomain: nsError.domain, errorCode: nsError.code)
            startExtendedRuntimeIfEligible()
        }
    }

    private func clearWorkoutIdentity() {
        workoutIdentity = nil
        UserDefaults.standard.removeObject(forKey: Self.workoutSessionIDKey)
        UserDefaults.standard.removeObject(forKey: Self.workoutSensorUIDKey)
    }

    private func stopWorkout(reason: String) {
        guard let session = workoutSession else { return }
        guard workoutStoppingReason == nil else { return }
        workoutStoppingReason = reason
        reportDiagnostic(.lifecycleChanged, trigger: "workoutEndRequested", actionReason: reason)
        if session.state == .ended {
            finishWorkout(session, reason: reason)
        } else {
            session.end()
        }
    }

    private func finishWorkout(_ session: HKWorkoutSession, reason: String) {
        guard workoutSession === session else { return }
        // No collection is started and finishWorkout() is never called. Discard the
        // workout record; Apple still records system-created activity samples.
        session.associatedWorkoutBuilder().discardWorkout()
        workoutSession = nil
        workoutStoppingReason = nil
        workoutNonRunningSinceUptime = nil
        clearWorkoutIdentity()
        setRuntimeKind(.none, reason: reason)
        reportDiagnostic(.lifecycleChanged, trigger: "workoutEnded", actionReason: reason)
        if reason == "anotherWorkoutStarted" {
            competingWorkoutStarted = true
            workoutStartFailed = true
        } else if ["unexpectedEnd", "workoutFailed", "workoutUnavailable", "unexpectedStop"].contains(reason) {
            workoutStartFailed = true
            workoutRestartPending = true
        }
        if ["unexpectedEnd", "workoutFailed", "workoutUnavailable",
            "unexpectedStop", "anotherWorkoutStarted"].contains(reason) {
            userInitiatedRuntimeStart = true
            startExtendedRuntimeIfEligible()
            userInitiatedRuntimeStart = false
        }
        reconcileRecoveryState(at: Date(), source: .extendedRuntimeInvalidated)
    }

    private func stopRuntime(reason: String) {
        userInitiatedRuntimeStart = false
        workoutRestartPending = false
        extendedInvalidationForWorkoutRestartPending = false
        flushHealthTimerWindow(reason: reason)
        stopWorkout(reason: reason)
        stopExtendedRuntime()
    }

    private func recoverActiveWorkoutIfRequested() {
        guard let recovery = Self.pendingWorkoutRecovery, watchState != nil,
              workoutSession == nil else { return }
        Self.pendingWorkoutRecovery = nil
        let expectedSessionID = UserDefaults.standard.string(forKey: Self.workoutSessionIDKey)
        let expectedSensorUID = UserDefaults.standard.string(forKey: Self.workoutSensorUIDKey)
        let matches = expectedSessionID != nil && expectedSensorUID != nil &&
            watchState?.libreWatchOwnership == .watch &&
            preparedSession?.id.uuidString == expectedSessionID &&
            preparedSession?.sensorUID.base64EncodedString() == expectedSensorUID
        guard let recovered = recovery.session, matches, let current = preparedSession else {
            if let recovered = recovery.session {
                recovered.end()
                recovered.associatedWorkoutBuilder().discardWorkout()
            }
            let nsError = recovery.error as NSError?
            reportDiagnostic(.lifecycleChanged, trigger: "workoutRecoveryUnavailable",
                             errorDomain: nsError?.domain, errorCode: nsError?.code)
            clearWorkoutIdentity()
            if expectedSessionID != nil, watchState?.libreWatchOwnership == .watch {
                workoutStartFailed = true
                userInitiatedRuntimeStart = true
                startPreferredRuntimeIfEligible()
            }
            return
        }
        recovered.delegate = self
        workoutSession = recovered
        workoutIdentity = (current.id, current.sensorUID)
        workoutNonRunningSinceUptime = recovered.state == .running ? nil : monotonicNow
        if recovered.state == .ended {
            finishWorkout(recovered, reason: "unexpectedEnd")
            return
        }
        setRuntimeKind(recovered.state == .running ? .workout :
            (recovered.state == .paused ? .pausedWorkout : .startingWorkout),
                       reason: "crashRecovery")
        reportDiagnostic(.lifecycleChanged, trigger: "workoutRecovered",
                         actionReason: String(describing: recovered.state))
        if recovered.state == .paused {
            recovered.resume()
        } else if recovered.state == .stopped {
            stopWorkout(reason: "unexpectedStop")
        }
        reconcileRecoveryState(at: Date(), source: .sceneActivation)
        resumeDirectReceptionIfOwned(allowsEventDrivenStart: true)
    }

    private func startExtendedRuntimeIfEligible() {
        guard workoutSession == nil else { return }
        guard LibreWatchLifecyclePolicy.shouldStartExtendedRuntime(
            userInitiatedTakeover: userInitiatedRuntimeStart,
            applicationIsActive: applicationIsActive,
            ownership: watchState?.libreWatchOwnership ?? .iphone,
            alreadyHasSession: extendedRuntimeSession != nil
        ) else { return }

        let session = WKExtendedRuntimeSession()
        session.delegate = self
        extendedRuntimeStartedAt = nil
        extendedRuntimeSession = session
        setRuntimeKind(.startingExtended, reason: "physicalTherapyFallback")
        session.start()
    }

    private func stopExtendedRuntime() {
        guard let session = extendedRuntimeSession else { return }
        extendedRuntimeSession = nil
        extendedRuntimeStartedAt = nil
        setRuntimeKind(.none, reason: "physicalTherapyStopped")
        if session.state != .invalid {
            session.invalidate()
        }
    }

    private var receivingExecutionBudget: TimeInterval {
        LibreWatchLifecyclePolicy.receivingExecutionBudget(
            applicationState: applicationState,
            extendedRuntimeIsRunning: runtimeIsRunning
        )
    }

    private func resetFrameAssembler() {
        frameGapTracker.assemblerReset(hadPartial: frameAssembler.assembledByteCount > 0)
        frameAssembler.reset()
    }

    private func frameGapState(for peripheral: CBPeripheral) -> WatchDeliveryEvidenceFrameState {
        WatchDeliveryEvidenceFrameState(
            applicationState: applicationState.rawValue,
            runtimeRunning: runtimeIsRunning,
            connectionPhase: connectionTiming.phase?.rawValue ?? "idle",
            peripheralState: observedState(of: peripheral).rawValue,
            connectionGeneration: connectionTiming.generation
        )
    }

    /// Timers and new fallback scans wait for foreground/runtime execution. Existing Core
    /// Bluetooth work remains intact while Watch owns the sensor and completes via delegates.
    private func reconcileRecoveryState(
        at date: Date,
        source: LibreWatchRecoveryReconcileSource
    ) {
        currentReconcileSource = source
        startPreferredRuntimeIfEligible()
        let executionIsAvailable = timedRecoveryIsAllowed
        let uptime = monotonicNow
        let budgetChanged = connectionTiming.setExecutionAvailable(
            executionIsAvailable,
            at: date,
            monotonicTime: uptime
        )
        if budgetChanged { cancelReconnectFallback() }

        if connectionTiming.phase == .cancelling {
            evaluateCancellation()
            return
        }

        if let sensorPeripheral, !restorationBelongsToCurrentSession(for: sensorPeripheral) {
            normalizeObservedLink(sensorPeripheral, at: date)
        }

        guard watchState?.libreWatchOwnership == .watch,
              watchState?.offlineTakeoverInitialAttemptFailed != true
        else {
            if centralManager?.isScanning == true {
                centralManager?.stopScan()
                scanIsPending = false
            }
            cancelReconnectFallback()
            return
        }

        let allowsImmediateBluetoothAction = executionIsAvailable || source.grantsEventDrivenBluetoothAction
        guard allowsImmediateBluetoothAction else {
            cancelReconnectFallback()
            return
        }

        guard !scanAfterReconnectCancellation else { return }

        guard let sensorPeripheral else {
            resumeDirectReceptionIfOwned(allowsEventDrivenStart: source.grantsEventDrivenBluetoothAction)
            return
        }

        switch sensorPeripheral.state {
        case .connected:
            if restorationBelongsToCurrentSession(for: sensorPeripheral) {
                continueRestoredConnectionIfPossible(for: sensorPeripheral)
            } else if connectionTiming.setupInProgress {
                scheduleReconnectFallback(for: sensorPeripheral)
            } else if connectionTiming.phase == .receiving {
                connectionTiming.ensureReceivingBudget(
                    at: date,
                    timeout: receivingExecutionBudget,
                    executionIsAvailable: executionIsAvailable,
                    monotonicTime: uptime
                )
                scheduleReconnectFallback(for: sensorPeripheral)
            } else if connectionTiming.phase != .receiving {
                beginSetup(for: sensorPeripheral)
            }
        case .connecting:
            if restorationBelongsToCurrentSession(for: sensorPeripheral) {
                prepareRestoredConnectionAttemptIfNeeded(
                    for: sensorPeripheral,
                    systemIsReconnecting: true
                )
            }
            scheduleReconnectFallback(for: sensorPeripheral)
        case .disconnected:
            if restorationBelongsToCurrentSession(for: sensorPeripheral) {
                prepareRestoredConnectionAttemptIfNeeded(
                    for: sensorPeripheral,
                    systemIsReconnecting: false
                )
            }
            if systemAutoReconnectIsActive {
                scheduleReconnectFallback(for: sensorPeripheral)
                return
            }
            guard let centralManager, centralManager.state == .poweredOn else { return }
            if connectionTiming.phase == .connection {
                switch connectionTiming.failedConnectionAction(
                    at: date,
                    bluetoothIsPoweredOn: true,
                    monotonicTime: uptime
                ) {
                case .retryConfirmedPeripheral:
                    connect(sensorPeripheral, using: centralManager)
                case .scanConfirmedSensor:
                    scheduleRescan(allowsEventDrivenStart: source.grantsEventDrivenBluetoothAction)
                case .waitForBluetooth:
                    break
                }
            } else {
                connect(sensorPeripheral, using: centralManager)
            }
        case .disconnecting:
            scheduleReconnectFallback(for: sensorPeripheral)
        @unknown default:
            scheduleReconnectFallback(for: sensorPeripheral)
        }
    }

    private func beginScanningIfPossible(allowsEventDrivenStart: Bool = false) {
        guard scanIsPending,
              !scanAfterReconnectCancellation,
              connectionTiming.canStartBluetoothOperation,
              watchState?.libreWatchOwnership == .watch,
              (timedRecoveryIsAllowed || allowsEventDrivenStart),
              let centralManager
        else { return }

        if let sensorPeripheral, sensorPeripheral.state != .disconnected {
            return
        }

        switch centralManager.state {
        case .poweredOn:
            scanIsPending = false
            state.scanning()
            reportBluetoothAction("scan", reason: "exactNFCConfirmedSensor")
            centralManager.scanForPeripherals(
                withServices: [CBUUID(string: Libre2WatchDirectConstants.serviceUUIDString)],
                options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
            )
        case .poweredOff, .unauthorized, .unsupported:
            state.fail(.bluetoothUnavailable, error: bluetoothStateText)
        case .resetting, .unknown:
            break
        @unknown default:
            state.fail(.bluetoothUnavailable, error: "Unknown Bluetooth state")
        }
    }

    private func scheduleRescan(allowsEventDrivenStart: Bool = false) {
        guard !deliberatelyDisconnecting else { return }
        systemAutoReconnectIsActive = false
        clearTransientBluetoothState()
        scanIsPending = true
        guard timedRecoveryIsAllowed || allowsEventDrivenStart else { return }
        if allowsEventDrivenStart {
            beginScanningIfPossible(allowsEventDrivenStart: true)
            return
        }
        let generation = connectionTiming.generation
        let sessionID = preparedSession?.id
        let workItem = DispatchWorkItem { [weak self] in
            guard let self,
                  self.connectionTiming.generation == generation,
                  self.preparedSession?.id == sessionID,
                  self.scanIsPending else { return }
            self.reconnectFallbackWorkItem = nil
            self.beginScanningIfPossible(allowsEventDrivenStart: allowsEventDrivenStart)
        }
        reconnectFallbackWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: workItem)
    }

    func applicationActivityDidChange(_ state: LibreWatchApplicationState) {
        applicationState = state
        if state == .active, workoutRestartPending,
           LibreWatchRuntimePolicy.mayRestartWorkout(
               afterCompetingWorkout: competingWorkoutStarted,
               applicationIsActive: true,
               ownership: watchState?.libreWatchOwnership ?? .iphone
           ) {
            if let extendedRuntimeSession {
                // Wait for WatchKit's invalidation callback before requesting
                // another HealthKit session; the two runtimes never overlap.
                if !extendedInvalidationForWorkoutRestartPending {
                    extendedInvalidationForWorkoutRestartPending = true
                    reportDiagnostic(.lifecycleChanged, trigger: "workoutRestartWaitingForFallback")
                    extendedRuntimeSession.invalidate()
                }
            } else {
                workoutRestartPending = false
                workoutStartFailed = false
                userInitiatedRuntimeStart = true
                reportDiagnostic(.lifecycleChanged, trigger: "workoutRestartOnActivation")
            }
        }
        let source: LibreWatchRecoveryReconcileSource
        switch state {
        case .active: source = .sceneActivation
        case .inactive: source = .sceneInactive
        case .background: source = .sceneBackground
        }
        currentReconcileSource = source
        reportDiagnostic(.lifecycleChanged, trigger: state.rawValue)
        reconcileRecoveryState(
            at: Date(),
            source: source
        )
        if state == .active {
            evaluateConnectionHealth(at: Date())
        }
    }

    private func connect(_ peripheral: CBPeripheral, using central: CBCentralManager,
                         diagnosticReason: String = "confirmedPeripheral") {
        let selectionGeneration = connectionTiming.generation
        // Releasing a retired link may synchronously select its saved advertisement. Do not
        // issue a second connect from the operation which happened to observe that release.
        guard releaseRetiredPeripheralIfDisconnected(),
              selectionGeneration == connectionTiming.generation else { return }
        guard eventDrivenRecoveryIsAllowed, !deliberatelyDisconnecting,
              !scanAfterReconnectCancellation, identityAndOwnershipAreConfirmed(for: peripheral),
              central === centralManager, central.state == .poweredOn,
              peripheral.state == .disconnected,
              !systemAutoReconnectIsActive,
              connectionTiming.phase == nil || connectionTiming.phase == .connection
        else { return }
        let now = Date()
        connectionTiming.beginConnection(
            at: now,
            applicationIsActive: applicationIsActive,
            executionIsAvailable: timedRecoveryIsAllowed,
            monotonicTime: monotonicNow
        )
        if restoredPeripheral === peripheral {
            restorationState?.bind(to: connectionTiming.generation)
        }
        if pendingRecoveryDiagnostic != nil {
            beginRecoveryDiagnosticIfNeeded()
        }
        guard connectionTiming.canConnect(at: now, peripheralIsDisconnected: true,
                                          retiredPeripheralIsReleased: true,
                                          monotonicTime: monotonicNow) else {
            scheduleReconnectFallback(for: peripheral)
            return
        }
        systemAutoReconnectIsActive = false
        scanIsPending = false
        central.stopScan()
        cancelReconnectFallback()
        state.connecting()
        reportBluetoothAction("connect", reason: diagnosticReason)
        central.connect(peripheral, options: connectionOptions)
        scheduleReconnectFallback(for: peripheral)
    }

    @discardableResult
    private func normalizeObservedLink(_ peripheral: CBPeripheral, at date: Date) -> Bool {
        guard identityAndOwnershipAreConfirmed(for: peripheral),
              !deliberatelyDisconnecting, !scanAfterReconnectCancellation,
              connectionTiming.observeLink(
                  connected: peripheral.state == .connected,
                  connecting: peripheral.state == .connecting,
                  hasReceptionState: state.stage == .receiving || receiveCharacteristic != nil || setupService != nil,
                  at: date,
                  applicationIsActive: applicationIsActive,
                  executionIsAvailable: timedRecoveryIsAllowed,
                  monotonicTime: monotonicNow
              )
        else { return false }
        cancelReconnectFallback()
        invalidateRestoration()
        setupService = nil
        setupGeneration = nil
        writeCharacteristic = nil
        receiveCharacteristic = nil
        resetFrameAssembler()
        state.reconnecting(error: nil)
        // An observed .connecting already represents one system/ongoing attempt.
        systemAutoReconnectIsActive = peripheral.state == .connecting
        // A .connecting observation already has a connection generation. A .disconnected or
        // .disconnecting observation keeps its first trigger until an actual attempt/callback
        // establishes the generation, so one immutable diagnostic cannot describe the wrong phase.
        if peripheral.state == .connecting {
            beginRecoveryDiagnosticIfNeeded(trigger: "observedLinkState")
        } else if recoveryAttemptState.context == nil, pendingRecoveryDiagnostic == nil {
            pendingRecoveryDiagnostic = (trigger: "observedLinkState", startedAt: date)
        }
        return true
    }

    private func beginSetup(for peripheral: CBPeripheral) {
        guard identityAndOwnershipAreConfirmed(for: peripheral), peripheral.state == .connected,
              !deliberatelyDisconnecting, !scanAfterReconnectCancellation else { return }
        invalidateRestoration()
        prepareForExpectedDisconnectCallback()
        cancelReconnectFallback()
        connectionTiming.beginSetup(
            at: Date(),
            executionIsAvailable: timedRecoveryIsAllowed,
            monotonicTime: monotonicNow
        )
        setupGeneration = connectionTiming.generation
        systemAutoReconnectIsActive = false
        setupService = nil
        writeCharacteristic = nil
        receiveCharacteristic = nil
        resetFrameAssembler()
        frameLiveness = LibreWatchFrameLiveness()
        state.connecting()
        reportBluetoothAction("discoverServices", reason: "freshConnectionSetup")
        peripheral.discoverServices([CBUUID(string: Libre2WatchDirectConstants.serviceUUIDString)])
        scheduleReconnectFallback(for: peripheral)
    }

    private func installRestoredConnection(
        _ peripheral: CBPeripheral,
        session: LibreWatchDirectSession
    ) {
        let isSameRestoration = restoredPeripheral === peripheral &&
            restorationState?.generation == connectionTiming.generation &&
            restorationState?.belongsTo(
                sessionID: session.id,
                sensorIdentity: session.redactedIdentity(),
                ownership: watchState?.libreWatchOwnership ?? .iphone
            ) == true
        guard !isSameRestoration else {
            if observedState(of: peripheral) != .connected {
                restorationState?.discardRestoredObjectGraph()
                currentConnectionAcceptedAt = nil
                connectionInstance.retire()
                serviceDiscoveryFence.reset()
                setupGeneration = nil
                setupService = nil
                writeCharacteristic = nil
                receiveCharacteristic = nil
            }
            bindRestoredGATTObjects(from: peripheral)
            return
        }

        cancelReconnectFallback()
        connectionTiming.invalidate()
        prepareForExpectedDisconnectCallback()
        restoredPeripheral = peripheral
        restorationState = LibreWatchRestorationState(
            sessionID: session.id,
            sensorIdentity: session.redactedIdentity(),
            generation: connectionTiming.generation,
            mayReuseRestoredObjectGraph: observedState(of: peripheral) == .connected
        )
        currentConnectionAcceptedAt = nil
        connectionInstance.retire()
        serviceDiscoveryFence.reset()
        setupService = nil
        setupGeneration = nil
        writeCharacteristic = nil
        receiveCharacteristic = nil
        resetFrameAssembler()
        frameLiveness = LibreWatchFrameLiveness()
        bindRestoredGATTObjects(from: peripheral)
    }

    private func bindRestoredGATTObjects(from peripheral: CBPeripheral) {
        guard restoredPeripheral === peripheral,
              restorationState?.mayReuseRestoredObjectGraph == true,
              let service = peripheral.services?.first(where: {
                  $0.uuid == CBUUID(string: Libre2WatchDirectConstants.serviceUUIDString)
              })
        else { return }

        if !LibreWatchRestoredObjectIdentity.isCurrent(service, expected: setupService) {
            setupService = service
            writeCharacteristic = nil
            receiveCharacteristic = nil
        }
        for characteristic in service.characteristics ?? [] {
            switch characteristic.uuid.uuidString.uppercased() {
            case Libre2WatchDirectConstants.writeCharacteristicUUIDString:
                writeCharacteristic = characteristic
            case Libre2WatchDirectConstants.receiveCharacteristicUUIDString:
                receiveCharacteristic = characteristic
            default:
                break
            }
        }
    }

    private func restorationBelongsToCurrentSession(for peripheral: CBPeripheral) -> Bool {
        guard restoredPeripheral === peripheral, let preparedSession, let restorationState else {
            return false
        }
        return restorationState.generation == connectionTiming.generation &&
            restorationState.belongsTo(
                sessionID: preparedSession.id,
                sensorIdentity: preparedSession.redactedIdentity(),
                ownership: watchState?.libreWatchOwnership ?? .iphone
            )
    }

    private func continueRestoredConnectionIfPossible(for peripheral: CBPeripheral) {
        guard restorationBelongsToCurrentSession(for: peripheral),
              let preparedSession, var restorationState
        else { return }

        bindRestoredGATTObjects(from: peripheral)
        let action = restorationState.nextAction(
            centralIsPoweredOn: centralManager?.state == .poweredOn,
            peripheralState: observedState(of: peripheral),
            hasService: setupService != nil,
            hasWriteCharacteristic: writeCharacteristic != nil,
            hasReceiveCharacteristic: receiveCharacteristic != nil,
            receiveIsNotifying: receiveCharacteristic?.isNotifying == true,
            connectionPhase: connectionTiming.phase,
            currentGeneration: connectionTiming.generation,
            sessionID: preparedSession.id,
            sensorIdentity: preparedSession.redactedIdentity(),
            ownership: watchState?.libreWatchOwnership ?? .iphone,
            cancellationIsActive: deliberatelyDisconnecting || scanAfterReconnectCancellation
        )
        self.restorationState = restorationState

        switch action {
        case .stop:
            invalidateRestoration()
        case .waitForBluetooth:
            cancelReconnectFallback()
        case .waitForConnection, .waitForCurrentOperation:
            scheduleReconnectFallback(for: peripheral)
        case .discoverServices:
            beginRestoredSetup(at: .services, for: peripheral)
            reportBluetoothAction("discoverServices", reason: "restoredMissingService")
            peripheral.discoverServices([
                CBUUID(string: Libre2WatchDirectConstants.serviceUUIDString)
            ])
            scheduleReconnectFallback(for: peripheral)
        case .discoverCharacteristics:
            guard let setupService else { return }
            var missing = [CBUUID]()
            if writeCharacteristic == nil {
                missing.append(CBUUID(string: Libre2WatchDirectConstants.writeCharacteristicUUIDString))
            }
            if receiveCharacteristic == nil {
                missing.append(CBUUID(string: Libre2WatchDirectConstants.receiveCharacteristicUUIDString))
            }
            guard !missing.isEmpty else { return }
            beginRestoredSetup(at: .characteristics, for: peripheral)
            reportBluetoothAction("discoverCharacteristics", reason: "restoredMissingCharacteristics")
            peripheral.discoverCharacteristics(missing, for: setupService)
            scheduleReconnectFallback(for: peripheral)
        case .enableNotifications:
            guard let receiveCharacteristic else { return }
            beginRestoredSetup(at: .notifications, for: peripheral)
            reportBluetoothAction("setNotifyValue", reason: "restoredNotificationSetup")
            peripheral.setNotifyValue(true, for: receiveCharacteristic)
            scheduleReconnectFallback(for: peripheral)
        case .awaitExistingStream:
            beginRestoredSetup(at: .notifications, for: peripheral)
            scheduleReconnectFallback(for: peripheral)
        case .preserveActiveStream:
            markNotificationsActive()
            scheduleReconnectFallback(for: peripheral)
        }
    }

    private func prepareRestoredConnectionAttemptIfNeeded(
        for peripheral: CBPeripheral,
        systemIsReconnecting: Bool
    ) {
        guard restorationBelongsToCurrentSession(for: peripheral),
              centralManager?.state == .poweredOn,
              connectionTiming.phase != .connection
        else { return }
        cancelReconnectFallback()
        connectionTiming.invalidate()
        setupGeneration = nil
        setupService = nil
        writeCharacteristic = nil
        receiveCharacteristic = nil
        connectionTiming.beginConnection(
            at: Date(),
            applicationIsActive: applicationIsActive,
            executionIsAvailable: timedRecoveryIsAllowed,
            monotonicTime: monotonicNow
        )
        restorationState?.beginConnectionGeneration(connectionTiming.generation)
        resetFrameAssembler()
        systemAutoReconnectIsActive = systemIsReconnecting
        state.reconnecting(error: nil)
    }

    private func beginRestoredSetup(
        at phase: LibreWatchConnectionTiming.Phase,
        for peripheral: CBPeripheral
    ) {
        guard restorationBelongsToCurrentSession(for: peripheral),
              peripheral.state == .connected,
              centralManager?.state == .poweredOn,
              !deliberatelyDisconnecting, !scanAfterReconnectCancellation
        else { return }
        cancelReconnectFallback()
        systemAutoReconnectIsActive = false
        connectionTiming.beginSetup(
            at: Date(),
            startingAt: phase,
            executionIsAvailable: timedRecoveryIsAllowed,
            monotonicTime: monotonicNow
        )
        setupGeneration = connectionTiming.generation
        state.connecting()
    }

    private func attemptRestoredUnlockAfterEvidenceTimeout(
        for peripheral: CBPeripheral,
        capturedRestorationToken: UUID?
    ) -> Bool {
        guard restorationBelongsToCurrentSession(for: peripheral),
              let preparedSession,
              let receiveCharacteristic,
              receiveCharacteristic.isNotifying,
              let writeCharacteristic,
              var restorationState,
              restorationState.claimUnknownUnlockRecovery(
                  capturedToken: capturedRestorationToken,
                  currentGeneration: connectionTiming.generation,
                  phase: connectionTiming.phase,
                  sessionID: preparedSession.id,
                  sensorIdentity: preparedSession.redactedIdentity(),
                  ownership: watchState?.libreWatchOwnership ?? .iphone,
                  cancellationIsActive: deliberatelyDisconnecting || scanAfterReconnectCancellation
              )
        else { return false }
        self.restorationState = restorationState
        cancelReconnectFallback()
        guard connectionTiming.setupProgress(
            .notifications,
            at: Date(),
            executionIsAvailable: timedRecoveryIsAllowed,
            monotonicTime: monotonicNow
        ) else { return false }
        resetFrameAssembler()
        writeUnlock(to: peripheral, characteristic: writeCharacteristic)
        return true
    }

    private func writeUnlock(to peripheral: CBPeripheral, characteristic: CBCharacteristic) {
        guard identityAndOwnershipAreConfirmed(for: peripheral),
              peripheral.state == .connected,
              connectionTiming.phase == .unlock,
              LibreWatchRestoredObjectIdentity.isCurrent(
                  characteristic,
                  expected: writeCharacteristic
              ),
              var preparedSession
        else { return }
        guard preparedSession.unlockCount < UInt16.max else {
            failAndRescan(.unlockWriteFailed, error: "Libre unlock counter is exhausted")
            return
        }

        let nextCounter = preparedSession.unlockCount + 1
        guard watchState?.prepareOfflineLibreUnlock(nextCounter) != false else {
            stopUnconfirmedOfflineTakeover()
            return
        }
        preparedSession.unlockCount = nextCounter
        self.preparedSession = preparedSession
        state.recordUnlockCounter(preparedSession.unlockCount)
        watchState?.updateLibreWatchUnlockCounter(preparedSession.unlockCount)

        do {
            let unlock = try Libre2WatchDirectAlgorithms.streamingUnlockPayload(
                sensorUID: preparedSession.sensorUID,
                patchInfo: preparedSession.patchInfo,
                enableTime: preparedSession.unlockCode,
                unlockCount: preparedSession.unlockCount
            )
            reportBluetoothAction("unlockRequested", reason: "notificationSubscriptionReady")
            peripheral.writeValue(Data(unlock), for: characteristic, type: .withResponse)
            scheduleReconnectFallback(for: peripheral)
        } catch {
            failAndRescan(.unlockWriteFailed, error: error.localizedDescription)
        }
    }

    private func missingLibreCharacteristics() -> [CBUUID] {
        var missing = [CBUUID]()
        if writeCharacteristic == nil {
            missing.append(CBUUID(string: Libre2WatchDirectConstants.writeCharacteristicUUIDString))
        }
        if receiveCharacteristic == nil {
            missing.append(CBUUID(string: Libre2WatchDirectConstants.receiveCharacteristicUUIDString))
        }
        return missing
    }

    private func continueAfterCharacteristicsAreBound(
        for peripheral: CBPeripheral,
        service: CBService
    ) {
        guard setupCallbackIsCurrent(peripheral, phase: .characteristics),
              LibreWatchRestoredObjectIdentity.isCurrent(service, expected: setupService),
              writeCharacteristic != nil,
              let receiveCharacteristic
        else { return }
        recordSetupProgress(.characteristics)

        if restorationBelongsToCurrentSession(for: peripheral),
           restorationState?.mayReuseRestoredObjectGraph == true,
           receiveCharacteristic.isNotifying {
            if var restorationState {
                restorationState.beginAwaitingStreamEvidence()
                self.restorationState = restorationState
            }
            scheduleReconnectFallback(for: peripheral)
            return
        }

        reportBluetoothAction("setNotifyValue", reason: "characteristicsReady")
        peripheral.setNotifyValue(true, for: receiveCharacteristic)
        scheduleReconnectFallback(for: peripheral)
    }

    private func recordRestoredStreamEvidence(for peripheral: CBPeripheral) {
        guard restorationBelongsToCurrentSession(for: peripheral), var restorationState else {
            return
        }
        restorationState.recordStreamEvidence()
        self.restorationState = restorationState
    }

    private func invalidateRestoration() {
        restoredPeripheral = nil
        restorationState = nil
        setupGeneration = nil
    }

    private func setupCallbackIsCurrent(_ peripheral: CBPeripheral, phase: LibreWatchConnectionTiming.Phase) -> Bool {
        identityAndOwnershipAreConfirmed(for: peripheral) && peripheral.state == .connected &&
            !deliberatelyDisconnecting && !scanAfterReconnectCancellation &&
            setupGeneration == connectionTiming.generation &&
            connectionTiming.acceptsSetup(phase)
    }

    private func recordSetupProgress(_ phase: LibreWatchConnectionTiming.Phase) {
        currentReconcileSource = .gattCallback
        cancelReconnectFallback()
        connectionTiming.setupProgress(
            phase,
            at: Date(),
            executionIsAvailable: timedRecoveryIsAllowed,
            monotonicTime: monotonicNow
        )
    }

    private func scheduleReconnectFallback(for peripheral: CBPeripheral) {
        cancelReconnectFallback()
        guard let deadline = connectionTiming.deadline, let preparedSession else { return }
        let generation = connectionTiming.generation
        let restorationToken = restorationState?.token
        let scheduledSource = currentReconcileSource
        let now = Date()
        let uptime = monotonicNow
        let remainingBudget = connectionTiming.remainingExecutionTime(
            at: now,
            monotonicTime: uptime
        ) ?? 0
        let action = LibreWatchLifecyclePolicy.reconnectFallbackAction(
            deadline: now.addingTimeInterval(remainingBudget),
            now: now,
            applicationIsActive: applicationIsActive,
            extendedRuntimeIsRunning: runtimeIsRunning,
            ownership: watchState?.libreWatchOwnership ?? .iphone
        )
        // Reuse the existing one-shot while execution is permitted. Suspension still pauses
        // phase budgets, but an unchanged pending connection must not wait indefinitely
        // across brief wakes. A connected link or any GATT progress is outside this age policy.
        let remainingPendingAge = peripheral.state == .connecting
            ? connectionTiming.pendingConnectionAge().map {
                max(0, LibreWatchConnectionTiming.pendingConnectionMaximumAge - $0)
            } : nil
        let remaining: TimeInterval
        switch action {
        case .noAdditionalWork:
            return
        case .restartConfirmedSensorScan:
            remaining = peripheral.state == .connected
                ? connectionTiming.remainingFrameGrace(until: frameAssembler.pendingDeadline) : 0
        case let .wait(delay):
            remaining = min(delay, remainingPendingAge ?? delay)
        }
        // Always enqueue: a current didConnect/GATT callback already on main wins first.
        let workItem = DispatchWorkItem { [weak self] in
            // Give a Core Bluetooth callback that was already queued on main one final turn.
            DispatchQueue.main.async { [weak self] in
                guard let self,
                      self.timedRecoveryIsAllowed,
                      !self.deliberatelyDisconnecting,
                      self.preparedSession?.id == preparedSession.id,
                      self.preparedSession?.sensorUID == preparedSession.sensorUID,
                      let currentPeripheral = self.sensorPeripheral,
                      currentPeripheral === peripheral,
                      self.connectionTiming.generation == generation,
                      self.identityAndOwnershipAreConfirmed(for: currentPeripheral),
                      self.connectionTiming.deadline == deadline
                else { return }
                let currentUptime = self.monotonicNow
                if self.connectionTiming.pendingConnectionIsOverdue(
                    generation: generation,
                    peripheralState: self.observedState(of: currentPeripheral),
                    ownership: self.watchState?.libreWatchOwnership ?? .iphone,
                    executionIsAvailable: self.timedRecoveryIsAllowed,
                    cancellationIsActive: self.scanAfterReconnectCancellation,
                    continuousNow: .now
                ) {
                    self.currentReconcileSource = scheduledSource
                    self.beginControlledSensorRecovery(
                        for: currentPeripheral,
                        error: "Pending reconnect made no progress; retrying the confirmed sensor",
                        trigger: "pendingConnectionAge",
                        cancellationReason: "pendingConnectionAge"
                    )
                    return
                }
                guard self.connectionTiming.timeoutIsCurrent(
                    deadline, ownership: self.watchState?.libreWatchOwnership ?? .iphone,
                    cancelling: self.scanAfterReconnectCancellation, at: Date(),
                    monotonicTime: currentUptime
                ) else { return }
                self.currentReconcileSource = .executionBudgetExpired
                if deadline.phase == .notifications,
                   self.attemptRestoredUnlockAfterEvidenceTimeout(
                       for: currentPeripheral,
                       capturedRestorationToken: restorationToken
                   ) {
                    return
                }
                switch LibreWatchExpiredPhasePolicy.action(
                    phase: deadline.phase,
                    peripheralState: self.observedState(of: currentPeripheral),
                    ownership: self.watchState?.libreWatchOwnership ?? .iphone,
                    cancellationIsActive: self.scanAfterReconnectCancellation
                ) {
                case .beginGATTSetup:
                    if self.restorationBelongsToCurrentSession(for: currentPeripheral) {
                        self.continueRestoredConnectionIfPossible(for: currentPeripheral)
                    } else {
                        self.beginSetup(for: currentPeripheral)
                    }
                case .reconcileObservedLink:
                    // A receiving/setup deadline must not cancel a Core Bluetooth link that
                    // has already moved into a system reconnect state. Normalize that state
                    // and let its own immutable connection phase decide any later timeout.
                    self.reconcileRecoveryState(at: Date(), source: .executionBudgetExpired)
                case .beginControlledRecovery:
                    let isReceivingTimeout = deadline.phase == .receiving
                    if isReceivingTimeout,
                       self.connectionTiming.remainingFrameGrace(until: self.frameAssembler.pendingDeadline) > 0 {
                        // Reuse the one-shot. Its normal identity, ownership and deadline
                        // checks still apply and a valid frame invalidates this attempt.
                        self.scheduleReconnectFallback(for: currentPeripheral)
                        return
                    }
                    self.beginControlledSensorRecovery(
                        for: currentPeripheral,
                        error: isReceivingTimeout
                            ? "No technically valid Libre frame within the active recovery budget; reconnecting"
                            : "Automatic reconnect timed out; retrying the confirmed sensor",
                        trigger: isReceivingTimeout ? "noData" : "phaseDeadline"
                    )
                case .noAdditionalWork:
                    break
                }
            }
        }
        reconnectFallbackWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: workItem)
    }

    /// Cancels the existing attempt before one eligible known-sensor retry or an exact-sensor scan.
    private func beginControlledSensorRecovery(for peripheral: CBPeripheral, error: String,
                                               trigger: String = "phaseDeadline",
                                               cancellationReason: String? = nil) {
        // Timer callers already require active/runtime execution. An explicit invalid-frame
        // callback may cancel its own broken notification stream whenever Watch owns it.
        guard eventDrivenRecoveryIsAllowed,
              !deliberatelyDisconnecting,
              peripheral === sensorPeripheral,
              !scanAfterReconnectCancellation
        else { return }

        if watchState?.offlineTakeoverAttemptWasUsed == true {
            stopUnconfirmedOfflineTakeover()
            return
        }
        knownPeripheralRecovery.prepareForCancellation(
            of: peripheral, context: knownPeripheralRecoveryContext(),
            phase: connectionTiming.phase, systemReconnectIsActive: systemAutoReconnectIsActive
        )
        beginRecoveryDiagnosticIfNeeded(trigger: trigger)
        cancelReconnectFallback()
        systemAutoReconnectIsActive = false
        scanIsPending = false
        centralManager?.stopScan()
        state.reconnecting(error: error)
        scanAfterReconnectCancellation = true
        beginCancellation(of: peripheral, diagnosticReason: cancellationReason)
    }

    private func finishReconnectCancellation(
        allowsEventDrivenStart: Bool = false,
        confirmedRetry: LibreWatchKnownPeripheralRecovery<CBPeripheral>.Candidate? = nil
    ) {
        guard scanAfterReconnectCancellation, !deliberatelyDisconnecting,
              eventDrivenRecoveryIsAllowed else { return }
        scanAfterReconnectCancellation = false
        clearTransientBluetoothState()
        if let confirmedRetry, let centralManager, centralManager.state == .poweredOn,
           retiredPeripheral == nil, confirmedRetry.peripheral.state == .disconnected,
           timedRecoveryIsAllowed || allowsEventDrivenStart {
            // The native disconnection is proved; keep the frame-validated sensor identity
            // instead of waiting for a second advertisement. Rebuild all GATT state normally.
            sensorPeripheral = confirmedRetry.peripheral
            matchedPeripheralName = confirmedRetry.observedName
            confirmedRetry.peripheral.delegate = self
            _ = disconnectGate.accept() // suppress a duplicate callback for the old cancellation
            connect(confirmedRetry.peripheral, using: centralManager,
                    diagnosticReason: "confirmedPeripheralAfterCancellation")
            return
        }
        scanIsPending = true
        beginScanningIfPossible(allowsEventDrivenStart: allowsEventDrivenStart)
    }

    private func knownPeripheralRecoveryContext(allowsEventDrivenStart: Bool = true)
        -> LibreWatchKnownPeripheralRecovery<CBPeripheral>.Context? {
        guard let preparedSession, let centralInstanceID, let centralManager else { return nil }
        return .init(session: preparedSession, centralInstanceID: centralInstanceID,
                     generation: connectionTiming.generation,
                     ownership: watchState?.libreWatchOwnership ?? .iphone,
                     bluetoothIsPoweredOn: centralManager.state == .poweredOn,
                     recoveryIsAllowed: !deliberatelyDisconnecting && eventDrivenRecoveryIsAllowed &&
                         (timedRecoveryIsAllowed || allowsEventDrivenStart))
    }

    private func releaseRetiredPeripheralIfDisconnected() -> Bool {
        guard let retiredPeripheral else { return true }
        guard retiredPeripheral.state == .disconnected else { return false }
        retiredPeripheral.delegate = nil
        self.retiredPeripheral = nil
        if let centralManager {
            let hadPendingDiscovery = discoveryHandoff.pending != nil
            let outcome = discoveryHandoff.retiredPeripheralWasReleased(
                context: discoveryContext(using: centralManager),
                isDisconnected: { $0.state == .disconnected },
                connect: {
                    if $0.peripheral === retiredPeripheral {
                        // The saved advertisement can refer to the very same native object.
                        // Suppress the second legacy/modern old-disconnect callback until a
                        // new didConnect resets the existing per-connection gate.
                        _ = self.disconnectGate.accept()
                    }
                    self.reportCoreBluetoothCallback("didDiscoverResumedSensor",
                        peripheralStateOverride: self.observedState(of: $0.peripheral),
                        includeCurrentConnectionInstanceID: false)
                    self.connectDiscoveredSensor($0, using: centralManager)
                }
            )
            if hadPendingDiscovery, outcome == .ignored {
                reportRejectedCallback("pendingDiscovery", reason: "scopeStateOrAgeChanged",
                    includeCurrentConnectionInstanceID: false)
            }
        } else {
            discoveryHandoff.invalidate()
        }
        return true
    }

    private func discoveryContext(using central: CBCentralManager)
        -> LibreWatchDiscoveryHandoff<CBPeripheral>.Context? {
        guard central === centralManager, let preparedSession, let centralInstanceID else { return nil }
        return .init(session: preparedSession, centralInstanceID: centralInstanceID,
                     generation: connectionTiming.generation,
                     ownership: watchState?.libreWatchOwnership ?? .iphone,
                     bluetoothIsPoweredOn: central.state == .poweredOn,
                     selectionIsAllowed: eventDrivenRecoveryIsAllowed && !deliberatelyDisconnecting &&
                         !scanAfterReconnectCancellation && !systemAutoReconnectIsActive &&
                         connectionTiming.canStartBluetoothOperation &&
                         (sensorPeripheral == nil || sensorPeripheral?.state == .disconnected))
    }

    private func connectDiscoveredSensor(
        _ candidate: LibreWatchDiscoveryHandoff<CBPeripheral>.Candidate,
        using central: CBCentralManager
    ) {
        // Both immediate and deferred discovery use the normal identity, ownership, timing,
        // auto-reconnect and native-disconnection gates in connect(). No GATT objects are reused.
        guard candidate.peripheral.state == .disconnected else { return }
        state.candidate(rssi: candidate.rssi)
        sensorPeripheral = candidate.peripheral
        matchedPeripheralName = candidate.observedName
        candidate.peripheral.delegate = self
        connect(candidate.peripheral, using: central)
    }

    /// A retirement removes obsolete callbacks, not proof that the radio has disconnected.
    /// Retain that proof requirement when the user asks to return ownership to iPhone.
    private func peripheralToRelease() -> CBPeripheral? {
        if sensorPeripheral == nil, let retiredPeripheral {
            sensorPeripheral = retiredPeripheral
            self.retiredPeripheral = nil
        }
        return sensorPeripheral
    }

    private func beginCancellation(of peripheral: CBPeripheral, diagnosticReason: String? = nil) {
        guard peripheral === sensorPeripheral else { return }
        discoveryHandoff.invalidate()
        cancelReconnectFallback()
        invalidateRestoration()
        connectionTiming.beginCancellation(at: Date())
        systemAutoReconnectIsActive = false
        scanIsPending = false
        centralManager?.stopScan()
        setupService = nil
        setupGeneration = nil
        writeCharacteristic = nil
        receiveCharacteristic = nil
        resetFrameAssembler()
        prepareForExpectedDisconnectCallback()
        reportBluetoothAction("cancel", reason: diagnosticReason ?? (scanAfterReconnectCancellation
            ? "controlledRecovery"
            : (deliberatelyDisconnecting ? "returnToPhone" : "ownershipStopped")))
        if returnAfterDisconnect != nil, let attempt = pendingReturnDiagnosticAttempt {
            reportReturnDiagnostic(attempt, stage: .disconnectRequested)
        }
        centralManager?.cancelPeripheralConnection(peripheral)
        evaluateCancellation()
    }

    /// The same one-shot work item serves armed execution budgets and bounded cancellation.
    /// Connection/GATT budgets pause outside foreground/runtime; cancellation proof remains wall-clock.
    private func evaluateCancellation(allowsEventDrivenStart: Bool = false) {
        if !allowsEventDrivenStart { currentReconcileSource = .cancellationWatchdog }
        guard connectionTiming.phase == .cancelling,
              let deadline = connectionTiming.deadline,
              let peripheral = sensorPeripheral else { return }
        // finishCancellation retires the generation, so validate the retry against the
        // cancellation's context captured before that transition.
        let recoveryContext = knownPeripheralRecoveryContext(allowsEventDrivenStart: allowsEventDrivenStart)
        let outcome = connectionTiming.finishCancellation(
            deadline, ownership: watchState?.libreWatchOwnership ?? .iphone,
            returningToPhone: deliberatelyDisconnecting,
            peripheralIsDisconnected: peripheral.state == .disconnected, at: Date()
        )
        switch outcome {
        case .confirmedDisconnected:
            cancelReconnectFallback()
            if scanAfterReconnectCancellation {
                let retry = knownPeripheralRecovery.consumeAfterCancellation(
                    of: peripheral, context: recoveryContext, outcome: .confirmedDisconnected,
                    peripheralIsDisconnected: peripheral.state == .disconnected,
                    retiredPeripheralIsReleased: retiredPeripheral == nil
                )
                finishReconnectCancellation(allowsEventDrivenStart: allowsEventDrivenStart, confirmedRetry: retry)
            } else if returnAfterDisconnect != nil {
                finishPendingReturnAfterDisconnect()
            } else {
                finishStoppingForPhoneOwnership()
            }
        case .retireForScan:
            cancelReconnectFallback()
            reportRecoveryFailureIfNeeded()
            // One filtered scan may resume without the callback. A discovered sensor can
            // connect only once the retired object's native state confirms disconnection.
            retiredPeripheral = peripheral
            finishReconnectCancellation(allowsEventDrivenStart: allowsEventDrivenStart)
        case .awaitConfirmedDisconnection:
            cancelReconnectFallback()
            if let attempt = pendingReturnDiagnosticAttempt, returnAfterDisconnect != nil {
                reportReturnDiagnostic(attempt, stage: .awaitingDisconnection, reason: .currentPeripheralConnected)
            } else if recoveryAttemptState.context != nil {
                reportRecoveryFailureIfNeeded()
            } else {
                reportDiagnostic(.recoveryFailed, trigger: "returnAwaitingDisconnection")
            }
            state.fail(.ownershipFailed, error: "Waiting for confirmed Watch disconnection; iPhone remains paused")
            // Do not acknowledge ownership release merely because a timer expired.
        case nil:
            guard !connectionTiming.cancellationWatchdogDidFire,
                  reconnectFallbackWorkItem == nil, let preparedSession else { return }
            let generation = connectionTiming.generation
            let workItem = DispatchWorkItem { [weak self] in
                guard let self, self.sensorPeripheral === peripheral,
                      self.preparedSession?.id == preparedSession.id,
                      self.preparedSession?.sensorUID == preparedSession.sensorUID,
                      self.connectionTiming.generation == generation,
                      self.connectionTiming.phase == .cancelling,
                      self.connectionTiming.deadline == deadline else { return }
                self.reconnectFallbackWorkItem = nil
                self.evaluateCancellation()
            }
            reconnectFallbackWorkItem = workItem
            DispatchQueue.main.asyncAfter(
                deadline: .now() + max(0, deadline.expiresAt.timeIntervalSinceNow), execute: workItem
            )
        }
    }

    private func cancelReconnectFallback() {
        reconnectFallbackWorkItem?.cancel()
        reconnectFallbackWorkItem = nil
    }

    private func prepareForExpectedDisconnectCallback() {
        lastFrameProgressDiagnosticAt = nil
        disconnectGate.reset()
    }

    private func clearTransientBluetoothState() {
        discoveryHandoff.invalidate()
        knownPeripheralRecovery.invalidate()
        scanAfterReconnectCancellation = false
        systemAutoReconnectIsActive = false
        cancelReconnectFallback()
        invalidateRestoration()
        disconnectGate.reset()
        sensorPeripheral?.delegate = nil
        sensorPeripheral = nil
        currentConnectionAcceptedAt = nil
        connectionInstance.retire()
        serviceDiscoveryFence.reset()
        matchedPeripheralName = nil
        setupService = nil
        setupGeneration = nil
        writeCharacteristic = nil
        receiveCharacteristic = nil
        resetFrameAssembler()
        frameLiveness = LibreWatchFrameLiveness()
        connectionTiming.invalidate()
    }

    private func identityAndOwnershipAreConfirmed(for peripheral: CBPeripheral) -> Bool {
        guard watchState?.libreWatchOwnership == .watch,
              let preparedSession,
              preparedSession.isValid,
              peripheral === sensorPeripheral,
              preparedSession.matches(candidateName: matchedPeripheralName ?? peripheral.name)
        else { return false }
        return true
    }

    private static let offlineTakeoverFailure = "Kunne ikke overtage uden iPhone. Forbind telefonen for at opdatere sensoroplysningerne."

    private func stopUnconfirmedOfflineTakeover() {
        _ = watchState?.failOfflineLibreInitialAttempt()
        deliberatelyDisconnecting = true
        scanAfterReconnectCancellation = false
        scanIsPending = false
        systemAutoReconnectIsActive = false
        cancelReconnectFallback()
        centralManager?.stopScan()
        stopRuntime(reason: "offlineTakeoverUnconfirmed")
        state.fail(.unlockWriteFailed, error: Self.offlineTakeoverFailure)
        if let peripheral = peripheralToRelease(), peripheral.state != .disconnected {
            beginCancellation(of: peripheral)
        }
    }

    private func markNotificationsActive() {
        if watchState?.offlineTakeoverNeedsFreshFrame == true {
            state.connecting()
        } else {
            state.notificationsActive()
        }
    }

    private func failAndRescan(_ failure: LibreWatchDirectFailure, error: String?) {
        if watchState?.offlineTakeoverAttemptWasUsed == true {
            stopUnconfirmedOfflineTakeover()
            return
        }
        guard !deliberatelyDisconnecting, !scanAfterReconnectCancellation,
              eventDrivenRecoveryIsAllowed else { return }
        beginRecoveryDiagnosticIfNeeded(trigger: "setupOrBluetoothError")
        cancelReconnectFallback()
        reportRecoveryFailureIfNeeded()
        state.fail(failure, error: error)
        centralManager?.stopScan()
        if let sensorPeripheral, sensorPeripheral.state != .disconnected {
            // Retire setup before cancelling; no late GATT callback or lifecycle event may
            // start fresh setup until the existing cancellation has actually completed.
            scanAfterReconnectCancellation = true
            beginCancellation(of: sensorPeripheral)
        } else {
            scheduleRescan(allowsEventDrivenStart: true)
        }
    }

    private func bluetoothErrorDescription(_ error: Error?) -> String? {
        guard let error else { return nil }
        if let bluetoothError = error as? CBError,
           bluetoothError.code == .peripheralDisconnected {
            return nil
        }
        let nsError = error as NSError
        return "\(nsError.domain) \(nsError.code): \(nsError.localizedDescription)"
    }

    private func notificationErrorAction(for error: Error) -> LibreWatchNotificationErrorAction {
        guard let bluetoothError = error as? CBError else {
            return .recoverBluetoothLink
        }
        if #available(watchOS 9.0, *) {
            return LibreWatchNotificationErrorPolicy.action(
                isNearBackgroundNotificationLimit:
                    bluetoothError.code == .leGattNearBackgroundNotificationLimit,
                isExceededBackgroundNotificationLimit:
                    bluetoothError.code == .leGattExceededBackgroundNotificationLimit
            )
        }
        return .recoverBluetoothLink
    }

    private func handleDisconnect(
        peripheral: CBPeripheral,
        isReconnecting: Bool,
        disconnectedAt: Date,
        error: Error?,
        reconnectObservationSource: LibreWatchReconnectObservationSource
    ) {
        guard peripheral === sensorPeripheral else { return }
        frameGapTracker.linkInterrupted()
        currentReconcileSource = .didDisconnect
        let nsError = error.map { $0 as NSError }

        reportDiagnostic(
            .disconnected, trigger: "didDisconnect", at: disconnectedAt,
            isReconnecting: isReconnecting,
            errorDomain: nsError?.domain,
            errorCode: nsError?.code,
            reconnectObservationSource: reconnectObservationSource
        )
        // The disconnected event belongs to the observed link that just ended. Later recovery
        // diagnostics must not inherit that link identity; a fresh didConnect (or a connected
        // restoration) establishes the next one.
        currentConnectionAcceptedAt = nil
        connectionInstance.retire()
        serviceDiscoveryFence.reset()

        if scanAfterReconnectCancellation {
            evaluateCancellation(allowsEventDrivenStart: true)
            return
        }

        let ownership = watchState?.libreWatchOwnership ?? .iphone
        let action = LibreWatchLifecyclePolicy.disconnectRecoveryAction(
            isDeliberate: deliberatelyDisconnecting,
            systemIsReconnecting: isReconnecting,
            ownership: ownership
        )

        if action == .finishDeliberateDisconnect {
            evaluateCancellation(allowsEventDrivenStart: true)
            return
        }

        invalidateRestoration()
        setupService = nil
        writeCharacteristic = nil
        receiveCharacteristic = nil
        resetFrameAssembler()
        // Keep an already observed system reconnect deadline when a legacy callback arrives
        // while Core Bluetooth already reports the peripheral as connecting.
        if connectionTiming.phase != .connection { connectionTiming.invalidate() }
        state.reconnecting(error: bluetoothErrorDescription(error))

        switch action {
        case .waitForSystemReconnect:
            systemAutoReconnectIsActive = true
            if connectionTiming.phase != .connection {
                connectionTiming.beginConnection(
                    at: disconnectedAt,
                    applicationIsActive: applicationIsActive,
                    executionIsAvailable: timedRecoveryIsAllowed,
                    monotonicTime: monotonicNow
                )
            }
            // Bind the immutable diagnostic context to the generation that owns this
            // Core Bluetooth reconnect, not the idle generation it replaced.
            beginRecoveryDiagnosticIfNeeded()
            scheduleReconnectFallback(for: peripheral)
        case .reconnectManually:
            systemAutoReconnectIsActive = false
            cancelReconnectFallback()
            guard let centralManager,
                  centralManager.state == .poweredOn
            else {
                beginRecoveryDiagnosticIfNeeded()
                scheduleRescan(allowsEventDrivenStart: true)
                return
            }
            // Keep the NFC-confirmed peripheral and reconnect it directly. Scanning is only the
            // fallback if this known connection cannot be restored within the timeout.
            if peripheral.state == .connecting {
                systemAutoReconnectIsActive = true
                if connectionTiming.phase != .connection {
                    connectionTiming.beginConnection(
                        at: disconnectedAt,
                        applicationIsActive: applicationIsActive,
                        executionIsAvailable: timedRecoveryIsAllowed,
                        monotonicTime: monotonicNow
                    )
                }
                beginRecoveryDiagnosticIfNeeded()
            } else {
                // A retry keeps the same phase budget, including an observed missing callback.
                connect(peripheral, using: centralManager)
                beginRecoveryDiagnosticIfNeeded()
            }
            scheduleReconnectFallback(for: peripheral)
        case .noAdditionalWork:
            systemAutoReconnectIsActive = isReconnecting && ownership == .watch
            if systemAutoReconnectIsActive {
                if connectionTiming.phase != .connection {
                    connectionTiming.beginConnection(
                        at: disconnectedAt,
                        applicationIsActive: applicationIsActive,
                        executionIsAvailable: timedRecoveryIsAllowed,
                        monotonicTime: monotonicNow
                    )
                }
            }
            cancelReconnectFallback()
        case .finishDeliberateDisconnect:
            break
        }
    }

    private func currentRSSIContext(for peripheral: CBPeripheral)
        -> LibreWatchRSSIMonitor<CBPeripheral>.Context? {
        guard identityAndOwnershipAreConfirmed(for: peripheral),
              centralManager?.state == .poweredOn, peripheral.state == .connected,
              !deliberatelyDisconnecting, !scanAfterReconnectCancellation,
              let preparedSession, let centralInstanceID, let connectionID = connectionInstance.currentID
        else { return nil }
        return .init(sessionID: preparedSession.id, sensorUID: preparedSession.sensorUID,
            centralInstanceID: centralInstanceID, connectionInstanceID: connectionID,
            generation: connectionTiming.generation)
    }

    /// This task is queued only after the exact reading's durable save and existing delivery
    /// work. It creates no wakeup/timer and never participates in liveness or recovery.
    private func scheduleRSSIAfterStoredReading(_ payloadID: UUID, peripheral: CBPeripheral) {
        guard !rssiReadIsScheduled, !rssiMonitor.hasPendingRequest,
              let context = currentRSSIContext(for: peripheral) else { return }
        rssiReadIsScheduled = true
        let queuedAt = rssiMonotonicNow
        DispatchQueue.main.async { [weak self, weak peripheral] in
            guard let self else { return }
            self.rssiReadIsScheduled = false
            guard let peripheral, self.currentRSSIContext(for: peripheral) == context else { return }
            let continuousSeconds = self.rssiMonotonicNow
            guard continuousSeconds - queuedAt >= 0, continuousSeconds - queuedAt <= 60,
                  let request = self.rssiMonitor.begin(peripheral: peripheral, context: context,
                    payloadID: payloadID, at: Date(), continuousSeconds: continuousSeconds) else { return }
            peripheral.readRSSI()
            self.reportRSSI(request)
        }
    }

    private func reportRSSI(_ diagnostic: LibreWatchRSSIDiagnostic, error: Error? = nil) {
        let nsError = error.map { $0 as NSError }
        let requested = diagnostic.outcome == .requested
        var event = LibreWatchDiagnosticEvent(kind: requested ? .bluetoothAction : .coreBluetoothCallback,
            errorCode: nsError?.code, watchTimestamp: diagnostic.observedAt,
            trigger: requested ? "storedReadingRSSI" :
                (diagnostic.source == .discoveryRSSI ? "discoveryRSSI" : "didReadRSSI"),
            applicationIsActive: applicationIsActive, extendedRuntimeIsRunning: runtimeIsRunning,
            runtimeKind: runtimeKind.rawValue, generation: diagnostic.generation,
            sessionID: diagnostic.sessionID, applicationState: applicationState,
            bluetoothAction: requested ? "readRSSI" : nil, errorDomain: nsError?.domain,
            ownership: watchState?.libreWatchOwnership, processID: Self.processID,
            centralInstanceID: diagnostic.centralInstanceID,
            connectionInstanceID: diagnostic.connectionInstanceID)
        event.rssiDiagnostic = diagnostic
        if callbackDiagnosticBuffer.capture(event) { return }
        watchState?.reportLibreWatchDiagnostic(event)
    }

    private func reportDiagnostic(
        _ kind: LibreWatchDiagnosticEventKind,
        trigger: String,
        at date: Date = Date(),
        isReconnecting: Bool? = nil,
        errorDomain: String? = nil,
        errorCode: Int? = nil,
        bluetoothAction: String? = nil,
        actionReason: String? = nil,
        runtimeInvalidationReason: Int? = nil,
        runtimeError: String? = nil,
        bluetoothErrorClassification: String? = nil,
        peripheralStateOverride: LibreWatchObservedPeripheralState? = nil,
        includeCurrentConnectionInstanceID: Bool = true,
        reconnectObservationSource: LibreWatchReconnectObservationSource? = nil,
        attempt: LibreWatchRecoveryAttemptContext? = nil,
        reconcileSource: LibreWatchRecoveryReconcileSource? = nil,
        returnContext: (attempt: LibreWatchReturnAttempt, event: LibreWatchReturnDiagnostic)? = nil,
        runtimeDiagnostic: LibreWatchRuntimeDiagnostic? = nil,
        batteryLevel: Double? = nil,
        healthTimerTicks: Int? = nil
    ) {
        let attempt = attempt ?? recoveryAttemptState.context
        let eventSessionID = returnContext != nil ? returnContext?.attempt.sessionID
            : (attempt?.sessionID ?? preparedSession?.id)
        let belongsToRecoveryAttempt: Bool
        switch kind {
        case .recoveryStarted, .recoverySucceeded, .recoveryFailed:
            belongsToRecoveryAttempt = true
        case .disconnected, .extendedRuntimeWillExpire, .extendedRuntimeInvalidated,
             .lifecycleChanged, .bluetoothAction, .coreBluetoothCallback,
             .frameProgress, .callbackRejected, .journalRotated:
            belongsToRecoveryAttempt = false
        }
        var event = LibreWatchDiagnosticEvent(
            kind: kind, isReconnecting: isReconnecting, errorCode: errorCode,
            watchTimestamp: date,
            trigger: belongsToRecoveryAttempt ? (attempt?.originalTrigger ?? trigger) : trigger,
            applicationIsActive: applicationIsActive,
            extendedRuntimeIsRunning: runtimeIsRunning,
            runtimeKind: runtimeKind.rawValue,
            batteryLevel: batteryLevel,
            healthTimerTicks: healthTimerTicks,
            peripheralState: peripheralStateOverride?.rawValue
                ?? sensorPeripheral.map { observedState(of: $0).rawValue },
            connectionPhase: connectionTiming.phase?.rawValue ?? "idle",
            deadlinePhase: connectionTiming.deadline?.phase.rawValue,
            deadlineAt: connectionTiming.deadline?.expiresAt,
            generation: belongsToRecoveryAttempt
                ? (attempt?.generation ?? connectionTiming.generation)
                : connectionTiming.generation,
            attemptID: returnContext == nil ? attempt?.attemptID : nil,
            attemptStartedAt: returnContext == nil ? attempt?.startedAt : nil,
            sessionID: eventSessionID,
            sensorIdentity: returnContext == nil ? (attempt?.sensorIdentity ?? preparedSession?.redactedIdentity()) : nil,
            reconcileSource: reconcileSource ?? currentReconcileSource,
            remainingExecutionBudget: connectionTiming.remainingExecutionTime(
                at: date,
                monotonicTime: monotonicNow
            ),
            runtimeInvalidationReason: runtimeInvalidationReason,
            runtimeError: runtimeError,
            applicationState: applicationState,
            bluetoothAction: bluetoothAction,
            actionReason: actionReason,
            errorDomain: errorDomain,
            technicalFrameAt: frameLiveness.lastValidBLEFrameAt,
            measurementAt: state.directReading?.receivedAt,
            receivingBudgetDeadline: connectionTiming.phase == .receiving
                ? connectionTiming.deadline?.expiresAt
                : nil,
            bluetoothErrorClassification: bluetoothErrorClassification,
            extendedRuntimeState: extendedRuntimeSession.map { String(describing: $0.state) },
            extendedRuntimeStartRequested: userInitiatedRuntimeStart,
            ownership: watchState?.libreWatchOwnership,
            unlockCounter: preparedSession?.unlockCount,
            processID: Self.processID,
            centralInstanceID: centralInstanceID,
            connectionInstanceID: includeCurrentConnectionInstanceID
                ? connectionInstance.currentID : nil,
            reconnectObservationSource: reconnectObservationSource
        )
        event.returnAttempt = returnContext?.event
        event.runtimeDiagnostic = runtimeDiagnostic ?? extendedRuntimeSession.map {
            LibreWatchRuntimeDiagnostic(state: $0.state.rawValue, startedAt: extendedRuntimeStartedAt,
                expiresAt: $0.expirationDate, errorPresent: nil)
        }
        event.callbackElapsedSeconds = callbackTiming.elapsed(at: monotonicNow)
        // Include completed callbacks only. Keep healthy notifications cheap and retain the
        // worst completed callback for this collector lifetime, even across recovery episodes.
        switch kind {
        case .disconnected, .recoverySucceeded, .recoveryFailed, .extendedRuntimeInvalidated, .frameProgress:
            event.completedCallbackTiming = callbackTiming.summary
        default:
            break
        }
        let capturedEvent = event
        if callbackDiagnosticBuffer.capture(capturedEvent) { return }
        watchState?.reportLibreWatchDiagnostic(capturedEvent)
    }

    private func beginCoreBluetoothCallbackDiagnostics(_ kind: LibreWatchCallbackKind) -> Bool {
        let owner = callbackDiagnosticBuffer.begin()
        if owner {
            let uptime = monotonicNow
            callbackTiming.begin(kind, at: Date(), uptime: uptime)
            LibreWatchCallbackWorkProfiler.shared.begin(at: uptime)
        }
        return owner
    }

    private func finishCoreBluetoothCallbackDiagnostics(owner: Bool) {
        guard owner else { return }
        let workFinishedAt = monotonicNow
        let workBreakdown = LibreWatchCallbackWorkProfiler.shared.finish(at: workFinishedAt)
        let capturedEvents = callbackDiagnosticBuffer.finish(owner: owner)
        // Bluetooth state transitions and issued GATT calls have completed. Persist each entry
        // snapshot now, before returning from the system callback, so suspension cannot leave
        // progress dependent on a later main-queue work item.
        watchState?.reportLibreWatchDiagnostics(capturedEvents)
        callbackTiming.finish(workFinishedAt: workFinishedAt, flushFinishedAt: monotonicNow,
                              workBreakdown: workBreakdown)
    }

    private func reportReturnDiagnostic(
        _ attempt: LibreWatchReturnAttempt,
        stage: LibreWatchReturnDiagnostic.Stage,
        reason: LibreWatchReturnDiagnostic.Reason? = nil,
        error: NSError? = nil
    ) {
        guard let watchState else { return }
        let context = attempt.diagnostic(stage,
            activationState: watchState.libreWatchConnectivityActivationState,
            reachable: watchState.libreWatchConnectivityIsReachable, reason: reason)
        reportDiagnostic(.lifecycleChanged, trigger: "returnToPhone",
            errorDomain: error.map { $0.domain == "WCErrorDomain" ? $0.domain : "other" },
            errorCode: error?.code,
            returnContext: (attempt, context))
    }

    private func reportBluetoothAction(
        _ action: String,
        reason: String,
        peripheralStateOverride: LibreWatchObservedPeripheralState? = nil,
        includeCurrentConnectionInstanceID: Bool = true
    ) {
        reportDiagnostic(
            .bluetoothAction,
            trigger: reason,
            bluetoothAction: action,
            actionReason: reason,
            peripheralStateOverride: peripheralStateOverride,
            includeCurrentConnectionInstanceID: includeCurrentConnectionInstanceID
        )
    }

    private func reportCoreBluetoothCallback(
        _ callback: String,
        error: Error? = nil,
        isReconnecting: Bool? = nil,
        classification: String? = nil,
        source: LibreWatchRecoveryReconcileSource? = nil,
        peripheralStateOverride: LibreWatchObservedPeripheralState? = nil,
        includeCurrentConnectionInstanceID: Bool = true,
        reconnectObservationSource: LibreWatchReconnectObservationSource? = nil
    ) {
        let nsError = error.map { $0 as NSError }
        reportDiagnostic(
            .coreBluetoothCallback,
            trigger: callback,
            isReconnecting: isReconnecting,
            errorDomain: nsError?.domain,
            errorCode: nsError?.code,
            bluetoothErrorClassification: classification,
            peripheralStateOverride: peripheralStateOverride,
            includeCurrentConnectionInstanceID: includeCurrentConnectionInstanceID,
            reconnectObservationSource: reconnectObservationSource,
            reconcileSource: source
        )
    }

    private func reportFrameProgress(at date: Date) {
        // Keep the exact technical time on every later diagnostic, but avoid doubling
        // WatchConnectivity traffic for every healthy one-minute Libre frame.
        let interval: TimeInterval = 5 * 60
        guard lastFrameProgressDiagnosticAt.map({ date.timeIntervalSince($0) >= interval }) ?? true
        else { return }
        lastFrameProgressDiagnosticAt = date
        reportDiagnostic(.frameProgress, trigger: "validBLEFrame", at: date)
    }

    private func reportRejectedCallback(
        _ callback: String,
        reason: String,
        peripheralStateOverride: LibreWatchObservedPeripheralState? = nil,
        includeCurrentConnectionInstanceID: Bool = true
    ) {
        reportDiagnostic(
            .callbackRejected,
            trigger: callback,
            actionReason: reason,
            peripheralStateOverride: peripheralStateOverride,
            includeCurrentConnectionInstanceID: includeCurrentConnectionInstanceID
        )
    }

    private func beginRecoveryDiagnosticIfNeeded(trigger: String = "disconnect") {
        guard let preparedSession else { return }
        guard recoveryAttemptState.context == nil else {
            pendingRecoveryDiagnostic = nil
            return
        }
        let originalTrigger = pendingRecoveryDiagnostic?.trigger ?? trigger
        let startedAt = pendingRecoveryDiagnostic?.startedAt ?? Date()
        let candidate = LibreWatchRecoveryAttemptContext(
            originalTrigger: originalTrigger,
            startedAt: startedAt,
            generation: connectionTiming.generation,
            sessionID: preparedSession.id,
            sensorIdentity: preparedSession.redactedIdentity()
        )
        guard let attempt = recoveryAttemptState.begin(candidate) else { return }
        pendingRecoveryDiagnostic = nil
        LibreWatchSessionStore.saveRecoveryAttempt(recoveryAttemptState)
        reportDiagnostic(.recoveryStarted, trigger: originalTrigger, attempt: attempt)
    }

    private func reportRecoveryFailureIfNeeded() {
        guard let attempt = recoveryAttemptState.reportFailure() else { return }
        LibreWatchSessionStore.saveRecoveryAttempt(recoveryAttemptState)
        reportDiagnostic(.recoveryFailed, trigger: attempt.originalTrigger, attempt: attempt)
    }

    private func reportRecoverySuccessIfNeeded() {
        pendingRecoveryDiagnostic = nil
        guard let attempt = recoveryAttemptState.finishSuccess() else { return }
        LibreWatchSessionStore.saveRecoveryAttempt(recoveryAttemptState)
        reportDiagnostic(.recoverySucceeded, trigger: attempt.originalTrigger, attempt: attempt)
    }

    private func invalidateRecoveryAttempt() {
        pendingRecoveryDiagnostic = nil
        recoveryAttemptState.invalidate()
        LibreWatchSessionStore.saveRecoveryAttempt(recoveryAttemptState)
    }

    private func handleDisconnectOnce(
        peripheral: CBPeripheral,
        isReconnecting: Bool,
        disconnectedAt: Date,
        error: Error?,
        reconnectObservationSource: LibreWatchReconnectObservationSource
    ) {
        guard peripheral === sensorPeripheral else { return }
        guard disconnectGate.accept() else {
            reportRejectedCallback(
                reconnectObservationSource == .modernCallback
                    ? "didDisconnectModern" : "didDisconnectLegacy",
                reason: "disconnectAlreadyHandled"
            )
            return
        }
        handleDisconnect(
            peripheral: peripheral,
            isReconnecting: isReconnecting,
            disconnectedAt: disconnectedAt,
            error: error,
            reconnectObservationSource: reconnectObservationSource
        )
    }

    private func startHealthMonitoring() {
        guard healthTimer == nil else { return }

        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            self?.evaluateConnectionHealth(at: Date(), fromTimer: true)
        }
        RunLoop.main.add(timer, forMode: .common)
        healthTimer = timer
    }

    private func batteryLevel() -> Double? {
        let device = WKInterfaceDevice.current()
        device.isBatteryMonitoringEnabled = true
        let value = Double(device.batteryLevel)
        return value >= 0 && value <= 1 ? value : nil
    }

    private func logBattery(reason: String, at date: Date = Date()) {
        let level = batteryLevel()
        lastBatteryLogAt = date
        reportDiagnostic(.lifecycleChanged, trigger: "watchBattery", at: date,
                         actionReason: reason, batteryLevel: level)
    }

    private func recordHealthTimerTick(at date: Date) {
        guard watchState?.libreWatchOwnership == .watch else { return }
        if healthTickWindowStartedAt == nil { healthTickWindowStartedAt = date }
        while let startedAt = healthTickWindowStartedAt,
              date.timeIntervalSince(startedAt) >= 10 * 60 {
            let windowEnd = startedAt.addingTimeInterval(10 * 60)
            reportDiagnostic(.lifecycleChanged, trigger: "healthTimerWindow",
                             at: windowEnd, healthTimerTicks: healthTicksInWindow)
            healthTickWindowStartedAt = windowEnd
            healthTicksInWindow = 0
        }
        healthTicksInWindow += 1
        if lastBatteryLogAt.map({ date.timeIntervalSince($0) >= 15 * 60 }) ?? true {
            logBattery(reason: "quarterHour", at: date)
        }
        if workoutSession != nil, let level = batteryLevel(),
           LibreWatchRuntimePolicy.shouldStop(ownership: .watch, batteryLevel: level) {
            reportDiagnostic(.lifecycleChanged, trigger: "workoutLowBattery",
                             at: date, batteryLevel: level)
            userInitiatedRuntimeStart = false
            workoutRestartPending = false
            stopWorkout(reason: "lowBattery")
        }
    }

    private func checkWorkoutAvailability(at date: Date) {
        guard let session = workoutSession, workoutStoppingReason == nil,
              LibreWatchRuntimePolicy.workoutNonRunningIsOverdue(
                  sinceUptime: workoutNonRunningSinceUptime, nowUptime: monotonicNow
              ) else { return }
        if session.state == .running {
            // HealthKit may have changed state before its delegate callback arrived.
            workoutNonRunningSinceUptime = nil
            setRuntimeKind(.workout, reason: "runningStateObserved")
            reportDiagnostic(.lifecycleChanged, trigger: "workoutRunningWithoutCallback", at: date)
            reconcileRecoveryState(at: date, source: .sceneActivation)
            resumeDirectReceptionIfOwned(allowsEventDrivenStart: true)
        } else {
            reportDiagnostic(.lifecycleChanged, trigger: "workoutUnavailableTimeout",
                             at: date, actionReason: String(describing: session.state))
            stopWorkout(reason: "workoutUnavailable")
        }
    }

    private func flushHealthTimerWindow(reason: String) {
        guard let startedAt = healthTickWindowStartedAt else { return }
        reportDiagnostic(.lifecycleChanged, trigger: "healthTimerWindow",
                         actionReason: "partial:\(reason):\(Int(Date().timeIntervalSince(startedAt)))s",
                         healthTimerTicks: healthTicksInWindow)
        healthTickWindowStartedAt = nil
        healthTicksInWindow = 0
    }

    private func evaluateConnectionHealth(at date: Date, fromTimer: Bool = false) {
        if fromTimer { recordHealthTimerTick(at: date) }
        checkWorkoutAvailability(at: date)
        currentReconcileSource = .healthTimer
        // This existing timer also runs while the visible app has returned the sensor.
        // Retry transport independently of BLE ownership, without another timer/outbox.
        watchState?.retryPendingLibreDeliveries(
            at: date, executionIsAvailable: applicationIsActive || runtimeIsRunning
        )
        watchState?.refreshDirectLibreReadingFreshness(at: date)
        if connectionTiming.phase == .cancelling {
            evaluateCancellation()
            return
        }
        if let sensorPeripheral {
            normalizeObservedLink(sensorPeripheral, at: date)
            if connectionTiming.phase != .receiving {
                reconcileRecoveryState(at: date, source: .healthTimer)
            }
        }

        guard timedRecoveryIsAllowed,
              !deliberatelyDisconnecting, !scanAfterReconnectCancellation,
              let sensorPeripheral,
              sensorPeripheral.state == .connected,
              connectionTiming.phase == .receiving
        else { return }

        // Measurement age remains wall-clock UI state. Technical recovery uses only this
        // cumulative execution budget, which was paused before suspension and resumes here.
        connectionTiming.ensureReceivingBudget(
            at: date,
            timeout: receivingExecutionBudget,
            executionIsAvailable: true,
            monotonicTime: monotonicNow
        )
        scheduleReconnectFallback(for: sensorPeripheral)
    }

    deinit {
        reconnectFallbackWorkItem?.cancel()
        healthTimer?.invalidate()
        if let extendedRuntimeSession, extendedRuntimeSession.state != .invalid {
            extendedRuntimeSession.invalidate()
        }
    }
}

extension LibreWatchDirectCollector: HKWorkoutSessionDelegate {
    func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState,
        date: Date
    ) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.workoutSession === workoutSession else { return }
            self.reportDiagnostic(.lifecycleChanged, trigger: "workoutStateChanged",
                                  at: date,
                                  actionReason: "\(fromState.rawValue)>\(toState.rawValue)")
            if toState == .ended {
                self.finishWorkout(workoutSession,
                                   reason: self.workoutStoppingReason ?? "unexpectedEnd")
            } else if toState == .running, self.workoutStoppingReason == nil {
                self.workoutNonRunningSinceUptime = nil
                self.setRuntimeKind(.workout, reason: "workoutRunning")
                self.reconcileRecoveryState(at: Date(), source: .sceneActivation)
                self.resumeDirectReceptionIfOwned(allowsEventDrivenStart: true)
            } else if toState == .paused, self.workoutStoppingReason == nil {
                self.workoutNonRunningSinceUptime = self.monotonicNow
                self.setRuntimeKind(.pausedWorkout, reason: "workoutPaused")
                if self.watchState?.libreWatchOwnership == .watch, !self.competingWorkoutStarted {
                    workoutSession.resume()
                }
            } else if toState == .stopped, self.workoutStoppingReason == nil {
                self.setRuntimeKind(.startingWorkout, reason: "workoutStopped")
                self.stopWorkout(reason: "unexpectedStop")
            }
        }
    }

    func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.workoutSession === workoutSession else { return }
            let nsError = error as NSError
            let otherWorkout = nsError.domain == HKErrorDomain &&
                nsError.code == HKError.Code.errorAnotherWorkoutSessionStarted.rawValue
            self.reportDiagnostic(.lifecycleChanged, trigger: "workoutFailed",
                                  errorDomain: nsError.domain, errorCode: nsError.code,
                                  actionReason: otherWorkout ? "anotherWorkoutStarted" : "workoutFailed")
            if otherWorkout { self.competingWorkoutStarted = true }
            self.stopWorkout(reason: otherWorkout ? "anotherWorkoutStarted" : "workoutFailed")
            if workoutSession.state == .ended {
                self.finishWorkout(workoutSession,
                                   reason: self.workoutStoppingReason ??
                                       (otherWorkout ? "anotherWorkoutStarted" : "workoutFailed"))
            }
        }
    }
}

extension LibreWatchDirectCollector: WKExtendedRuntimeSessionDelegate {
    func extendedRuntimeSessionDidStart(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        guard self.extendedRuntimeSession === extendedRuntimeSession,
              !extendedInvalidationForWorkoutRestartPending else { return }
        extendedRuntimeStartedAt = Date()
        setRuntimeKind(.extended, reason: "physicalTherapyStarted")
        reconcileRecoveryState(at: Date(), source: .extendedRuntimeStarted)
    }

    func extendedRuntimeSessionWillExpire(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        guard self.extendedRuntimeSession === extendedRuntimeSession else { return }
        // The system owns expiration. Do not create replacement sessions from the background.
        userInitiatedRuntimeStart = false
        currentReconcileSource = .extendedRuntimeWillExpire
        reportDiagnostic(.extendedRuntimeWillExpire, trigger: "extendedRuntimeWillExpire")
    }

    func extendedRuntimeSession(
        _ extendedRuntimeSession: WKExtendedRuntimeSession,
        didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason,
        error: Error?
    ) {
        guard self.extendedRuntimeSession === extendedRuntimeSession else { return }
        let runtimeDiagnostic = LibreWatchRuntimeDiagnostic(state: extendedRuntimeSession.state.rawValue,
            startedAt: extendedRuntimeStartedAt, expiresAt: extendedRuntimeSession.expirationDate,
            errorPresent: error != nil)
        let nsError = error.map { $0 as NSError }
        let errorDomain = nsError.map {
            $0.domain == WKExtendedRuntimeSessionErrorDomain ? "WKExtendedRuntimeSessionErrorDomain" : $0.domain
        }
        self.extendedRuntimeSession = nil
        extendedRuntimeStartedAt = nil
        let restartWorkout = extendedInvalidationForWorkoutRestartPending &&
            workoutRestartPending &&
            LibreWatchRuntimePolicy.mayRestartWorkout(
                afterCompetingWorkout: competingWorkoutStarted,
                applicationIsActive: applicationIsActive,
                ownership: watchState?.libreWatchOwnership ?? .iphone
            )
        extendedInvalidationForWorkoutRestartPending = false
        setRuntimeKind(.none, reason: "physicalTherapyInvalidated")
        frameGapTracker.runtimeDidInvalidate()
        userInitiatedRuntimeStart = false
        currentReconcileSource = .extendedRuntimeInvalidated
        reportDiagnostic(
            .extendedRuntimeInvalidated,
            trigger: "extendedRuntimeInvalidated",
            errorDomain: errorDomain,
            errorCode: nsError?.code,
            runtimeInvalidationReason: reason.rawValue,
            runtimeError: error?.localizedDescription,
            runtimeDiagnostic: runtimeDiagnostic
        )
        if restartWorkout {
            workoutRestartPending = false
            workoutStartFailed = false
            userInitiatedRuntimeStart = true
            reportDiagnostic(.lifecycleChanged, trigger: "workoutRestartAfterFallbackInvalidation")
        }
        reconcileRecoveryState(at: Date(), source: .extendedRuntimeInvalidated)
    }
}

extension LibreWatchDirectCollector: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let ownsDiagnostics = beginCoreBluetoothCallbackDiagnostics(.centralState)
        defer { finishCoreBluetoothCallbackDiagnostics(owner: ownsDiagnostics) }
        currentReconcileSource = .centralStateUpdate
        if central === centralManager, central.state != .poweredOn { discoveryHandoff.invalidate() }
        let diagnosticTrigger: String
        switch central.state {
        case .poweredOn:
            bluetoothStateText = "POWERED ON"
            diagnosticTrigger = "centralPoweredOn"
        case .poweredOff:
            bluetoothStateText = "POWERED OFF"
            diagnosticTrigger = "centralPoweredOff"
        case .unauthorized:
            bluetoothStateText = "UNAUTHORIZED"
            diagnosticTrigger = "centralUnauthorized"
        case .unsupported:
            bluetoothStateText = "UNSUPPORTED"
            diagnosticTrigger = "centralUnsupported"
        case .resetting:
            bluetoothStateText = "RESETTING"
            diagnosticTrigger = "centralResetting"
        case .unknown:
            bluetoothStateText = "UNKNOWN"
            diagnosticTrigger = "centralUnknown"
        @unknown default:
            bluetoothStateText = "UNKNOWN"
            diagnosticTrigger = "centralUnknown"
        }
        reportCoreBluetoothCallback(diagnosticTrigger)

        if central.state == .poweredOn || connectionTiming.phase == .cancelling {
            reconcileRecoveryState(at: Date(), source: .centralStateUpdate)
        }
    }

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        let ownsDiagnostics = beginCoreBluetoothCallbackDiagnostics(.restoration)
        defer { finishCoreBluetoothCallbackDiagnostics(owner: ownsDiagnostics) }
        currentReconcileSource = .stateRestoration
        discoveryHandoff.invalidate()
        reportCoreBluetoothCallback("willRestoreState")
        guard watchState?.libreWatchOwnership == .watch,
              let peripherals = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral],
              let preparedSession
        else { return }

        let selection = LibreWatchRestoredPeripheralSelection.select(
            observedNames: peripherals.map(\.name),
            expectedSession: preparedSession
        )
        guard case let .match(index) = selection else {
            let rejectionReason: String
            switch selection {
            case .unresolved: rejectionReason = "restoredIdentityUnresolved"
            case .mismatch: rejectionReason = "restoredIdentityMismatch"
            case .ambiguous: rejectionReason = "restoredIdentityAmbiguous"
            case .match: return
            }
            reportRejectedCallback("willRestoreState", reason: rejectionReason)
            // These objects came from this central's old restoration state but do not carry
            // enough observed identity to reconnect safely. Cancel any live link and return to
            // the existing exact-name scan without changing the persisted NFC session.
            for peripheral in peripherals where peripheral.state != .disconnected {
                reportBluetoothAction(
                    "cancel", reason: rejectionReason,
                    peripheralStateOverride: observedState(of: peripheral),
                    includeCurrentConnectionInstanceID: false
                )
                central.cancelPeripheralConnection(peripheral)
            }
            cancelReconnectFallback()
            connectionTiming.invalidate()
            invalidateRestoration()
            setupService = nil
            writeCharacteristic = nil
            receiveCharacteristic = nil
            sensorPeripheral = nil
            matchedPeripheralName = nil
            currentConnectionAcceptedAt = nil
            connectionInstance.retire()
            scanIsPending = true
            beginScanningIfPossible(allowsEventDrivenStart: true)
            return
        }
        let restored = peripherals[index]
        for otherIndex in LibreWatchRestoredPeripheralSelection.unselectedIndices(
            count: peripherals.count,
            selectedIndex: index
        ) where peripherals[otherIndex].state != .disconnected {
            reportBluetoothAction(
                "cancel", reason: "restoredNonSelectedPeripheral",
                peripheralStateOverride: observedState(of: peripherals[otherIndex]),
                includeCurrentConnectionInstanceID: false
            )
            central.cancelPeripheralConnection(peripherals[otherIndex])
        }

        sensorPeripheral = restored
        matchedPeripheralName = restored.name
        restored.delegate = self
        scanIsPending = false
        central.stopScan()
        installRestoredConnection(restored, session: preparedSession)
        let restoredState = observedState(of: restored)
        if restoredState == .connected { connectionInstance.acceptConnectedRestoration() }
        reportCoreBluetoothCallback(
            "restorationAccepted",
            peripheralStateOverride: restoredState
        )

        switch restored.state {
        case .connected:
            continueRestoredConnectionIfPossible(for: restored)
            return
        case .connecting:
            systemAutoReconnectIsActive = true
            prepareRestoredConnectionAttemptIfNeeded(
                for: restored,
                systemIsReconnecting: true
            )
            state.reconnecting(error: nil)
        case .disconnected:
            systemAutoReconnectIsActive = false
            prepareRestoredConnectionAttemptIfNeeded(
                for: restored,
                systemIsReconnecting: false
            )
            state.reconnecting(error: nil)
        case .disconnecting:
            systemAutoReconnectIsActive = false
            prepareRestoredConnectionAttemptIfNeeded(
                for: restored,
                systemIsReconnecting: false
            )
            state.reconnecting(error: nil)
        @unknown default:
            systemAutoReconnectIsActive = false
            prepareRestoredConnectionAttemptIfNeeded(
                for: restored,
                systemIsReconnecting: false
            )
            state.reconnecting(error: nil)
        }
        reconcileRecoveryState(at: Date(), source: .stateRestoration)
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let ownsDiagnostics = beginCoreBluetoothCallbackDiagnostics(.discovery)
        defer { finishCoreBluetoothCallbackDiagnostics(owner: ownsDiagnostics) }
        guard central === centralManager else { return }
        // Record the actual matched advertisement before any deferred candidate is released.
        // This observation is independent of selection/reconnect policy and has no link ID.
        if let discovery = LibreWatchRSSIMonitor<CBPeripheral>.discovery(rssi: RSSI.intValue,
            peripheralName: peripheral.name,
            advertisedName: advertisementData[CBAdvertisementDataLocalNameKey] as? String,
            session: preparedSession, centralInstanceID: centralInstanceID,
            generation: connectionTiming.generation,
            ownership: watchState?.libreWatchOwnership ?? .iphone,
            bluetoothIsPoweredOn: central.state == .poweredOn, at: Date(), continuousSeconds: rssiMonotonicNow) {
            reportRSSI(discovery)
        }
        let retiredIsReleased = releaseRetiredPeripheralIfDisconnected()
        let outcome = discoveryHandoff.didDiscover(
            peripheral,
            peripheralName: peripheral.name,
            advertisedName: advertisementData[CBAdvertisementDataLocalNameKey] as? String,
            rssi: RSSI.intValue,
            context: discoveryContext(using: central),
            retiredPeripheralIsReleased: retiredIsReleased,
            isDisconnected: { $0.state == .disconnected },
            connect: {
                self.reportCoreBluetoothCallback("didDiscoverConfirmedSensor",
                    peripheralStateOverride: self.observedState(of: $0.peripheral),
                    includeCurrentConnectionInstanceID: false)
                self.connectDiscoveredSensor($0, using: central)
            }
        )
        // Keep the existing selection diagnostics; every confirmed RSSI observation is above.
        if outcome == .deferred {
            reportCoreBluetoothCallback(
                "didDiscoverDeferredSensor",
                peripheralStateOverride: observedState(of: peripheral),
                includeCurrentConnectionInstanceID: false
            )
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        let ownsDiagnostics = beginCoreBluetoothCallbackDiagnostics(.connect)
        defer { finishCoreBluetoothCallbackDiagnostics(owner: ownsDiagnostics) }
        let connectedAt = Date()
        let callbackIsCurrent = peripheral === sensorPeripheral
        if callbackIsCurrent {
            connectionInstance.acceptDidConnect()
        }
        currentReconcileSource = .didConnect
        reportCoreBluetoothCallback(
            "didConnect",
            peripheralStateOverride: observedState(of: peripheral),
            includeCurrentConnectionInstanceID: callbackIsCurrent
        )
        guard callbackIsCurrent else {
            reportRejectedCallback(
                "didConnect", reason: "notCurrentPeripheral",
                peripheralStateOverride: observedState(of: peripheral),
                includeCurrentConnectionInstanceID: false
            )
            reportBluetoothAction(
                "cancel", reason: "unexpectedPeripheralConnected",
                peripheralStateOverride: observedState(of: peripheral),
                includeCurrentConnectionInstanceID: false
            )
            central.cancelPeripheralConnection(peripheral)
            return
        }
        prepareForExpectedDisconnectCallback()
        if scanAfterReconnectCancellation || deliberatelyDisconnecting {
            reportBluetoothAction("cancel", reason: "connectionArrivedDuringCancellation")
            central.cancelPeripheralConnection(peripheral)
            return
        }
        systemAutoReconnectIsActive = false
        scanIsPending = false
        central.stopScan()
        guard identityAndOwnershipAreConfirmed(for: peripheral) else {
            reportBluetoothAction("cancel", reason: "connectionIdentityOrOwnershipMismatch")
            central.cancelPeripheralConnection(peripheral)
            return
        }
        currentConnectionAcceptedAt = connectedAt
        guard eventDrivenRecoveryIsAllowed else { return }
        let wasCurrentRestoration = restorationBelongsToCurrentSession(for: peripheral)
        let interruptedPhase = connectionTiming.phase
        let startedUnobservedConnectionGeneration = connectionTiming.acceptDidConnect(
            at: connectedAt,
            applicationIsActive: applicationIsActive,
            executionIsAvailable: timedRecoveryIsAllowed,
            monotonicTime: monotonicNow
        )
        serviceDiscoveryFence.begin(
            generation: connectionTiming.generation,
            interruptedServiceDiscovery:
                startedUnobservedConnectionGeneration && interruptedPhase == .services
        )
        if startedUnobservedConnectionGeneration {
            setupGeneration = nil
            setupService = nil
            writeCharacteristic = nil
            receiveCharacteristic = nil
            resetFrameAssembler()
            if wasCurrentRestoration {
                restorationState?.beginConnectionGeneration(connectionTiming.generation)
            }
        }
        // Accept the connection before consulting any old deadline. GATT gets its own clock.
        if restorationBelongsToCurrentSession(for: peripheral) {
            continueRestoredConnectionIfPossible(for: peripheral)
        } else {
            beginSetup(for: peripheral)
        }
        if pendingRecoveryDiagnostic != nil {
            beginRecoveryDiagnosticIfNeeded()
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        let ownsDiagnostics = beginCoreBluetoothCallbackDiagnostics(.failedConnect)
        defer { finishCoreBluetoothCallbackDiagnostics(owner: ownsDiagnostics) }
        currentReconcileSource = .didFailToConnect
        let callbackIsCurrent = peripheral === sensorPeripheral
        reportCoreBluetoothCallback(
            "didFailToConnect",
            error: error,
            peripheralStateOverride: observedState(of: peripheral),
            includeCurrentConnectionInstanceID: callbackIsCurrent
        )
        if peripheral === retiredPeripheral {
            _ = releaseRetiredPeripheralIfDisconnected()
            return
        }
        guard peripheral === sensorPeripheral else {
            reportRejectedCallback(
                "didFailToConnect", reason: "notCurrentPeripheral",
                peripheralStateOverride: observedState(of: peripheral),
                includeCurrentConnectionInstanceID: false
            )
            return
        }
        if scanAfterReconnectCancellation || deliberatelyDisconnecting {
            evaluateCancellation(allowsEventDrivenStart: true)
            return
        }
        // Ignore callbacks belonging to retired setup/receiving phases or an ongoing newer attempt.
        guard connectionTiming.phase == .connection, peripheral.state == .disconnected,
              identityAndOwnershipAreConfirmed(for: peripheral) else { return }
        beginRecoveryDiagnosticIfNeeded(trigger: "didFailToConnect")
        systemAutoReconnectIsActive = false
        cancelReconnectFallback()

        state.reconnecting(error: bluetoothErrorDescription(error))
        guard eventDrivenRecoveryIsAllowed,
              watchState?.libreWatchOwnership == .watch,
              peripheral === sensorPeripheral
        else { return }

        // A delegate callback is one bounded execution opportunity even without scene/runtime
        // timer access. An exhausted generation cannot silently wait forever: because this
        // callback confirms the old peripheral is disconnected, retire it and start one exact-
        // sensor scan. A powered-off central has its explicit future poweredOn callback instead.
        switch connectionTiming.failedConnectionAction(
            at: Date(),
            bluetoothIsPoweredOn: central.state == .poweredOn,
            monotonicTime: monotonicNow
        ) {
        case .retryConfirmedPeripheral:
            connect(peripheral, using: central)
        case .scanConfirmedSensor:
            scheduleRescan(allowsEventDrivenStart: true)
        case .waitForBluetooth:
            break
        }
    }

    func centralManager(
        _: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        let ownsDiagnostics = beginCoreBluetoothCallbackDiagnostics(.disconnectLegacy)
        defer { finishCoreBluetoothCallbackDiagnostics(owner: ownsDiagnostics) }
        let observedState = observedState(of: peripheral)
        let callbackIsCurrent = peripheral === sensorPeripheral && peripheral !== retiredPeripheral
        let inferredReconnect = observedState == .connecting
        reportCoreBluetoothCallback(
            "didDisconnectLegacy",
            error: error,
            isReconnecting: inferredReconnect,
            source: .didDisconnect,
            peripheralStateOverride: observedState,
            includeCurrentConnectionInstanceID: callbackIsCurrent && observedState != .connected,
            reconnectObservationSource: .peripheralStateObservation
        )
        // This delegate callback is the system-provided execution opportunity. Complete the
        // transition now; a delayed main-queue work item may never run after suspension.
        if peripheral === retiredPeripheral {
            reportRejectedCallback(
                "didDisconnectLegacy", reason: "retiredPeripheral",
                peripheralStateOverride: observedState,
                includeCurrentConnectionInstanceID: false
            )
            _ = releaseRetiredPeripheralIfDisconnected()
            return
        }
        guard peripheral === sensorPeripheral else {
            reportRejectedCallback(
                "didDisconnectLegacy", reason: "notCurrentPeripheral",
                peripheralStateOverride: observedState,
                includeCurrentConnectionInstanceID: false
            )
            return
        }
        guard observedState != .connected else {
            reportRejectedCallback(
                "didDisconnectLegacy", reason: "linkAlreadyConnected",
                peripheralStateOverride: observedState,
                includeCurrentConnectionInstanceID: false
            )
            return
        }
        handleDisconnectOnce(
            peripheral: peripheral,
            isReconnecting: inferredReconnect,
            disconnectedAt: Date(),
            error: error,
            reconnectObservationSource: .peripheralStateObservation
        )
    }

    @available(watchOS 10.0, *)
    func centralManager(
        _: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        timestamp: CFAbsoluteTime,
        isReconnecting: Bool,
        error: Error?
    ) {
        let ownsDiagnostics = beginCoreBluetoothCallbackDiagnostics(.disconnectModern)
        defer { finishCoreBluetoothCallbackDiagnostics(owner: ownsDiagnostics) }
        let disconnectedAt = Date(timeIntervalSinceReferenceDate: timestamp)
        let observedState = observedState(of: peripheral)
        let callbackBelongsToCurrentConnection = peripheral === sensorPeripheral &&
            peripheral !== retiredPeripheral &&
            LibreWatchDisconnectTimestampPolicy.belongsToCurrentConnection(
                disconnectedAt: disconnectedAt,
                currentConnectionAcceptedAt: currentConnectionAcceptedAt,
                observedPeripheralState: observedState
            )
        reportCoreBluetoothCallback(
            "didDisconnectModern",
            error: error,
            isReconnecting: isReconnecting,
            source: .didDisconnect,
            peripheralStateOverride: observedState,
            includeCurrentConnectionInstanceID: callbackBelongsToCurrentConnection,
            reconnectObservationSource: .modernCallback
        )
        if peripheral === retiredPeripheral {
            reportRejectedCallback(
                "didDisconnectModern", reason: "retiredPeripheral",
                peripheralStateOverride: observedState,
                includeCurrentConnectionInstanceID: false
            )
            _ = releaseRetiredPeripheralIfDisconnected()
            return
        }
        guard peripheral === sensorPeripheral else {
            reportRejectedCallback(
                "didDisconnectModern", reason: "notCurrentPeripheral",
                peripheralStateOverride: observedState,
                includeCurrentConnectionInstanceID: false
            )
            return
        }
        guard callbackBelongsToCurrentConnection else {
            reportRejectedCallback(
                "didDisconnectModern", reason: "disconnectPredatesCurrentConnection",
                peripheralStateOverride: observedState,
                includeCurrentConnectionInstanceID: false
            )
            return
        }
        handleDisconnectOnce(
            peripheral: peripheral,
            isReconnecting: isReconnecting,
            disconnectedAt: disconnectedAt,
            error: error,
            reconnectObservationSource: .modernCallback
        )
    }
}

extension LibreWatchDirectCollector: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        let ownsDiagnostics = beginCoreBluetoothCallbackDiagnostics(.modifiedServices)
        defer { finishCoreBluetoothCallbackDiagnostics(owner: ownsDiagnostics) }
        currentReconcileSource = .gattCallback
        reportCoreBluetoothCallback(
            "didModifyServices",
            peripheralStateOverride: observedState(of: peripheral),
            includeCurrentConnectionInstanceID: peripheral === sensorPeripheral
        )
        guard peripheral === sensorPeripheral,
              LibreWatchRestoredObjectIdentity.containsCurrent(
                  invalidatedServices,
                  expected: setupService
              )
        else {
            reportRejectedCallback(
                "didModifyServices", reason: "unrelatedServiceInvalidation",
                peripheralStateOverride: observedState(of: peripheral),
                includeCurrentConnectionInstanceID: false
            )
            return
        }
        guard identityAndOwnershipAreConfirmed(for: peripheral),
              peripheral.state == .connected,
              !deliberatelyDisconnecting, !scanAfterReconnectCancellation,
              connectionTiming.phase != .cancelling
        else {
            reportRejectedCallback(
                "didModifyServices", reason: "serviceInvalidationNotActionable",
                peripheralStateOverride: observedState(of: peripheral),
                includeCurrentConnectionInstanceID: false
            )
            return
        }

        cancelReconnectFallback()
        invalidateRestoration()
        serviceDiscoveryFence.reset()
        setupService = nil
        writeCharacteristic = nil
        receiveCharacteristic = nil
        resetFrameAssembler()
        connectionTiming.beginSetup(
            at: Date(),
            startingAt: .services,
            retiringCurrentGeneration: true,
            executionIsAvailable: timedRecoveryIsAllowed,
            monotonicTime: monotonicNow
        )
        setupGeneration = connectionTiming.generation
        state.connecting()
        reportBluetoothAction("discoverServices", reason: "serviceInvalidated")
        peripheral.discoverServices([CBUUID(string: Libre2WatchDirectConstants.serviceUUIDString)])
        beginRecoveryDiagnosticIfNeeded(trigger: "serviceInvalidated")
        scheduleReconnectFallback(for: peripheral)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let ownsDiagnostics = beginCoreBluetoothCallbackDiagnostics(.services)
        defer { finishCoreBluetoothCallbackDiagnostics(owner: ownsDiagnostics) }
        currentReconcileSource = .gattCallback
        reportCoreBluetoothCallback(
            "didDiscoverServices",
            error: error,
            peripheralStateOverride: observedState(of: peripheral),
            includeCurrentConnectionInstanceID: peripheral === sensorPeripheral
        )
        guard setupCallbackIsCurrent(peripheral, phase: .services) else {
            reportRejectedCallback(
                "didDiscoverServices", reason: "staleSetupGenerationOrPhase",
                peripheralStateOverride: observedState(of: peripheral),
                includeCurrentConnectionInstanceID: false
            )
            return
        }
        if serviceDiscoveryFence.mustRediscoverBeforeAcceptingCallback(
            generation: connectionTiming.generation
        ) {
            reportRejectedCallback(
                "didDiscoverServices", reason: "serviceDiscoveryRequiresConfirmation",
                peripheralStateOverride: observedState(of: peripheral),
                includeCurrentConnectionInstanceID: false
            )
            reportBluetoothAction(
                "discoverServices", reason: "serviceDiscoveryConfirmation",
                peripheralStateOverride: observedState(of: peripheral)
            )
            peripheral.discoverServices([
                CBUUID(string: Libre2WatchDirectConstants.serviceUUIDString)
            ])
            scheduleReconnectFallback(for: peripheral)
            return
        }
        if let error {
            failAndRescan(.serviceNotFound, error: error.localizedDescription)
            return
        }
        guard let service = peripheral.services?.first(where: {
            $0.uuid == CBUUID(string: Libre2WatchDirectConstants.serviceUUIDString)
        }) else {
            failAndRescan(.serviceNotFound, error: nil)
            return
        }

        recordSetupProgress(.services)
        if !LibreWatchRestoredObjectIdentity.isCurrent(service, expected: setupService) {
            setupService = service
            writeCharacteristic = nil
            receiveCharacteristic = nil
        }
        bindRestoredGATTObjects(from: peripheral)
        let missing = missingLibreCharacteristics()
        if missing.isEmpty {
            continueAfterCharacteristicsAreBound(for: peripheral, service: service)
            return
        }
        reportBluetoothAction("discoverCharacteristics", reason: "serviceDiscoveryCompleted")
        peripheral.discoverCharacteristics(missing, for: service)
        scheduleReconnectFallback(for: peripheral)
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        let ownsDiagnostics = beginCoreBluetoothCallbackDiagnostics(.characteristics)
        defer { finishCoreBluetoothCallbackDiagnostics(owner: ownsDiagnostics) }
        currentReconcileSource = .gattCallback
        reportCoreBluetoothCallback(
            "didDiscoverCharacteristics",
            error: error,
            peripheralStateOverride: observedState(of: peripheral),
            includeCurrentConnectionInstanceID: peripheral === sensorPeripheral
        )
        guard setupCallbackIsCurrent(peripheral, phase: .characteristics),
              LibreWatchRestoredObjectIdentity.isCurrent(service, expected: setupService) else {
            reportRejectedCallback(
                "didDiscoverCharacteristics", reason: "staleSetupGenerationOrService",
                peripheralStateOverride: observedState(of: peripheral),
                includeCurrentConnectionInstanceID: false
            )
            return
        }
        if let error {
            failAndRescan(.characteristicNotFound, error: error.localizedDescription)
            return
        }

        for characteristic in service.characteristics ?? [] {
            switch characteristic.uuid.uuidString.uppercased() {
            case Libre2WatchDirectConstants.writeCharacteristicUUIDString:
                writeCharacteristic = characteristic
            case Libre2WatchDirectConstants.receiveCharacteristicUUIDString:
                receiveCharacteristic = characteristic
            default:
                break
            }
        }

        guard writeCharacteristic != nil, receiveCharacteristic != nil else {
            failAndRescan(.characteristicNotFound, error: nil)
            return
        }
        continueAfterCharacteristicsAreBound(for: peripheral, service: service)
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        let ownsDiagnostics = beginCoreBluetoothCallbackDiagnostics(.notifications)
        defer { finishCoreBluetoothCallbackDiagnostics(owner: ownsDiagnostics) }
        currentReconcileSource = .gattCallback
        reportCoreBluetoothCallback(
            "didUpdateNotificationState",
            error: error,
            peripheralStateOverride: observedState(of: peripheral),
            includeCurrentConnectionInstanceID: peripheral === sensorPeripheral
        )
        guard characteristic.uuid == CBUUID(string: Libre2WatchDirectConstants.receiveCharacteristicUUIDString),
              LibreWatchRestoredObjectIdentity.isCurrent(
                  characteristic,
                  expected: receiveCharacteristic
              ),
              setupCallbackIsCurrent(peripheral, phase: .notifications)
        else {
            reportRejectedCallback(
                "didUpdateNotificationState", reason: "staleCharacteristicOrSetupPhase",
                peripheralStateOverride: observedState(of: peripheral),
                includeCurrentConnectionInstanceID: false
            )
            return
        }
        guard error == nil, characteristic.isNotifying else {
            failAndRescan(.notificationSetupFailed, error: error?.localizedDescription)
            return
        }
        recordSetupProgress(.notifications)
        if var restorationState {
            restorationState.markUnlockRequested()
            self.restorationState = restorationState
        }
        guard let writeCharacteristic else {
            failAndRescan(.unlockWriteFailed, error: "Session or write channel is unavailable")
            return
        }
        writeUnlock(to: peripheral, characteristic: writeCharacteristic)
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didWriteValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        let ownsDiagnostics = beginCoreBluetoothCallbackDiagnostics(.unlock)
        defer { finishCoreBluetoothCallbackDiagnostics(owner: ownsDiagnostics) }
        currentReconcileSource = .gattCallback
        reportCoreBluetoothCallback(
            "didWriteUnlock",
            error: error,
            peripheralStateOverride: observedState(of: peripheral),
            includeCurrentConnectionInstanceID: peripheral === sensorPeripheral
        )
        guard characteristic.uuid == CBUUID(string: Libre2WatchDirectConstants.writeCharacteristicUUIDString),
              LibreWatchRestoredObjectIdentity.isCurrent(
                  characteristic,
                  expected: writeCharacteristic
              ),
              setupCallbackIsCurrent(peripheral, phase: .unlock)
        else {
            reportRejectedCallback(
                "didWriteUnlock", reason: "staleCharacteristicOrSetupPhase",
                peripheralStateOverride: observedState(of: peripheral),
                includeCurrentConnectionInstanceID: false
            )
            return
        }
        if let error {
            failAndRescan(.unlockWriteFailed, error: error.localizedDescription)
        } else {
            recordSetupProgress(.unlock)
            reportBluetoothAction("unlockCompleted", reason: "writeAcknowledged")
            setupGeneration = nil
            connectionTiming.recordReceivingProgress(
                at: Date(),
                timeout: receivingExecutionBudget,
                executionIsAvailable: timedRecoveryIsAllowed,
                monotonicTime: monotonicNow
            )
            markNotificationsActive()
            scheduleReconnectFallback(for: peripheral)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        let ownsDiagnostics = beginCoreBluetoothCallbackDiagnostics(.rssi)
        defer { finishCoreBluetoothCallbackDiagnostics(owner: ownsDiagnostics) }
        guard let result = rssiMonitor.complete(peripheral: peripheral,
            currentContext: currentRSSIContext(for: peripheral), rssi: RSSI.intValue,
            errorPresent: error != nil, at: Date(), continuousSeconds: rssiMonotonicNow) else { return }
        // A failed/stale RSSI request is diagnostic only. In particular, do not call the
        // notification-error handler or refresh frame/connection execution budgets here.
        reportRSSI(result, error: error)
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        let ownsDiagnostics = beginCoreBluetoothCallbackDiagnostics(.value)
        defer { finishCoreBluetoothCallbackDiagnostics(owner: ownsDiagnostics) }
        currentReconcileSource = .bleNotification
        guard characteristic.uuid == CBUUID(string: Libre2WatchDirectConstants.receiveCharacteristicUUIDString),
              LibreWatchRestoredObjectIdentity.isCurrent(
                  characteristic,
                  expected: receiveCharacteristic
              ),
              identityAndOwnershipAreConfirmed(for: peripheral),
              peripheral.state == .connected,
              !deliberatelyDisconnecting, !scanAfterReconnectCancellation
        else {
            if characteristic.uuid == CBUUID(string: Libre2WatchDirectConstants.receiveCharacteristicUUIDString) {
                reportRejectedCallback(
                    "didUpdateValue", reason: "staleCharacteristicGenerationOrOwnership",
                    peripheralStateOverride: observedState(of: peripheral),
                    includeCurrentConnectionInstanceID: false
                )
            }
            return
        }
        // The current, owned peripheral granted this execution opportunity. Drain data
        // already in the outbox even if this fragment is partial or downstream rejects it.
        // This grants no timer, scan, reconnect, handoff, or alarm-configuration work.
        defer { watchState?.retryPendingLibreReadingsAfterBLENotification(at: Date()) }
        frameGapTracker.notification()
        if let error {
            frameGapTracker.notificationError()
            resetFrameAssembler()
            let errorAction = notificationErrorAction(for: error)
            reportCoreBluetoothCallback(
                "didUpdateValue",
                error: error,
                classification: errorAction.diagnosticName,
                peripheralStateOverride: observedState(of: peripheral),
                includeCurrentConnectionInstanceID: peripheral === sensorPeripheral
            )
            switch errorAction {
            case .preserveConnectionNearBackgroundLimit:
                // This is a watchOS background-delivery budget warning, not corrupt Libre data.
                markNotificationsActive()
            case .preserveConnectionExceededBackgroundLimit:
                // The system may stop background deliveries until user interaction. Keep the
                // subscription/link intact; foreground execution-budget recovery remains finite.
                markNotificationsActive()
            case .recoverBluetoothLink:
                failAndRescan(.connectionFailed, error: bluetoothErrorDescription(error))
            }
            return
        }
        guard let fragment = characteristic.value, !fragment.isEmpty else {
            frameGapTracker.emptyCallback()
            resetFrameAssembler()
            return
        }

        let arrival = ContinuousClock.now
        let fragmentAt = Date()
        var assembledFrame = false
        do {
            let frame = try frameAssembler.append(fragment: fragment, at: fragmentAt, arrival: arrival)
            frameGapTracker.fragmentArrived(timedOut: frameAssembler.lastAppendTimedOut)
            guard let frame else {
                connectionTiming.notePartialFrame(until: frameAssembler.pendingDeadline,
                                                  at: fragmentAt, monotonicTime: monotonicNow)
                frameGapTracker.partialFragment(at: fragmentAt)
                return
            }
            assembledFrame = true
            guard let preparedSession else { return }
            let now = Date()
            let decrypted = try Libre2WatchDirectAlgorithms.decryptBLE(
                sensorUID: preparedSession.sensorUID,
                data: frame
            )
            let reading = try Libre2WatchDirectAlgorithms.parseDirectReading(
                decryptedData: decrypted,
                parameters: preparedSession.algorithmParameters,
                receivedAt: now
            )
            let payloadID = UUID()
            LibreWatchCallbackWorkProfiler.shared.correlate(decodedPayloadID: payloadID)
            if let gap = frameGapTracker.decoded(
                minute: reading.sensorTimeInMinutes,
                at: now,
                state: frameGapState(for: peripheral)
            ) {
                WatchDeliveryEvidenceStore.shared.record(
                    stage: .frameGap, sessionID: preparedSession.id,
                    measuredAt: now, sensorElapsedMinutes: reading.sensorTimeInMinutes,
                    outcome: "missingDecodedSensorMinutes", stream: .diagnostic, frameGap: gap
                )
            }
            WatchDeliveryEvidenceStore.shared.record(stage: .decoded, payloadID: payloadID,
                sessionID: preparedSession.id, measuredAt: reading.receivedAt,
                sensorElapsedMinutes: reading.sensorTimeInMinutes, outcome: "validDecryptedFrame")
            // BLE liveness is a property of the technically valid Libre frame, not of later
            // clinical ordering/deduplication. Refresh it before the payload acceptance gate.
            frameLiveness.validFrame(at: now)
            knownPeripheralRecovery.recordValidFrame(from: peripheral,
                observedName: matchedPeripheralName ?? peripheral.name, context: knownPeripheralRecoveryContext())
            recordRestoredStreamEvidence(for: peripheral)
            setupGeneration = nil
            cancelReconnectFallback()
            connectionTiming.receivedPacketOrEnabledNotifications(at: now)
            connectionTiming.recordReceivingProgress(
                at: now,
                timeout: receivingExecutionBudget,
                executionIsAvailable: timedRecoveryIsAllowed,
                monotonicTime: monotonicNow
            )
            markNotificationsActive()
            reportRecoverySuccessIfNeeded()
            reportFrameProgress(at: now)
            let wasAccepted = watchState?.submitLibreWatchReading(reading, payloadID: payloadID,
                afterSubmission: { [weak self, weak peripheral] durable in
                    guard durable, let self, let peripheral else { return }
                    self.scheduleRSSIAfterStoredReading(payloadID, peripheral: peripheral)
                }) == true
            scheduleReconnectFallback(for: peripheral)
            if wasAccepted {
                state.recordDirectReading(reading)
            } else if watchState == nil {
                WatchDeliveryEvidenceStore.shared.record(stage: .rejected, payloadID: payloadID,
                    sessionID: preparedSession.id, measuredAt: reading.receivedAt,
                    sensorElapsedMinutes: reading.sensorTimeInMinutes, outcome: "missingWatchState")
            }
        } catch {
            if assembledFrame {
                frameGapTracker.decodeFailure()
            } else {
                frameGapTracker.fragmentArrived(timedOut: frameAssembler.lastAppendTimedOut)
                frameGapTracker.assemblyFailure()
            }
            WatchDeliveryEvidenceStore.shared.record(stage: .rejected, sessionID: preparedSession?.id,
                outcome: "frameDecodeFailed:\(WatchDeliveryEvidenceStore.errorClass(error))")
            if !assembledFrame || !frameAssembler.recoverRejectedFramePrefix() {
                resetFrameAssembler()
            } else {
                connectionTiming.notePartialFrame(until: frameAssembler.pendingDeadline,
                                                  at: fragmentAt, monotonicTime: monotonicNow)
            }
            state.fail(.invalidFrame, error: error.localizedDescription)
            if frameLiveness.invalidFrame() {
                beginControlledSensorRecovery(
                    for: peripheral, error: "Three consecutive invalid Libre frames; reconnecting",
                    trigger: "invalidFrames"
                )
            }
        }
    }
}
