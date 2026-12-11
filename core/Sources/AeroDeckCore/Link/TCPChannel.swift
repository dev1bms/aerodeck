import Foundation
import Network

/// One TCP connection to the aircraft (the MAVLink port or the bridge's web server).
///
/// `send` is the only call in the app that writes to a socket. It accepts `ApprovedBytes` and nothing else, and
/// records them in the `OutboundLog` first.
public final class TCPChannel: @unchecked Sendable {
    public enum Event: Sendable, Equatable {
        /// Connected. `remoteAddress` is the numeric address the name resolved to.
        case ready(remoteAddress: String?)
        /// Not connected yet. `localNetworkDenied`: the system's Local Network permission is off for this app.
        /// `refused`: the host answered that nothing listens on the port, so waiting longer changes nothing.
        case waiting(reason: String, localNetworkDenied: Bool, refused: Bool)
        case data(Data)
        case closed(reason: String)
    }

    public let host: String
    public let port: UInt16
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let log: OutboundLog

    public init(host: String, port: UInt16, log: OutboundLog) {
        self.host = host
        self.port = port
        self.log = log
        queue = DispatchQueue(label: "q450.tcp.\(host).\(port)")
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let parameters = NWParameters(tls: nil, tcp: tcp)
        connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? .any, using: parameters)
    }

    /// Starts the connection. One consumer; the stream ends when the connection is closed from either side.
    public func events() -> AsyncStream<Event> {
        AsyncStream(bufferingPolicy: .unbounded) { continuation in
            connection.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    continuation.yield(.ready(remoteAddress: self.remoteAddress()))
                    self.receive(continuation)
                case .waiting(let error):
                    let denied = self.connection.currentPath?.unsatisfiedReason == .localNetworkDenied
                    var refused = false
                    if case .posix(.ECONNREFUSED) = error { refused = true }
                    continuation.yield(.waiting(reason: Self.describe(error), localNetworkDenied: denied, refused: refused))
                case .failed(let error):
                    continuation.yield(.closed(reason: Self.describe(error)))
                    continuation.finish()
                    self.connection.cancel()
                case .cancelled:
                    continuation.finish()
                default:
                    break
                }
            }
            continuation.onTermination = { [connection] _ in connection.cancel() }
            connection.start(queue: queue)
        }
    }

    public func send(_ approved: ApprovedBytes) {
        log.record(approved, destination: "\(host):\(port)")
        connection.send(content: approved.data, completion: .contentProcessed { _ in })
    }

    public func close() {
        connection.cancel()
    }

    private func receive(_ continuation: AsyncStream<Event>.Continuation) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            if let data, !data.isEmpty { continuation.yield(.data(data)) }
            if let error {
                continuation.yield(.closed(reason: Self.describe(error)))
            } else if isComplete {
                continuation.yield(.closed(reason: "closed by the aircraft"))
            } else {
                self?.receive(continuation)
                return
            }
            continuation.finish()
            self?.connection.cancel()
        }
    }

    private func remoteAddress() -> String? {
        guard case let .hostPort(host, _)? = connection.currentPath?.remoteEndpoint else { return nil }
        let text: String
        switch host {
        case .ipv4(let address): text = "\(address)"
        case .ipv6(let address): text = "\(address)"
        case .name(let name, _): text = name
        @unknown default: return nil
        }
        return text.split(separator: "%").first.map(String.init)
    }

    private static func describe(_ error: NWError) -> String {
        switch error {
        case .posix(let code): String(cString: strerror(code.rawValue))
        case .dns: "name not found on this network"
        default: error.localizedDescription
        }
    }
}
