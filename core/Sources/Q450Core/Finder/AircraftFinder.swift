import Foundation

/// Where the aircraft is looked for. The defaults are the real aircraft; a demo or a test points it at the fake.
public struct FinderConfig: Sendable, Equatable {
    /// The name the bridge announces by mDNS. The system resolves it (Bonjour); the pilot never types an address.
    public var hostName = "dronebridge.local"
    public var httpPort: UInt16 = 80
    public var mavlinkPort: UInt16 = 5760
    /// How long one "are you the bridge?" question may take.
    public var probeTimeout: TimeInterval = 3
    /// Pause between two rounds of looking.
    public var retryInterval: TimeInterval = 2
    /// The link counts as lost after this long without a single byte from the aircraft.
    public var silenceLimit: TimeInterval = 5
    /// True when the target is the local fake aircraft: the screen says so.
    public var isDemo = false
    /// How the MAVLink stream travels.
    public var transport: Transport = .automatic
    /// The bridge's UDP port.
    public var udpPort: UInt16 = 14550
    /// Where the bridge is when it runs its own network (access-point mode): asked in every round, next to
    /// the name. nil = not asked (demo).
    public var directAddress: String? = "192.168.2.1"
    /// An address the pilot typed. When set, only this address is asked.
    public var manualAddress: String?

    public enum Transport: String, Sendable, CaseIterable {
        /// UDP; TCP when two UDP attempts brought no data.
        case automatic
        case udp
        case tcp
    }

    public init() {}

    public static let aircraft = FinderConfig()

    public static func demo(host: String = "127.0.0.1", mavlinkPort: UInt16, httpPort: UInt16) -> FinderConfig {
        var config = FinderConfig()
        config.hostName = host
        config.mavlinkPort = mavlinkPort
        config.httpPort = httpPort
        config.isDemo = true
        config.directAddress = nil
        return config
    }
}

public struct FoundAircraft: Sendable, Equatable {
    public enum Route: String, Sendable {
        /// The address that worked last time still answers as the bridge.
        case lastAddress = "last address"
        /// The bridge's name resolved on this network.
        case name
        /// The bridge answers on the address of its own network: this device has joined the aircraft's Wi-Fi.
        case direct
        /// The address the pilot typed.
        case manual = "fixed address"
    }

    /// Numeric address to connect to.
    public var address: String
    public var route: Route
    public var identity: BridgeIdentity
    public var foundAt: Date

    public init(address: String, route: Route, identity: BridgeIdentity, foundAt: Date) {
        self.address = address
        self.route = route
        self.identity = identity
        self.foundAt = foundAt
    }
}

/// Looks for the bridge once: the last known address and the announced name are asked at the same time, and a
/// hit counts only when the device confirms itself on `/api/system/info`.
public struct AircraftFinder: Sendable {
    public enum Outcome: Sendable, Equatable {
        case found(FoundAircraft)
        case notFound(reason: String, localNetworkDenied: Bool)
    }

    public let config: FinderConfig
    public let log: OutboundLog

    public init(config: FinderConfig, log: OutboundLog) {
        self.config = config
        self.log = log
    }

    public func searchOnce(lastAddress: String?) async -> Outcome {
        var candidates: [(route: FoundAircraft.Route, host: String)] = []
        if let manual = config.manualAddress, !manual.isEmpty {
            candidates.append((.manual, manual))
        } else {
            if let direct = config.directAddress { candidates.append((.direct, direct)) }
            if let lastAddress, !lastAddress.isEmpty, lastAddress != config.hostName, lastAddress != config.directAddress {
                candidates.append((.lastAddress, lastAddress))
            }
            candidates.append((.name, config.hostName))
        }
        let main: FoundAircraft.Route = config.manualAddress?.isEmpty == false ? .manual : .name

        return await withTaskGroup(of: (FoundAircraft.Route, ProbeResult).self) { group in
            for candidate in candidates {
                group.addTask {
                    (candidate.route, await BridgeProbe.probe(host: candidate.host, port: config.httpPort, timeout: config.probeTimeout, log: log))
                }
            }
            var reason = "no answer"
            var denied = false
            for await (route, result) in group {
                switch result {
                case .bridge(let address, let identity):
                    group.cancelAll()
                    return .found(FoundAircraft(address: address, route: route, identity: identity, foundAt: Date()))
                case .notABridge:
                    if route == main { reason = "\(route == .manual ? config.manualAddress ?? "" : config.hostName) answers, but it is not the bridge" }
                case .unreachable(let why, let localNetworkDenied):
                    if route == main { reason = why }
                    denied = denied || localNetworkDenied
                }
            }
            return .notFound(reason: reason, localNetworkDenied: denied)
        }
    }
}

/// Remembers the address that worked last time.
@MainActor
public protocol LastAddressStore: AnyObject {
    func load() -> String?
    func save(_ address: String)
}

@MainActor
public final class MemoryAddressStore: LastAddressStore {
    public var address: String?
    public init(_ address: String? = nil) { self.address = address }
    public func load() -> String? { address }
    public func save(_ address: String) { self.address = address }
}

@MainActor
public final class DefaultsAddressStore: LastAddressStore {
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "lastAircraftAddress") {
        self.defaults = defaults
        self.key = key
    }

    public func load() -> String? { defaults.string(forKey: key) }
    public func save(_ address: String) { defaults.set(address, forKey: key) }
}
