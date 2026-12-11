import Foundation
import Network

/// Anything the session can hold as its MAVLink link.
public protocol ByteChannel: AnyObject, Sendable {
    func events() -> AsyncStream<TCPChannel.Event>
    func send(_ approved: ApprovedBytes)
    func close()
}

extension TCPChannel: ByteChannel {}

/// MAVLink over UDP to the bridge (port 14550). The bridge sends the telemetry to every UDP address it knows:
/// one it was told about (`BridgeRequest.addUDPClient`) or one that has sent it a datagram.
///
/// Why UDP at all: a lost Wi-Fi packet costs one packet. On TCP the same loss holds back everything behind it
/// until the retransmission, which is how a 1.5 s freeze appears on a link that is otherwise fine.
public final class UDPChannel: ByteChannel, @unchecked Sendable {
    public let host: String
    public let port: UInt16
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let log: OutboundLog

    /// `localPort`: a fixed port to send from, so that every new attempt is the same entry in the bridge's list of
    /// UDP clients (the flight link; `ground/fly_keys.py` does the same with its port 14560). nil = any free port.
    public init(host: String, port: UInt16, log: OutboundLog, localPort: UInt16? = nil) {
        self.host = host
        self.port = port
        self.log = log
        queue = DispatchQueue(label: "q450.udp.\(host).\(port)")
        let parameters = NWParameters.udp
        if let localPort, let local = NWEndpoint.Port(rawValue: localPort) {
            parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.any), port: local)
            parameters.allowLocalEndpointReuse = true
            // Measured 2026-12-10 (macOS 27.2): without this, a process that already had a UDP flow to the same
            // address (the read-only link) gets a random port here, whatever was asked for.
            (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
            fixedPort = true
        }
        connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? .any, using: parameters)
    }

    private var fixedPort = false
    /// Tries left to take the fixed port while the connection that had it before is still closing.
    private var bindTries = 60

    public func events() -> AsyncStream<TCPChannel.Event> {
        AsyncStream(bufferingPolicy: .unbounded) { continuation in
            connection.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    continuation.yield(.ready(remoteAddress: self.host))
                    self.receive(continuation)
                case .waiting(let error):
                    // The fixed port is still held by the connection just closed (a new attempt of the flight
                    // link): it is free a moment later. Measured: the system does not try again by itself.
                    if self.fixedPort, case .posix(let code) = error, code == .EADDRINUSE, self.bindTries > 0 {
                        self.bindTries -= 1
                        self.queue.asyncAfter(deadline: .now() + .milliseconds(25)) { [weak self] in
                            guard let self, case .waiting = self.connection.state else { return }
                            self.connection.restart()
                        }
                        return
                    }
                    let denied = self.connection.currentPath?.unsatisfiedReason == .localNetworkDenied
                    continuation.yield(.waiting(reason: error.localizedDescription, localNetworkDenied: denied, refused: false))
                case .failed(let error):
                    continuation.yield(.closed(reason: error.localizedDescription))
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

    /// This device's address and port on the link, known once the channel is ready: what the bridge is told.
    public func localEndpoint() -> (address: String, port: UInt16)? {
        guard case let .hostPort(host, port)? = connection.currentPath?.localEndpoint else { return nil }
        switch host {
        case .ipv4(let address):
            return ("\(address)".split(separator: "%").first.map(String.init) ?? "\(address)", port.rawValue)
        default:
            return nil
        }
    }

    public func send(_ approved: ApprovedBytes) {
        log.record(approved, destination: "\(host):\(port)/udp")
        connection.send(content: approved.data, completion: .contentProcessed { _ in })
    }

    public func close() {
        connection.cancel()
    }

    private func receive(_ continuation: AsyncStream<TCPChannel.Event>.Continuation) {
        connection.receiveMessage { [weak self] data, _, _, error in
            if let data, !data.isEmpty { continuation.yield(.data(data)) }
            if let error {
                // "Connection refused" on UDP: the bridge's port is closed (it is restarting). The session's
                // silence limit decides when the link is lost; one refused datagram is not that.
                if case .posix(.ECONNREFUSED) = error {
                    self?.receive(continuation)
                    return
                }
                continuation.yield(.closed(reason: error.localizedDescription))
                continuation.finish()
                self?.connection.cancel()
                return
            }
            self?.receive(continuation)
        }
    }
}
