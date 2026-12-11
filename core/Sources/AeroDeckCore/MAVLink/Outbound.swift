import Foundation

// THE ONLY PLACE THAT DECIDES WHAT THIS APP MAY SEND.
//
// `TCPChannel.send` and `UDPChannel.send` take nothing but `ApprovedBytes`, and an `ApprovedBytes` value can only
// be made in this file (its initialiser is fileprivate), by `OutboundGate`. So every byte that leaves the app,
// to the flight controller or to the bridge, has passed the lists below.
//
//   to the flight controller (MAVLink): QUESTIONS ONLY, nothing that moves or changes the aircraft
//     1. HEARTBEAT of a ground station, with the fixed content `fly_keys.py` sends
//     2. COMMAND_LONG 511 (set message interval), only for the pairs of `TelemetryRates.requested`
//     3. COMMAND_LONG 512 (request one message), only for the messages of `OutboundGate.requestableMessages`
//     4. PARAM_REQUEST_READ by name and PARAM_REQUEST_LIST (read parameters)
//     5. LOG_REQUEST_LIST, LOG_REQUEST_DATA, LOG_REQUEST_END (list and download the on-board logs)
//   to the bridge (HTTP, port 80)
//     6. GET /api/system/info, /api/system/stats, /api/system/clients   (nothing secret on these pages)
//     7. POST /api/settings/clients/udp with "save": false (send the telemetry to this device by UDP until the
//        bridge restarts), and DELETE /api/settings/clients/clear_udp when the app is done with it
//     8. GET and POST /api/settings: the bridge's own settings (Wi-Fi mode, network, packet size). Only made by
//        `BridgeSetup`, on the pilot's own click. The answer and the body hold the Wi-Fi password: the body is
//        never written to the log.
//
// No arm, disarm, mode change, RC override, motor test, parameter write, log erase, reboot or calibration can
// be built from these: there is no case for them, and `inspect` refuses their bytes.
//
// FLYING (stage A3) IS A SECOND, SEPARATE PERMISSION. `FlightMessage` holds what `ground/fly_keys.py` sends to fly
// (mode change to Stabilize / AltHold / Land, arm, disarm, RC override of channels 1-4, its telemetry rates and
// five parameter reads) and nothing else. Its bytes are made only by `approve(flight:sequence:permit:)`, which
// needs a `FlightPermit` that the pilot has turned on in this run of the app (it starts off and is never stored).
// Flight frames carry station 255 (the only station the controller takes RC overrides from), everything above
// carries 254; neither check accepts the other's frames, so the read-only path is exactly as strict as before.
// An arm command also needs a fresh answer of the bridge that no other ground program is connected to it.
//
// SAFETY SETTINGS (stage A4, decision D65) ARE A THIRD, SEPARATE PERMISSION. `approve(safety:...)` makes a PARAM_SET
// (station 254) only for the names of `ControllerSafety.writable` (link-loss action and altitude fence), only with a
// `SafetyWritePermit` that the pilot's confirmation opened for exactly those names and values, for one minute, while
// the caller has just seen the controller's heartbeat say disarmed. Every other parameter stays unwritable.

/// What the app may say to the flight controller. There are no other cases.
public enum OutboundMessage: Sendable, Equatable {
    case heartbeat
    case setMessageInterval(messageID: UInt32, intervalMicroseconds: Int32, targetSystem: UInt8, targetComponent: UInt8)
    /// "Send me this message once" (MAV_CMD_REQUEST_MESSAGE).
    case requestMessage(messageID: UInt32, targetSystem: UInt8, targetComponent: UInt8)
    case paramRequestRead(name: String, targetSystem: UInt8, targetComponent: UInt8)
    case paramRequestList(targetSystem: UInt8, targetComponent: UInt8)
    case logRequestList(targetSystem: UInt8, targetComponent: UInt8)
    case logRequestData(id: UInt16, offset: UInt32, count: UInt32, targetSystem: UInt8, targetComponent: UInt8)
    case logRequestEnd(targetSystem: UInt8, targetComponent: UInt8)
}

/// The telemetry rates the app asks for.
public enum TelemetryRates {
    public typealias Rate = (messageID: UInt32, intervalMicroseconds: Int32)

    /// Exactly the numbers `fly_keys.Drone.connect` asks for, so the two programs never pull the controller's
    /// rates in different directions.
    public static let shared: [Rate] = [
        (MAVLinkDialect.attitude, 50_000),
        (MAVLinkDialect.sysStatus, 500_000),
        (MAVLinkDialect.rcChannels, 200_000),
        (MAVLinkDialect.globalPositionInt, 100_000),
        (MAVLinkDialect.vfrHUD, 100_000),
        (MAVLinkDialect.vibration, 50_000),
    ]

    /// The readings only this app shows. Slow on purpose: together about 0.6 kB/s on a 5.7 kB/s serial link that
    /// the flight program shares.
    public static let extra: [Rate] = [
        (MAVLinkDialect.servoOutputRaw, 200_000),
        (MAVLinkDialect.gpsRawInt, 1_000_000),
        (MAVLinkDialect.batteryStatus, 1_000_000),
        (MAVLinkDialect.ekfStatusReport, 1_000_000),
        (MAVLinkDialect.rawIMU, 500_000),
        (MAVLinkDialect.escTelemetry1to4, 500_000),
        (MAVLinkDialect.powerStatus, 2_000_000),
        (MAVLinkDialect.memInfo, 2_000_000),
        (MAVLinkDialect.hwStatus, 2_000_000),
        (MAVLinkDialect.mcuStatus, 2_000_000),
        (MAVLinkDialect.scaledPressure, 2_000_000),
        (MAVLinkDialect.systemTime, 5_000_000),
    ]

    public static let requested: [Rate] = shared + extra

    /// What the flight program adds in direct control (B29): motor outputs for the balance analysis, the estimator's
    /// flags and the barometer for the health monitor. About 0.45 kB/s more.
    public static let flightExtra: [Rate] = [
        (MAVLinkDialect.servoOutputRaw, 200_000),
        (MAVLinkDialect.ekfStatusReport, 500_000),
        (MAVLinkDialect.scaledPressure, 200_000),
    ]
}

/// Bytes that have passed `OutboundGate`. Cannot be created anywhere else.
public struct ApprovedBytes: Sendable, Equatable {
    /// `flight`: a frame sent under the fly permission (station 255). The log marks it "fly".
    /// `safety`: a PARAM_SET of the controller's safety settings, sent on the pilot's confirmation (stage A4). Marked "set".
    public enum Kind: String, Sendable { case mavlink = "mav", http, flight = "fly", safety = "set" }

    public let kind: Kind
    public let data: Data
    /// What the log keeps instead of `data` when `data` holds a password (a settings write).
    let logged: Data?

    fileprivate init(kind: Kind, data: Data, logged: Data? = nil) {
        self.kind = kind
        self.data = data
        self.logged = logged
    }
}

public enum OutboundRejection: Error, Equatable, Sendable {
    case notOneWholeFrame
    case flagsNotZero
    case badChecksum
    case wrongStation(system: UInt8, component: UInt8)
    case messageNotAllowed(UInt32)
    case heartbeatContentNotAllowed
    case commandNotAllowed(UInt16)
    case intervalRequestNotAllowed
    case messageRequestNotAllowed
    case parameterRequestNotAllowed
    case logRequestNotAllowed
    case hostNameNotAllowed
    case requestNotAllowed
    /// The fly permission is off: nothing that flies the aircraft leaves the app.
    case flightNotPermitted
    /// The fly permission is on, but arming is refused (another ground program on the bridge, or not checked).
    case armRefused(FlightRefusal)
    case flightMessageNotAllowed(UInt32)
    case flightCommandNotAllowed(UInt16)
    case modeNotAllowed
    case armCommandNotAllowed
    case overrideNotAllowed
    case flightParameterNotAllowed
    /// A safety setting outside the list, without the pilot's confirmation, or while the controller may be armed.
    case safetyWriteNotPermitted
}

/// A request to the bridge's web server.
public enum BridgeRequest: Sendable, Equatable {
    case info
    case stats
    case clients
    /// Asks the bridge to send the telemetry to `ip:port` by UDP until it restarts ("save": false).
    case addUDPClient(ip: String, port: UInt16)
    /// Forgets every UDP client the bridge sends to. Sent only when the list holds nothing but this device's own
    /// address. DroneBridge 2.4.1 does it without answering.
    case clearUDPClients
    /// The answer holds the Wi-Fi password.
    case readSettings
    /// `fields`: the keys to change (the bridge keeps the others). Values are strings or whole numbers.
    case writeSettings(fields: [String: BridgeSettingValue])

    var path: String {
        switch self {
        case .info: "/api/system/info"
        case .stats: "/api/system/stats"
        case .clients: "/api/system/clients"
        case .addUDPClient: "/api/settings/clients/udp"
        case .clearUDPClients: "/api/settings/clients/clear_udp"
        case .readSettings, .writeSettings: "/api/settings"
        }
    }
}

public enum BridgeSettingValue: Sendable, Equatable {
    case text(String)
    case number(Int)
}

public enum OutboundGate {
    /// The app's own MAVLink identity. Not 255: the controller's ground-station failsafe (`MAV_GCS_SYSID` 255,
    /// `FS_GCS_ENABLE`) listens for the heartbeat of the program that flies. A watcher must never keep that
    /// failsafe quiet after the flying program has died.
    public static let stationSystemID: UInt8 = 254
    public static let stationComponentID: UInt8 = 190

    public static let commandSetMessageInterval: UInt16 = 511
    public static let commandRequestMessage: UInt16 = 512
    public static let bridgeInfoPath = "/api/system/info"

    /// Messages that may be asked for once with command 512.
    public static let requestableMessages: [UInt32] = [MAVLinkDialect.autopilotVersion]

    /// Names of the settings the bridge's own page sends when it saves (DroneBridge 2.4.1). A write may hold
    /// these keys and no others.
    public static let bridgeSettingKeys: Set<String> = [
        "esp32_mode", "ssid", "wifi_pass", "espnow_secret", "espnow_air2air", "wifi_chan", "ap_ip", "wifi_en_gn",
        "radio_dis_onarm", "ant_use_ext", "ip_sta", "ip_sta_gw", "ip_sta_netmsk", "wifi_hostname", "gpio_tx", "gpio_rx",
        "gpio_rts", "gpio_cts", "rts_thresh", "proto", "baud", "ltm_per_packet", "trans_pack_size", "serial_timeout",
        "rep_rssi_dbm",
    ]

    /// custom_mode 0, type 6 (ground station), autopilot 8 (none), base_mode 0, status 4 (active), version 3.
    static let heartbeatPayload: [UInt8] = [0, 0, 0, 0, 6, 8, 0, 4, 3]

    // MARK: Building

    public static func approve(_ message: OutboundMessage, sequence: UInt8) throws(OutboundRejection) -> ApprovedBytes {
        try inspect(mavlinkFrame: Data(encode(message, sequence: sequence, systemID: stationSystemID, componentID: stationComponentID)))
    }

    /// Wire bytes of a message under any station identity. Only used to compare with the Python reference; the
    /// result is plain bytes and cannot be sent.
    public static func encode(_ message: OutboundMessage, sequence: UInt8, systemID: UInt8, componentID: UInt8) -> [UInt8] {
        let (messageID, payload): (UInt32, [UInt8]) = switch message {
        case .heartbeat:
            (MAVLinkDialect.heartbeat, heartbeatPayload)
        case let .setMessageInterval(id, interval, system, component):
            (MAVLinkDialect.commandLong, commandLongPayload(command: commandSetMessageInterval,
                                                            parameters: [Float(id), Float(interval), 0, 0, 0, 0, 0],
                                                            targetSystem: system, targetComponent: component))
        case let .requestMessage(id, system, component):
            (MAVLinkDialect.commandLong, commandLongPayload(command: commandRequestMessage,
                                                            parameters: [Float(id), 0, 0, 0, 0, 0, 0],
                                                            targetSystem: system, targetComponent: component))
        case let .paramRequestRead(name, system, component):
            (MAVLinkDialect.paramRequestRead, [0xFF, 0xFF, system, component] + padded(name, to: 16))
        case let .paramRequestList(system, component):
            (MAVLinkDialect.paramRequestList, [system, component])
        case let .logRequestList(system, component):
            (MAVLinkDialect.logRequestList, [0, 0, 0xFF, 0xFF, system, component])
        case let .logRequestData(id, offset, count, system, component):
            (MAVLinkDialect.logRequestData, le32(offset) + le32(count) + [UInt8(id & 0xFF), UInt8(id >> 8), system, component])
        case let .logRequestEnd(system, component):
            (MAVLinkDialect.logRequestEnd, [system, component])
        }
        return MAVLinkEncoder.encode(messageID: messageID, payload: payload, sequence: sequence, systemID: systemID, componentID: componentID) ?? []
    }

    static func commandLongPayload(command: UInt16, parameters: [Float], targetSystem: UInt8, targetComponent: UInt8) -> [UInt8] {
        var payload: [UInt8] = []
        for value in parameters { payload.append(contentsOf: le32(value.bitPattern)) }
        payload.append(contentsOf: [UInt8(command & 0xFF), UInt8(command >> 8), targetSystem, targetComponent, 0])
        return payload
    }

    private static func le32(_ value: UInt32) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8(value >> 24)]
    }

    private static func padded(_ text: String, to length: Int) -> [UInt8] {
        let bytes = Array(text.utf8.prefix(length))
        return bytes + [UInt8](repeating: 0, count: length - bytes.count)
    }

    // MARK: The check (every send goes through here)

    /// What kind of allowed frame the bytes are.
    public enum MAVLinkKind: Sendable, Equatable {
        case heartbeat, intervalRequest, messageRequest, parameterRequest, logRequest
    }

    /// Approves `bytes` only if they are exactly one whitelisted MAVLink frame from this app.
    public static func inspect(mavlinkFrame bytes: Data) throws(OutboundRejection) -> ApprovedBytes {
        _ = try classify(mavlinkFrame: bytes)
        return ApprovedBytes(kind: .mavlink, data: bytes)
    }

    public static func classify(mavlinkFrame bytes: Data) throws(OutboundRejection) -> MAVLinkKind {
        let b = [UInt8](bytes)
        guard b.count >= 12, b[0] == MAVLinkFrame.magic, b.count == 12 + Int(b[1]) else { throw .notOneWholeFrame }
        guard b[2] == 0, b[3] == 0 else { throw .flagsNotZero }
        let messageID = UInt32(b[7]) | UInt32(b[8]) << 8 | UInt32(b[9]) << 16
        let allowed: [UInt32] = [
            MAVLinkDialect.heartbeat, MAVLinkDialect.commandLong, MAVLinkDialect.paramRequestRead, MAVLinkDialect.paramRequestList,
            MAVLinkDialect.logRequestList, MAVLinkDialect.logRequestData, MAVLinkDialect.logRequestEnd,
        ]
        guard allowed.contains(messageID), let extra = MAVLinkDialect.crcExtra[messageID] else { throw .messageNotAllowed(messageID) }
        guard b[5] == stationSystemID, b[6] == stationComponentID else { throw .wrongStation(system: b[5], component: b[6]) }
        let payload = Array(b[10..<(b.count - 2)])
        let crc = X25.checksum(b[1..<(b.count - 2)] + [extra])
        guard UInt16(b[b.count - 2]) | UInt16(b[b.count - 1]) << 8 == crc else { throw .badChecksum }

        switch messageID {
        case MAVLinkDialect.heartbeat:
            guard payload == heartbeatPayload else { throw .heartbeatContentNotAllowed }
            return .heartbeat
        case MAVLinkDialect.commandLong:
            guard payload.count == 33 else { throw .notOneWholeFrame }
            let r = PayloadReader(payload, fullLength: 33)
            let command = r.u16(28)
            switch command {
            case commandSetMessageInterval:
                let listed = TelemetryRates.requested.contains { Float($0.messageID) == r.f32(0) && Float($0.intervalMicroseconds) == r.f32(4) }
                guard listed, payload[8..<28].allSatisfy({ $0 == 0 }), r.u8(32) == 0 else { throw .intervalRequestNotAllowed }
                return .intervalRequest
            case commandRequestMessage:
                let listed = requestableMessages.contains { Float($0) == r.f32(0) }
                guard listed, payload[4..<28].allSatisfy({ $0 == 0 }), r.u8(32) == 0 else { throw .messageRequestNotAllowed }
                return .messageRequest
            default:
                throw .commandNotAllowed(command)
            }
        case MAVLinkDialect.paramRequestRead:
            // By name only (index -1); a name is 1...16 capitals, digits and underscores, the rest zero.
            guard payload.count == 20, payload[0] == 0xFF, payload[1] == 0xFF else { throw .parameterRequestNotAllowed }
            let name = payload[4..<20]
            let letters = name.prefix { $0 != 0 }
            let nameCharacters = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_".utf8)
            guard !letters.isEmpty, letters.allSatisfy(nameCharacters.contains), name.dropFirst(letters.count).allSatisfy({ $0 == 0 }) else {
                throw .parameterRequestNotAllowed
            }
            return .parameterRequest
        case MAVLinkDialect.paramRequestList:
            guard payload.count == 2 else { throw .parameterRequestNotAllowed }
            return .parameterRequest
        case MAVLinkDialect.logRequestList:
            guard payload.count == 6, payload[0..<4] == [0, 0, 0xFF, 0xFF] else { throw .logRequestNotAllowed }
            return .logRequest
        case MAVLinkDialect.logRequestData:
            let r = PayloadReader(payload, fullLength: 12)
            guard payload.count == 12, r.u32(4) > 0 else { throw .logRequestNotAllowed }
            return .logRequest
        default:
            guard payload.count == 2 else { throw .logRequestNotAllowed }
            return .logRequest
        }
    }

    // MARK: The bridge's web server

    /// The one request the finder makes.
    public static func approveBridgeInfoRequest(host: String) throws(OutboundRejection) -> ApprovedBytes {
        try approve(.info, host: host)
    }

    public static func approve(_ request: BridgeRequest, host: String) throws(OutboundRejection) -> ApprovedBytes {
        let hostCharacters = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-:[]")
        guard !host.isEmpty, host.count <= 253, host.allSatisfy(hostCharacters.contains) else { throw .hostNameNotAllowed }
        let get = "GET \(request.path) HTTP/1.1\r\nHost: \(host)\r\nAccept: application/json\r\nConnection: close\r\n\r\n"
        let delete = "DELETE \(request.path) HTTP/1.1\r\nHost: \(host)\r\nAccept: application/json\r\nConnection: close\r\n\r\n"
        func post(_ body: Data) -> String {
            "POST \(request.path) HTTP/1.1\r\nHost: \(host)\r\nAccept: application/json\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        }
        switch request {
        case .info, .stats, .clients, .readSettings:
            return try inspect(httpRequest: Data(get.utf8))
        case .clearUDPClients:
            return try inspect(httpRequest: Data(delete.utf8))
        case .addUDPClient(let ip, let port):
            let parts = ip.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 4, parts.allSatisfy({ UInt8($0) != nil }), port > 0 else { throw .requestNotAllowed }
            let body = Data("{\"udp_client_ip\":\"\(ip)\",\"udp_client_port\":\(port),\"save\":false}".utf8)
            return try inspect(httpRequest: Data(post(body).utf8) + body)
        case .writeSettings(let fields):
            guard !fields.isEmpty, Set(fields.keys).isSubset(of: bridgeSettingKeys) else { throw .requestNotAllowed }
            var object: [String: Any] = [:]
            for (key, value) in fields {
                switch value {
                case .text(let text): object[key] = text
                case .number(let number): object[key] = number
                }
            }
            guard let body = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { throw .requestNotAllowed }
            let head = post(body)
            _ = try classify(httpRequest: Data(head.utf8) + body)
            // The body holds the network name and password: the log gets the names of the fields only.
            let redacted = "<\(body.count) bytes not logged; fields: \(fields.keys.sorted().joined(separator: ","))>"
            return ApprovedBytes(kind: .http, data: Data(head.utf8) + body, logged: Data((head + redacted).utf8))
        }
    }

    public enum HTTPKind: Sendable, Equatable {
        case page, udpRegistration, udpClear, settingsRead, settingsWrite
    }

    public static func inspect(httpRequest bytes: Data) throws(OutboundRejection) -> ApprovedBytes {
        _ = try classify(httpRequest: bytes)
        return ApprovedBytes(kind: .http, data: bytes)
    }

    /// Reads a request as it is sent, or (`asLogged`) as the log kept it: a settings write is logged without its body.
    public static func classify(httpRequest bytes: Data, asLogged: Bool = false) throws(OutboundRejection) -> HTTPKind {
        let separator = Data("\r\n\r\n".utf8)
        guard let headEnd = bytes.range(of: separator),
              let head = String(data: bytes[bytes.startIndex..<headEnd.lowerBound], encoding: .ascii) else { throw .requestNotAllowed }
        let body = bytes[headEnd.upperBound...]
        let lines = head.components(separatedBy: "\r\n")
        let request = lines[0].split(separator: " ", omittingEmptySubsequences: false)
        guard request.count == 3, request[2] == "HTTP/1.1", lines.count >= 2, lines[1].hasPrefix("Host: ") else { throw .requestNotAllowed }
        let host = lines[1].dropFirst("Host: ".count)
        let hostCharacters = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-:[]")
        guard !host.isEmpty, host.count <= 253, host.allSatisfy(hostCharacters.contains) else { throw .hostNameNotAllowed }
        let rest = Array(lines.dropFirst(2))
        let method = String(request[0]), path = String(request[1])

        if method == "GET" {
            guard rest == ["Accept: application/json", "Connection: close"], body.isEmpty else { throw .requestNotAllowed }
            switch path {
            case "/api/system/info", "/api/system/stats", "/api/system/clients": return .page
            case "/api/settings": return .settingsRead
            default: throw .requestNotAllowed
            }
        }
        if method == "DELETE" {
            guard path == "/api/settings/clients/clear_udp", rest == ["Accept: application/json", "Connection: close"], body.isEmpty else {
                throw .requestNotAllowed
            }
            return .udpClear
        }
        guard method == "POST", rest.count == 4, rest[0] == "Accept: application/json", rest[1] == "Content-Type: application/json",
              rest[2].hasPrefix("Content-Length: "), rest[3] == "Connection: close" else { throw .requestNotAllowed }
        switch path {
        case "/api/settings/clients/udp":
            guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any], Set(object.keys) == ["udp_client_ip", "udp_client_port", "save"],
                  object["udp_client_ip"] is String, (object["udp_client_port"] as? Int ?? 0) > 0, object["save"] as? Bool == false else {
                throw .requestNotAllowed
            }
            return .udpRegistration
        case "/api/settings":
            if asLogged, body.starts(with: Data("<".utf8)) { return .settingsWrite }      // as logged: body left out
            guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any], !object.isEmpty,
                  Set(object.keys).isSubset(of: bridgeSettingKeys) else { throw .requestNotAllowed }
            return .settingsWrite
        default:
            throw .requestNotAllowed
        }
    }

    // MARK: Auditing a recording

    public struct Audit: Sendable, Equatable {
        public var heartbeats = 0
        public var intervalRequests = 0
        /// GET of the info, statistics or clients page.
        public var infoRequests = 0
        public var messageRequests = 0
        public var parameterRequests = 0
        public var logRequests = 0
        public var udpRegistrations = 0
        public var udpClears = 0
        public var settingsReads = 0
        public var settingsWrites = 0
        /// Frames sent under the fly permission (log lines marked "fly"). A read-only run has none.
        public var flight = FlightAudit()
        /// Safety settings written on the pilot's confirmation (log lines marked "set"): "NAME=value".
        public var safetyWrites: [String] = []
        /// Human-readable description of everything that is not on the whitelist. Empty = clean.
        public var violations: [String] = []

        public var isClean: Bool { violations.isEmpty }
        /// Clean, and nothing was sent that flies the aircraft.
        public var isReadOnly: Bool { isClean && flight.total == 0 && safetyWrites.isEmpty }
        public var summary: String {
            var text = "\(heartbeats) heartbeat(s), \(intervalRequests) message-interval request(s), \(infoRequests) info page request(s), \(violations.count) violation(s)"
            if messageRequests + parameterRequests + logRequests > 0 {
                text += "; other questions to the controller: \(messageRequests) message, \(parameterRequests) parameter, \(logRequests) log"
            }
            if udpRegistrations + udpClears + settingsReads + settingsWrites > 0 {
                text += "; bridge: \(udpRegistrations) UDP registration(s), \(udpClears) UDP clear(s), \(settingsReads) settings read(s), \(settingsWrites) settings write(s)"
            }
            if flight.total > 0 { text += "; UNDER THE FLY PERMISSION: " + flight.summary }
            if !safetyWrites.isEmpty { text += "; SAFETY SETTINGS WRITTEN: " + safetyWrites.joined(separator: ", ") }
            return text
        }

        public init() {}
    }

    /// Checks a recorded stream of bytes sent to the flight controller (several frames glued together).
    public static func audit(mavlinkStream bytes: Data, into audit: inout Audit) {
        let b = [UInt8](bytes)
        var i = 0
        while i < b.count {
            guard b[i] == MAVLinkFrame.magic, i + 12 <= b.count else {
                audit.violations.append("byte \(i): \(b.count - i) byte(s) that are not a MAVLink 2 frame")
                return
            }
            let total = 12 + Int(b[i + 1]) + (b[i + 2] & 0x01 != 0 ? 13 : 0)
            guard i + total <= b.count else {
                audit.violations.append("byte \(i): frame cut short")
                return
            }
            do {
                switch try classify(mavlinkFrame: Data(b[i..<(i + total)])) {
                case .heartbeat: audit.heartbeats += 1
                case .intervalRequest: audit.intervalRequests += 1
                case .messageRequest: audit.messageRequests += 1
                case .parameterRequest: audit.parameterRequests += 1
                case .logRequest: audit.logRequests += 1
                }
            } catch {
                let messageID = UInt32(b[i + 7]) | UInt32(b[i + 8]) << 8 | UInt32(b[i + 9]) << 16
                audit.violations.append("byte \(i): message \(messageID) refused (\(error))")
            }
            i += total
        }
    }

    public static func audit(httpRequest bytes: Data, asLogged: Bool = false, into audit: inout Audit) {
        do {
            switch try classify(httpRequest: bytes, asLogged: asLogged) {
            case .page: audit.infoRequests += 1
            case .udpRegistration: audit.udpRegistrations += 1
            case .udpClear: audit.udpClears += 1
            case .settingsRead: audit.settingsReads += 1
            case .settingsWrite: audit.settingsWrites += 1
            }
        } catch {
            audit.violations.append("web request refused (\(error)): \(String(decoding: bytes.prefix(60), as: UTF8.self).debugDescription)")
        }
    }
}

// MARK: - The second permission: flying (stage A3)

/// What the flying program may say to the flight controller: what `ground/fly_keys.py` sends in `fly()`, and
/// nothing else. There are no other cases; no motor test, parameter write, reboot or calibration.
public enum FlightMessage: Sendable, Equatable {
    /// The ground-station heartbeat, as station 255: the one the controller's link-loss failsafe listens to.
    case heartbeat
    /// One of the six telemetry rates `fly_keys.Drone.connect` asks for (`TelemetryRates.shared`).
    case setMessageInterval(messageID: UInt32, intervalMicroseconds: Int32, targetSystem: UInt8, targetComponent: UInt8)
    /// One of `OutboundGate.flightParameters`, by name.
    case paramRequestRead(name: String, targetSystem: UInt8, targetComponent: UInt8)
    /// MAV_CMD_DO_SET_MODE with a custom mode: 0 Stabilize, 2 AltHold or 9 Land.
    case setMode(UInt32, targetSystem: UInt8, targetComponent: UInt8)
    case arm(targetSystem: UInt8, targetComponent: UInt8)
    /// `forced`: the STOP of `fly_keys.py` (magic number 21196): motors off in the air.
    case disarm(forced: Bool, targetSystem: UInt8, targetComponent: UInt8)
    /// RC_CHANNELS_OVERRIDE for channels 1-4 (roll, pitch, throttle, yaw); channels 5-8 are left alone.
    case override(roll: UInt16, pitch: UInt16, throttle: UInt16, yaw: UInt16, targetSystem: UInt8, targetComponent: UInt8)
    /// Hands channels 1-4 back to the controller (an override of 0).
    case release(targetSystem: UInt8, targetComponent: UInt8)
}

/// Who else the bridge is talking to, as its statistics page lists it.
public struct BridgeOccupancy: Sendable, Equatable {
    /// "address:port" of every device the bridge sends the telemetry to by UDP.
    public var udpClients: [String]
    public var tcpClients: Int
    public var at: Date

    public init(udpClients: [String], tcpClients: Int, at: Date) {
        self.udpClients = udpClients
        self.tcpClients = tcpClients
        self.at = at
    }
}

public enum FlightRefusal: Error, Equatable, Sendable {
    /// The bridge was not asked who is connected, or the answer is older than `FlightPermit.occupancyLimit`.
    case bridgeNotAsked
    /// Somebody else is on the bridge: `ground/fly_keys.py`, a second ground station. The text names them.
    case anotherProgramOnTheBridge(String)

    public var explanation: String {
        switch self {
        case .bridgeNotAsked: "the bridge has not said who else is connected to it"
        case .anotherProgramOnTheBridge(let who): "another ground program is on the bridge: \(who)"
        }
    }
}

/// The fly permission. Off when made; `turnOn` is called by the pilot's own action on the Fly screen and by
/// nothing else; it is not stored anywhere, so every run of the app starts without it.
public final class FlightPermit: @unchecked Sendable {
    /// An answer of the bridge older than this does not count.
    public static let occupancyLimit: TimeInterval = 6
    /// The fixed UDP port of `ground/fly_keys.py` (its `UDP_LOCAL`): how the keyboard program is recognised.
    public static let flyKeysPort: UInt16 = 14560

    private let lock = NSLock()
    private var on = false
    private var occupancy: BridgeOccupancy?
    private var ownUDP: Set<String> = []
    private var ownTCP = 0

    public init() {}

    public var isOn: Bool {
        lock.lock(); defer { lock.unlock() }
        return on
    }

    /// Refused unless the bridge has just said that nobody else is connected.
    public func turnOn(at now: Date = Date()) throws(FlightRefusal) {
        lock.lock(); defer { lock.unlock() }
        try checkClear(at: now)
        on = true
    }

    public func turnOff() {
        lock.lock(); defer { lock.unlock() }
        on = false
        ownUDP = []
        ownTCP = 0
    }

    /// The bridge's newest answer to "who is connected".
    public func note(_ reading: BridgeOccupancy) {
        lock.lock(); defer { lock.unlock() }
        occupancy = reading
    }

    /// This app's own flight link, so that it is not taken for another program: the "address:port" its UDP
    /// socket sends from, or one TCP connection.
    public func noteOwnLink(udpEndpoint: String?, tcp: Bool) {
        lock.lock(); defer { lock.unlock() }
        if let udpEndpoint { ownUDP.insert(udpEndpoint) }
        ownTCP = tcp ? 1 : 0
    }

    /// The other programs on the bridge, by its newest answer; throws when there is no fresh answer.
    public func others(at now: Date = Date()) throws(FlightRefusal) -> [String] {
        lock.lock(); defer { lock.unlock() }
        return try othersLocked(at: now)
    }

    /// Arming is allowed only with a fresh answer that shows this app alone on the bridge.
    public func checkMayArm(at now: Date = Date()) throws(FlightRefusal) {
        lock.lock(); defer { lock.unlock() }
        try checkClear(at: now)
    }

    private func othersLocked(at now: Date) throws(FlightRefusal) -> [String] {
        guard let occupancy, now.timeIntervalSince(occupancy.at) <= Self.occupancyLimit, now.timeIntervalSince(occupancy.at) >= -1 else {
            throw .bridgeNotAsked
        }
        var others = occupancy.udpClients.filter { !ownUDP.contains($0) }.map { client in
            client.hasSuffix(":\(Self.flyKeysPort)") ? "UDP \(client) (the port of ground/fly_keys.py)" : "UDP \(client)"
        }
        let foreignTCP = occupancy.tcpClients - ownTCP
        if foreignTCP > 0 { others.append("\(foreignTCP) TCP connection\(foreignTCP == 1 ? "" : "s")") }
        return others
    }

    private func checkClear(at now: Date) throws(FlightRefusal) {
        let others = try othersLocked(at: now)
        guard others.isEmpty else { throw .anotherProgramOnTheBridge(others.joined(separator: ", ")) }
    }
}

extension OutboundGate {
    /// The station that flies. ArduPilot takes RC_CHANNELS_OVERRIDE only from its `MAV_GCS_SYSID` (255 on this
    /// aircraft, the id `ground/fly_keys.py` uses). The app uses it for flight frames only, never for its questions.
    public static let flightSystemID: UInt8 = 255
    public static let flightComponentID: UInt8 = 190

    public static let commandSetMode: UInt16 = 176
    public static let commandArmDisarm: UInt16 = 400
    /// The number that makes a disarm command unconditional (motors off in the air).
    public static let forcedDisarmMagic: Float = 21196
    /// Flight modes the app may ask for: Stabilize, AltHold, Land.
    public static let flightModes: [UInt32] = [0, 2, 9]
    /// Parameters `fly()` reads before it starts: the stick scaling of the controller.
    public static let flightParameters = ["PILOT_Y_RATE", "RC4_DZ", "PILOT_SPD_UP", "PILOT_SPD_DN", "THR_DZ"]
    /// Channel value that means "leave this channel alone".
    public static let overrideIgnore: UInt16 = 65535
    /// Stick limits of an override. Roll and pitch: 12 degrees of tilt plus 3 of trim through `fly_keys.off()` is
    /// 260 either side of the middle; nothing in the flight loop asks for more.
    public static let overrideTiltRange: ClosedRange<UInt16> = 1240...1760
    public static let overrideStickRange: ClosedRange<UInt16> = 1000...2000

    /// The only way to make the bytes of a flight frame: the permit must be on, and an arm command needs the
    /// bridge's fresh word that no other ground program is connected.
    public static func approve(flight message: FlightMessage, sequence: UInt8, permit: FlightPermit, at now: Date = Date()) throws(OutboundRejection) -> ApprovedBytes {
        guard permit.isOn else { throw .flightNotPermitted }
        if case .arm = message {
            do { try permit.checkMayArm(at: now) } catch { throw .armRefused(error) }
        }
        let bytes = Data(encode(flight: message, sequence: sequence))
        _ = try classify(flightFrame: bytes)
        return ApprovedBytes(kind: .flight, data: bytes)
    }

    /// Wire bytes of a flight message (station 255/190), byte for byte what `ground/fly_keys.py` writes. Plain
    /// bytes: they cannot be sent without `approve(flight:sequence:permit:)`.
    public static func encode(flight message: FlightMessage, sequence: UInt8) -> [UInt8] {
        func le16(_ value: UInt16) -> [UInt8] { [UInt8(value & 0xFF), UInt8(value >> 8)] }
        func overridePayload(_ channels: [UInt16], _ system: UInt8, _ component: UInt8) -> [UInt8] {
            (channels + [UInt16](repeating: overrideIgnore, count: 4)).flatMap(le16) + [system, component]
        }
        let (messageID, payload): (UInt32, [UInt8]) = switch message {
        case .heartbeat:
            (MAVLinkDialect.heartbeat, heartbeatPayload)
        case let .setMessageInterval(id, interval, system, component):
            (MAVLinkDialect.commandLong, commandLongPayload(command: commandSetMessageInterval, parameters: [Float(id), Float(interval), 0, 0, 0, 0, 0],
                                                            targetSystem: system, targetComponent: component))
        case let .paramRequestRead(name, system, component):
            (MAVLinkDialect.paramRequestRead, encodedParameterRead(name: name, system: system, component: component))
        case let .setMode(mode, system, component):
            (MAVLinkDialect.commandLong, commandLongPayload(command: commandSetMode, parameters: [1, Float(mode), 0, 0, 0, 0, 0],
                                                            targetSystem: system, targetComponent: component))
        case let .arm(system, component):
            (MAVLinkDialect.commandLong, commandLongPayload(command: commandArmDisarm, parameters: [1, 0, 0, 0, 0, 0, 0],
                                                            targetSystem: system, targetComponent: component))
        case let .disarm(forced, system, component):
            (MAVLinkDialect.commandLong, commandLongPayload(command: commandArmDisarm, parameters: [0, forced ? forcedDisarmMagic : 0, 0, 0, 0, 0, 0],
                                                            targetSystem: system, targetComponent: component))
        case let .override(roll, pitch, throttle, yaw, system, component):
            (MAVLinkDialect.rcChannelsOverride, overridePayload([roll, pitch, throttle, yaw], system, component))
        case let .release(system, component):
            (MAVLinkDialect.rcChannelsOverride, overridePayload([0, 0, 0, 0], system, component))
        }
        return MAVLinkEncoder.encode(messageID: messageID, payload: payload, sequence: sequence, systemID: flightSystemID, componentID: flightComponentID) ?? []
    }

    private static func encodedParameterRead(name: String, system: UInt8, component: UInt8) -> [UInt8] {
        let bytes = Array(name.utf8.prefix(16))
        return [0xFF, 0xFF, system, component] + bytes + [UInt8](repeating: 0, count: 16 - bytes.count)
    }

    /// What kind of flight frame the bytes are.
    public enum FlightKind: Sendable, Equatable {
        case heartbeat, intervalRequest, parameterRequest
        case modeChange(UInt32)
        case arm, disarm, forcedDisarm
        case override, release
    }

    /// Accepts exactly one flight frame from station 255/190 with the content `FlightMessage` can have.
    public static func classify(flightFrame bytes: Data) throws(OutboundRejection) -> FlightKind {
        let b = [UInt8](bytes)
        guard b.count >= 12, b[0] == MAVLinkFrame.magic, b.count == 12 + Int(b[1]) else { throw .notOneWholeFrame }
        guard b[2] == 0, b[3] == 0 else { throw .flagsNotZero }
        let messageID = UInt32(b[7]) | UInt32(b[8]) << 8 | UInt32(b[9]) << 16
        let allowed: [UInt32] = [MAVLinkDialect.heartbeat, MAVLinkDialect.commandLong, MAVLinkDialect.paramRequestRead, MAVLinkDialect.rcChannelsOverride]
        guard allowed.contains(messageID), let extra = MAVLinkDialect.crcExtra[messageID] else { throw .flightMessageNotAllowed(messageID) }
        guard b[5] == flightSystemID, b[6] == flightComponentID else { throw .wrongStation(system: b[5], component: b[6]) }
        let payload = Array(b[10..<(b.count - 2)])
        let crc = X25.checksum(b[1..<(b.count - 2)] + [extra])
        guard UInt16(b[b.count - 2]) | UInt16(b[b.count - 1]) << 8 == crc else { throw .badChecksum }

        switch messageID {
        case MAVLinkDialect.heartbeat:
            guard payload == heartbeatPayload else { throw .heartbeatContentNotAllowed }
            return .heartbeat
        case MAVLinkDialect.commandLong:
            guard payload.count == 33 else { throw .notOneWholeFrame }
            let r = PayloadReader(payload, fullLength: 33)
            let command = r.u16(28)
            guard r.u8(32) == 0 else { throw .flightCommandNotAllowed(command) }       // confirmation
            switch command {
            case commandSetMessageInterval:
                let listed = (TelemetryRates.shared + TelemetryRates.flightExtra).contains { Float($0.messageID) == r.f32(0) && Float($0.intervalMicroseconds) == r.f32(4) }
                guard listed, payload[8..<28].allSatisfy({ $0 == 0 }) else { throw .intervalRequestNotAllowed }
                return .intervalRequest
            case commandSetMode:
                guard r.f32(0) == 1, payload[8..<28].allSatisfy({ $0 == 0 }),
                      let mode = flightModes.first(where: { Float($0) == r.f32(4) }) else { throw .modeNotAllowed }
                return .modeChange(mode)
            case commandArmDisarm:
                guard payload[8..<28].allSatisfy({ $0 == 0 }) else { throw .armCommandNotAllowed }
                if r.f32(0) == 1, r.f32(4) == 0 { return .arm }                         // never a forced arm
                if r.f32(0) == 0, r.f32(4) == 0 { return .disarm }
                if r.f32(0) == 0, r.f32(4) == forcedDisarmMagic { return .forcedDisarm }
                throw .armCommandNotAllowed
            default:
                throw .flightCommandNotAllowed(command)
            }
        case MAVLinkDialect.paramRequestRead:
            guard payload.count == 20, payload[0] == 0xFF, payload[1] == 0xFF else { throw .flightParameterNotAllowed }
            let name = String(decoding: payload[4..<20].prefix { $0 != 0 }, as: UTF8.self)
            guard flightParameters.contains(name), payload[(4 + name.utf8.count)..<20].allSatisfy({ $0 == 0 }) else { throw .flightParameterNotAllowed }
            return .parameterRequest
        default:
            // RC_CHANNELS_OVERRIDE: eight channels, then the target. Channels 5-8 are never touched.
            guard payload.count == 18 else { throw .overrideNotAllowed }
            let r = PayloadReader(payload, fullLength: 18)
            let channels = r.u16s(0, count: 8)
            guard channels[4...].allSatisfy({ $0 == overrideIgnore }) else { throw .overrideNotAllowed }
            if channels[..<4].allSatisfy({ $0 == 0 }) { return .release }
            guard overrideTiltRange.contains(channels[0]), overrideTiltRange.contains(channels[1]),
                  overrideStickRange.contains(channels[2]), overrideStickRange.contains(channels[3]) else { throw .overrideNotAllowed }
            return .override
        }
    }

    /// What a recording of flight frames holds.
    public struct FlightAudit: Sendable, Equatable {
        public var heartbeats = 0
        public var intervalRequests = 0
        public var parameterRequests = 0
        /// Mode numbers asked for, in order, without repeats of the same number in a row.
        public var modes: [UInt32] = []
        public var modeChanges = 0
        public var arms = 0
        public var disarms = 0
        public var forcedDisarms = 0
        public var overrides = 0
        public var releases = 0

        public var total: Int { heartbeats + intervalRequests + parameterRequests + modeChanges + arms + disarms + forcedDisarms + overrides + releases }
        public var summary: String {
            "\(overrides) override(s), \(arms) arm, \(disarms) disarm, \(forcedDisarms) forced disarm (STOP), \(modeChanges) mode request(s) \(modes), "
                + "\(releases) release(s), \(heartbeats) heartbeat(s), \(intervalRequests) rate request(s), \(parameterRequests) parameter read(s)"
        }

        public init() {}
    }

    /// Checks a recorded stream of frames sent under the fly permission. Anything that is not a flight frame is a violation.
    public static func audit(flightStream bytes: Data, into audit: inout Audit) {
        let b = [UInt8](bytes)
        var i = 0
        while i < b.count {
            guard b[i] == MAVLinkFrame.magic, i + 12 <= b.count else {
                audit.violations.append("flight byte \(i): \(b.count - i) byte(s) that are not a MAVLink 2 frame")
                return
            }
            let total = 12 + Int(b[i + 1]) + (b[i + 2] & 0x01 != 0 ? 13 : 0)
            guard i + total <= b.count else {
                audit.violations.append("flight byte \(i): frame cut short")
                return
            }
            do {
                switch try classify(flightFrame: Data(b[i..<(i + total)])) {
                case .heartbeat: audit.flight.heartbeats += 1
                case .intervalRequest: audit.flight.intervalRequests += 1
                case .parameterRequest: audit.flight.parameterRequests += 1
                case .modeChange(let mode):
                    audit.flight.modeChanges += 1
                    if audit.flight.modes.last != mode { audit.flight.modes.append(mode) }
                case .arm: audit.flight.arms += 1
                case .disarm: audit.flight.disarms += 1
                case .forcedDisarm: audit.flight.forcedDisarms += 1
                case .override: audit.flight.overrides += 1
                case .release: audit.flight.releases += 1
                }
            } catch {
                let messageID = UInt32(b[i + 7]) | UInt32(b[i + 8]) << 8 | UInt32(b[i + 9]) << 16
                audit.violations.append("flight byte \(i): message \(messageID) refused (\(error))")
            }
            i += total
        }
    }
}

// MARK: - Safety settings (stage A4, decision D65)

/// Opened by the pilot's confirmation of "Apply safety settings" for the exact names and values shown to him, for one
/// minute; closed when the writing ends. Never stored.
public final class SafetyWritePermit: @unchecked Sendable {
    public static let lifetime: TimeInterval = 60
    private let lock = NSLock()
    private var allowed: [String: Float] = [:]
    private var until = Date.distantPast

    public init() {}

    /// The pilot confirmed these values. Names outside `ControllerSafety.writable` are dropped.
    public func open(_ values: [String: Double], at now: Date = Date()) {
        lock.withLock {
            allowed = values.filter { ControllerSafety.writable.contains($0.key) && $0.value.isFinite }.mapValues(Float.init)
            until = now.addingTimeInterval(Self.lifetime)
        }
    }

    public func close() { lock.withLock { allowed = [:]; until = .distantPast } }

    public func allows(_ name: String, _ value: Float, at now: Date = Date()) -> Bool {
        lock.withLock { now <= until && allowed[name] == value }
    }

    public var isOpen: Bool { lock.withLock { Date() <= until && !allowed.isEmpty } }
}

extension OutboundGate {
    /// MAV_PARAM_TYPE_REAL32: ArduPilot converts the value to the parameter's own type.
    static let paramTypeReal32: UInt8 = 9

    /// A PARAM_SET of one safety setting. `controllerDisarmed`: the caller has a fresh heartbeat that says disarmed.
    public static func approve(safety name: String, value: Double, targetSystem: UInt8, targetComponent: UInt8, sequence: UInt8,
                               permit: SafetyWritePermit, controllerDisarmed: Bool, at now: Date = Date()) throws(OutboundRejection) -> ApprovedBytes {
        guard controllerDisarmed else { throw .safetyWriteNotPermitted }
        guard ControllerSafety.writable.contains(name), value.isFinite, permit.allows(name, Float(value), at: now) else { throw .safetyWriteNotPermitted }
        let nameBytes = Array(name.utf8.prefix(16))
        var payload = withUnsafeBytes(of: Float(value).bitPattern.littleEndian, Array.init)
        payload += [targetSystem, targetComponent] + nameBytes + [UInt8](repeating: 0, count: 16 - nameBytes.count) + [paramTypeReal32]
        guard let bytes = MAVLinkEncoder.encode(messageID: MAVLinkDialect.paramSet, payload: payload, sequence: sequence,
                                                systemID: stationSystemID, componentID: stationComponentID) else { throw .notOneWholeFrame }
        let data = Data(bytes)
        _ = try classify(safetyFrame: data)
        return ApprovedBytes(kind: .safety, data: data)
    }

    /// Accepts exactly one PARAM_SET from station 254/190 for a name of `ControllerSafety.writable` with a finite
    /// value; returns (name, value).
    public static func classify(safetyFrame bytes: Data) throws(OutboundRejection) -> (String, Double) {
        let b = [UInt8](bytes)
        guard b.count >= 12, b[0] == MAVLinkFrame.magic, b.count == 12 + Int(b[1]) else { throw .notOneWholeFrame }
        guard b[2] == 0, b[3] == 0 else { throw .flagsNotZero }
        let messageID = UInt32(b[7]) | UInt32(b[8]) << 8 | UInt32(b[9]) << 16
        guard messageID == MAVLinkDialect.paramSet, let extra = MAVLinkDialect.crcExtra[messageID] else { throw .messageNotAllowed(messageID) }
        guard b[5] == stationSystemID, b[6] == stationComponentID else { throw .wrongStation(system: b[5], component: b[6]) }
        let crc = X25.checksum(b[1..<(b.count - 2)] + [extra])
        guard UInt16(b[b.count - 2]) | UInt16(b[b.count - 1]) << 8 == crc else { throw .badChecksum }
        var payload = Array(b[10..<(b.count - 2)])
        payload += [UInt8](repeating: 0, count: max(0, 23 - payload.count))   // MAVLink 2 trims trailing zeros
        let value = Float(bitPattern: UInt32(payload[0]) | UInt32(payload[1]) << 8 | UInt32(payload[2]) << 16 | UInt32(payload[3]) << 24)
        let name = String(decoding: payload[6..<22].prefix { $0 != 0 }, as: UTF8.self)
        guard ControllerSafety.writable.contains(name), value.isFinite else { throw .safetyWriteNotPermitted }
        return (name, Double(value))
    }

    /// Checks a recorded stream of safety writes.
    public static func audit(safetyStream bytes: Data, into audit: inout Audit) {
        let b = [UInt8](bytes)
        var i = 0
        while i < b.count {
            guard b[i] == MAVLinkFrame.magic, i + 1 < b.count else {
                audit.violations.append("safety byte \(i): not a MAVLink 2 frame"); return
            }
            let total = 12 + Int(b[i + 1])
            guard i + total <= b.count else { audit.violations.append("safety byte \(i): frame cut short"); return }
            do {
                let (name, value) = try classify(safetyFrame: Data(b[i..<(i + total)]))
                audit.safetyWrites.append("\(name)=\(Preflight.fmtValue(value))")
            } catch {
                audit.violations.append("safety byte \(i): refused (\(error))")
            }
            i += total
        }
    }
}
