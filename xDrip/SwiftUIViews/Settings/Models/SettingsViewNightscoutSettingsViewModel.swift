import Foundation
import os
import SwiftUI

fileprivate enum Setting:Int, CaseIterable {
    
    /// should readings be uploaded or not
    case nightscoutEnabled = 0
    
    /// open web view with Nightscout URL
    case openNightscout = 1
    
    /// nightscout follower type
    case nightscoutFollowType = 2
    
    /// nightscout url
    case nightscoutUrl = 3
    
    /// nightscout api key
    case nightscoutAPIKey = 4
    
    /// nightscout api key
    case token = 5
    
    /// port
    case port = 6
    
    /// to allow testing explicitly
    case testUrlAndAPIKey = 7
    
    /// should sensor start time be uploaded to NS yes or no
    case uploadSensorStartTime = 8
    
    /// use nightscout schedule or not
    case useSchedule = 9
    
    /// open uiviewcontroller to edit schedule
    case schedule = 10
    
}

enum NightscoutSettingsRowGroup {
    case nightscout
    case connectionSettings
    case actions
    case uploadSchedule
}

extension NightscoutConnectionStatus {
    /// The overview and test row must agree even just after a failed check.
    static func settingsIndicator(_ defaults: UserDefaults = .standard, now: Date = Date()) -> SettingsIndicator? {
        guard defaults.nightscoutEnabled else { return nil }
        if lastAttemptFailed(defaults) { return SettingsIndicator(color: ConstantsAppColors.urgent) }
        guard let last = defaults.timeStampOfLastFollowerConnection else { return nil }
        let threshold = now.addingTimeInterval(-Double(ConstantsFollower.secondsUntilFollowerDisconnectWarningNightscout))
        return SettingsIndicator(color: last > threshold ? ConstantsAppColors.normal : ConstantsAppColors.urgent)
    }
}

/// A response from a server is not proof of an authorized Nightscout connection.
/// Do not display or log response bodies, which can include private data.
enum NightscoutProbeResult: Equatable {
    case verified
    case denied
    case failed(Int?)

    private struct Reply: Decodable { let status: String }

    init(data: Data?, response: URLResponse?, error: Error?) {
        guard error == nil, let http = response as? HTTPURLResponse else {
            self = .failed(nil)
            return
        }
        switch http.statusCode {
        case 200:
            // Nightscout GET /api/v1/experiments/test returns {"status":"ok"}.
            guard http.mimeType?.lowercased() == "application/json", let data,
                  let reply = try? JSONDecoder().decode(Reply.self, from: data), reply.status == "ok" else {
                self = .failed(http.statusCode)
                return
            }
            self = .verified
        case 401, 403: self = .denied
        default: self = .failed(http.statusCode)
        }
    }

    var title: String {
        self == .verified ? TextsNightscout.verificationSuccessfulAlertTitle : TextsNightscout.verificationErrorAlertTitle
    }

    var message: String {
        switch self {
        case .verified: return TextsNightscout.verificationSuccessfulAlertBody
        case .denied: return "Nightscout afviste adgangen. Kontrollér API_SECRET eller token."
        case .failed(let code):
            if let code { return "Uventet svar fra Nightscout (HTTP \(code)). Kontrollér adressen." }
            return "Ingen forbindelse til Nightscout. Kontrollér adressen og internetforbindelsen."
        }
    }
}

class SettingsViewNightscoutSettingsViewModel {
    
    // MARK: - properties

    private let rowGroup: NightscoutSettingsRowGroup
    
    /// in case info message or errors occur like credential check error, then this closure will be called with title and message
    /// - parameters:
    ///     - first parameter is title
    ///     - second parameter is the message
    ///
    /// the viewcontroller sets it by calling storeMessageHandler
    private var messageHandler: ((String, String) -> Void)?

    /// used to refresh the action rows when the Nightscout connection timestamp changes
    private var sectionReloadClosure: (() -> Void)?

    /// refreshes the relative connection timestamp while the Nightscout actions section is visible
    private var connectionTimestampRefreshTimer: Timer?
    private var activeProbe: UUID?
    private var latestCheckFailed: Bool { NightscoutConnectionStatus.lastAttemptFailed() }
    
    /// path to test API Secret
    private let nightscoutAuthTestPath = "/api/v1/experiments/test"
    
    /// for trace
    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryCGMG5)

    init(rowGroup: NightscoutSettingsRowGroup = .nightscout) {
        self.rowGroup = rowGroup
    }

    deinit {
        connectionTimestampRefreshTimer?.invalidate()
    }
    
    // MARK: - Native SwiftUI rows

    func settingsSectionTitle() -> String? {
        switch rowGroup {
        case .nightscout:
            return Texts_SettingsView.sectionTitleNightscout
        case .connectionSettings:
            return Texts_SettingsView.screenTitle
        case .actions:
            return nil
        case .uploadSchedule:
            return Texts_SettingsView.nightscoutUploadOptionsSectionTitle
        }
    }

    func settingsRows(sectionID: Int) -> [SettingsRow] {
        let nightscoutEnabled = UserDefaults.standard.nightscoutEnabled
        let masterModeRowsVisible = nightscoutEnabled && UserDefaults.standard.isMaster
        let sensorStartTimeRowVisible = masterModeRowsVisible || (nightscoutEnabled && isLibreLinkUpFollower)
        // AID parsing belongs to Nightscout only while Nightscout owns therapy imports.
        // CareLink therapy mode keeps Nightscout available as an export destination without
        // allowing both services to compete for pump state.
        let nightscoutOwnsTherapyImports = UserDefaults.standard.dataFlowPolicy.therapyDataSource == .nightscout
        let followTypes = NightscoutFollowType.allCasesForList
        var followTypeRow = nativeSettingsRow(
            id: "nightscout.followType",
            index: Setting.nightscoutFollowType.rawValue,
            sectionID: sectionID,
            isVisible: nightscoutEnabled && nightscoutOwnsTherapyImports
        )
        followTypeRow.accessory = .none
        followTypeRow.control = .menu(
            options: {
                followTypes.map {
                    SettingsMenuOption(
                        title: $0 == .openAPS ? "Trio/iAPS/AAPS" : $0.description,
                        isSelected: $0 == UserDefaults.standard.nightscoutFollowType
                    )
                }
            },
            selectOption: { index in
                guard followTypes.indices.contains(index) else { return }
                let oldFollowType = UserDefaults.standard.nightscoutFollowType
                let newFollowType = followTypes[index]
                guard newFollowType != oldFollowType else { return }
                UserDefaults.standard.nightscoutFollowType = newFollowType
                trace(
                    "Nightscout follower type was changed from '%{public}@' to '%{public}@'",
                    log: self.log,
                    category: ConstantsLog.categoryNightscoutSettingsViewModel,
                    type: .info,
                    troubleshooting: .standard(.configuration(.aidFollowerChanged(TroubleshootingAIDFollowerMode(newFollowType)))),
                    oldFollowType.description,
                    newFollowType.description
                )
            }
        )

        switch rowGroup {
        case .nightscout:
            return [
                nativeSettingsRow(id: "nightscout.enabled", index: Setting.nightscoutEnabled.rawValue, sectionID: sectionID),
                followTypeRow
            ]
        case .connectionSettings:
            return [
                nativeSettingsRow(id: "nightscout.url", index: Setting.nightscoutUrl.rawValue, sectionID: sectionID, isVisible: nightscoutEnabled),
                nativeSettingsRow(id: "nightscout.apiKey", index: Setting.nightscoutAPIKey.rawValue, sectionID: sectionID, isVisible: nightscoutEnabled),
                nativeSettingsRow(id: "nightscout.token", index: Setting.token.rawValue, sectionID: sectionID, isVisible: nightscoutEnabled),
                nativeSettingsRow(id: "nightscout.port", index: Setting.port.rawValue, sectionID: sectionID, isVisible: nightscoutEnabled)
            ]
        case .actions:
            return [
                actionRow(
                    id: "nightscout.openNightscout",
                    index: Setting.openNightscout.rawValue,
                    sectionID: sectionID,
                    symbolName: "safari",
                    isVisible: nightscoutEnabled,
                    isAvailable: UserDefaults.standard.nightscoutUrl != nil
                ),
                // Keep the last successful timestamp, but flag a later failed test.
                actionRow(
                    id: "nightscout.testUrlAndAPIKey",
                    index: Setting.testUrlAndAPIKey.rawValue,
                    sectionID: sectionID,
                    symbolName: "link.icloud",
                    isVisible: nightscoutEnabled,
                    detail: nightscoutLastConnectionText,
                    detailIndicator: NightscoutConnectionStatus.settingsIndicator()
                )
            ]
        case .uploadSchedule:
            return [
                nativeSettingsRow(id: "nightscout.uploadSensorStartTime", index: Setting.uploadSensorStartTime.rawValue, sectionID: sectionID, isVisible: sensorStartTimeRowVisible),
                nativeSettingsRow(id: "nightscout.useSchedule", index: Setting.useSchedule.rawValue, sectionID: sectionID, isVisible: masterModeRowsVisible),
                nativeSettingsRow(
                    id: "nightscout.schedule",
                    index: Setting.schedule.rawValue,
                    sectionID: sectionID,
                    isVisible: masterModeRowsVisible && UserDefaults.standard.nightscoutUseSchedule
                )
            ]
        }
    }

    /// Builds the Nightscout utility rows as link-style actions while still using
    /// the original selection logic below for the actual work.
    private func actionRow(
        id: String,
        index: Int,
        sectionID: Int,
        symbolName: String,
        isVisible: Bool,
        isAvailable: Bool = true,
        detail: String? = nil,
        detailIndicator: SettingsIndicator? = nil
    ) -> SettingsRow {
        var row = nativeSettingsRow(id: id, index: index, sectionID: sectionID, isVisible: isVisible)
        row.detail = detail ?? row.detail
        row.detailIndicator = detailIndicator
        row.icon = SettingsIcon(symbolName: symbolName, color: isAvailable ? .accentColor : ConstantsAppColors.tertiaryText)
        row.titleColor = isAvailable ? .accentColor : nil
        row.accessory = .none
        row.isEnabled = isAvailable
        return row
    }

    /// Shows how long ago Nightscout last had a known good connection. This uses
    /// the same timestamp as the root-view follower connection indicator. The
    /// current formatter is minute-based, so very recent checks appear as 0m ago.
    private var nightscoutLastConnectionText: String? {
        if latestCheckFailed { return "Test mislykkedes" }
        guard let lastConnection = UserDefaults.standard.timeStampOfLastFollowerConnection else {
            return nil
        }

        guard lastConnection > .distantPast else {
            return ""
        }

        return lastConnection.daysAndHoursAgo(appendAgo: true)
    }

    // MARK: - private functions

    private func probeRequest() -> URLRequest? {
        let defaults = UserDefaults.standard
        guard let site = defaults.nightscoutUrl,
              var components = URLComponents(string: site),
              ["https", "http"].contains(components.scheme?.lowercased() ?? ""),
              components.host?.isEmpty == false else { return nil }
        if defaults.nightscoutPort != 0 {
            guard (1...65535).contains(defaults.nightscoutPort) else { return nil }
            components.port = defaults.nightscoutPort
        }
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url.appendingPathComponent(nightscoutAuthTestPath),
                                 cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let key = defaults.nightscoutAPIKey {
            request.setValue(key.sha1(), forHTTPHeaderField: "api-secret")
        } else if let token = defaults.nightscoutToken {
            request.setValue(token, forHTTPHeaderField: "api-secret")
        }
        return request
    }

    private func testNightscoutCredentials() {
        let id = UUID()
        activeProbe = id
        guard let request = probeRequest() else {
            NightscoutConnectionStatus.recordFailure()
            sectionReloadClosure?()
            messageHandler?(TextsNightscout.verificationErrorAlertTitle, TextsNightscout.warningAPIKeyOrURLIsnil)
            return
        }
        messageHandler?(TextsNightscout.nightscoutAPIKeyAndURLStartedTitle,
                        TextsNightscout.nightscoutAPIKeyAndURLStartedBody)
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            let result = NightscoutProbeResult(data: data, response: response, error: error)
            DispatchQueue.main.async {
                guard let self, self.activeProbe == id, let current = self.probeRequest(),
                      current.url == request.url, current.allHTTPHeaderFields == request.allHTTPHeaderFields else { return }
                self.activeProbe = nil
                if result == .verified {
                    UserDefaults.standard.timeStampOfLastFollowerConnection = .now
                } else {
                    NightscoutConnectionStatus.recordFailure()
                }
                self.sectionReloadClosure?()
                self.messageHandler?(result.title, result.message)
            }
        }.resume()
    }

    private func callSectionReloadClosureInMainThread() {
        guard let sectionReloadClosure = sectionReloadClosure else { return }

        // Settings callbacks can be triggered from URLSession or timer work, so
        // keep the SwiftUI refresh safely on the main thread.
        DispatchQueue.main.async {
            sectionReloadClosure()
        }
    }

    /// Starts a small UI-only refresh timer so the connection age and status dot
    /// keep ageing while the Nightscout settings screen remains open.
    private func startConnectionTimestampRefreshTimer() {
        guard rowGroup == .actions else { return }

        connectionTimestampRefreshTimer?.invalidate()
        connectionTimestampRefreshTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            self?.sectionReloadClosure?()
        }
    }

    /// Clears the last known good connection when the Nightscout connection
    /// settings change, because the previous success no longer proves that the
    /// new URL, secret, token, port or enabled state can connect.
    private func resetLastConnectionTimestamp() {
        activeProbe = nil
        UserDefaults.standard.removeObject(forKey: NightscoutConnectionStatus.failureKey)
        UserDefaults.standard.timeStampOfLastFollowerConnection = .distantPast
        callSectionReloadClosureInMainThread()
    }
    
}

/// conforms to SettingsViewModelProtocol for all nightscout settings in the first sections screen
extension SettingsViewNightscoutSettingsViewModel: SettingsViewModelProtocol {

    func storeRowReloadClosure(rowReloadClosure: ((Int) -> Void)) {}

    func storeSectionReloadClosure(sectionReloadClosure: @escaping (() -> Void)) {
        self.sectionReloadClosure = sectionReloadClosure
        startConnectionTimestampRefreshTimer()
    }
    

    func storeMessageHandler(messageHandler: @escaping ((String, String) -> Void)) {
        self.messageHandler = messageHandler
    }
    
   func completeSettingsViewRefreshNeeded(index: Int) -> Bool {
        return false
    }
    
    func isEnabled(index: Int) -> Bool {
        return true
    }
    
    func onRowSelect(index: Int) -> SettingsSelectedRowAction {
        
        guard let setting = Setting(rawValue: index) else { fatalError("Unexpected Section") }
        
        switch setting {
            
        case .nightscoutEnabled:
            return SettingsSelectedRowAction.nothing
            
        case .nightscoutFollowType:
                // data to be displayed in list from which user needs to pick a live activity type
                var data = [String]()
                var selectedRow: Int?
                var index = 0
                
            let currentNightscoutFollowType = UserDefaults.standard.nightscoutFollowType
                
                // get all Nightscout follower types and add the description to data. Search for the type that matches the FightscoutFollowerType that is currently stored in userdefaults.
                for nightscoutFollowType in NightscoutFollowType.allCasesForList {
                    
                    data.append(nightscoutFollowType.descriptionExpanded)
                    
                    if nightscoutFollowType == currentNightscoutFollowType {
                        selectedRow = index
                    }
                    index += 1
                }
                
                return SettingsSelectedRowAction.selectFromList(title: Texts_SettingsView.labelNightscoutFollowType, data: data, selectedRow: selectedRow, actionTitle: nil, cancelTitle: nil, actionHandler: {(index:Int) in
                    
                    // we'll set this here so that we can use it in the else statement for logging
                    let oldNightscoutFollowType = UserDefaults.standard.nightscoutFollowType
                    
                    if index != selectedRow {
                        
                        UserDefaults.standard.nightscoutFollowType = NightscoutFollowType(forRowAt: index) ?? .none
                        
                        let newNightscoutFollowType = UserDefaults.standard.nightscoutFollowType
                        
                        trace(
                            "Nightscout follower type was changed from '%{public}@' to '%{public}@'",
                            log: self.log,
                            category: ConstantsLog.categoryNightscoutSettingsViewModel,
                            type: .info,
                            troubleshooting: .standard(.configuration(.aidFollowerChanged(TroubleshootingAIDFollowerMode(newNightscoutFollowType)))),
                            oldNightscoutFollowType.description,
                            newNightscoutFollowType.description
                        )
                    }
                }, cancelHandler: nil, didSelectRowHandler: nil)
            
        case .nightscoutUrl:
            return SettingsSelectedRowAction.askText(title: Texts_SettingsView.labelNightscoutUrl, message: Texts_SettingsView.giveNightscoutUrl, keyboardType: .URL, text: UserDefaults.standard.nightscoutUrl != nil ? UserDefaults.standard.nightscoutUrl : ConstantsNightscout.defaultNightscoutUrl, placeHolder: nil, actionTitle: nil, cancelTitle: nil, actionHandler: {(nightscouturl: String) in
                
                // if user gave empty string then set to nil
                // if not nil, and if not starting with http or https, add https, and remove ending /
                var enteredURL = nightscouturl.toNilIfLength0()
                
                // assuming that the enteredURL isn't nil, isn't the default value and hasn't been entered without a valid scheme
                if enteredURL != nil && enteredURL != ConstantsNightscout.defaultNightscoutUrl  && !enteredURL!.startsWith("https://http") {
                    
                    // if self doesn't start with http or https, then add https. This might not make sense, but it will guard against throwing fatal errors when trying to get the scheme of the Endpoint
                    if !enteredURL!.startsWith("http://") && !enteredURL!.startsWith("https://") {
                        enteredURL = "https://" + enteredURL!
                    }
                    
                    // if url ends with /, remove it
                    if enteredURL!.last == "/" {
                        enteredURL!.removeLast()
                    }
                    
                    // remove the api path if it exists - useful for people pasting in xDrip+ Base URLs
                    enteredURL = enteredURL!.replacingOccurrences(of: "/api/v1", with: "")
                    
                    // if we've got a valid URL, then let's break it down
                    if let enteredURLComponents = URLComponents(string: enteredURL!) {
                        
                        // pull the port info if it exists and set the port
                        if let port = enteredURLComponents.port {
                            UserDefaults.standard.nightscoutPort = port
                        }
                        
                        // pull the "user" info if it exists and use it to set the API_SECRET
                        if let user = enteredURLComponents.user {
                            UserDefaults.standard.nightscoutAPIKey = user.toNilIfLength0()
                        }
                        
                        // if the user has pasted in a URL with a token, then let's parse it out and use it
                        if let token = enteredURLComponents.queryItems?.first(where: { $0.name == "token" })?.value {
                            UserDefaults.standard.nightscoutToken = token.toNilIfLength0()
                        }
                        
                        // finally, let's make a clean URL with just the scheme and host. We don't need to add anything else as this is basically the only thing we were asking for in the first place.
                        var nighscoutURLComponents = URLComponents()
                        nighscoutURLComponents.scheme = "https"
                        nighscoutURLComponents.host = enteredURLComponents.host?.lowercased()
                        
                        UserDefaults.standard.nightscoutUrl = nighscoutURLComponents.string!
                        
                    }
                    
                } else {
                    
                    // there must be something wrong with the URL the user is trying to add, so let's just ignore it
                    UserDefaults.standard.nightscoutUrl = nil
                    
                }

                self.resetLastConnectionTimestamp()
                
            }, cancelHandler: nil, inputValidator: nil)

        case .nightscoutAPIKey:
            return SettingsSelectedRowAction.askText(title: Texts_SettingsView.labelNightscoutAPIKey, message:  Texts_SettingsView.giveNightscoutAPIKey, keyboardType: .credential, text: UserDefaults.standard.nightscoutAPIKey, placeHolder: "MyAPISecret123", actionTitle: nil, cancelTitle: nil, actionHandler: {(apiKey: String) in
                UserDefaults.standard.nightscoutAPIKey = apiKey.trimmingCharacters(in: .whitespaces).toNilIfLength0()
                self.resetLastConnectionTimestamp()
            }, cancelHandler: nil, inputValidator: nil)

        case .port:
            return SettingsSelectedRowAction.askText(title: Texts_SettingsView.nightscoutPort, message: nil, keyboardType: .numberPad, text: UserDefaults.standard.nightscoutPort != 0 ? UserDefaults.standard.nightscoutPort.description : nil, placeHolder: "1337", fieldTitle: Texts_SettingsView.enterNightscoutPortNumber, actionTitle: nil, cancelTitle: nil, actionHandler: {(port: String) in
                if let port = port.trimmingCharacters(in: .whitespaces).toNilIfLength0() {
                    UserDefaults.standard.nightscoutPort = Int(port) ?? 0
                } else {
                    UserDefaults.standard.nightscoutPort = 0
                }
                self.resetLastConnectionTimestamp()
            }, cancelHandler: nil, inputValidator: nil)
        
        case .token:
            return SettingsSelectedRowAction.askText(title: Texts_SettingsView.nightscoutToken, message: Texts_SettingsView.giveNightscoutToken, keyboardType: .credential, text: UserDefaults.standard.nightscoutToken, placeHolder: "readable-3f033c4515e623c2", actionTitle: nil, cancelTitle: nil, actionHandler: {(token: String) in
                UserDefaults.standard.nightscoutToken = token.trimmingCharacters(in: .whitespaces).toNilIfLength0()
                self.resetLastConnectionTimestamp()
            }, cancelHandler: nil, inputValidator: nil)
            
        case .testUrlAndAPIKey:
            return .callFunction { [weak self] in
                guard let self else { return }

                self.testNightscoutCredentials()
            }
            
        case .openNightscout:
            guard let nightscoutURL = UserDefaults.standard.nightscoutUrl,
                  let url = URL(string: nightscoutURL),
                  var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
                return .nothing
            }

            if UserDefaults.standard.nightscoutPort != 0 {
                components.port = UserDefaults.standard.nightscoutPort
            }

            if let token = UserDefaults.standard.nightscoutToken {
                components.queryItems = [URLQueryItem(name: "token", value: token)]
            }

            guard let url = components.url else { return .nothing }

            return .openURL(url)

        case .useSchedule:
            return .nothing
            
        case .schedule:
            return .performSegue(withIdentifier: SettingsSegueIdentifier.settingsToSchedule.rawValue, sender: self)
            
        case .uploadSensorStartTime:
            return SettingsSelectedRowAction.nothing
        }
    }
    
    func sectionTitle() -> String? {
        return Texts_SettingsView.sectionTitleNightscout
    }

    func numberOfRows() -> Int {
        
        // if nightscout upload not enabled then only first row is shown
        if UserDefaults.standard.nightscoutEnabled {
            
            // Follower mode normally shows only the connection and action rows.
            // LibreLinkUp also exposes the sensor-start option because it supplies the timestamp.
            if !UserDefaults.standard.isMaster {
                return isLibreLinkUpFollower ? 9 : 8
            }
            
            // if schedule not enabled then show all rows except the last which is to edit the schedule
            if !UserDefaults.standard.nightscoutUseSchedule {
                return Setting.allCases.count - 1
            }
            
            return Setting.allCases.count
            
        } else {
            return 1
        }
    }

    /// LibreLinkUp is currently the only follower service that supplies an authoritative
    /// sensor start timestamp, so the Nightscout option must remain hidden for other sources.
    private var isLibreLinkUpFollower: Bool {
        guard !UserDefaults.standard.isMaster else { return false }

        return UserDefaults.standard.followerDataSourceType == .libreLinkUp || UserDefaults.standard.followerDataSourceType == .libreLinkUpRussia
    }

    func settingsRowText(index: Int) -> String {
        guard let setting = Setting(rawValue: index) else { fatalError("Unexpected Section") }
        
        switch setting {
        case .nightscoutEnabled:
            return Texts_SettingsView.labelNightscoutEnabled
        case .nightscoutFollowType:
            return Texts_SettingsView.labelNightscoutFollowType
        case .nightscoutUrl:
            return Texts_SettingsView.labelNightscoutUrl
        case .nightscoutAPIKey:
            return Texts_SettingsView.labelNightscoutAPIKey
        case .port:
            return Texts_SettingsView.nightscoutPort
        case .token:
            return Texts_SettingsView.nightscoutToken
        case .useSchedule:
            return Texts_SettingsView.enableSchedule
        case .schedule:
            return Texts_SettingsView.schedule
        case .uploadSensorStartTime:
            return Texts_SettingsView.uploadSensorStartTime
        case .testUrlAndAPIKey:
            return Texts_SettingsView.testUrlAndAPIKey
        case .openNightscout:
            return Texts_SettingsView.openNightscout
        }
    }
    
    func accessoryType(index: Int) -> SettingsAccessory {
        guard let setting = Setting(rawValue: index) else { fatalError("Unexpected Section") }
        
        switch setting {
        case .nightscoutFollowType, .nightscoutUrl, .nightscoutAPIKey, .port, .token, .schedule:
            return .disclosure
        case .openNightscout:
            return UserDefaults.standard.nightscoutUrl == nil ? .none : .disclosure
        default:
            return .none
        }
    }
    
    func detailedText(index: Int) -> String? {
        guard let setting = Setting(rawValue: index) else { fatalError("Unexpected Section") }
        
        switch setting {
        case .nightscoutFollowType:
            return UserDefaults.standard.nightscoutFollowType.description
        case .nightscoutUrl:
            return UserDefaults.standard.nightscoutUrl ?? Texts_SettingsView.valueIsRequired
        case .nightscoutAPIKey:
            return UserDefaults.standard.nightscoutAPIKey?.obscured() ?? nil
        case .port:
            return UserDefaults.standard.nightscoutPort != 0 ? UserDefaults.standard.nightscoutPort.description : nil
        case .token:
            return UserDefaults.standard.nightscoutToken?.obscured() ?? ""
        case .openNightscout:
            return UserDefaults.standard.nightscoutUrl == nil ? Texts_HomeView.nightscoutURLMissing : nil
        default:
            return nil
        }
    }

    func settingsToggle(index: Int) -> SettingsToggleControl? {
        guard let setting = Setting(rawValue: index) else { fatalError("Unexpected Section") }

        switch setting {
        case .nightscoutEnabled:
            return SettingsToggleControl(
                isOn: { UserDefaults.standard.nightscoutEnabled },
                setIsOn: { [weak self] isOn in
                    guard let self else { return }
                    trace("nightscoutEnabled changed by user to %{public}@", log: self.log, category: ConstantsLog.categorySettingsViewNightscoutSettingsViewModel, type: .info, isOn.description)
                    UserDefaults.standard.nightscoutEnabled = isOn
                    self.resetLastConnectionTimestamp()
                }
            )
        case .useSchedule:
            return SettingsToggleControl(
                isOn: { UserDefaults.standard.nightscoutUseSchedule },
                setIsOn: { [weak self] isOn in
                    guard let self else { return }
                    trace("useSchedule changed by user to %{public}@", log: self.log, category: ConstantsLog.categorySettingsViewNightscoutSettingsViewModel, type: .info, isOn.description)
                    UserDefaults.standard.nightscoutUseSchedule = isOn
                }
            )
        case .uploadSensorStartTime:
            return SettingsToggleControl(
                isOn: { UserDefaults.standard.uploadSensorStartTimeToNS },
                setIsOn: { [weak self] isOn in
                    guard let self else { return }
                    trace("uploadSensorStartTime changed by user to %{public}@", log: self.log, category: ConstantsLog.categorySettingsViewNightscoutSettingsViewModel, type: .info, isOn.description)
                    UserDefaults.standard.uploadSensorStartTimeToNS = isOn
                }
            )
        default:
            return nil
        }
    }
    
    
}

extension SettingsViewNightscoutSettingsViewModel: TimeSchedule {
    
    func serviceName() -> String {
        return "Nightscout"
    }
    
    func getSchedule() -> [Int] {

        var schedule = [Int]()
        
        if let scheduleInSettings = UserDefaults.standard.nightscoutSchedule {
            
            schedule = scheduleInSettings.split(separator: "-").map({Int($0) ?? 0})
            
        }

        return schedule
        
    }
    
    func storeSchedule(schedule: [Int]) {
        
        var scheduleToStore: String?
        
        for entry in schedule {
            
            if scheduleToStore == nil {
                
                scheduleToStore = entry.description
                
            } else {
                
                scheduleToStore = scheduleToStore! + "-" + entry.description
                
            }
            
        }
        
        UserDefaults.standard.nightscoutSchedule = scheduleToStore
        
    }
    
    
}
