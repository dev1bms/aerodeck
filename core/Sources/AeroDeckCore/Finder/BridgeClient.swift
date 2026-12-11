import Foundation

/// What the bridge counts about itself (`/api/system/stats`).
public struct BridgeStats: Sendable, Equatable {
    /// Bytes read from the flight controller's serial port since the bridge started.
    public var serialBytes: Int
    /// MAVLink messages it could decode from those bytes.
    public var decodedMessages: Int
    public var tcpClients: Int
    public var udpClients: Int
    /// The bridge's own address on the network it has joined (client mode).
    public var address: String?
    /// How well the bridge hears the access point, dBm (client mode).
    public var rssiDBm: Int?
    /// "address:port" of every device it sends to by UDP.
    public var udpClientAddresses: [String] = []
}

/// The bridge's settings as its own page reads and saves them. Holds the network name and password: it is never
/// printed, logged or stored outside the Keychain.
public struct BridgeSettings: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    public enum Mode: Int, Sendable, CaseIterable {
        case accessPoint = 1, client = 2, accessPointLongRange = 3, espNowAir = 4, espNowGround = 5, bluetooth = 6

        public var name: String {
            switch self {
            case .accessPoint: "Own network (access point)"
            case .client: "Joins a Wi-Fi network (client)"
            case .accessPointLongRange: "Own network, long range (ESP32 devices only)"
            case .espNowAir: "ESP-NOW long range, aircraft side"
            case .espNowGround: "ESP-NOW long range, ground side"
            case .bluetooth: "Bluetooth LE"
            }
        }
    }

    public var fields: [String: BridgeSettingValue]

    public init(fields: [String: BridgeSettingValue]) { self.fields = fields }

    /// Reads the JSON of `GET /api/settings`. Keys the bridge's page does not send back are dropped.
    public init?(json: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any], object["esp32_mode"] != nil else { return nil }
        var fields: [String: BridgeSettingValue] = [:]
        for (key, value) in object where OutboundGate.bridgeSettingKeys.contains(key) {
            if let text = value as? String { fields[key] = .text(text) } else if let number = value as? Int { fields[key] = .number(number) }
        }
        self.fields = fields
    }

    public func number(_ key: String) -> Int? {
        if case .number(let value)? = fields[key] { return value }
        return nil
    }

    public func text(_ key: String) -> String? {
        if case .text(let value)? = fields[key] { return value }
        return nil
    }

    public var mode: Mode? { number("esp32_mode").flatMap(Mode.init) }
    public var packetSize: Int? { number("trans_pack_size") }
    public var serialTimeoutMs: Int? { number("serial_timeout") }
    public var baud: Int? { number("baud") }
    public var channel: Int? { number("wifi_chan") }
    public var accessPointAddress: String? { text("ap_ip") }
    public var radioOffWhenArmed: Bool { number("radio_dis_onarm") == 1 }
    /// The network the bridge joins (client mode) or announces (access-point mode).
    public var networkName: String? { text("ssid") }
    var networkPassword: String? { text("wifi_pass") }

    /// How the link is built, and nothing else (see `BridgeLinkSettings`).
    public var link: BridgeLinkSettings { BridgeLinkSettings(mode: mode, packetSize: packetSize, baud: baud) }

    public func changing(_ changes: [String: BridgeSettingValue]) -> BridgeSettings {
        BridgeSettings(fields: fields.merging(changes) { _, new in new })
    }

    /// Never the values: a settings object that ends up in a log or an error text shows its field names only.
    public var description: String { "BridgeSettings(\(fields.keys.sorted().joined(separator: ", ")))" }
    public var debugDescription: String { description }
}

/// The parts of the bridge's settings that say how the link is built: no network name, address or password. AeroDeck
/// Doctor (phase E2) reads only these, so the report's code never holds the Wi-Fi password.
public struct BridgeLinkSettings: Sendable, Equatable {
    public var mode: BridgeSettings.Mode?
    public var packetSize: Int?
    public var baud: Int?

    public init(mode: BridgeSettings.Mode?, packetSize: Int?, baud: Int?) {
        self.mode = mode; self.packetSize = packetSize; self.baud = baud
    }
}

public enum BridgeError: Error, Equatable, Sendable {
    case unreachable(String)
    case refused(status: Int)
    case notUnderstood
}

/// Talks to the bridge's web server. Every request is built and approved by `OutboundGate`.
public enum BridgeClient {
    public static func stats(host: String, port: UInt16, timeout: TimeInterval = 3, log: OutboundLog) async -> Result<BridgeStats, BridgeError> {
        await object(.stats, host: host, port: port, timeout: timeout, log: log).map { object in
            let rssi = object["esp_rssi"] as? Int
            return BridgeStats(serialBytes: object["read_bytes"] as? Int ?? 0, decodedMessages: object["serial_dec_mav_msgs"] as? Int ?? 0,
                               tcpClients: object["tcp_connected"] as? Int ?? 0, udpClients: object["udp_connected"] as? Int ?? 0,
                               address: object["current_client_ip"] as? String, rssiDBm: (rssi ?? 0) < 0 ? rssi : nil,
                               udpClientAddresses: object["udp_clients"] as? [String] ?? [])
        }
    }

    /// Asks the bridge to send the telemetry to `ip:port` by UDP until it restarts.
    public static func addUDPClient(ip: String, port clientPort: UInt16, host: String, port: UInt16, timeout: TimeInterval = 3, log: OutboundLog) async -> Result<Void, BridgeError> {
        await object(.addUDPClient(ip: ip, port: clientPort), host: host, port: port, timeout: timeout, log: log).flatMap { object in
            (object["status"] as? String) == "failed" ? .failure(.refused(status: 200)) : .success(())
        }
    }

    /// Takes this device off the bridge's UDP list, if nothing else is on it: the bridge would otherwise keep
    /// sending the telemetry to a closed port until it restarts, using air time the flight program shares.
    /// Returns true when the list is empty afterwards.
    /// `client` is "address:port" as the bridge lists it. The bridge can only clear its whole list, so it is cleared
    /// only when this app's own entry is the only one: another program on the same Mac (ground/fly_keys.py over UDP,
    /// port 14560) may be flying with it.
    public static func forgetUDPClient(client: String, host: String, port: UInt16, log: OutboundLog) async -> Bool {
        guard case .success(let before) = await stats(host: host, port: port, log: log) else { return false }
        guard !before.udpClientAddresses.isEmpty else { return true }
        guard before.udpClientAddresses.allSatisfy({ $0 == client }) else { return false }
        // DroneBridge 2.4.1 clears the list and sends no answer: wait briefly, then look.
        _ = await exchange(.clearUDPClients, host: host, port: port, timeout: 1, log: log)
        guard case .success(let after) = await stats(host: host, port: port, log: log) else { return false }
        return after.udpClientAddresses.isEmpty
    }

    /// Clears the bridge's whole UDP list (`BridgeRecovery` decides when). DroneBridge 2.4.1 sends no answer to the
    /// clear, so the bridge is asked for its counters afterwards: true when it answered.
    public static func clearUDPClients(host: String, port: UInt16, log: OutboundLog) async -> Bool {
        _ = await exchange(.clearUDPClients, host: host, port: port, timeout: 1, log: log)
        if case .success = await stats(host: host, port: port, timeout: 2, log: log) { return true }
        return false
    }

    public static func readSettings(host: String, port: UInt16, timeout: TimeInterval = 4, log: OutboundLog) async -> Result<BridgeSettings, BridgeError> {
        await exchange(.readSettings, host: host, port: port, timeout: timeout, log: log).flatMap { body in
            BridgeSettings(json: body).map(Result.success) ?? .failure(.notUnderstood)
        }
    }

    /// The same read, with everything but the link settings dropped here: the caller never holds the password.
    public static func readLinkSettings(host: String, port: UInt16, timeout: TimeInterval = 4, log: OutboundLog) async -> Result<BridgeLinkSettings, BridgeError> {
        await readSettings(host: host, port: port, timeout: timeout, log: log).map(\.link)
    }

    /// Saves the fields given. DroneBridge 2.2 and later change only the keys that come (a missing password stays
    /// as it is), so the app sends only what changes. The bridge restarts by itself two seconds after its answer.
    public static func writeSettings(_ settings: BridgeSettings, host: String, port: UInt16, timeout: TimeInterval = 5, log: OutboundLog) async -> Result<Void, BridgeError> {
        await object(.writeSettings(fields: settings.fields), host: host, port: port, timeout: timeout, log: log).flatMap { object in
            (object["status"] as? String) == "failed" ? .failure(.refused(status: 200)) : .success(())
        }
    }

    private static func object(_ request: BridgeRequest, host: String, port: UInt16, timeout: TimeInterval, log: OutboundLog) async -> Result<[String: Any], BridgeError> {
        await exchange(request, host: host, port: port, timeout: timeout, log: log).flatMap { body in
            (try? JSONSerialization.jsonObject(with: body) as? [String: Any]).map { .success($0) } ?? .failure(.notUnderstood)
        }
    }

    /// One request, one answer, connection closed.
    static func exchange(_ request: BridgeRequest, host: String, port: UInt16, timeout: TimeInterval, log: OutboundLog) async -> Result<Data, BridgeError> {
        guard let approved = try? OutboundGate.approve(request, host: host) else { return .failure(.unreachable("request not allowed")) }
        let channel = TCPChannel(host: host, port: port, log: log)
        defer { channel.close() }
        return await withTaskGroup(of: Result<Data, BridgeError>?.self) { group in
            group.addTask {
                var response = Data()
                for await event in channel.events() {
                    switch event {
                    case .ready:
                        channel.send(approved)
                    case .waiting(let reason, _, let refused):
                        if refused { return .failure(.unreachable(reason)) }
                    case .data(let data):
                        response.append(data)
                        if response.count > 65_536 { return .failure(.notUnderstood) }
                        if case .whole(let status, let body) = HTTPAnswer.parse(response, complete: false) {
                            return status == 200 ? .success(body) : .failure(.refused(status: status))
                        }
                    case .closed(let reason):
                        if case .whole(let status, let body) = HTTPAnswer.parse(response, complete: true) {
                            return status == 200 ? .success(body) : .failure(.refused(status: status))
                        }
                        return .failure(response.isEmpty ? .unreachable(reason) : .notUnderstood)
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
            return first ?? .failure(.unreachable("no answer"))
        }
    }
}

/// Just enough HTTP to read the bridge's answers.
enum HTTPAnswer: Equatable {
    case incomplete
    case notHTTP
    case whole(status: Int, body: Data)

    static func parse(_ response: Data, complete: Bool) -> HTTPAnswer {
        let separator = Data("\r\n\r\n".utf8)
        guard let headerEnd = response.range(of: separator) else { return complete ? .notHTTP : .incomplete }
        let header = String(decoding: response[response.startIndex..<headerEnd.lowerBound], as: UTF8.self).lowercased()
        let statusParts = header.split(separator: "\r\n").first?.split(separator: " ") ?? []
        guard statusParts.count >= 2, statusParts[0].hasPrefix("http/"), let status = Int(statusParts[1]) else { return .notHTTP }
        var body = Data(response[headerEnd.upperBound...])
        var expected: Int?
        for line in header.split(separator: "\r\n") where line.hasPrefix("content-length:") {
            expected = Int(line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces))
        }
        if header.contains("transfer-encoding: chunked") {
            let (joined, finished) = unchunk(body)
            guard finished || complete else { return .incomplete }
            body = joined
        } else if let expected {
            guard body.count >= expected else { return complete ? .notHTTP : .incomplete }
        } else if !complete {
            // No length given: the answer ends when the server closes, unless it is already whole JSON.
            guard (try? JSONSerialization.jsonObject(with: body)) != nil else { return .incomplete }
        }
        return .whole(status: status, body: body)
    }

    /// Joins the pieces of a chunked body. `finished`: the closing zero-length piece has arrived.
    static func unchunk(_ data: Data) -> (Data, finished: Bool) {
        var out = Data()
        var rest = data[...]
        let lineEnd = Data("\r\n".utf8)
        while let range = rest.range(of: lineEnd) {
            let sizeText = String(decoding: rest[rest.startIndex..<range.lowerBound], as: UTF8.self).split(separator: ";").first ?? ""
            guard let size = Int(sizeText.trimmingCharacters(in: .whitespaces), radix: 16) else { break }
            if size == 0 { return (out, true) }
            guard rest.distance(from: range.upperBound, to: rest.endIndex) >= size else { break }
            let start = range.upperBound
            let end = rest.index(start, offsetBy: size)
            out.append(rest[start..<end])
            rest = rest[end...]
            if rest.starts(with: lineEnd) { rest = rest.dropFirst(2) }
        }
        return (out, false)
    }
}
