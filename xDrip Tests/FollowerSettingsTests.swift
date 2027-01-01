//
//  FollowerSettingsTests.swift
//  xdripTests
//
//  Created by Paul Plant on 8/8/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import XCTest
@testable import xdrip

final class FollowerSettingsTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suiteName = "FollowerSettingsTests"

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    func testNightscoutDeniedOrUnusableResponseNeverShowsVerificationSuccess() throws {
        let url = try XCTUnwrap(URL(string: "https://example.invalid"))
        func result(_ code: Int, _ mime: String = "application/json", body: String? = #"{"status":"ok"}"#,
                    error: Error? = nil) -> NightscoutProbeResult {
            NightscoutProbeResult(data: body.map { Data($0.utf8) }, response: HTTPURLResponse(url: url, statusCode: code,
                httpVersion: nil, headerFields: ["Content-Type": mime]), error: error)
        }
        for response in [result(401), result(403), result(404), result(503), result(200, "text/html"),
                         result(202), result(204, body: nil), result(200, body: nil), result(200, body: ""),
                         result(200, body: "<html>"), result(200, body: "[]"), result(200, body: "{}"),
                         result(200, body: #"{"status":"error"}"#), result(200, body: #"{"status":true}"#),
                         result(200, error: URLError(.timedOut)), NightscoutProbeResult(data: nil, response: nil, error: nil)] {
            XCTAssertEqual(response.title, TextsNightscout.verificationErrorAlertTitle)
            XCTAssertNotEqual(response, .verified)
        }
        XCTAssertEqual(result(401), .denied)
        XCTAssertEqual(result(200), .verified)
        XCTAssertEqual(result(200, "application/json; charset=utf-8", body: #"{"status":"ok","extra":1}"#), .verified)
    }

    func testNightscoutSettingsIndicatorUsesFailureEvenAfterRecentSuccessAndRecovers() {
        let now = Date()
        defaults.nightscoutEnabled = true
        XCTAssertNil(NightscoutConnectionStatus.settingsIndicator(defaults, now: now))
        defaults.timeStampOfLastFollowerConnection = now.addingTimeInterval(-5)
        XCTAssertEqual(NightscoutConnectionStatus.settingsIndicator(defaults, now: now)?.color, ConstantsAppColors.normal)
        defaults.set(now.addingTimeInterval(-2), forKey: NightscoutConnectionStatus.failureKey)
        XCTAssertEqual(NightscoutConnectionStatus.settingsIndicator(defaults, now: now)?.color, ConstantsAppColors.urgent)
        defaults.timeStampOfLastFollowerConnection = now
        XCTAssertEqual(NightscoutConnectionStatus.settingsIndicator(defaults, now: now)?.color, ConstantsAppColors.normal)
        defaults.nightscoutEnabled = false
        XCTAssertNil(NightscoutConnectionStatus.settingsIndicator(defaults, now: now))
    }

    func testNightscoutMalformedDownloadDoesNotAdvanceLastGoodConnection() throws {
        let url = try XCTUnwrap(URL(string: "https://example.invalid"))
        func currentStatus() -> FollowerConnectionState {
            FollowerConnectionPresentation.resolve(source: .nightscout, defaults: defaults).state
        }
        let old = Date().addingTimeInterval(-5)
        defaults.nightscoutEnabled = true
        defaults.nightscoutUrl = url.absoluteString
        defaults.timeStampOfLastFollowerConnection = old
        XCTAssertFalse(BackupService.isPortableSetting(NightscoutConnectionStatus.failureKey))
        XCTAssertEqual(currentStatus(), .connected)
        func parse(_ body: String, status: Int = 200) -> Bool {
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)
            var readings: [FollowerBgReading] = []
            return NightscoutFollowManager.processDownloadResponse(data: Data(body.utf8), urlResponse: response,
                error: nil, followGlucoseDataArray: &readings, defaults: defaults)
        }
        XCTAssertFalse(parse("[]", status: 401))
        for value in ["<html>", "{}", "[null]", "[{}]"] {
            XCTAssertFalse(parse(value))
            XCTAssertEqual(defaults.timeStampOfLastFollowerConnection, old)
            XCTAssertEqual(currentStatus(), .failed)
        }
        XCTAssertTrue(parse("[]"))
        XCTAssertEqual(currentStatus(), .connected)
        XCTAssertGreaterThan(try XCTUnwrap(defaults.timeStampOfLastFollowerConnection), old)
    }

    func testRootSearchFindsFamiliarDanishTermsAcrossLanguages() {
        let row = SettingsRow(id: "alertsAndNotifications.alerts", title: "Alerts")
        XCTAssertTrue(SettingsRootSearch.matches(row, sectionTitle: nil, terms: ["LYD"]))
        XCTAssertFalse(SettingsRootSearch.matches(row, sectionTitle: nil, terms: ["lyd", "ampul"]))
        XCTAssertTrue(SettingsRootSearch.matches(SettingsRow(id: "cartridge", title: "Insulin cartridge"),
                                                 sectionTitle: nil, terms: ["ampul"]))
        XCTAssertTrue(SettingsRootSearch.matches(SettingsRow(id: "dataSource.masterFollower", title: "Mode"),
                                                 sectionTitle: nil, terms: ["sensor"]))
    }

    func testProfileSearchReusesTheExistingPenLinkOnlyWhenAvailable() throws {
        var row = SettingsRow(id: "general.treatmentSettings", title: "Treatment settings")
        func search(_ query: String) -> SettingsRow? {
            SettingsRootSearch.result(row, sectionTitle: nil, sectionID: 10, terms: query.split(separator: " "))
        }
        for query in ["DOSERINGSPROFIL", "bolusberegner", "pen beregner", "dose profile"] {
            let profile = try XCTUnwrap(search(query))
            XCTAssertEqual(profile.id, "treatments.penProfile")
            XCTAssertNotNil(profile.control)
            XCTAssertNil(profile.action)
        }
        XCTAssertEqual(search("pen")?.id, row.id)
        XCTAssertNil(search("beregner ampul"))
        row.isEnabled = false
        XCTAssertEqual(search("beregner")?.isEnabled, false)
        row.isVisible = false
        XCTAssertNil(search("doseringsprofil"))
    }

    func testAlarmSearchUsesExistingScheduleForSpecificDanishQueries() throws {
        var row = SettingsRow(id: "alertsAndNotifications.alerts", title: "Alarmer")
        func search(_ query: String) -> SettingsRow? {
            SettingsRootSearch.result(row, sectionTitle: nil, sectionID: 20, terms: query.split(separator: " "))
        }
        for query in ["MÅLTIDSRO", "Lydløs", "Højt om lidt", "alarmer    højt om lidt",
                      "vibrationer", "haptik", "prik", "måltidsalarm", "Diskret", "test alarm", "alarmtest"] {
            let result = try XCTUnwrap(search(query))
            XCTAssertEqual(result.id, "alerts.alerts")
            XCTAssertEqual(result.detail, "Alarmer")
            XCTAssertNotNil(result.action)
        }
        XCTAssertEqual(search("lyd")?.id, row.id)
        XCTAssertNil(search("måltidsro ampul"))
        row.isEnabled = false
        XCTAssertEqual(search("lydløs")?.isEnabled, false)
        row.isVisible = false
        XCTAssertNil(search("lydløs"))
    }

    func testRecentSettingsReopenOnlyCurrentEnabledRootDestinations() {
        func screen(_ id: String) -> SettingsRow {
            SettingsRow(id: id, title: id, action: .settingsScreen { SettingsScreen(title: id, providers: { [] }) })
        }
        var a = screen("a"), b = screen("b")
        let c = screen("c")
        let visited = [a, b, a, c].reduce("") { RecentSettings.adding($1, sectionID: 10, to: $0) }
        let sections = [SettingsSectionModel(id: 10) { SettingsSection(rows: [a, b, c]) }]
        XCTAssertEqual(RecentSettings.rows(visited, in: sections).map(\.row.id), ["c", "a"])
        XCTAssertTrue(RecentSettings.rows(visited, in: []).isEmpty)
        a.isVisible = false
        b.isEnabled = false
        XCTAssertEqual(RecentSettings.rows(visited, in: sections).map(\.row.id), ["c"])
        XCTAssertEqual(RecentSettings.adding(b, sectionID: 10, to: visited), visited)
        let action = SettingsRow(id: "reset", title: "Reset", action: .run { XCTFail("Search must not run actions") })
        XCTAssertEqual(RecentSettings.adding(action, sectionID: 10, to: visited), visited)
        XCTAssertTrue(RecentSettings.rows("invalid|10:reset", in: [.init(id: 10) { .init(rows: [action]) }]).isEmpty)
    }

    func testSearchFindsLiveActivityViaNotificationSettings() {
        let row = SettingsRow(id: "alertsAndNotifications.notifications", title: "Notifications")
        for term in ["liveaktivitet", "Låseskærm", "Live Activity", "dynamic island"] {
            XCTAssertTrue(SettingsRootSearch.matches(row, sectionTitle: nil, terms: term.split(separator: " ")))
        }
    }

    func testInstalledVersionUsesBundleBuildWhenAvailable() {
        var info = ["CFBundleShortVersionString": "7.1.1"]
        XCTAssertEqual(SettingsAppInfo.installedVersion(info: info), "7.1.1")
        info["CFBundleVersion"] = "1234"
        XCTAssertEqual(SettingsAppInfo.installedVersion(info: info), "7.1.1 (1234)")
        XCTAssertEqual(SettingsAppInfo.installedVersion(info: nil), "—")
    }

    // MARK: - Connection presentation

    func testNightscoutRequiresEnabledValidURL() {
        defaults.nightscoutEnabled = false
        defaults.nightscoutUrl = "https://example.com"
        XCTAssertEqual(status(.nightscout).state, .notConfigured)

        defaults.nightscoutEnabled = true
        defaults.nightscoutUrl = "not a URL"
        XCTAssertEqual(status(.nightscout).state, .notConfigured)

        defaults.nightscoutUrl = "https://example.com"
        XCTAssertEqual(status(.nightscout).state, .checking)
    }

    func testLibreTermsTakePrecedenceOverLoginFailure() {
        defaults.libreLinkUpEmail = "user@example.com"
        defaults.libreLinkUpPassword = "password"
        defaults.libreLinkUpPreventLogin = true
        defaults.libreLinkUpReAcceptNeeded = true
        XCTAssertEqual(status(.libreLinkUp).state, .acceptTerms)

        defaults.libreLinkUpReAcceptNeeded = false
        XCTAssertEqual(status(.libreLinkUp).state, .failed)
    }

    func testDexcomRegionAloneDoesNotMeanConnected() {
        defaults.dexcomShareAccountName = "account"
        defaults.dexcomSharePassword = "password"
        defaults.dexcomShareRegion = .global
        XCTAssertEqual(status(.dexcomShare, sessionStatus: .loggedOut).state, .loginRequired)
        XCTAssertEqual(status(.dexcomShare, sessionStatus: .loggingIn).state, .checking)
    }

    func testConnectionTimestampStatesAreDeterministic() {
        defaults.dexcomShareAccountName = "account"
        defaults.dexcomSharePassword = "password"
        defaults.dexcomShareRegion = .global

        defaults.timeStampOfLastFollowerConnection = now.addingTimeInterval(-60)
        XCTAssertEqual(status(.dexcomShare, sessionStatus: .loggedIn).state, .connected)

        let interval = TimeInterval(FollowerDataSourceType.dexcomShare.secondsUntilFollowerDisconnectWarning)
        defaults.timeStampOfLastFollowerConnection = now.addingTimeInterval(-interval - 1)
        XCTAssertEqual(status(.dexcomShare, sessionStatus: .loggedIn).state, .stale)

        defaults.timeStampOfLastFollowerConnection = .distantPast
        XCTAssertEqual(status(.dexcomShare, sessionStatus: .loggedIn).state, .failed)
    }

    func testMedtrumCaregiverRequiresPatientSelection() {
        defaults.medtrumEasyViewEmail = "user@example.com"
        defaults.medtrumEasyViewPassword = "password"
        defaults.medtrumEasyViewUserType = "M"
        defaults.medtrumEasyViewSelectedPatientUid = 0
        XCTAssertEqual(status(.medtrumEasyView, sessionStatus: .loggedIn).state, .selectPatient)

        defaults.medtrumEasyViewSelectedPatientUid = 123
        XCTAssertEqual(status(.medtrumEasyView, sessionStatus: .loggedIn).state, .checking)
    }

    @MainActor
    func testFollowerEnumRawValuesAndFactoryCoverageRemainExhaustive() {
        XCTAssertEqual(FollowerDataSourceType.allCases.map(\.rawValue), Array(0 ... 6))
        for source in FollowerDataSourceType.allCases {
            let screen = FollowerSettingsScreenFactory.make(source: source, actions: .none)
            XCTAssertEqual(screen.title, source.description)
        }
    }

    func testHiddenRussiaSelectionFallsBackWithoutChangingStoredRawValues() {
        let enabled = FollowerDataSourceType.allCasesForList.filter { $0 != .libreLinkUpRussia }
        XCTAssertEqual(FollowerDataSourceType.libreLinkUpRussia.rawValue, 2)
        XCTAssertEqual(
            FollowerDataSourceType.validatedSelection(storedRawValue: 2, enabledCases: enabled),
            .nightscout
        )
    }

    func testOSAidSharingPoliciesAreSourceAware() {
        XCTAssertEqual(CGMTransmitterType.medtrumTouchCareNano.osAidSharingPolicy, .blocked)
        XCTAssertEqual(FollowerDataSourceType.medtrumEasyView.osAidSharingPolicy, .requiresExplicitConsent)

        for transmitter in CGMTransmitterType.allCases where transmitter != .medtrumTouchCareNano {
            XCTAssertEqual(transmitter.osAidSharingPolicy, .allowed)
        }

        for follower in FollowerDataSourceType.allCases where follower != .medtrumEasyView {
            XCTAssertEqual(follower.osAidSharingPolicy, .allowed)
        }
    }

    func testDirectMedtrumIsBlockedWithoutChangingStoredTarget() {
        defaults.loopShareType = .trio
        defaults.isMaster = true
        defaults.cgmTransmitterTypeAsString = CGMTransmitterType.medtrumTouchCareNano.rawValue
        defaults.enableSmoothing = true
        defaults.loopShareSmoothedData = true

        XCTAssertEqual(defaults.activeOSAidSharingPolicy, .blocked)
        XCTAssertFalse(defaults.canConfigureOSAidSharing)
        XCTAssertFalse(defaults.canPublishOSAidData)
        XCTAssertEqual(defaults.loopShareType, .trio)
    }

    func testEasyViewRequiresConsentAndRetainsSmoothedOverride() {
        defaults.loopShareType = .trio
        defaults.isMaster = false
        defaults.followerDataSourceType = .medtrumEasyView
        defaults.enableSmoothing = true

        XCTAssertEqual(defaults.activeOSAidSharingPolicy, .requiresExplicitConsent)
        XCTAssertTrue(defaults.canConfigureOSAidSharing)
        XCTAssertFalse(defaults.canPublishOSAidData)

        defaults.loopShareMedtrumNano = true
        defaults.loopShareSmoothedData = true

        XCTAssertTrue(defaults.canPublishOSAidData)
        XCTAssertTrue(defaults.loopShareSmoothedData)
    }

    func testUnconfiguredDirectAndOtherSourcesRemainAllowed() {
        defaults.loopShareType = .loop
        defaults.isMaster = true
        defaults.cgmTransmitterTypeAsString = nil

        XCTAssertEqual(defaults.activeOSAidSharingPolicy, .allowed)
        XCTAssertTrue(defaults.canConfigureOSAidSharing)
        XCTAssertTrue(defaults.canPublishOSAidData)

        defaults.isMaster = false
        for follower in FollowerDataSourceType.allCases where follower != .medtrumEasyView {
            defaults.followerDataSourceType = follower
            XCTAssertTrue(defaults.canPublishOSAidData, "Expected \(follower) to remain allowed")
        }
    }

    @MainActor
    func testDirectMedtrumDisablesOSAidRowsAndShowsDisabledDetail() {
        withTemporaryStandardDefaults { standard in
            standard.loopShareType = .trio
            standard.isMaster = true
            standard.cgmTransmitterTypeAsString = CGMTransmitterType.medtrumTouchCareNano.rawValue
            standard.enableSmoothing = true

            let rows = SettingsViewDevelopmentSettingsViewModel(rowGroup: .osAidLoopShare).settingsRows(sectionID: 0)
            guard let targetRow = rows.first(where: { $0.id == "developer.loopShareType" }) else {
                return XCTFail("OS-AID target row was missing")
            }

            XCTAssertEqual(targetRow.detail, Texts_Common.disabled)
            XCTAssertFalse(targetRow.isEnabled)
            XCTAssertNil(targetRow.control)
            XCTAssertEqual(rows.first { $0.id == "developer.loopDelay" }?.isVisible, false)
            XCTAssertEqual(rows.first { $0.id == "developer.loopShareMedtrumNano" }?.isVisible, false)
            XCTAssertEqual(rows.first { $0.id == "developer.loopShareSmoothedData" }?.isVisible, false)
        }
    }

    @MainActor
    func testCareLinkVersionFollowsLibreLinkUpAndSharesItsFormatRules() throws {
        try withTemporaryStandardDefaults { standard in
            standard.showDeveloperSettings = true
            standard.careLinkVersion = ConstantsCareLink.carePartnerAppVersionDefault

            let model = SettingsViewDevelopmentSettingsViewModel(rowGroup: .advanced)
            let rows = model.settingsRows(sectionID: 0)
            let libreIndex = try XCTUnwrap(rows.firstIndex { $0.id == "developer.libreLinkUpVersion" })
            let careLinkIndex = try XCTUnwrap(rows.firstIndex { $0.id == "developer.careLinkVersion" })

            XCTAssertEqual(careLinkIndex, libreIndex + 1)
            XCTAssertEqual(rows[careLinkIndex].title, Texts_SettingsView.careLinkVersion)
            XCTAssertEqual(rows[careLinkIndex].detail, ConstantsCareLink.carePartnerAppVersionDefault)
            XCTAssertTrue(model.checkFollowerVersionFormat(for: "3.8.0"))
            XCTAssertTrue(model.checkFollowerVersionFormat(for: "12.345.6789"))
            XCTAssertFalse(model.checkFollowerVersionFormat(for: "3.8"))
            XCTAssertFalse(model.checkFollowerVersionFormat(for: "3.8.x"))
            XCTAssertFalse(model.checkFollowerVersionFormat(for: "3.8.0.1"))
            XCTAssertFalse(model.checkFollowerVersionFormat(for: "3..0"))
            XCTAssertFalse(model.checkFollowerVersionFormat(for: " 3.8.0"))
            XCTAssertFalse(model.checkFollowerVersionFormat(for: "٣.٨.٠"))
        }
    }

    @MainActor
    func testBlockedShareClearsPublishedAndDelayedData() throws {
        try withTemporaryStandardDefaults { standard in
            standard.loopShareType = .trio
            standard.isMaster = true
            standard.cgmTransmitterTypeAsString = CGMTransmitterType.medtrumTouchCareNano.rawValue

            let suiteName = try XCTUnwrap(standard.loopShareType.sharedUserDefaultsSuiteName.toNilIfLength0())
            let sharedDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
            let sharedKeys = [
                "latestReadings",
                XDripCGMMetadataEnvelope.appGroupKey,
                "cgmTransmitterDeviceAddress",
                "cgmTransmitter_CBUUID_Service",
                "cgmTransmitter_CBUUID_Receive"
            ]
            let previousSharedValues = sharedKeys.map { ($0, sharedDefaults.object(forKey: $0)) }
            defer {
                for (key, value) in previousSharedValues {
                    if let value {
                        sharedDefaults.set(value, forKey: key)
                    } else {
                        sharedDefaults.removeObject(forKey: key)
                    }
                }
            }

            sharedDefaults.set(Data("readings".utf8), forKey: "latestReadings")
            sharedDefaults.set(Data("metadata".utf8), forKey: XDripCGMMetadataEnvelope.appGroupKey)
            sharedDefaults.set("address", forKey: "cgmTransmitterDeviceAddress")
            sharedDefaults.set("service", forKey: "cgmTransmitter_CBUUID_Service")
            sharedDefaults.set("receive", forKey: "cgmTransmitter_CBUUID_Receive")
            standard.readingsStoredInSharedUserDefaultsAsDictionary = [["Value": 123.0]]

            let coreDataManager = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
            let loopManager = LoopManager(
                coreDataManager: coreDataManager,
                activeSensorIsAnubisProvider: { false },
                metadataContextProvider: {
                    XDripCGMMetadataContext(
                        activeSensor: nil,
                        transmitter: nil,
                        sensorHealthIssue: nil,
                        hasInitialCalibration: nil,
                        lastCalibrationAt: nil,
                        dexcomAlgorithmState: nil,
                        libreSensorState: nil
                    )
                }
            )
            loopManager.glucoseData = [GlucoseData(timeStamp: Date(), glucoseLevelRaw: 123)]

            loopManager.share()

            XCTAssertTrue(loopManager.glucoseData.isEmpty)
            XCTAssertNil(standard.readingsStoredInSharedUserDefaultsAsDictionary)
            for key in sharedKeys {
                XCTAssertNil(sharedDefaults.object(forKey: key), "Expected \(key) to be removed")
            }
        }
    }

    func testAutomaticBasalRenderingDefaultsToDeliveredDoses() {
        XCTAssertEqual(defaults.automaticBasalRenderingStyle, .deliveredDoses)
        defaults.automaticBasalRenderingStyle = .simulatedTempBasals
        XCTAssertEqual(defaults.automaticBasalRenderingStyle, .simulatedTempBasals)
    }

    // MARK: - Service status

    func testOperationalPayloadDecodingAndResponseValidation() {
        let nightscout = Data(#"{"status":"ok"}"#.utf8)
        XCTAssertEqual(
            FollowerServiceStatusMonitor.decode(source: .nightscout, data: nightscout, httpStatus: 200),
            .available
        )
        XCTAssertEqual(FollowerOperationalStatus.available.title, Texts_SettingsView.followerOperational)

        let statusPage = Data(#"{"status":{"indicator":"minor","description":"Partial outage"}}"#.utf8)
        XCTAssertEqual(
            FollowerServiceStatusMonitor.decode(source: .dexcomShare, data: statusPage, httpStatus: 200),
            .degraded
        )
        XCTAssertEqual(
            FollowerServiceStatusMonitor.decode(source: .libreLinkUp, data: Data("bad json".utf8), httpStatus: 200),
            .fetchError
        )
        XCTAssertEqual(
            FollowerServiceStatusMonitor.decode(source: .dexcomShare, data: statusPage, httpStatus: 503),
            .fetchError
        )

        defaults.nightscoutUrl = "not a URL"
        XCTAssertNil(FollowerServiceStatusMonitor.statusURL(source: .nightscout, defaults: defaults))
    }

    func testManualLogoutOverridesOldSuccessfulConnection() {
        defaults.dexcomShareAccountName = "account"
        defaults.dexcomSharePassword = "password"
        defaults.dexcomShareRegion = .global
        defaults.timeStampOfLastFollowerConnection = now.addingTimeInterval(-60)
        defaults.dexcomShareManuallyLoggedOut = true

        XCTAssertEqual(status(.dexcomShare, sessionStatus: .loggedIn).state, .loginRequired)
    }

    // MARK: - Child screens

    @MainActor
    func testNightscoutChildContainsConnectionAliasAndServerStatus() {
        let screen = NightscoutFollowerSettingsScreen.make()
        let ids = screenRowIDs(screen)
        XCTAssertEqual(
            ids,
            ["nightscout.connection.banner", "nightscout.profile.alias", "nightscout.server.status"]
        )
        XCTAssertFalse(ids.contains { $0.hasPrefix("nightscout.account") || $0.contains("test") })
    }

    @MainActor
    func testCareLinkChildExposesAutomaticBasalRenderingChoice() {
        let screen = CareLinkFollowerSettingsScreen.make()
        XCTAssertTrue(screenRowIDs(screen).contains("careLink.automaticBasalRenderingStyle"))
    }

    @MainActor
    func testAutodetectedRegionsLiveInProfile() {
        let libre = LibreLinkUpFollowerSettingsScreen.make(
            source: .libreLinkUp,
            actions: .none
        )
        let dexcom = DexcomShareFollowerSettingsScreen.make(actions: .none)
        let libreIDs = screenRowIDs(libre)
        let dexcomIDs = screenRowIDs(dexcom)

        XCTAssertFalse(libreIDs.contains("libreLinkUp.account.region"))
        XCTAssertTrue(libreIDs.contains("libreLinkUp.profile.region"))
        XCTAssertFalse(dexcomIDs.contains("dexcomShare.account.region"))
        XCTAssertTrue(dexcomIDs.contains("dexcomShare.profile.region"))
    }

    @MainActor
    func testLoginRowAndLogoutToolbarFollowRealSessionState() {
        let previousStatus = FollowerSessionState.shared.status(for: .dexcomShare)
        defer { FollowerSessionState.shared.update(previousStatus, for: .dexcomShare) }
        FollowerSessionState.shared.update(.loggedOut, for: .dexcomShare)
        XCTAssertNotNil(FollowerSettingsRows.loginRow(id: "login", source: .dexcomShare, hasCredentials: true, action: {}))
        let actions = FollowerSettingsRows.accountToolbarActions(source: .dexcomShare, logOut: {})
        XCTAssertFalse(actions[0].isEnabled())

        FollowerSessionState.shared.update(.loggingIn, for: .dexcomShare)
        XCTAssertNil(FollowerSettingsRows.loginRow(id: "login", source: .dexcomShare, hasCredentials: true, action: {}))
        XCTAssertFalse(actions[0].isEnabled())

        FollowerSessionState.shared.update(.loggedIn, for: .dexcomShare)
        XCTAssertNil(FollowerSettingsRows.loginRow(id: "login", source: .dexcomShare, hasCredentials: true, action: {}))
        XCTAssertTrue(actions[0].isEnabled())
    }

    @MainActor
    func testCareLinkConditionalLoginAndPatientRows() {
        let previousSnapshot = CareLinkAccountState.shared.snapshot
        let previousUsername = UserDefaults.standard.careLinkUsername
        let previousPassword = UserDefaults.standard.careLinkPassword
        defer {
            CareLinkAccountState.shared.update { $0 = previousSnapshot }
            UserDefaults.standard.careLinkUsername = previousUsername
            UserDefaults.standard.careLinkPassword = previousPassword
        }
        UserDefaults.standard.careLinkUsername = "user"
        UserDefaults.standard.careLinkPassword = "password"

        CareLinkAccountState.shared.update { $0 = CareLinkStatusSnapshot(status: .loginRequired) }
        let loggedOutRows = screenRows(CareLinkFollowerSettingsScreen.make())
        XCTAssertTrue(loggedOutRows.contains { $0.id == "careLink.connection.login" })
        XCTAssertEqual(loggedOutRows.first { $0.id == "careLink.patient" }?.detail, "-")

        let singlePatient = CareLinkPatient(id: "1", username: "one", firstName: "One", lastName: nil)
        CareLinkAccountState.shared.update {
            $0 = CareLinkStatusSnapshot(status: .active, patients: [singlePatient], selectedPatientID: "1")
        }
        let singlePatientRow = screenRows(CareLinkFollowerSettingsScreen.make()).first { $0.id == "careLink.patient" }
        XCTAssertEqual(singlePatientRow?.detail, "One")
        XCTAssertNil(singlePatientRow?.control)

        let patients = [
            CareLinkPatient(id: "1", username: "one", firstName: "One", lastName: nil),
            CareLinkPatient(id: "2", username: "two", firstName: "Two", lastName: nil)
        ]
        CareLinkAccountState.shared.update {
            $0 = CareLinkStatusSnapshot(status: .active, patients: patients, selectedPatientID: "1")
        }
        let activeScreen = CareLinkFollowerSettingsScreen.make()
        XCTAssertFalse(screenRowIDs(activeScreen).contains("careLink.connection.login"))
        let patientRow = screenRows(activeScreen).first { $0.id == "careLink.patient" }
        guard case .menuWithSelectionTitle? = patientRow?.control else {
            return XCTFail("Multiple CareLink patients should use the selectable Profile row")
        }
    }

    // MARK: - Parent screen

    func testFollowerParentContainsOnlySourceAndStatusRows() {
        let standard = UserDefaults.standard
        let previousMaster = standard.isMaster
        let previousSource = standard.followerDataSourceType
        defer {
            standard.isMaster = previousMaster
            standard.followerDataSourceType = previousSource
        }

        standard.isMaster = false
        for source in [FollowerDataSourceType.careLink, .calendar, .dexcomShare] {
            standard.followerDataSourceType = source
            let model = SettingsViewDataSourceSettingsViewModel(coreDataManager: nil)
            let sections = model.settingsSections(sectionIDBase: 0)
            XCTAssertEqual(
                sections[1].rows.filter(\.isVisible).map(\.id),
                ["dataSource.followerDataSource", "dataSource.followerStatus"]
            )
        }
    }

    func testLocalTreatmentCutoverLocksExternalTherapySourceMenuAndStaleAction() throws {
        let standard = UserDefaults.standard
        let cutoverKey = TreatmentSourceCutover.defaultsKey
        let previousCutover = standard.object(forKey: cutoverKey)
        let previousSource = standard.therapyDataSourceType
        let previousNightscout = standard.nightscoutEnabled
        defer {
            if let previousCutover { standard.set(previousCutover, forKey: cutoverKey) }
            else { standard.removeObject(forKey: cutoverKey) }
            standard.therapyDataSourceType = previousSource
            standard.nightscoutEnabled = previousNightscout
        }
        standard.removeObject(forKey: cutoverKey)
        standard.nightscoutEnabled = true
        standard.therapyDataSourceType = .none

        let model = SettingsViewDataSourceSettingsViewModel(coreDataManager: nil)
        let before = try XCTUnwrap(model.settingsSections(sectionIDBase: 0)[0].rows.first {
            $0.id == "dataSource.therapyDataSource"
        })
        guard case let .menuWithSelectionTitle(_, _, selectStaleOption)? = before.control else {
            return XCTFail("Expected treatment-source menu before cutover")
        }

        XCTAssertTrue(TreatmentSourceCutover.persist(.init(
            cutoff: Date(), insulinSourceBundleID: "test.mysugr.insulin",
            carbohydrateSourceBundleID: "test.mysugr.carbs")))
        selectStaleOption(1) // Nightscout was available when the menu was created.
        XCTAssertEqual(standard.therapyDataSourceType, .none)
        XCTAssertFalse(model.isEnabled(index: 13))

        let after = try XCTUnwrap(model.settingsSections(sectionIDBase: 0)[0].rows.first {
            $0.id == "dataSource.therapyDataSource"
        })
        XCTAssertFalse(after.isEnabled)
        guard case let .menuWithSelectionTitle(options, selectedTitle, _)? = after.control else {
            return XCTFail("Expected locked treatment-source menu after cutover")
        }
        XCTAssertEqual(options().map(\.title), [TherapyDataSourceType.none.description])
        XCTAssertEqual(selectedTitle(), TherapyDataSourceType.none.description)
    }

    func testKeepAlivePickerPairsEachDescriptionWithItsSymbol() {
        let standard = UserDefaults.standard
        let previousMaster = standard.isMaster
        let previousKeepAliveType = standard.followerBackgroundKeepAliveType
        defer {
            standard.isMaster = previousMaster
            standard.followerBackgroundKeepAliveType = previousKeepAliveType
        }

        standard.isMaster = false
        standard.followerBackgroundKeepAliveType = .normal

        let model = SettingsViewDataSourceSettingsViewModel(coreDataManager: nil)
        let keepAliveRow = model.settingsSections(sectionIDBase: 0)[0].rows.first {
            $0.id == "dataSource.followerKeepAlive"
        }
        guard case let .menu(options, _)? = keepAliveRow?.control else {
            return XCTFail("Keep-alive row did not expose its menu options")
        }

        let menuOptions = options()
        XCTAssertEqual(menuOptions.map(\.title), FollowerBackgroundKeepAliveType.allCases.map(\.description))
        XCTAssertEqual(menuOptions.map(\.symbolName), ["d.circle", "n.circle", "a.circle", "c.circle", "heart.circle"])
        XCTAssertEqual(menuOptions.filter(\.isSelected).map(\.symbolName), ["n.circle"])
    }

    func testSourcePickerClearsConnectionTimestampWithoutDeletingCredentials() {
        let standard = UserDefaults.standard
        let previousMaster = standard.isMaster
        let previousSource = standard.followerDataSourceType
        let previousTimestamp = standard.timeStampOfLastFollowerConnection
        let previousUsername = standard.dexcomShareAccountName
        defer {
            standard.isMaster = previousMaster
            standard.followerDataSourceType = previousSource
            standard.timeStampOfLastFollowerConnection = previousTimestamp
            standard.dexcomShareAccountName = previousUsername
        }

        standard.isMaster = false
        standard.followerDataSourceType = .nightscout
        standard.timeStampOfLastFollowerConnection = now
        standard.dexcomShareAccountName = "retained account"

        let model = SettingsViewDataSourceSettingsViewModel(coreDataManager: nil)
        let sourceRow = model.settingsSections(sectionIDBase: 0)[1].rows[0]
        guard case let .menu(_, selectOption)? = sourceRow.control,
              let dexcomIndex = FollowerDataSourceType.allEnabledCases.firstIndex(of: .dexcomShare) else {
            return XCTFail("Follower source row did not expose its typed menu action")
        }
        selectOption?(dexcomIndex)

        XCTAssertEqual(standard.followerDataSourceType, .dexcomShare)
        XCTAssertNil(standard.timeStampOfLastFollowerConnection)
        XCTAssertEqual(standard.dexcomShareAccountName, "retained account")
    }

    private let now = Date(timeIntervalSince1970: 2_000_000_000)

    private func status(
        _ source: FollowerDataSourceType,
        sessionStatus: FollowerSessionStatus? = nil
    ) -> FollowerConnectionPresentation {
        FollowerConnectionPresentation.resolve(
            source: source,
            defaults: defaults,
            now: now,
            sessionStatus: sessionStatus
        )
    }

    @MainActor
    private func screenRows(_ screen: SettingsScreen) -> [SettingsRow] {
        let presenter = SettingsActionPresenter(router: SettingsRouter())
        return screen.makeSections(presenter).flatMap { $0.section().rows.filter(\.isVisible) }
    }

    @MainActor
    private func screenRowIDs(_ screen: SettingsScreen) -> [String] {
        screenRows(screen).map(\.id)
    }

    private func withTemporaryStandardDefaults(_ body: (UserDefaults) throws -> Void) rethrows {
        let standard = UserDefaults.standard
        let keys: [UserDefaults.Key] = [
            .isMaster,
            .followerDataSourceType,
            .transmitterTypeAsString,
            .loopShareType,
            .loopShareSmoothedData,
            .loopShareMedtrumNano,
            .enableSmoothing,
            .readingsStoredInSharedUserDefaultsAsDictionary
        ]
        let previousValues = keys.map { ($0.rawValue, standard.object(forKey: $0.rawValue)) }
        defer {
            for (key, value) in previousValues {
                if let value {
                    standard.set(value, forKey: key)
                } else {
                    standard.removeObject(forKey: key)
                }
            }
        }

        try body(standard)
    }
}
