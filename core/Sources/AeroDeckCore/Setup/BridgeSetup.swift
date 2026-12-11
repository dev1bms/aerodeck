import Foundation
import Security

/// Changes the bridge's own settings on the pilot's click: the packet size, and the way it connects (joins the
/// home Wi-Fi, or makes its own network that the Mac or iPhone joins directly).
///
/// DroneBridge keeps ONE network name and password for both ways (`ssid`, `wifi_pass`), so switching to its own
/// network overwrites the home network's credentials on the bridge. They are kept in this device's Keychain first,
/// and written back by `useHomeNetwork()`. If anything goes wrong, a short press of the BOOT button on the bridge
/// starts its factory network "DroneBridge for ESP32" (password "dronebridge"), where the app finds it at 192.168.2.1.
///
/// Nothing here runs while the flight controller reports armed or has not reported for 3 s.
@MainActor
@Observable
public final class BridgeSetup {
    public enum Step: Equatable, Sendable {
        case idle
        case working(String)
        case done(String)
        case failed(String)
    }

    /// The network the bridge makes in direct mode.
    public static let directNetworkName = "Q450-P1"
    public static let directAddress = "192.168.2.1"
    public static let recommendedPacketSize = 128
    static var restartWait: TimeInterval = 360

    public private(set) var settings: BridgeSettings?
    public private(set) var step: Step = .idle
    /// True when home credentials are kept in the Keychain (needed to go back from the direct network).
    public var hasSavedHomeNetwork: Bool { (try? keychain.read()) != nil }
    /// The direct network's password, kept in the Keychain; shown to the pilot to join from another device.
    public var directPassword: String? { try? directKeychain.read().password }

    private let session: AircraftSession
    private let keychain: CredentialStore
    private let directKeychain: CredentialStore

    public init(session: AircraftSession, keychainService: String = "Q450Cockpit.bridge") {
        self.session = session
        keychain = CredentialStore(service: keychainService, account: "home-network")
        directKeychain = CredentialStore(service: keychainService, account: "direct-network")
    }

    private var host: String? { session.aircraft?.address }
    private var port: UInt16 { session.config.httpPort }

    /// Why a change may not be made now, or nil.
    public var blocked: String? {
        guard host != nil else { return String(localized: "The aircraft is not connected.") }
        guard let heartbeat = session.telemetry.heartbeat, heartbeat.isFresh(at: Date()) else {
            return String(localized: "The flight controller has not reported in the last 3 s.")
        }
        if heartbeat.value.isArmed { return String(localized: "The aircraft is armed: the bridge is not touched while it may fly.") }
        return nil
    }

    /// "Clear Bridge Clients" (K23, decision D63): entries of this device whose program has ended and every entry of
    /// another device are taken off the bridge's list, only while the controller reports, by a fresh heartbeat, that
    /// it is disarmed. The list is then watched for 3 s: what comes back (besides this app) is a running program.
    public func clearClients() async {
        guard let host else { step = .failed(String(localized: "The aircraft is not connected.")); return }
        if let blocked { step = .failed(blocked); return }
        step = .working(String(localized: "Asking the bridge who is on its list…"))
        guard case .success(let stats) = await BridgeClient.stats(host: host, port: port, timeout: 2, log: session.log) else {
            step = .failed(String(localized: "The bridge did not answer.")); return
        }
        let own: Set<String> = session.ownBridgeEntry.map { [$0] } ?? []
        let entries = await BridgeRecovery.classify(stats.udpClientAddresses, own: own, deviceAddresses: BridgeRecovery.deviceAddresses(),
                                                    portInUse: { await BridgeRecovery.udpPortInUse($0) })
        let others = entries.filter { $0.verdict != .thisApp }
        if others.isEmpty {
            step = .done(String(localized: "Only this app is on the bridge's list: nothing to clear."))
            return
        }
        let running = others.filter { $0.verdict == .aliveOnThisDevice }
        step = .working(String(localized: "Clearing the bridge's list and watching it for 3 s…"))
        switch await BridgeRecovery.clearAndWatch(host: host, port: port, own: own, watch: 3, mayClear: { [weak self] in
            guard let self else { return "the setup screen is closing" }
            return self.blocked
        }, log: session.log) {
        case .failure(let refusal):
            step = .failed(refusal.explanation)
        case .success(let back):
            let ended = others.filter { !back.contains($0.client) }
            var text = String(localized: "Cleared: \(ended.count) old address(es) removed.")
            if !back.isEmpty {
                text += " " + String(localized: "Came back within 3 s, so still running: \(back.map { "UDP \($0)" }.joined(separator: ", ")).")
            }
            if !running.isEmpty && back.isEmpty {
                text += " " + String(localized: "A program on this device held its port but sent nothing in 3 s.")
            }
            step = back.isEmpty ? .done(text) : .failed(text)
        }
    }

    public func read() async {
        guard let host else { step = .failed(String(localized: "The aircraft is not connected.")); return }
        step = .working(String(localized: "Reading the bridge's settings…"))
        switch await BridgeClient.readSettings(host: host, port: port, log: session.log) {
        case .success(let read):
            settings = read
            step = .idle
        case .failure(let error):
            step = .failed(String(localized: "Could not read the settings: \(String(describing: error))"))
        }
    }

    /// Smaller packets: the bridge forwards the telemetry every few dozen bytes instead of in 0.2 s bursts.
    public func setPacketSize(_ size: Int) async {
        await write(["trans_pack_size": .number(size)], expectAt: host, label: String(localized: "packet size \(size) bytes"))
    }

    /// Bridge makes its own network; this device then joins it. Keeps the home credentials in the Keychain first.
    public func useDirectNetwork() async {
        guard let current = settings, let home = current.networkName, let homePassword = current.networkPassword, current.mode == .client else {
            step = .failed(String(localized: "Read the settings first (the bridge must be joined to the home network)."))
            return
        }
        do {
            try keychain.save(.init(name: home, password: homePassword))
            let password = (try? directKeychain.read().password) ?? Self.makePassword()
            try directKeychain.save(.init(name: Self.directNetworkName, password: password))
            await write(["esp32_mode": .number(BridgeSettings.Mode.accessPoint.rawValue), "ssid": .text(Self.directNetworkName),
                         "wifi_pass": .text(password), "ap_ip": .text(Self.directAddress)],
                        expectAt: nil, label: String(localized: "own network \(Self.directNetworkName)"))
        } catch {
            step = .failed(String(localized: "The Keychain did not keep the home network: nothing was changed."))
        }
    }

    /// Bridge joins the home network again, with the credentials kept before the switch.
    public func useHomeNetwork() async {
        guard let home = try? keychain.read() else {
            step = .failed(String(localized: "No home network is kept on this device."))
            return
        }
        await write(["esp32_mode": .number(BridgeSettings.Mode.client.rawValue), "ssid": .text(home.name), "wifi_pass": .text(home.password)],
                    expectAt: nil, label: String(localized: "home network"))
    }

    private func write(_ fields: [String: BridgeSettingValue], expectAt: String?, label: String) async {
        if let blocked { step = .failed(blocked); return }
        guard let host else { return }
        step = .working(String(localized: "Saving \(label)…"))
        switch await BridgeClient.writeSettings(BridgeSettings(fields: fields), host: host, port: port, log: session.log) {
        case .failure(let error):
            step = .failed(String(localized: "The bridge refused: \(String(describing: error))"))
        case .success:
            settings = settings?.changing(fields)
            guard let expectAt else {
                step = .done(String(localized: "Saved: \(label). The bridge restarts now; join its network on this device to find it again."))
                return
            }
            step = .working(String(localized: "Saved; the bridge restarts and rejoins the Wi-Fi (this took about 4 minutes on the Q450-P1)…"))
            let started = Date()
            try? await Task.sleep(for: .seconds(3))
            // Measured 2026-12-10: after saving, the real bridge needed about 4 minutes to rejoin the home Wi-Fi
            // (the flight controller kept running). So the app waits up to 6 minutes.
            while Date().timeIntervalSince(started) < Self.restartWait {
                if case .success = await BridgeClient.stats(host: expectAt, port: port, timeout: 2, log: session.log) {
                    step = .done(String(localized: "Saved: \(label). The bridge was back after \(Int(Date().timeIntervalSince(started))) s."))
                    return
                }
                try? await Task.sleep(for: .seconds(2))
            }
            step = .failed(String(localized: "Saved, but the bridge has not come back after 6 minutes. Unplug and plug the battery (disarmed)."))
        }
    }

    /// 14 characters from a set without look-alikes (no 0/O, 1/l/I).
    static func makePassword() -> String {
        let characters = Array("abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        var generator = SystemRandomNumberGenerator()
        return String((0..<14).map { _ in characters.randomElement(using: &generator)! })
    }
}

/// One network name and password in the Keychain.
struct CredentialStore {
    struct Credential: Codable, Equatable {
        var name: String
        var password: String
    }

    enum StoreError: Error { case failed(OSStatus) }

    let service: String
    let account: String

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    func save(_ credential: Credential) throws {
        let data = try JSONEncoder().encode(credential)
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw StoreError.failed(status) }
    }

    func read() throws -> Credential {
        var item = query
        item[kSecReturnData as String] = true
        item[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(item as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { throw StoreError.failed(status) }
        return try JSONDecoder().decode(Credential.self, from: data)
    }
}
