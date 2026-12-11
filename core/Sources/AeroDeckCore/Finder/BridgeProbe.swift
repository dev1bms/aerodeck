import Foundation

/// What the bridge says about itself on `/api/system/info`. Nothing secret is on that page.
public struct BridgeIdentity: Sendable, Equatable {
    /// `db_build_version`: the mark of a DroneBridge.
    public var buildVersion: String
    /// e.g. "2.4.1", when the page gives the three numbers.
    public var version: String?
    /// The bridge's hardware address: stays the same when the network address changes.
    public var hardwareAddress: String?

    public init(buildVersion: String, version: String? = nil, hardwareAddress: String? = nil) {
        self.buildVersion = buildVersion
        self.version = version
        self.hardwareAddress = hardwareAddress
    }
}

public enum ProbeResult: Sendable, Equatable {
    /// A DroneBridge answered. `address` is numeric when the system resolved a name.
    case bridge(address: String, identity: BridgeIdentity)
    /// Something answered on that address, but it is not a DroneBridge.
    case notABridge
    case unreachable(reason: String, localNetworkDenied: Bool)
}

/// Asks one host "are you the bridge?" with the single request `OutboundGate` allows.
public enum BridgeProbe {
    public static func probe(host: String, port: UInt16, timeout: TimeInterval, log: OutboundLog) async -> ProbeResult {
        guard let request = try? OutboundGate.approveBridgeInfoRequest(host: host) else {
            return .unreachable(reason: "not a usable host name", localNetworkDenied: false)
        }
        let channel = TCPChannel(host: host, port: port, log: log)
        let lastWait = Locked<(reason: String, denied: Bool)?>(nil)
        defer { channel.close() }
        return await withTaskGroup(of: ProbeResult?.self) { group in
            group.addTask {
                var response = Data()
                var address = host
                for await event in channel.events() {
                    switch event {
                    case .ready(let remote):
                        address = remote ?? host
                        channel.send(request)
                    case .waiting(let reason, let denied, let refused):
                        lastWait.set((reason, denied))
                        // The host is there and its web server is not (yet): the answer of this round, the next
                        // round comes sooner than this one's timeout.
                        if refused { return .unreachable(reason: reason, localNetworkDenied: denied) }
                    case .data(let data):
                        response.append(data)
                        if response.count > 16_384 { return .notABridge }
                        switch parse(response: response, complete: false) {
                        case .bridge(let identity): return .bridge(address: address, identity: identity)
                        case .notABridge: return .notABridge
                        case .incomplete: continue
                        }
                    case .closed(let reason):
                        if case .bridge(let identity) = parse(response: response, complete: true) {
                            return .bridge(address: address, identity: identity)
                        }
                        return response.isEmpty ? .unreachable(reason: reason, localNetworkDenied: false) : .notABridge
                    }
                }
                return nil
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(timeout))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            if let first { return first }
            let wait = lastWait.get()
            return .unreachable(reason: wait?.reason ?? "no answer", localNetworkDenied: wait?.denied ?? false)
        }
    }

    enum Parsed: Equatable {
        case incomplete
        case notABridge
        case bridge(BridgeIdentity)
    }

    /// Reads an HTTP answer as far as it has arrived. `complete`: the connection is closed, nothing more comes.
    static func parse(response: Data, complete: Bool) -> Parsed {
        let separator = Data("\r\n\r\n".utf8)
        guard let headerEnd = response.range(of: separator) else { return complete ? .notABridge : .incomplete }
        let header = String(decoding: response[response.startIndex..<headerEnd.lowerBound], as: UTF8.self).lowercased()
        guard let statusLine = header.split(separator: "\r\n").first, statusLine.hasPrefix("http/"), statusLine.contains(" 200") else {
            return .notABridge
        }
        var body = Data(response[headerEnd.upperBound...])
        var expected: Int?
        for line in header.split(separator: "\r\n") where line.hasPrefix("content-length:") {
            expected = Int(line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces))
        }
        if header.contains("transfer-encoding: chunked") {
            body = unchunk(body)
        } else if let expected, body.count < expected {
            return complete ? .notABridge : .incomplete
        }
        if let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
            guard let build = object["db_build_version"] else { return .notABridge }
            var version: String?
            if let major = object["major_version"], let minor = object["minor_version"], let patch = object["patch_version"] {
                version = "\(major).\(minor).\(patch)"
            }
            return .bridge(BridgeIdentity(buildVersion: "\(build)", version: version, hardwareAddress: object["esp_mac"] as? String))
        }
        // The body is not whole JSON yet, or the server never says how long it is.
        if expected != nil || complete {
            return String(decoding: body, as: UTF8.self).contains("\"db_build_version\"") ? .bridge(BridgeIdentity(buildVersion: "?")) : .notABridge
        }
        return .incomplete
    }

    /// Joins the pieces of a chunked body; stops quietly at the first piece that has not fully arrived.
    static func unchunk(_ data: Data) -> Data {
        var out = Data()
        var rest = data[...]
        let lineEnd = Data("\r\n".utf8)
        while let range = rest.range(of: lineEnd) {
            let sizeText = String(decoding: rest[rest.startIndex..<range.lowerBound], as: UTF8.self).split(separator: ";").first ?? ""
            guard let size = Int(sizeText.trimmingCharacters(in: .whitespaces), radix: 16), size > 0,
                  rest.distance(from: range.upperBound, to: rest.endIndex) >= size else { break }
            let start = range.upperBound
            let end = rest.index(start, offsetBy: size)
            out.append(rest[start..<end])
            rest = rest[end...]
            if rest.starts(with: lineEnd) { rest = rest.dropFirst(2) }
        }
        return out
    }
}

/// A value shared between tasks behind a lock.
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) { self.value = value }

    func get() -> Value {
        lock.lock(); defer { lock.unlock() }
        return value
    }

    func set(_ new: Value) {
        lock.lock(); defer { lock.unlock() }
        value = new
    }
}
