import Foundation
import Security
import CryptoKit
import WatchConnectivity
import SwiftUI

// Read-only mirror. No ingestion into the clinical store or command channel.
enum WatchMirror {
    static let sinceKey = "watchMirrorOwnerSince"
    static let configKey = "watchMirrorConfig1"
    static let queryKey = "watchMirrorQuery1"
    static let changed = Notification.Name("watchMirrorConfigChanged")
    static func hex(_ bytes: some Sequence<UInt8>) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
    static func channel(for session: UUID) -> String {
        hex(SHA256.hash(data: Data(("watch-v1/" + session.uuidString).utf8)))
    }
    static func validKey(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    struct Sample: Codable, Equatable, Sendable {
        let channel: String
        let mgdl: Double
        let time: Int
        var date: Date { Date(timeIntervalSince1970: TimeInterval(time)) }
        func valid(for session: UUID, at now: Date, maxAge: TimeInterval = 180) -> Bool {
            channel == WatchMirror.channel(for: session) && mgdl.isFinite && mgdl > 0 && mgdl <= 1000 &&
            (-15...maxAge).contains(now.timeIntervalSince(date))
        }
    }
    struct Access: Codable, Equatable, Sendable {
        let host: String
        let write: String
        let read: String?
        var writer: Access { Access(host: host, write: write, read: nil) }
        var valid: Bool {
            WatchMirror.validKey(write) && (read.map(WatchMirror.validKey) ?? true) &&
            WatchMirror.endpoint(host) != nil
        }
    }
    static func endpoint(_ host: String) -> URL? {
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count > 1, host.utf8.count <= 253,
              labels.allSatisfy({ part in
                  (1...63).contains(part.utf8.count) && part.first != "-" && part.last != "-" &&
                  part.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
              }), labels.last?.allSatisfy(\.isLetter) == true else { return nil }
        return URL(string: "https://\(host)/v1/watch")
    }
    private static var key: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: "watch-status-v1",
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "xdrip") + ".watch-mirror"]
    }
    static func load() -> Access? {
        var query = key
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let access = try? JSONDecoder().decode(Access.self, from: data),
              access.valid else { return nil }
        return access
    }
    @discardableResult static func store(_ access: Access?) -> Bool {
        guard let access else {
            let result = SecItemDelete(key as CFDictionary)
            return result == errSecSuccess || result == errSecItemNotFound
        }
        guard access.valid, let data = try? JSONEncoder().encode(access) else { return false }
        let values: [String: Any] = [kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let result = SecItemUpdate(key as CFDictionary, values as CFDictionary)
        if result == errSecItemNotFound {
            return SecItemAdd(key.merging(values) { _, rhs in rhs } as CFDictionary, nil) == errSecSuccess
        }
        return result == errSecSuccess
    }
    private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }
    private static let transport: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()
    static func call(host: String, key: String, method: String, body: Data? = nil) async throws -> Data {
        guard let url = endpoint(host), validKey(key) else { throw URLError(.badURL) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = method
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (data, response) = try await transport.data(for: request)
        guard let http = response as? HTTPURLResponse, http.url == url,
              data.count <= 1024 else { throw URLError(.badServerResponse) }
        switch (method, http.statusCode) {
        case ("GET", 200), ("GET", 204), ("HEAD", 204), ("PUT", 204), ("DELETE", 204), ("POST", 200): break
        case (_, 401), (_, 403): throw URLError(.userAuthenticationRequired)
        default: throw URLError(.badServerResponse)
        }
        return data
    }

    #if os(watchOS)
    static func receive(_ data: Data) -> Bool {
        if data.isEmpty {
            UserDefaults.standard.removeObject(forKey: "watchMirrorLastAccepted")
            return store(nil)
        }
        guard let access = try? JSONDecoder().decode(Access.self, from: data), access.read == nil else { return false }
        return store(access)
    }
    static func requestAccess() {
        let link = WCSession.default
        guard link.activationState == .activated, link.isReachable else { return }
        link.sendMessage([queryKey:true], replyHandler: { response in
            if let data = response[configKey] as? Data { _ = receive(data) }
        }, errorHandler: { _ in })
    }
    static func publish(_ sample: Sample, session: UUID) {
        Task { await WatchMirrorSender.shared.offer(sample, session: session) }
    }
    #else
    static var configuration: [String: Any] {
        if let writer = load()?.writer, let data = try? JSONEncoder().encode(writer) { return [configKey: data] }
        // Never translate temporarily locked Keychain access to a deliberate stop.
        return SecItemCopyMatching(key as CFDictionary, nil) == errSecItemNotFound ? [configKey: Data()] : [:]
    }
    static func updateWatch() {
        NotificationCenter.default.post(name: changed, object: nil)
        guard WCSession.isSupported() else { return }
        let link = WCSession.default
        if link.activationState == .activated, link.isReachable {
            link.sendMessage(configuration, replyHandler: nil, errorHandler: { _ in })
        }
    }
    #endif
}

#if os(watchOS)
private actor WatchMirrorSender {
    static let shared = WatchMirrorSender()
    private var lastAttempt: Date?
    private var lastSession: UUID?
    private var busy = false
    func offer(_ sample: WatchMirror.Sample, session: UUID) async {
        let now = Date()
        guard !busy, sample.valid(for: session, at: now),
              lastSession != session || now.timeIntervalSince(lastAttempt ?? .distantPast) >= 55,
              LibreWatchSessionStore.loadOwnership() == .watch, LibreWatchSessionStore.loadSession()?.id == session,
              let access = WatchMirror.load(), access.read == nil else { return }
        busy = true
        lastAttempt = now
        lastSession = session
        defer { busy = false }
        // A missing connection never retries on a timer, blocks a reading or removes an outbox item.
        do {
            // Check revocation without first disclosing a sample after an offline stop.
            _ = try await WatchMirror.call(host: access.host, key: access.write, method: "HEAD")
            guard WatchMirror.load() == access, sample.valid(for: session, at: Date()),
                  LibreWatchSessionStore.loadOwnership() == .watch, LibreWatchSessionStore.loadSession()?.id == session else { return }
            _ = try await WatchMirror.call(host: access.host, key: access.write, method: "PUT",
                                           body: JSONEncoder().encode(sample))
            if WatchMirror.load() == access { UserDefaults.standard.set(sample.date, forKey: "watchMirrorLastAccepted") }
        } catch URLError.userAuthenticationRequired {
            if WatchMirror.load() == access { _ = WatchMirror.receive(Data()) }
        } catch { /* The next fresh sample is the next opportunity. */ }
    }
}
#else
struct WatchMirrorSettings: View {
    @State private var access = WatchMirror.load()
    @State private var busy = false
    @State private var error: String?
    @State private var consent = false
    @State private var requestedServer: MealAssistantRelay?
    var body: some View {
        Section {
            Button {
                if access == nil {
                    requestedServer = MealAssistantRelay.read()
                    consent = true
                } else { change() }
            } label: {
                Label(access == nil ? "Del målinger fra uret" : "Stop deling fra uret", systemImage: "antenna.radiowaves.left.and.right")
            }.disabled(busy)
            if busy { ProgressView() }
            if let error { Text(error).font(.footnote).foregroundStyle(.secondary) }
        } header: { Text("Apple Watch · via nettet") } footer: {
            Text(access == nil ? "Valgfrit. Uret måler også uden net." :
                "Den seneste måling vises på Hjem, når uret måler. Måling og alarmer fungerer uafhængigt af deling.")
        }
        .alert("Del via din private server?", isPresented: $consent) {
            Button("Annuller", role: .cancel) {}
            Button("Slå til") { change() }
        } message: {
            Text("Uret sender glukose, tidspunkt og en anonym sessionskode til \(requestedServer?.host ?? "din server") via Wi-Fi eller mobilnet. Serveren beholder kun sidste måling i op til 15 minutter. Ingen data sendes til OpenAI. Kan bruge ekstra strøm og mobildata.")
        }
    }

    private func change() {
        guard !busy else { return }
        busy = true
        error = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                if let access, let read = access.read {
                    do {
                        _ = try await WatchMirror.call(host: access.host, key: read, method: "DELETE")
                    } catch URLError.userAuthenticationRequired {
                        // A lost response to an earlier DELETE must not strand the phone.
                        // Revoke on the same host only, using the original provisioning authority.
                        guard let relay = MealAssistantRelay.read(), relay.host == access.host else {
                            throw URLError(.userAuthenticationRequired)
                        }
                        _ = try await WatchMirror.call(host: access.host, key: relay.watchInvitation, method: "DELETE")
                    }
                    guard WatchMirror.store(nil) else { throw URLError(.cannotWriteToFile) }
                    self.access = nil
                } else {
                    guard let relay = requestedServer, relay == MealAssistantRelay.read() else {
                        error = "Tilslut din private server under Madfoto først."
                        return
                    }
                    struct Pair: Decodable { let read: String; let write: String }
                    let data = try await WatchMirror.call(host: relay.host, key: relay.watchInvitation, method: "POST")
                    let pair = try JSONDecoder().decode(Pair.self, from: data)
                    let item = WatchMirror.Access(host: relay.host, write: pair.write, read: pair.read)
                    guard WatchMirror.store(item) else { throw URLError(.cannotWriteToFile) }
                    access = item
                }
                WatchMirror.updateWatch()
            } catch {
                self.error = access == nil ? "Kunne ikke aktivere deling. Kontrollér serverforbindelsen." :
                    "Stop er ikke bekræftet. Prøv igen, når der er net."
            }
        }
    }
}

struct WatchMirrorHome: View {
    @Environment(\.scenePhase) private var phase
    @State private var revision = 0
    @State private var sample: WatchMirror.Sample?
    @State private var enabled = false
    var body: some View {
        Group {
            if enabled, LibreWatchSessionStore.loadOwnership() == .watch,
               let session = LibreWatchSessionStore.loadSession()?.id {
                VStack(alignment: .leading, spacing: 3) {
                    Label("Fra uret via nettet", systemImage: "applewatch").font(.caption)
                    if let sample, sample.valid(for: session, at: Date()),
                       sample.date >= (UserDefaults.standard.object(forKey: WatchMirror.sinceKey) as? Date ?? .distantFuture) {
                        let mg = UserDefaults.standard.bloodGlucoseUnitIsMgDl
                        Text("\(sample.mgdl.mgDlToMmolAndToString(mgDl: mg)) \(mg ? "mg/dL" : "mmol/L") · kl. \(sample.date.formatted(date: .omitted, time: .standard))")
                            .font(.headline)
                    } else { Text("Afventer frisk måling").font(.subheadline) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .task(id: "\(session)-\(phase)-\(revision)") {
                    sample = nil
                    guard phase == .active, let access = WatchMirror.load(), let key = access.read else { return }
                    while !Task.isCancelled {
                        guard LibreWatchSessionStore.loadOwnership() == .watch,
                              LibreWatchSessionStore.loadSession()?.id == session else { sample = nil; break }
                        let data = try? await WatchMirror.call(host: access.host, key: key, method: "GET")
                        guard !Task.isCancelled else { break }
                        guard LibreWatchSessionStore.loadOwnership() == .watch,
                              LibreWatchSessionStore.loadSession()?.id == session else { sample = nil; break }
                        sample = data.flatMap { try? JSONDecoder().decode(WatchMirror.Sample.self, from: $0) }
                        do { try await Task.sleep(nanoseconds: 45_000_000_000) } catch { break }
                    }
                }
            } else {
                Color.clear.frame(height: 0).accessibilityHidden(true)
            }
        }
        .task(id: sample) {
            guard let value = sample else { return }
            let delay = min(200, max(0, value.date.addingTimeInterval(180).timeIntervalSinceNow))
            do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) } catch { return }
            if value == sample { sample = nil }
        }
        .onAppear { enabled = WatchMirror.load() != nil }
        .onChange(of: phase) { phase in
            if phase == .active { enabled = WatchMirror.load() != nil } else { sample = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: WatchMirror.changed).receive(on: RunLoop.main)) { _ in
            sample = nil
            enabled = WatchMirror.load() != nil
            revision &+= 1
        }
    }
}
#endif
