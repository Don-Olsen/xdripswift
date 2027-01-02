import CoreBluetooth
import Foundation
import os

#if canImport(CoreNFC)
import CoreNFC

/// One extra recovery per silent Libre 2 Plus stream. Only a verified radio frame
/// replenishes the retry budget. A write acknowledgement or a new connection cannot.
struct Libre2StreamStartup {
    static let timeout: Duration = .seconds(120)
    struct Attempt: Equatable {
        let id = UUID()
        let submittedAt = ContinuousClock.now
        let sensorUID: Data
        let patch: Data
        let counter: UInt16
    }

    private(set) var pending: Attempt?
    private var retriedSensor: Data?

    /// One extension at the ordinary retry point. Subsequent fragments cannot move this cutoff.
    static func retryDelay(deadline: ContinuousClock.Instant?, now: ContinuousClock.Instant) -> TimeInterval? {
        guard let deadline, deadline > now else { return nil }
        let remaining = now.duration(to: deadline).components
        return Double(remaining.seconds) + Double(remaining.attoseconds) / 1e18
    }

    static func supports(_ patch: Data) -> Bool {
        guard patch.count >= 6 else { return false }
        let type = LibreSensorType.type(patchInfo: patch.hexEncodedString().uppercased())
        return type == .libre2C6 || type == .libre27F
    }

    mutating func begin(sensorUID: Data, patch: Data, counter: UInt16) -> Attempt? {
        pending = nil
        guard retriedSensor != sensorUID, counter < .max, Self.supports(patch) else { return nil }
        pending = Attempt(sensorUID: sensorUID, patch: patch, counter: counter)
        return pending
    }

    mutating func invalidate() {
        pending = nil
    }

    mutating func receivedFrame(sensorUID: Data) {
        if pending?.sensorUID == sensorUID { pending = nil }
        if retriedSensor == sensorUID { retriedSensor = nil }
    }

    mutating func takeRetry(_ attempt: Attempt, sensorUID: Data?, patch: Data?, counter: UInt16,
                            owner: LibreWatchOwnership, phoneActive: Bool, suppressed: Bool) -> Bool {
        guard pending == attempt else { return false }
        pending = nil
        guard phoneActive, owner == .iphone, !suppressed, sensorUID == attempt.sensorUID,
              patch == attempt.patch, counter == attempt.counter else { return false }
        retriedSensor = attempt.sensorUID
        return true
    }
}

/// Serial BLE callbacks can enqueue work on main just before a handoff, NFC
/// change or teardown. A radio reconnect alone does not change delivery ownership.
final class Libre2DeliverySession {
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var owner: UUID?
    var watchID: UUID? {
        get { lock.withLock { owner } }
        set {
            lock.withLock {
                if owner != newValue { generation &+= 1 }
                owner = newValue
            }
        }
    }
    var phoneGeneration: UInt64? { lock.withLock { owner == nil ? generation : nil } }
    func invalidate() { lock.withLock { generation &+= 1 } }
    func accepts(_ captured: UInt64, sensorUID: Data, currentUID: Data?) -> Bool {
        currentUID == sensorUID && phoneGeneration == captured
    }
}

@objcMembers
class CGMLibre2Transmitter: BluetoothTransmitter, CGMTransmitter {
    // MARK: - properties
    
    /// service to be discovered
    private let CBUUID_Service_Libre2 = Libre2WatchDirectConstants.serviceUUIDString
    
    /// receive characteristic
    private let CBUUID_ReceiveCharacteristic_Libre2 = Libre2WatchDirectConstants.receiveCharacteristicUUIDString
    
    /// write characteristic
    private let CBUUID_WriteCharacteristic_Libre2 = Libre2WatchDirectConstants.writeCharacteristicUUIDString
    
    /// will be used to pass back bluetooth and cgm related events
    private(set) weak var cgmTransmitterDelegate: CGMTransmitterDelegate?
    
    /// CGMLibre2TransmitterDelegate
    public weak var cGMLibre2TransmitterDelegate: CGMLibre2TransmitterDelegate?
    
    /// is nonFixed enabled for the transmitter or not
    private var nonFixedSlopeEnabled: Bool
    
    /// for trace
    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryCGMLibre2)
    
    /// Reassembles complete Libre frames and clears each completed frame immediately.
    private var frameAssembler = Libre2FrameAssembler()
    private let deliverySession = Libre2DeliverySession()
    private var assemblingFor: UInt64?
    private var assemblingUID: Data?

    // Confined to bt.central, including the completion of a delayed check.
    private var startup = Libre2StreamStartup()
    private var startupCheck: Task<Void, Never>?

    /// A monotonic clock is used only to detect an incomplete frame assembly timeout.
    private let frameAssemblyClock = ContinuousClock()

    /// is the transmitter oop web enabled or not
    private var webOOPEnabled: Bool
    
    /// current sensor serial number, if nil then it's not known yet
    private var sensorSerialNumber: String?
    
    /// temp storage of libreSensorSerialNumber, value will be stored after NFC scanning, but possible there's no transmitter created yet (if this is a first scan for a new transmitter), so we can't store the serial number yet in coredata. As soon as transmitter is connected,  and if tempSensorSerialNumber is not nil, it will be sent to the delegate
    private var tempSensorSerialNumber: LibreSensorSerialNumber?
    
    // define libreNFC as NSObject, otherwise check on iOS14 wouuld need to be added.
    // it will be casted to LibreNFC when needed
    private var libreNFC: NSObject?
    
    /// sensor type
    private var libreSensorType: LibreSensorType?

    /// Bluetooth name selected from the NFC result. Newer 7F sensors advertise the returned
    /// MAC-derived name instead of the legacy "ABBOTT" + sensor serial number.
    private var expectedBluetoothNameFromNFC: String?

    /// Non-nil only while this exact sensor is deliberately owned by Apple Watch.
    private var watchOwnershipSessionID: UUID? {
        get { deliverySession.watchID }
        set { deliverySession.watchID = newValue }
    }

    /// Read-only presentation of the collector assigned to this transmitter.
    var displayedCollectorOwnership: LibreWatchOwnership {
        guard watchOwnershipSessionID != nil else { return .iphone }
        let owner = LibreWatchSessionStore.loadOwnership()
        return owner == .iphone ? .recovery : owner
    }

    /// The latest session identity generated from this transmitter's NFC data.
    private var preparedWatchSessionID: UUID?
    
    // MARK: - Initialization

    /// - parameters:
    ///     - address: if already connected before, then give here the address that was received during previous connect, if not give nil
    ///     - name : if already connected before, then give here the name that was received during previous connect, if not give nil
    ///     - bluetoothTransmitterDelegate : a bluetoothTransmitterDelegate
    ///     - cGMLibre2TransmitterDelegate : a CGMLibre2TransmitterDelegate
    ///     - sensorSerialNumber : optional, sensor serial number, should be set if already known from previous session
    ///     - cGMTransmitterDelegate : a CGMTransmitterDelegate
    ///     - webOOPEnabled : enabled or not, if nil then default false
    init(address: String?, name: String?, bluetoothTransmitterDelegate: BluetoothTransmitterDelegate, cGMLibre2TransmitterDelegate: CGMLibre2TransmitterDelegate, sensorSerialNumber: String?, cGMTransmitterDelegate: CGMTransmitterDelegate, nonFixedSlopeEnabled: Bool?, webOOPEnabled: Bool?) {
        // assign addressname and name or expected devicename
        // (actually this now isn't really necessary as for new devices, sensorSerialNumber will be nil and we'll update the superclass expectedName anyway after the NFC scan via the delegate)
        var newAddressAndName = BluetoothTransmitter.DeviceAddressAndName.notYetConnected(expectedName: "ABBOTT" + (sensorSerialNumber ?? ""))
        
        if let address = address {
            newAddressAndName = BluetoothTransmitter.DeviceAddressAndName.alreadyConnectedBefore(address: address, name: "ABBOTT" + (sensorSerialNumber ?? ""))
        }
        
        // initialize sensorSerialNumber
        self.sensorSerialNumber = sensorSerialNumber

        // assign CGMTransmitterDelegate
        cgmTransmitterDelegate = cGMTransmitterDelegate
        
        // assign cGMLibre2TransmitterDelegate
        self.cGMLibre2TransmitterDelegate = cGMLibre2TransmitterDelegate
        
        // initialize nonFixedSlopeEnabled
        self.nonFixedSlopeEnabled = nonFixedSlopeEnabled ?? false
        
        // initialize webOOPEnabled
        self.webOOPEnabled = webOOPEnabled ?? false

        let persistedOwnership = LibreWatchSessionStore.loadOwnership()
        let startupDecision = LibreWatchPhoneStartupDecision.resolve(
            persistedOwnership: persistedOwnership,
            persistedSession: LibreWatchSessionStore.loadSession(),
            activeSensorUID: UserDefaults.standard.libreSensorUID,
            activePatchInfo: UserDefaults.standard.librePatchInfo
        )
        preparedWatchSessionID = startupDecision.session?.id
        deliverySession.watchID = startupDecision.phoneConnectionIsBlocked
            ? startupDecision.session?.id
            : nil
        if persistedOwnership != startupDecision.ownership {
            LibreWatchSessionStore.saveOwnership(startupDecision.ownership)
        }

        super.init(
            addressAndName: newAddressAndName,
            CBUUID_Advertisement: nil,
            servicesCBUUIDs: [CBUUID(string: CBUUID_Service_Libre2)],
            CBUUID_ReceiveCharacteristic: CBUUID_ReceiveCharacteristic_Libre2,
            CBUUID_WriteCharacteristic: CBUUID_WriteCharacteristic_Libre2,
            bluetoothTransmitterDelegate: bluetoothTransmitterDelegate,
            initiallyPaused: startupDecision.phoneConnectionIsBlocked
        )

        let redactedIdentity = startupDecision.session?.redactedIdentity() ?? "Libre-none"
        trace(
            "Libre Watch startup ownership loaded: owner=%{public}@ sensor=%{public}@",
            log: log,
            category: ConstantsLog.categoryCGMLibre2,
            type: .info,
            startupDecision.ownership.rawValue,
            redactedIdentity
        )
        if startupDecision.phoneConnectionIsBlocked {
            trace(
                "iPhone Libre connection blocked before Core Bluetooth startup: sensor=%{public}@",
                log: log,
                category: ConstantsLog.categoryCGMLibre2,
                type: .info,
                redactedIdentity
            )
        } else {
            trace(
                "iPhone Libre connection enabled at Core Bluetooth startup: sensor=%{public}@",
                log: log,
                category: ConstantsLog.categoryCGMLibre2,
                type: .info,
                redactedIdentity
            )
        }
    }
    
    // MARK: - overriden  BluetoothTransmitter functions
    
    override func startScanning() -> BluetoothTransmitter.startScanningResult {
        guard watchOwnershipSessionID == nil else {
            return .other(reason: "Libre is currently owned by Apple Watch")
        }
        // For Libre 2, a user-requested scan starts with NFC because the NFC read enables
        // Bluetooth streaming and refreshes the unlock state before BLE reconnects.
        
        // create libreNFC instance and start session
        if NFCTagReaderSession.readingAvailable {
            // startScanning is getting called several times, but we must restrict launch of nfc scan to one single time, therefore check if libreNFC == nil
            if libreNFC == nil {
                // One explicit Libre Connect/Add request creates one NFC session. Log that user-level
                // milestone here, where the session is actually created, rather than in the repeated
                // Bluetooth scanning callbacks that can occur while iOS changes radio state.
                trace(
                    "starting Libre NFC sensor scan",
                    log: log,
                    category: ConstantsLog.categoryCGMLibre2,
                    type: .info,
                    troubleshooting: .standard(.cgm(source: .libre2, activity: .nfcScanStarted))
                )

                // NFC session creation must be on main thread
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    let libreNFC = LibreNFC(libreNFCDelegate: self)
                    self.libreNFC = libreNFC
                    libreNFC.startSession()
                }
            }
            
        } else {
            trace(
                "Libre NFC sensor scanning is unavailable on this device",
                log: log,
                category: ConstantsLog.categoryCGMLibre2,
                type: .error,
                troubleshooting: .standard(.cgm(source: .libre2, activity: .nfcUnavailable))
            )

            // delegate may touch UI/Core Data → ensure main thread
            DispatchQueue.main.async { [weak self] in
                self?.bluetoothTransmitterDelegate?.error(message: TextsLibreNFC.deviceMustSupportNFC)
            }
        }
        
        // start the NFC scan (not BLE scanning)
        return .nfcScanNeeded
    }

    override func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        resetStream()
        super.centralManager(central, didConnect: peripheral)

        guard watchOwnershipSessionID == nil else { return }
        
        if let sensorSerialNumber = tempSensorSerialNumber {
            // we need to send the sensorSerialNumber here. Possibly this is a new transmitter being scanned for, in which case the call to cGMLibre2TransmitterDelegate?.received(sensorSerialNumber: ..) in NFCTagReaderSessionDelegate functions wouldn't have stored the status in coredata, because it' doesn't find the transmitter, so let's store it again, at each connect, if not nil
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.cGMLibre2TransmitterDelegate?.received(serialNumber: sensorSerialNumber.serialNumber, from: self)
            }
            
            // set to nil so we don't send it again to the delegate when there's a new connect
            tempSensorSerialNumber = nil
            
            // Validate using the identity advertised by this sensor generation. Older Libre 2
            // sensors include their serial number in the Bluetooth name, while 7F sensors use
            // the MAC-derived name returned by the NFC enable-streaming command.
            if connectedDeviceMatchesScannedSensor(serialNumber: sensorSerialNumber) == false {
                DispatchQueue.main.async { [weak self] in
                    self?.bluetoothTransmitterDelegate?.error(message: TextsLibreNFC.connectedLibre2DoesNotMatchScannedLibre2)
                }
                
            } else {
                // user should be informed not to scan with the Libre app
                DispatchQueue.main.async { [weak self] in
                    self?.bluetoothTransmitterDelegate?.error(message: TextsLibreNFC.donotusethelibrelinkapp)
                }
            }
        }
    }

    override func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        resetStream()
        super.centralManager(central, didDisconnectPeripheral: peripheral, error: error)
    }

    override func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state != .poweredOn { resetStream() }
        super.centralManagerDidUpdateState(central)
    }

    private func resetStream() {
        assertOnCentral()
        startupCheck?.cancel()
        startupCheck = nil
        startup.invalidate()
        // Drop partial bytes on any disconnect. A completed and validated frame
        // queued on main still belongs to the same receiver and sensor.
        assemblingFor = nil
        assemblingUID = nil
        frameAssembler.reset()
    }

    override func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        // Keep signal monitoring and error reports. A single frame already has an
        // acceptance log, so don't synchronously write each encrypted fragment too.
        handleValueUpdate(peripheral, characteristic: characteristic, error: error, logPayload: false)

        guard watchOwnershipSessionID == nil, isSelectedPeripheral(peripheral),
              characteristic.uuid == CBUUID(string: CBUUID_ReceiveCharacteristic_Libre2) else { return }
        
        guard error == nil else { frameAssembler.reset(); return }
        // there should be already stored a value for libreSensorUID in the userdefaults at this moment, otherwise processing is not possible
        guard let libreSensorUID = UserDefaults.standard.libreSensorUID else {
            frameAssembler.reset()
            trace("in peripheral didUpdateValueFor but libreSensorUID is not known, no further processing", log: log, category: ConstantsLog.categoryCGMLibre2, type: .info)
            
            return
        }
        
        if let value = characteristic.value {
            processValue(value: value, sensorUID: libreSensorUID)
            
        } else {
            frameAssembler.reset()
            trace("in peripheral didUpdateValueFor, value is nil, no further processing", log: log, category: ConstantsLog.categoryCGMLibre2, type: .error)
        }
    }
    
    override func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard watchOwnershipSessionID == nil, isActiveStreamingConnection(peripheral) else { return }
        let started = ContinuousClock.now
        let defaults = UserDefaults.standard
        guard error == nil,
              let receive = service.characteristics?.first(where: { $0.uuid == CBUUID(string: CBUUID_ReceiveCharacteristic_Libre2) }),
              let write = service.characteristics?.first(where: { $0.uuid == CBUUID(string: CBUUID_WriteCharacteristic_Libre2) }),
              let uid = defaults.libreSensorUID, uid.count >= 6,
              let patch = defaults.librePatchInfo, patch.count >= 6 else {
            super.peripheral(peripheral, didDiscoverCharacteristicsFor: service, error: error)
            return
        }

        let suppressed = defaults.suppressUnLockPayLoad
        let inline = !suppressed && Libre2StreamStartup.supports(patch)
        if !inline {
            // Keep the normal subscription path for older sensors and passive listening.
            super.peripheral(peripheral, didDiscoverCharacteristicsFor: service, error: error)
        }

        let previous = defaults.libreActiveSensorUnlockCount
        guard previous < .max else {
            trace("Libre 2 streaming counter exhausted", log: log, category: ConstantsLog.categoryCGMLibre2, type: .error)
            return
        }
        let counter = previous + 1
        if !inline { defaults.libreActiveSensorUnlockCount = counter }

        if !suppressed {
            let command = Data(Libre2BLEUtilities.streamingUnlockPayload(
                sensorUID: uid, info: patch, enableTime: defaults.libreActiveSensorUnlockCode, unlockCount: counter
            ))
            if inline {
                // Explicit Watch return may resume this queue before the persisted owner
                // changes. Use live ownership and radio state here, both stores for a retry.
                guard watchOwnershipSessionID == nil,
                      startStreamingInline(on: peripheral, receive: receive, write: write, command: command) else { return }
                let elapsed = started.duration(to: .now)
                defaults.libreActiveSensorUnlockCount = counter
                checkFirstFrame(on: peripheral, uid: uid, patch: patch, counter: counter)
                trace("Libre 2 Plus subscribe and start submitted, setup elapsed %{public}@",
                      log: log, category: ConstantsLog.categoryCGMLibre2, type: .info,
                      elapsed.description)
            } else {
                _ = writeDataToPeripheral(data: command, type: .withResponse)
            }
        }
        _ = prepareCurrentSensorForWatch()
    }

    private func checkFirstFrame(on peripheral: CBPeripheral, uid: Data, patch: Data, counter: UInt16) {
        startupCheck?.cancel()
        guard let attempt = startup.begin(sensorUID: uid, patch: patch, counter: counter) else { return }
        let deadline = attempt.submittedAt.advanced(by: Libre2StreamStartup.timeout)
        startupCheck = Task { [weak self, weak peripheral] in
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            // When iOS resumes us, give queued callbacks and a partial frame one assembly
            // window to finish. Recheck the attempt even if cancellation raced the wake.
            self?.runOnCentralQueue(after: 3) { [weak self, weak peripheral] in
                guard let self, let peripheral else { return }
                self.retrySilentStream(attempt, peripheral: peripheral, canWaitForFrame: true)
            }
        }
    }

    private func retrySilentStream(_ attempt: Libre2StreamStartup.Attempt, peripheral: CBPeripheral,
                                   canWaitForFrame: Bool) {
        assertOnCentral()
        guard startup.pending == attempt else { return }
        let defaults = UserDefaults.standard
        let active = watchOwnershipSessionID == nil && isActiveStreamingConnection(peripheral)
        if canWaitForFrame, active, assemblingFor == deliverySession.phoneGeneration,
           assemblingUID == attempt.sensorUID,
           let delay = Libre2StreamStartup.retryDelay(deadline: frameAssembler.pendingDeadline, now: .now) {
            runOnCentralQueue(after: delay) { [weak self, weak peripheral] in
                guard let self, let peripheral else { return }
                self.retrySilentStream(attempt, peripheral: peripheral, canWaitForFrame: false)
            }
            return
        }
        guard startup.takeRetry(attempt, sensorUID: defaults.libreSensorUID,
                                patch: defaults.librePatchInfo, counter: defaults.libreActiveSensorUnlockCount,
                                owner: LibreWatchSessionStore.loadOwnership(), phoneActive: active,
                                suppressed: defaults.suppressUnLockPayLoad) else { return }
        // Normal disconnect handling honours a subsequent handoff or manual removal.
        disconnect()
        trace("Libre 2 Plus first frame missing, requested one reconnect", log: log,
              category: ConstantsLog.categoryCGMLibre2, type: .info)
    }

    override func prepareForRelease() {
        deliverySession.invalidate()
        runOnCentralQueue { self.resetStream() }
        super.prepareForRelease()
        // Libre2-specific transient state cleanup
        let tearDown = {
            self.tempSensorSerialNumber = nil
            self.libreNFC = nil
            self.libreSensorType = nil
            self.expectedBluetoothNameFromNFC = nil
        }
        if Thread.isMainThread {
            tearDown()
        } else {
            DispatchQueue.main.sync(execute: tearDown)
        }
    }

    // MARK: - helpers

    /// Builds a reusable Watch session from the already persisted NFC setup. This lets an
    /// upgraded app prepare the current sensor without asking the user to scan it again.
    @nonobjc func prepareCurrentSensorForWatch() -> LibreWatchDirectSession? {
        guard let sensorUID = UserDefaults.standard.libreSensorUID,
              let patchInfo = UserDefaults.standard.librePatchInfo,
              let sensorType = LibreSensorType.type(patchInfo: patchInfo.hexEncodedString().uppercased()),
              sensorType == .libre2C6 || sensorType == .libre27F,
              let sensorSerialNumber,
              let parameters = UserDefaults.standard.libre1DerivedAlgorithmParameters,
              parameters.serialNumber.caseInsensitiveCompare(sensorSerialNumber) == .orderedSame
        else { return nil }

        let expectedPeripheralName: String
        if sensorType.usesMacAddressAsBluetoothName {
            guard let candidate = expectedBluetoothNameFromNFC ?? deviceName,
                  candidate.count == 12
            else { return nil }
            expectedPeripheralName = candidate
        } else {
            expectedPeripheralName = "ABBOTT" + sensorSerialNumber
        }

        let watchParameters = LibreWatchAlgorithmParameters(
            slopeSlope: parameters.slope_slope,
            slopeOffset: parameters.slope_offset,
            offsetSlope: parameters.offset_slope,
            offsetOffset: parameters.offset_offset,
            extraSlope: parameters.extraSlope,
            extraOffset: parameters.extraOffset,
            sensorSerialNumber: parameters.serialNumber
        )

        let candidate = LibreWatchDirectSession(
            sensorUID: sensorUID,
            patchInfo: patchInfo,
            sensorSerialNumber: sensorSerialNumber,
            sensorTypeRawValue: sensorType.rawValue,
            expectedPeripheralName: expectedPeripheralName,
            unlockCode: UserDefaults.standard.libreActiveSensorUnlockCode,
            unlockCount: UserDefaults.standard.libreActiveSensorUnlockCount,
            algorithmParameters: watchParameters
        )
        guard candidate.isValid else { return nil }

        let session: LibreWatchDirectSession
        if let stored = LibreWatchSessionStore.loadSession(), stored.representsSameSensor(as: candidate) {
            session = LibreWatchDirectSession(
                id: stored.id,
                createdAt: stored.createdAt,
                sensorUID: candidate.sensorUID,
                patchInfo: candidate.patchInfo,
                sensorSerialNumber: candidate.sensorSerialNumber,
                sensorTypeRawValue: candidate.sensorTypeRawValue,
                expectedPeripheralName: candidate.expectedPeripheralName,
                unlockCode: candidate.unlockCode,
                unlockCount: max(stored.unlockCount, candidate.unlockCount),
                algorithmParameters: candidate.algorithmParameters
            )
        } else {
            session = candidate
            LibreWatchSessionStore.saveOwnership(.iphone)
        }

        preparedWatchSessionID = session.id
        LibreWatchSessionStore.saveSession(session)
        NotificationCenter.default.post(name: .libreWatchDirectSessionPrepared, object: session)
        return session
    }

    @nonobjc func canReleaseSensorToWatch(_ session: LibreWatchDirectSession) -> Bool {
        guard session.isValid,
              watchOwnershipSessionID == nil,
              preparedWatchSessionID == nil || preparedWatchSessionID == session.id,
              UserDefaults.standard.libreSensorUID == session.sensorUID,
              UserDefaults.standard.librePatchInfo == session.patchInfo,
              sensorSerialNumber?.caseInsensitiveCompare(session.sensorSerialNumber) == .orderedSame
        else { return false }
        return true
    }

    @nonobjc func releaseSensorToWatch(
        _ session: LibreWatchDirectSession,
        completion: @escaping (Bool) -> Void
    ) {
        guard canReleaseSensorToWatch(session) else {
            completion(false)
            return
        }
        preparedWatchSessionID = session.id
        watchOwnershipSessionID = session.id
        pauseConnectionWithoutReconnect { [weak self] in
            guard let self else {
                completion(false)
                return
            }
            trace(
                "iPhone Libre connection released and blocked for Watch: sensor=%{public}@",
                log: self.log,
                category: ConstantsLog.categoryCGMLibre2,
                type: .info,
                session.redactedIdentity()
            )
            completion(true)
        }
    }

    /// An offline claim may be retried after the phone restarted with a persisted
    /// release in progress. Even then, confirm the native disconnect before acknowledging.
    @nonobjc func reconcileOfflineSensorRelease(
        _ session: LibreWatchDirectSession,
        completion: @escaping (Bool) -> Void
    ) {
        if watchOwnershipSessionID == nil {
            releaseSensorToWatch(session, completion: completion)
            return
        }
        guard watchOwnershipSessionID == session.id, session.isValid,
              UserDefaults.standard.libreSensorUID == session.sensorUID,
              UserDefaults.standard.librePatchInfo == session.patchInfo,
              sensorSerialNumber?.caseInsensitiveCompare(session.sensorSerialNumber) == .orderedSame
        else {
            completion(false)
            return
        }
        pauseConnectionWithoutReconnect(completion: { completion(true) })
    }

    /// Restores a persisted Watch owner before the phone's normal reconnect loop can take over.
    @nonobjc func restoreWatchOwnership(_ session: LibreWatchDirectSession) {
        guard session.isValid,
              UserDefaults.standard.libreSensorUID == session.sensorUID,
              UserDefaults.standard.librePatchInfo == session.patchInfo
        else { return }
        preparedWatchSessionID = session.id
        watchOwnershipSessionID = session.id
        pauseConnectionWithoutReconnect {}
    }

    @nonobjc func canResumeAfterWatch(_ session: LibreWatchDirectSession) -> Bool {
        watchOwnershipSessionID == session.id && session.isValid &&
            UserDefaults.standard.libreSensorUID == session.sensorUID &&
            UserDefaults.standard.librePatchInfo == session.patchInfo
    }

    static let directFrameProcessed = Notification.Name("LibrePhoneDirectFrameProcessed")

    @nonobjc func returnSensorToPhone(sessionID: UUID) -> Bool {
        guard watchOwnershipSessionID == sessionID else { return false }
        watchOwnershipSessionID = nil
        resumeConnectionAfterTemporaryPause()
        trace(
            "iPhone Libre connection enabled after explicit Watch return: sensor=%{public}@",
            log: log,
            category: ConstantsLog.categoryCGMLibre2,
            type: .info,
            LibreWatchSessionStore.loadSession()?.redactedIdentity() ?? "Libre-none"
        )
        return true
    }

    @nonobjc func forceReturnSensorToPhone() {
        guard let sessionID = watchOwnershipSessionID ?? LibreWatchSessionStore.loadSession()?.id else { return }
        watchOwnershipSessionID = nil
        LibreWatchSessionStore.saveOwnership(.iphone)
        resumeConnectionAfterTemporaryPause()
        trace(
            "iPhone Libre connection enabled by explicit forced return: sensor=%{public}@",
            log: log,
            category: ConstantsLog.categoryCGMLibre2,
            type: .info,
            LibreWatchSessionStore.loadSession()?.redactedIdentity() ?? "Libre-none"
        )
        NotificationCenter.default.post(
            name: .libreWatchDirectOwnershipForcedToPhone,
            object: sessionID
        )
    }

    /// Re-enters Watch readings through the normal transmitter delegate, preserving the existing
    /// calibration, alert, HealthKit, Nightscout and deduplication pipeline on iPhone.
    @nonobjc func receiveReadingFromWatch(
        _ reading: LibreWatchDirectReadingPayload,
        calibrationSnapshot: LibreWatchCalibrationSnapshot
    ) -> LibreWatchDeliveryOutcome {
        guard Thread.isMainThread else { return .collectorUnavailable }
        let requiredValueDomain: LibreWatchValueDomain = isWebOOPEnabled()
            ? .factoryNativeMGDL
            : .xDripRawGlucose
        let calibrationTypeMatches = isWebOOPEnabled()
            ? calibrationSnapshot.calibrationType == .factoryCalibrated
            : calibrationSnapshot.calibrationType == (isNonFixedSlopeEnabled() ? .nonFixedSlope : .fixedSlope)

        guard reading.isValid(for: calibrationSnapshot),
              calibrationSnapshot.displayedGlucose(for: reading) != nil,
              calibrationSnapshot.watchSessionID == reading.sessionID,
              calibrationSnapshot.requiredValueDomain == requiredValueDomain,
              calibrationTypeMatches,
              watchOwnershipSessionID == reading.sessionID,
              LibreWatchSessionStore.loadOwnership() == .watch
        else { return .invalidPayload }

        var glucoseData = [GlucoseData(
            timeStamp: reading.receivedAt,
            // Match Libre2BLEUtilities: factory mode enters NoCalibrator as native mg/dL;
            // xDrip modes enter Libre1Calibrator as rawGlucose * libreMultiplier.
            glucoseLevelRaw: reading.sourceValue(for: requiredValueDomain)
        )]
        glucoseData[0].sourceIdentifier = reading.id.uuidString
        let outcome = cgmTransmitterDelegate?.liveWatchGlucoseReceived(
            glucoseData: &glucoseData,
            sensorID: calibrationSnapshot.activeSensorID,
            sensorAge: TimeInterval(minutes: Double(reading.sensorTimeInMinutes))
        ) ?? .collectorUnavailable
        if outcome == .liveAccepted {
            cGMLibre2TransmitterDelegate?.received(
                sensorTimeInMinutes: Int(reading.sensorTimeInMinutes),
                from: self
            )
        }
        return outcome
    }

    @nonobjc func confirmReadingStorage(completion: @escaping (Bool) -> Void) {
        guard let cgmTransmitterDelegate else {
            completion(false)
            return
        }
        cgmTransmitterDelegate.confirmWatchGlucoseStorage(completion: completion)
    }

    @nonobjc func watchReadingIsStored(_ id: UUID, sensorID: String) -> Bool {
        cgmTransmitterDelegate?.watchGlucoseIsStored(payloadID: id, sensorID: sensorID) ?? false
    }

    /// Separate queued-only entry point. Historical samples are calculated and persisted by the
    /// normal iPhone data layer, but never enter its live alert or integration fan-out.
    @nonobjc func receiveHistoricalReadingFromWatch(
        _ reading: LibreWatchDirectReadingPayload,
        session: LibreWatchDirectSession,
        calibrationSnapshot: LibreWatchCalibrationSnapshot,
        releaseReceipt: LibreWatchReleaseReceipt?,
        now: Date = Date()
    ) -> LibreWatchDeliveryOutcome {
        guard Thread.isMainThread else { return .collectorUnavailable }
        guard reading.sessionID == session.id else { return .wrongSession }
        guard UserDefaults.standard.libreSensorUID == session.sensorUID,
              UserDefaults.standard.librePatchInfo == session.patchInfo
        else { return .wrongSensor }
        guard reading.calibrationRevision == calibrationSnapshot.revision,
              calibrationSnapshot.matches(session: session)
        else { return .wrongCalibration }
        guard reading.isValid(for: calibrationSnapshot, at: now),
              calibrationSnapshot.displayedGlucose(for: reading) != nil
        else { return .invalidPayload }
        guard reading.receivedAt <= now else { return .invalidPayload }
        let ownership = LibreWatchSessionStore.loadOwnership()
        if let rejection = LibreWatchHistoryPolicy.rejection(
            reading: reading,
            transport: .queuedUserInfo,
            session: session,
            calibration: calibrationSnapshot,
            ownership: ownership,
            receipt: releaseReceipt,
            now: now
        ) { return rejection }

        let expectedType: LibreWatchCalibrationType = isWebOOPEnabled()
            ? .factoryCalibrated
            : (isNonFixedSlopeEnabled() ? .nonFixedSlope : .fixedSlope)
        guard calibrationSnapshot.calibrationType == expectedType else { return .wrongCalibration }

        // Match the live delegate's Libre warm-up check without reporting an old sensor age as a
        // current communication event.
        guard Double(reading.sensorTimeInMinutes) >= Double(ConstantsMaster.minimumSensorWarmUpRequiredInMinutes)
        else { return .invalidPayload }

        var glucoseData = [GlucoseData(
            timeStamp: reading.receivedAt,
            glucoseLevelRaw: reading.sourceValue(for: calibrationSnapshot.requiredValueDomain),
            backfilledAt: now
        )]
        glucoseData[0].sourceIdentifier = reading.id.uuidString
        return cgmTransmitterDelegate?.historicalWatchGlucoseReceived(
            glucoseData: &glucoseData,
            sensorID: calibrationSnapshot.activeSensorID
        ) ?? .collectorUnavailable
    }

    /// Returns nil when the connected peripheral cannot be validated. A missing identifier must
    /// not be reported as a wrong sensor because connection and payload authentication still
    /// provide their own checks.
    private func connectedDeviceMatchesScannedSensor(serialNumber: LibreSensorSerialNumber) -> Bool? {
        guard let deviceName = deviceName else { return nil }

        if libreSensorType?.usesMacAddressAsBluetoothName == true {
            guard let expectedBluetoothNameFromNFC = expectedBluetoothNameFromNFC else { return nil }

            return deviceName.caseInsensitiveCompare(expectedBluetoothNameFromNFC) == .orderedSame
        }

        // Preserve the legacy comparison: historically the first decoded serial character was
        // unreliable, so only the final nine characters were used to identify ABBOTT-named sensors.
        return serialNumber.serialNumber.suffix(9).uppercased() == deviceName.suffix(9).uppercased()
    }
    
    /// process value received from transmitter
    public func processValue(value: Data, sensorUID: Data) {
        guard let generation = deliverySession.phoneGeneration else { return }
        runOnCentralQueue { [weak self] in
            guard let self, self.deliverySession.phoneGeneration == generation else { return }
            if self.assemblingFor != generation || self.assemblingUID != sensorUID {
                self.frameAssembler.reset()
                self.assemblingFor = generation
                self.assemblingUID = sensorUID
            }
            self.appendFragment(value, sensorUID: sensorUID, generation: generation)
        }
    }

    private func appendFragment(_ value: Data, sensorUID: Data, generation: UInt64) {
        let arrival = frameAssemblyClock.now
        let frameArrivalDate = Date()
        let appendResult = frameAssembler.append(value, arrival: arrival)

        if let timedOutPartialFrame = appendResult.timedOutPartialFrame {
            trace(
                "Libre 2 partial frame timed out: discardedBytes=%{public}@, assemblyElapsedSeconds=%{public}@, newFragmentBytes=%{public}@",
                log: log,
                category: ConstantsLog.categoryCGMLibre2,
                type: .error,
                timedOutPartialFrame.discardedByteCount.description,
                formatted(timedOutPartialFrame.assemblyDuration),
                value.count.description
            )
        }

        switch appendResult.frameResult {
        case .incomplete:
            return

        case let .oversized(receivedByteCount):
            trace("in peripheral didUpdateValueFor, assembled Libre 2 frame contains %{public}@ bytes instead of 46, discarding it", log: log, category: ConstantsLog.categoryCGMLibre2, type: .error, receivedByteCount.description)

        case let .complete(encryptedFrame, assemblyDuration):
            processCompleteFrame(
                encryptedFrame,
                generation: generation,
                sensorUID: sensorUID,
                frameArrivalDate: frameArrivalDate,
                assemblyDuration: assemblyDuration
            )
        }
    }

    /// Decrypts a complete frame before parsing it with the time at which CoreBluetooth delivered
    /// the final fragment. The Libre sensor-minute counter is an age counter, not a wall clock, and
    /// its real cadence is not exactly 60 seconds. It must therefore never be compared with elapsed
    /// wall-clock time to decide whether an otherwise valid frame should be accepted.
    private func processCompleteFrame(
        _ encryptedFrame: Data,
        generation: UInt64,
        sensorUID: Data,
        frameArrivalDate: Date,
        assemblyDuration: TimeInterval
    ) {
        do {
            let decryptedFrame = Data(try Libre2BLEUtilities.decryptBLE(sensorUID: sensorUID, data: encryptedFrame))

            // CRC validation is enough to confirm the radio stream. Never wait for the UI,
            // smoothing, or a database commit before disarming the startup retry.
            let firstFrameDelay: Duration? = startup.pending.flatMap { attempt in
                attempt.sensorUID == sensorUID ? attempt.submittedAt.duration(to: .now) : nil
            }
            startup.receivedFrame(sensorUID: sensorUID)
            if startup.pending == nil {
                startupCheck?.cancel()
                startupCheck = nil
            }

            // Keep parser history and its downstream delegates on the main queue. Capturing the
            // arrival date above prevents a scheduling delay here from giving the frame a later
            // timestamp, without guessing its age from the sensor-minute counter.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.deliverySession.accepts(generation, sensorUID: sensorUID,
                    currentUID: UserDefaults.standard.libreSensorUID) else { return }

                self.processFrameOnMain(
                    decryptedFrame,
                    sensorUID: sensorUID,
                    frameArrivalDate: frameArrivalDate,
                    assemblyDuration: assemblyDuration
                )
            }

            if let firstFrameDelay {
                trace("Libre 2 Plus first verified frame after %{public}@", log: log,
                      category: ConstantsLog.categoryCGMLibre2, type: .info, firstFrameDelay.description)
            }
        } catch {
            frameAssembler.recoverRejectedFramePrefix()
            trace("in peripheral didUpdateValueFor, error while parsing/decrypting data = %{public}@", log: log, category: ConstantsLog.categoryCGMLibre2, type: .error, error.localizedDescription)
        }
    }

    private func processFrameOnMain(
        _ decryptedFrame: Data,
        sensorUID: Data,
        frameArrivalDate: Date,
        assemblyDuration: TimeInterval
    ) {
        dispatchPrecondition(condition: .onQueue(.main))

        let libre1DerivedAlgorithmParameters: Libre1DerivedAlgorithmParameters?
        if isWebOOPEnabled() {
            guard let storedParameters = UserDefaults.standard.libre1DerivedAlgorithmParameters,
                  storedParameters.serialNumber == sensorSerialNumber else {
                trace("web oop enabled but libre1DerivedAlgorithmParameters is nil or libre1DerivedAlgorithmParameters.serialNumber != sensorSerialNumber, no further processing", log: log, category: ConstantsLog.categoryCGMLibre2, type: .info)
                return
            }
            libre1DerivedAlgorithmParameters = storedParameters
        } else {
            libre1DerivedAlgorithmParameters = nil
        }

        let parsedBLEData = Libre2BLEUtilities.parseBLEData(
            decryptedFrame,
            libre1DerivedAlgorithmParameters: libre1DerivedAlgorithmParameters,
            newestReadingDate: frameArrivalDate
        )

        Libre2BLEUtilities.commitRawValueHistory(from: parsedBLEData)

        trace(
            "accepted Libre 2 frame: sensorTime=%{public}@, generatedReadingCount=%{public}@, newestGeneratedTimestampSecondsSince1970=%{public}@, assemblySeconds=%{public}@, appInForeground=%{public}@",
            log: log,
            category: ConstantsLog.categoryCGMLibre2,
            type: .info,
            parsedBLEData.sensorTimeInMinutes.description,
            parsedBLEData.bleGlucose.count.description,
            formatted(parsedBLEData.bleGlucose.first?.timeStamp.timeIntervalSince1970),
            formatted(assemblyDuration),
            UserDefaults.standard.appInForeGround.description
        )

        var copy = parsedBLEData.bleGlucose
        cgmTransmitterDelegate?.cgmTransmitterInfoReceived(glucoseData: &copy, transmitterBatteryInfo: nil, sensorAge: TimeInterval(minutes: Double(parsedBLEData.sensorTimeInMinutes)))
        if watchOwnershipSessionID == nil, parsedBLEData.bleGlucose.first?.timeStamp == frameArrivalDate {
            NotificationCenter.default.post(name: Self.directFrameProcessed, object: self,
                userInfo: ["received": frameArrivalDate, "uid": sensorUID])
        }
        cGMLibre2TransmitterDelegate?.received(sensorTimeInMinutes: Int(parsedBLEData.sensorTimeInMinutes), from: self)
    }

    private func formatted(_ value: TimeInterval?) -> String {
        guard let value else { return "n/a" }
        return String(format: "%.3f", value)
    }

    // MARK: - CGMTransmitter protocol functions
    
    func setNonFixedSlopeEnabled(enabled: Bool) {
        if nonFixedSlopeEnabled != enabled {
            nonFixedSlopeEnabled = enabled
        }
    }
    
    /// set webOOPEnabled value
    func setWebOOPEnabled(enabled: Bool) {
        if webOOPEnabled != enabled {
            webOOPEnabled = enabled
        }
    }
    
    func cgmTransmitterType() -> CGMTransmitterType {
        return .Libre2
    }
    
    func isWebOOPEnabled() -> Bool {
        return webOOPEnabled
    }
    
    func isNonFixedSlopeEnabled() -> Bool {
        return nonFixedSlopeEnabled
    }
    
    func maxSensorAgeInDays() -> Double? {
        return libreSensorType?.maxSensorAgeInDays()
    }
    
    func getCBUUID_Service() -> String {
        return CBUUID_Service_Libre2
    }
    
    func getCBUUID_Receive() -> String {
        return CBUUID_ReceiveCharacteristic_Libre2
    }
}

#else

@objcMembers
class CGMLibre2Transmitter: BluetoothTransmitter, CGMTransmitter {}

#endif

// MARK: - LibreNFCDelegate functions

extension CGMLibre2Transmitter: LibreNFCDelegate {
    func received(fram: Data) {
        trace("received fram :  %{public}@", log: log, category: ConstantsLog.categoryCGMLibre2, type: .info, fram.hexEncodedString())
        
        // if we already know the patchinfo (which we should because normally received(sensorUID: Data, patchInfo: Data) gets called before received(fram: Data), then patchInfo should not be nil
        // same for sensorUID
        if let patchInfo = UserDefaults.standard.librePatchInfo, let sensorUID = UserDefaults.standard.libreSensorUID, let libreSensorType = LibreSensorType.type(patchInfo: patchInfo.hexEncodedString().uppercased()), let serialNumber = sensorSerialNumber {
            self.libreSensorType = libreSensorType
            
            var framCopy = fram
            
            if libreSensorType.decryptIfPossibleAndNeeded(rxBuffer: &framCopy, headerLength: 0, log: log, patchInfo: patchInfo.hexEncodedString().uppercased(), uid: Array(sensorUID)) {
                // we have all date to create libre1DerivedAlgorithmParameters
                UserDefaults.standard.libre1DerivedAlgorithmParameters = Libre1DerivedAlgorithmParameters(bytes: framCopy, serialNumber: serialNumber, libreSensorType: libreSensorType)
                _ = prepareCurrentSensorForWatch()
            }
        }
    }
    
    func received(sensorUID: Data, patchInfo: Data) {
        if let previousUID = UserDefaults.standard.libreSensorUID, previousUID != sensorUID {
            deliverySession.invalidate()
            runOnCentralQueue { [weak self] in self?.resetStream() }
            let wasOwnedByWatch = watchOwnershipSessionID != nil ||
                LibreWatchSessionStore.loadOwnership() == .watch
            watchOwnershipSessionID = nil
            preparedWatchSessionID = nil
            if wasOwnedByWatch {
                resumeConnectionAfterTemporaryPause()
            }
            LibreWatchSessionStore.clear()
        }
        // store sensorUID as data in UserDefaults
        UserDefaults.standard.libreSensorUID = sensorUID
        
        // store the sensorUID as tempSensorSerialNumber (as LibreSensorSerialNumber)
        let receivedSensorSerialNumber = LibreSensorSerialNumber(withUID: sensorUID, with: LibreSensorType.type(patchInfo: patchInfo.hexEncodedString()))
        if let receivedSensorSerialNumber = receivedSensorSerialNumber {
            tempSensorSerialNumber = receivedSensorSerialNumber
        }
        
        // sensor serial number as String
        let receivedSensorSerialNumberAsString = receivedSensorSerialNumber?.serialNumber
        
        if let receivedSensorSerialNumberAsString = receivedSensorSerialNumberAsString {
            // is it a new value ?
            if sensorSerialNumber != receivedSensorSerialNumberAsString {
                trace("new sensor detected :  %{public}@", log: log, category: ConstantsLog.categoryCGMLibre2, type: .info, receivedSensorSerialNumberAsString)
                
                sensorSerialNumber = receivedSensorSerialNumberAsString
                
                // assign sensorStartDate, for this type of transmitter the sensorAge is passed in another call to cgmTransmitterDelegate
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.cgmTransmitterDelegate?.newSensorDetected(sensorStartDate: nil)
                    self.cGMLibre2TransmitterDelegate?.received(serialNumber: receivedSensorSerialNumberAsString, from: self)
                }
            }
            
        } else {
            trace("could not created sensor serial number from received sensorUID, sensorUID = %{public}@", log: log, category: ConstantsLog.categoryCGMLibre2, type: .info, sensorUID.hexEncodedString())
        }
        
        trace("patchInfo received :  %{public}@", log: log, category: ConstantsLog.categoryCGMLibre2, type: .info, patchInfo.hexEncodedString())
        
        UserDefaults.standard.librePatchInfo = patchInfo
    }
    
    func streamingEnabled(successful: Bool) {
        if successful {
            trace("received streaming enabled message from NFC with result successful, setting unlockCount to 0", log: log, category: ConstantsLog.categoryCGMLibre2, type: .info)
            
            UserDefaults.standard.libreActiveSensorUnlockCount = 0

        } else {
            trace("received streaming enabled message from NFC with result unsuccessful", log: log, category: ConstantsLog.categoryCGMLibre2, type: .info)
        }
    }
    
    func nfcScanResult(_ result: LibreNFCScanResult) {
        // Keep the Core NFC error and sensor payload in the developer trace. Only this closed result
        // crosses into the shareable Activity Log, so cancellation and timeout remain distinct from
        // an actual scan failure without exposing a sensor serial number or raw NFC response.
        let activity: TroubleshootingCGMActivity
        let developerResult: String
        switch result {
        case .succeeded:
            activity = .nfcScanSucceeded
            developerResult = "successful"
        case .failed:
            activity = .nfcScanFailed
            developerResult = "failed"
        case .cancelled:
            activity = .nfcScanCancelled
            developerResult = "cancelled"
        case .timedOut:
            activity = .nfcScanTimedOut
            developerResult = "timed out"
        }

        trace(
            "received NFC scan result from NFC with result %{public}@",
            log: log,
            category: ConstantsLog.categoryCGMLibre2,
            type: result == .succeeded ? .info : .error,
            troubleshooting: .standard(.cgm(source: .libre2, activity: activity)),
            developerResult
        )

        if result == .succeeded {
            // Avoid triggering the success observer more than once for the same scan.
            if !UserDefaults.standard.nfcScanSuccessful {
                UserDefaults.standard.nfcScanSuccessful = true
            }
        } else if !UserDefaults.standard.nfcScanFailed {
            // The current UI offers the same retry sheet for failure, cancellation and timeout. The
            // Activity Log has already retained the more accurate reason above.
            UserDefaults.standard.nfcScanFailed = true
        }
    }
    
    func startBLEScanning() {
        _ = super.startScanning()
    }
    
    func nfcScanExpectedDevice(serialNumber: String, macAddress: String) {
        let expectedBluetoothName = libreSensorType?.usesMacAddressAsBluetoothName == true
            ? macAddress
            : "ABBOTT" + serialNumber

        expectedBluetoothNameFromNFC = expectedBluetoothName
        updateExpectedDeviceName(name: expectedBluetoothName)
        _ = prepareCurrentSensorForWatch()
    }
}
