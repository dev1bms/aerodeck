import Foundation
import Network

/// Old addresses on the bridge's UDP list (K23, decision D63).
///
/// Why they are there: DroneBridge 2.4.1 puts every address that sends it a UDP packet (or that a program registers
/// through its web API) on its list and sends the aircraft's telemetry to all of them until the bridge restarts. It
/// never drops an entry by itself, and its API can only clear the whole list. UDP has no connection, so neither the
/// bridge nor this app can tell from the list alone whether the program behind an entry is still running. Every
/// ground program that ends without clearing the list (a killed or crashed app, `fly_keys.py` while others were on the
/// list, a phone that left the Wi-Fi) leaves its entry behind, and the app refuses to take the controls while any
/// other entry is listed, because a second running program could send stick commands at the same time.
///
/// What is done here without risk:
/// - an entry with this device's own address is tested on this device: when its UDP port can be taken here, no program
///   on this device holds it, so the program has ended (`goneFromThisDevice`); when it cannot, one is running
///   (`aliveOnThisDevice`) and the controls are refused;
/// - every other entry is tested by clearing the list and watching it: a running ground program sends at least one
///   message a second (heartbeat), so it is back on the list within the watch; an ended one is not. The list is only
///   cleared while the controller reports, by a fresh heartbeat, that its motors are disarmed.
public enum BridgeRecovery {
    public enum Verdict: String, Equatable, Sendable {
        /// The app's own flight or read-only link.
        case thisApp
        /// This device's address, and its port is free here: the program has ended.
        case goneFromThisDevice
        /// This device's address, and a program here holds its port.
        case aliveOnThisDevice
        /// Another device: only clearing the list and watching it tells.
        case otherDevice
    }

    public struct Entry: Equatable, Sendable {
        public var client: String
        public var verdict: Verdict

        public init(client: String, verdict: Verdict) {
            self.client = client
            self.verdict = verdict
        }

        /// "UDP 192.168.2.3:53231 (ground/fly_keys.py's port, running on this device)".
        public var description: String {
            let flyKeys = client.hasSuffix(":\(FlightPermit.flyKeysPort)") ? ", the port of ground/fly_keys.py" : ""
            switch verdict {
            case .thisApp: return "UDP \(client) (this app)"
            case .goneFromThisDevice: return "UDP \(client) (this device\(flyKeys), program ended)"
            case .aliveOnThisDevice: return "UDP \(client) (this device\(flyKeys), program running)"
            case .otherDevice: return "UDP \(client) (another device\(flyKeys))"
            }
        }
    }

    /// Sorts the bridge's list. `own`: the app's own "address:port" entries; `deviceAddresses`: this device's IPv4
    /// addresses; `portInUse`: the local test of a UDP port.
    public static func classify(_ clients: [String], own: Set<String>, deviceAddresses: Set<String>,
                                portInUse: @Sendable (UInt16) async -> Bool) async -> [Entry] {
        var entries: [Entry] = []
        for client in clients {
            if own.contains(client) { entries.append(Entry(client: client, verdict: .thisApp)); continue }
            guard let (address, port) = split(client), deviceAddresses.contains(address) else {
                entries.append(Entry(client: client, verdict: .otherDevice)); continue
            }
            entries.append(Entry(client: client, verdict: await portInUse(port) ? .aliveOnThisDevice : .goneFromThisDevice))
        }
        return entries
    }

    static func split(_ client: String) -> (String, UInt16)? {
        guard let colon = client.lastIndex(of: ":"), let port = UInt16(client[client.index(after: colon)...]) else { return nil }
        return (String(client[..<colon]), port)
    }

    /// The IPv4 addresses of this device's network interfaces.
    public static func deviceAddresses() -> Set<String> {
        var result: Set<String> = []
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return result }
        defer { freeifaddrs(list) }
        var node: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = node {
            if let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                    result.insert(String(cString: host))
                }
            }
            node = entry.pointee.ifa_next
        }
        return result
    }

    /// True when a program on this device holds UDP `port`. The app asks the system for that port for a connection to
    /// the discard port of this device; nothing is sent. Free = ready; in use = "address already in use". No answer
    /// within `timeout` counts as in use (the controls are then refused, never taken by mistake).
    public static func udpPortInUse(_ port: UInt16, timeout: TimeInterval = 1.5) async -> Bool {
        guard let local = NWEndpoint.Port(rawValue: port) else { return true }
        let parameters = NWParameters.udp
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.any), port: local)
        let connection = NWConnection(host: "127.0.0.1", port: 9, using: parameters)
        let answer = OneAnswer()
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            answer.set { inUse in connection.cancel(); continuation.resume(returning: inUse) }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: answer.give(false)
                case .waiting(let error), .failed(let error):
                    if case .posix(let code) = error, code == .EADDRINUSE { answer.give(true) }
                    else if case .failed = state { answer.give(true) }
                default: break
                }
            }
            connection.start(queue: .global(qos: .userInitiated))
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { answer.give(true) }
        }
    }

    /// Why the list was not cleared.
    public enum Refusal: Error, Equatable, Sendable {
        /// The controller has not said (fresh heartbeat) that it is disarmed, or it is armed.
        case mayFly(String)
        /// The bridge did not answer.
        case bridgeSilent

        public var explanation: String {
            switch self {
            case .mayFly(let why): "the bridge's list is not touched: \(why)"
            case .bridgeSilent: "the bridge did not answer"
            }
        }
    }

    /// Clears the bridge's whole UDP list, watches it for `watch` seconds and returns what came back that is not in
    /// `own`: running programs. `mayClear` is asked right before the clear and must return nil (disarmed, fresh
    /// heartbeat); otherwise nothing is cleared.
    public static func clearAndWatch(host: String, port: UInt16, own: Set<String>, watch: TimeInterval = 3,
                                     mayClear: @MainActor () -> String?, log: OutboundLog) async -> Result<[String], Refusal> {
        if let why = await mayClear() { return .failure(.mayFly(why)) }
        guard await BridgeClient.clearUDPClients(host: host, port: port, log: log) else { return .failure(.bridgeSilent) }
        let started = Date()
        var back: [String] = []
        while Date().timeIntervalSince(started) < watch {
            try? await Task.sleep(for: .milliseconds(500))
            if case .success(let stats) = await BridgeClient.stats(host: host, port: port, timeout: 1.5, log: log) {
                for client in stats.udpClientAddresses where !own.contains(client) && !back.contains(client) { back.append(client) }
            }
        }
        // One more look at the end of the watch.
        guard case .success(let stats) = await BridgeClient.stats(host: host, port: port, timeout: 2, log: log) else { return .failure(.bridgeSilent) }
        for client in stats.udpClientAddresses where !own.contains(client) && !back.contains(client) { back.append(client) }
        return .success(back)
    }
}

/// The first answer wins; later ones are dropped.
private final class OneAnswer: @unchecked Sendable {
    private let lock = NSLock()
    private var handler: ((Bool) -> Void)?
    private var done = false

    func set(_ handler: @escaping (Bool) -> Void) {
        lock.withLock { self.handler = handler }
    }

    func give(_ value: Bool) {
        let handler: ((Bool) -> Void)? = lock.withLock {
            guard !done else { return nil }
            done = true
            return self.handler
        }
        handler?(value)
    }
}
