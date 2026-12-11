import Foundation
import Network
import AeroDeckCore

/// A stand-in for the Q450-P1 on this computer: MAVLink 2 over TCP and UDP that talks like ArduCopter behind the
/// DroneBridge, and a web server with the bridge's pages. For automated tests and for screenshots while the real
/// aircraft is switched off. It listens on the loopback interface only.
///
/// It records every byte it receives, so a test can prove what the app sent.
public final class FakeAircraft: @unchecked Sendable {
    public enum Scenario: String, Sendable, CaseIterable {
        /// On the bench: disarmed, Stabilize, pre-arm checks fail for the first seconds, then pass.
        case bench
        /// Armed in AltHold, hovering at about 0.6 m.
        case hover
        /// The bench with a bad link: lost packets and a silence every 20 s.
        case flaky
        /// A whole short flight: 4 s on the ground, armed, up to 0.6 m, 12 s of hover, down, disarmed at 26 s.
        case flight
    }

    public struct Options: Sendable {
        public var scenario: Scenario = .bench
        /// Loopback address to listen on: "127.0.0.1" or "::1" (UDP only with "127.0.0.1").
        public var host = "127.0.0.1"
        /// 0 = any free port.
        public var mavlinkPort: UInt16 = 0
        public var httpPort: UInt16 = 0
        public var udpPort: UInt16 = 0
        /// Skips one sequence number in every N frames (a lost packet). 0 = none.
        public var dropEvery = 0
        /// False: the info page answers, but without `db_build_version` (some other device on that address).
        public var isBridge = true
        /// What the controller's clock shows when the fake starts, seconds.
        public var uptimeAtStart: TimeInterval = 18
        public var armed: Bool?
        /// False: the UDP port stays closed and the bridge refuses UDP clients (an older bridge).
        public var udp = true
        /// How long the bridge is gone after its settings were saved.
        public var rebootSeconds: TimeInterval = 1.5
        /// Sizes of the logs on the controller's memory card, oldest first (log numbers 1...).
        public var logSizes = [48_211, 131_072, 9_300]
        /// LOG_DATA packets per 20 ms: 2 is about what a 57600 baud link carries next to the telemetry.
        public var logPacketsPerTick = 2
        /// Stage A3.3. Not 0: the fake controller is switched off and this object is only the BRIDGE in front of a
        /// real flight controller program on this computer (ArduPilot SITL, MAVLink over TCP on 127.0.0.1 at this
        /// port): every byte of its clients goes there and back, as DroneBridge does with the serial line.
        public var upstreamPort: UInt16 = 0

        public init() {}
    }

    public struct Ports: Sendable, Equatable {
        public var mavlink: UInt16
        public var http: UInt16
        public var udp: UInt16
    }

    public static let infoBody = #"{"idf_version":"v5.4.4","db_build_version":23,"major_version":2,"minor_version":4,"patch_version":1,"maturity_version":"stable","esp_chip_model":9,"has_rf_switch":0,"esp_mac":"02:00:00:45:00:01","serial_via_JTAG":0}"#

    /// What the fake controller answers to parameter questions.
    public static let parameters: [(name: String, value: Float)] = [
        ("AHRS_ORIENTATION", 6), ("BATT_CAPACITY", 2200), ("BATT_CRT_VOLT", 10.0), ("BATT_LOW_VOLT", 10.5), ("BATT_VOLT_MULT", 21.18),
        ("COMPASS_ENABLE", 1), ("FRAME_CLASS", 1), ("FRAME_TYPE", 1), ("FS_GCS_ENABLE", 5), ("LOG_BACKEND_TYPE", 1), ("LOG_BITMASK", 176126),
        ("MOT_PWM_MAX", 2000), ("MOT_PWM_MIN", 1000), ("MOT_SPIN_ARM", 0.1), ("MOT_SPIN_MIN", 0.15), ("MOT_THST_HOVER", 0.26),
        // The five the flight loop reads at its start (values of the aircraft, params/2026-12-08): without an answer
        // each read waits 4 x 1.5 s, as in ground/fly_keys.py.
        ("PILOT_SPD_DN", 0), ("PILOT_SPD_UP", 2.5), ("PILOT_Y_RATE", 202.5), ("RC4_DZ", 20),
        ("RC_OVERRIDE_TIME", 1.5), ("SERIAL1_BAUD", 57), ("SERVO1_FUNCTION", 35), ("SERVO2_FUNCTION", 34), ("SERVO3_FUNCTION", 36),
        ("SERVO4_FUNCTION", 33), ("THR_DZ", 100),
        // The safety settings of stage A4 as the aircraft holds them on 2026-12-10 (radio failsafe RTL, no fence).
        ("FENCE_ACTION", 1), ("FENCE_ALT_MAX", 100), ("FENCE_AUTOENABLE", 0), ("FENCE_ENABLE", 0), ("FENCE_MARGIN", 2), ("FENCE_TYPE", 7),
        ("FS_THR_ENABLE", 1), ("RTL_ALT_M", 15),
        // As on the aircraft (params/2026-12-08): VFR_HUD.alt carries no height indoors.
        ("DEV_OPTIONS", 0),
    ]

    /// The content of fake log `id` at `offset`: any byte can be checked without keeping the file.
    public static func logByte(id: Int, offset: Int) -> UInt8 { UInt8(truncatingIfNeeded: offset &* 31 &+ id &* 7 &+ offset / 251) }

    private let options: Options
    private let queue = DispatchQueue(label: "q450.fake")
    private var mavlinkListener: NWListener?
    private var httpListener: NWListener?
    private var clients: [ObjectIdentifier: Client] = [:]
    private var timer: DispatchSourceTimer?
    private var started = Date()
    private var sequence: UInt8 = 0
    private var bridgeSequence: UInt8 = 0
    private var framesBuilt = 0
    private var intervals: [UInt32: TimeInterval]
    private var nextDue: [UInt32: TimeInterval] = [:]
    private var nextBridgeBeat: TimeInterval = 0
    private var textsSent = 0
    private var silent = false
    private var rebootUntil: Date?
    // Relay to a real controller program (SITL).
    private var upstream: NWConnection?
    private var upstreamParser = MAVLinkParser(crcExtra: FakeAircraft.upstreamCRC)
    private var upstreamSink: (@Sendable (MAVLinkFrame) -> Void)?
    private var cut = false
    private var stopped = false
    private var serialBytes = 0
    private var serialMessages = 0

    // UDP: one socket, like the bridge's.
    private var udpSocket: Int32 = -1
    private var udpSource: DispatchSourceRead?
    private var udpClients: [String: sockaddr_in] = [:]
    private var udpParsers: [String: MAVLinkParser] = [:]
    private var udpPort: UInt16 = 0

    // Parameters and logs being sent.
    private var parameterListIndex: Int?
    /// Values written by PARAM_SET since the start (the list above holds the values at start).
    private var written: [String: Float] = [:]
    private var paramSets: [(name: String, value: Float)] = []
    private var logTransfer: (id: Int, offset: Int, end: Int)?
    private var settings: [String: Any] = [
        "ssid": "Fake home network", "wifi_pass": "not-a-real-password", "espnow_secret": "", "ap_ip": "192.168.2.1", "ip_sta": "",
        "ip_sta_gw": "", "ip_sta_netmsk": "", "udp_client_ip": "", "wifi_hostname": "DroneBridgeESP32", "esp32_mode": 2, "wifi_chan": 6,
        "wifi_en_gn": 0, "ant_use_ext": 0, "baud": 57600, "gpio_tx": 17, "gpio_rx": 18, "gpio_rts": 0, "gpio_cts": 0, "rts_thresh": 127,
        "proto": 4, "trans_pack_size": 576, "serial_timeout": 20, "ltm_per_packet": 2, "radio_dis_onarm": 0, "udp_client_port": 0,
        "rep_rssi_dbm": 1, "espnow_air2air": 0,
    ]

    // What the app sent (guarded by `queue`).
    private var mavlinkBytes = Data()
    private var mavlinkFrames: [MAVLinkFrame] = []
    private var httpRequests: [Data] = []
    private var settingsBodies: [Data] = []
    private var restarts = 0

    /// One connected program. Only touched on `queue`.
    private final class Client: @unchecked Sendable {
        let connection: NWConnection
        var parser = MAVLinkParser()
        var request = Data()
        init(_ connection: NWConnection) { self.connection = connection }
    }

    public init(options: Options = Options()) {
        self.options = options
        // What the real controller streams before anyone asks (its MAV1_* parameters): attitude and VFR_HUD at
        // 10 Hz, position and vibration at 3 Hz, status at 2 Hz, RC channels at 2 Hz, heartbeat at 1 Hz.
        intervals = [0: 1, 1: 0.5, 30: 0.1, 33: 1.0 / 3, 74: 0.1, 241: 1.0 / 3, 65: 0.5]
    }

    // MARK: Start and stop

    public func start() async throws -> Ports {
        let mav = try makeListener(port: options.mavlinkPort)
        let http = try makeListener(port: options.httpPort)
        mav.newConnectionHandler = { [weak self] connection in self?.acceptMAVLink(connection) }
        http.newConnectionHandler = { [weak self] connection in self?.acceptHTTP(connection) }
        try await ready(mav)
        try await ready(http)
        queue.sync {
            mavlinkListener = mav
            httpListener = http
            started = Date()
            if options.udp, options.host == "127.0.0.1" { openUDP() }
            if isRelay { connectUpstream() }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + .milliseconds(20), repeating: .milliseconds(20))
            timer.setEventHandler { [weak self] in self?.tick() }
            timer.resume()
            self.timer = timer
        }
        return Ports(mavlink: mav.port?.rawValue ?? 0, http: http.port?.rawValue ?? 0, udp: queue.sync { udpPort })
    }

    /// Switches the aircraft off: listeners and connections are dropped without a goodbye where possible.
    public func stop() {
        queue.sync {
            stopped = true
            upstream?.cancel(); upstream = nil
            timer?.cancel(); timer = nil
            mavlinkListener?.cancel(); mavlinkListener = nil
            httpListener?.cancel(); httpListener = nil
            for client in clients.values { client.connection.cancel() }
            clients.removeAll()
            udpSource?.cancel(); udpSource = nil
            udpClients.removeAll()
        }
    }

    /// True: keeps the connections open but sends nothing (a stalled link).
    public func setSilent(_ value: Bool) { queue.sync { silent = value } }

    /// True: the Wi-Fi is gone. Nothing passes in either direction and the web server does not answer; the
    /// controller behind the bridge runs on (relay mode).
    public func setCut(_ value: Bool) { queue.sync { cut = value } }

    /// Relay mode: every frame the controller program sends, also while the link to the clients is cut.
    /// This is the independent view of what the aircraft did.
    public func onUpstreamFrame(_ sink: @escaping @Sendable (MAVLinkFrame) -> Void) { queue.sync { upstreamSink = sink } }
    public var isUpstreamConnected: Bool { queue.sync { upstream?.state == .ready } }

    /// Empties the bridge's UDP list, as its "clear" page or a power cycle does.
    public func clearUDPClients() { queue.sync { udpClients.removeAll(); udpParsers.removeAll() } }
    public var udpClientList: [String] { queue.sync { udpClients.keys.sorted() } }

    private var isRelay: Bool { options.upstreamPort != 0 }

    private func connectUpstream() {
        guard !stopped else { return }
        let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: options.upstreamPort) ?? .any, using: .tcp)
        upstream = connection
        upstreamParser = MAVLinkParser(crcExtra: FakeAircraft.upstreamCRC)
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .failed, .waiting:
                connection.cancel()
                self.queue.asyncAfter(deadline: .now() + .milliseconds(500)) { [weak self] in
                    guard let self, self.upstream === connection else { return }
                    self.connectUpstream()
                }
            default: break
            }
        }
        connection.start(queue: queue)
        readUpstream(connection)
    }

    private func readUpstream(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            guard let self, self.upstream === connection else { return }
            if let data, !data.isEmpty {
                self.serialBytes += data.count
                for frame in self.upstreamParser.feed(data) {
                    self.serialMessages += 1
                    self.upstreamSink?(frame)
                }
                if !self.cut, !self.silent, !self.isRebooting {
                    // Datagrams of the bridge's packet size (its `trans_pack_size`).
                    var offset = data.startIndex
                    while offset < data.endIndex {
                        let end = min(offset + 576, data.endIndex)
                        self.deliver([UInt8](data[offset..<end]))
                        offset = end
                    }
                }
            }
            if isComplete || error != nil {
                connection.cancel()
                self.queue.asyncAfter(deadline: .now() + .milliseconds(500)) { [weak self] in
                    guard let self, self.upstream === connection else { return }
                    self.connectUpstream()
                }
            } else {
                self.readUpstream(connection)
            }
        }
    }

    /// The relay's checksums: the app's messages and the simulator's own true state (SIM_STATE 108) and
    /// NAV_CONTROLLER_OUTPUT (62), so that these reach `onUpstreamFrame` at once (K43).
    static let upstreamCRC = MAVLinkDialect.crcExtra.merging([108: 32, 62: 183]) { a, _ in a }

    /// Relay mode: bytes of the SITL rig itself to the controller program (a request for the simulator's true state,
    /// a setting of the simulator). Never the app's: the app's bytes go through the clients' ports and the outbound
    /// check. Also while the link to the clients is cut.
    public func sendUpstream(_ data: Data) {
        queue.async { self.upstream?.send(content: data, completion: .contentProcessed { _ in }) }
    }

    /// What a client sent, on its way to the controller.
    private func forward(_ data: Data) {
        guard !cut else { return }
        upstream?.send(content: data, completion: .contentProcessed { _ in })
    }

    // MARK: What the app sent

    public var receivedMAVLinkBytes: Data { queue.sync { mavlinkBytes } }
    public var receivedFrames: [MAVLinkFrame] { queue.sync { mavlinkFrames } }
    /// Every PARAM_SET that arrived, in order, and the values the parameters hold now.
    public var receivedParameterWrites: [(name: String, value: Float)] { queue.sync { paramSets } }
    public func parameterValue(_ name: String) -> Float? {
        queue.sync { written[name] ?? Self.parameters.first { $0.name == name }?.value }
    }
    public var receivedHTTPRequests: [Data] { queue.sync { httpRequests } }
    /// The JSON bodies of the settings the app saved, in order.
    public var receivedSettings: [Data] { queue.sync { settingsBodies } }
    public var clientCount: Int { queue.sync { clients.count } }
    public var udpClientCount: Int { queue.sync { udpClients.count } }
    /// How often the bridge restarted because its settings were saved.
    public var restartCount: Int { queue.sync { restarts } }
    public func setting(_ key: String) -> String? { queue.sync { settings[key].map { "\($0)" } } }

    // MARK: Listeners

    private func makeListener(port: UInt16) throws -> NWListener {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(options.host), port: NWEndpoint.Port(rawValue: port) ?? .any)
        return try NWListener(using: parameters)
    }

    private func ready(_ listener: NWListener) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let resumed = Flag()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if resumed.setOnce() { continuation.resume() }
                case .failed(let error):
                    if resumed.setOnce() { continuation.resume(throwing: error) }
                case .cancelled:
                    if resumed.setOnce() { continuation.resume(throwing: CancellationError()) }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    private var isRebooting: Bool { rebootUntil.map { Date() < $0 } ?? false }

    private func acceptMAVLink(_ connection: NWConnection) {
        guard !isRebooting else { connection.cancel(); return }
        let client = Client(connection)
        let key = ObjectIdentifier(client)
        clients[key] = client
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.clients[key] = nil
            default: break
            }
        }
        connection.start(queue: queue)
        receive(from: client)
    }

    private func receive(from client: Client) {
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.mavlinkBytes.append(data)
                for frame in client.parser.feed(data) {
                    self.mavlinkFrames.append(frame)
                    if !self.isRelay { self.answer(frame) }
                }
                if self.isRelay { self.forward(data) }
            }
            if isComplete || error != nil {
                client.connection.cancel()
                self.clients[ObjectIdentifier(client)] = nil
            } else {
                self.receive(from: client)
            }
        }
    }

    // MARK: UDP

    private func openUDP() {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = options.udpPort.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard bound == 0 else { close(fd); return }
        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &actual) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) } }
        udpPort = UInt16(bigEndian: actual.sin_port)
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        udpSocket = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.readUDP() }
        source.setCancelHandler { close(fd) }
        source.resume()
        udpSource = source
    }

    private func readUDP() {
        var buffer = [UInt8](repeating: 0, count: 2048)
        while true {
            var from = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let count = withUnsafeMutablePointer(to: &from) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(udpSocket, &buffer, buffer.count, 0, $0, &length) } }
            guard count > 0 else { return }
            guard !isRebooting, !cut else { continue }
            // Like the bridge: whoever sends to the port gets the telemetry from then on.
            let key = Self.key(from)
            udpClients[key] = from
            let data = Data(buffer[0..<count])
            mavlinkBytes.append(data)
            var parser = udpParsers[key] ?? MAVLinkParser()
            for frame in parser.feed(data) {
                mavlinkFrames.append(frame)
                if !isRelay { answer(frame) }
            }
            udpParsers[key] = parser
            if isRelay { forward(data) }
        }
    }

    private static func key(_ address: sockaddr_in) -> String {
        "\(String(cString: inet_ntoa(address.sin_addr))):\(UInt16(bigEndian: address.sin_port))"
    }

    private func addUDPClient(ip: String, port: UInt16) -> Bool {
        guard udpSocket >= 0, udpClients.count < 8 else { return false }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr(ip)
        udpClients[Self.key(address)] = address
        return true
    }

    // MARK: What the controller answers

    private func answer(_ frame: MAVLinkFrame) {
        let p = frame.payload
        func u16(_ offset: Int) -> Int { offset + 1 < p.count ? Int(p[offset]) | Int(p[offset + 1]) << 8 : 0 }
        func u32(_ offset: Int) -> Int { u16(offset) | u16(offset + 2) << 16 }
        func float(_ offset: Int) -> Float { Float(bitPattern: UInt32(truncatingIfNeeded: u32(offset))) }
        let armed = currentState().armed

        switch frame.messageID {
        case MAVLinkDialect.commandLong where p.count >= 30:
            let command = UInt16(u16(28))
            var result: UInt8 = 3   // unsupported
            if command == 511, float(4) > 0 {
                intervals[UInt32(float(0))] = TimeInterval(float(4)) / 1_000_000
                result = 0
            } else if command == 512, UInt32(float(0)) == MAVLinkDialect.autopilotVersion {
                result = 0
                // 4.7.3 official; git hash "d9c5097c"; board id 1054 in the high 16 bits of board_version.
                var v = bytes(UInt64(0xF1EF)) + bytes(UInt64(0)) + bytes(UInt32(0x0407_03FF)) + bytes(UInt32(0)) + bytes(UInt32(0))
                v += bytes(UInt32(1054 << 16)) + bytes(UInt16(0x1209)) + bytes(UInt16(0x5741))
                v += Array("d9c5097c".utf8) + [UInt8](repeating: 0, count: 8) + Array("88b84600".utf8)
                sendController(MAVLinkDialect.autopilotVersion, v)
            }
            // To every client, like the real bridge: it copies the controller's one serial stream to all its
            // clients, so a second program on the line sees the acknowledgements too.
            sendController(MAVLinkDialect.commandAck, bytes(command) + [result])
        case MAVLinkDialect.paramRequestRead where p.count >= 20:
            let name = String(decoding: p[4..<20].prefix { $0 != 0 }, as: UTF8.self)
            if let index = Self.parameters.firstIndex(where: { $0.name == name }) { sendParameter(index) }
        case MAVLinkDialect.paramRequestList:
            parameterListIndex = 0
        case MAVLinkDialect.paramSet:
            // ArduPilot: sets a known parameter and answers with PARAM_VALUE of the value it now holds; an unknown
            // name gets no answer. MAVLink 2 trims trailing zeros, so the payload is padded back first.
            let q = p + [UInt8](repeating: 0, count: max(0, 23 - p.count))
            let name = String(decoding: q[6..<22].prefix { $0 != 0 }, as: UTF8.self)
            let value = Float(bitPattern: UInt32(q[0]) | UInt32(q[1]) << 8 | UInt32(q[2]) << 16 | UInt32(q[3]) << 24)
            paramSets.append((name, value))
            guard let index = Self.parameters.firstIndex(where: { $0.name == name }) else { return }
            written[name] = value
            sendParameter(index)
        case MAVLinkDialect.logRequestList:
            guard !armed else { sendText(4, "Disarm for log download"); return }
            let count = options.logSizes.count
            if count == 0 {
                sendController(MAVLinkDialect.logEntry, bytes(UInt32(0)) + bytes(UInt32(0)) + bytes(UInt16(0)) + bytes(UInt16(0)) + bytes(UInt16(0)))
            }
            for (index, size) in options.logSizes.enumerated() {
                // The newest log carries a date (the controller had a GPS fix); the older ones do not.
                let time: UInt32 = index == count - 1 ? UInt32(Date().timeIntervalSince1970) - 600 : 0
                sendController(MAVLinkDialect.logEntry, bytes(time) + bytes(UInt32(size)) + bytes(UInt16(index + 1)) + bytes(UInt16(count)) + bytes(UInt16(count)))
            }
        case MAVLinkDialect.logRequestData where p.count >= 10:
            guard !armed else { sendText(4, "Disarm for log download"); return }
            // Like ArduPilot: a request that arrives while a transfer runs is dropped.
            guard logTransfer == nil else { return }
            let id = u16(8), offset = u32(0), count = u32(4)
            guard (1...options.logSizes.count).contains(id) else { return }
            let size = options.logSizes[id - 1]
            logTransfer = (id, min(offset, size), min(size, offset + count))
        case MAVLinkDialect.logRequestEnd:
            logTransfer = nil
        default:
            break
        }
    }

    private func sendParameter(_ index: Int) {
        let parameter = Self.parameters[index]
        var name = Array(parameter.name.utf8.prefix(16))
        name += [UInt8](repeating: 0, count: 16 - name.count)
        sendController(MAVLinkDialect.paramValue, bytes(written[parameter.name] ?? parameter.value) + bytes(UInt16(Self.parameters.count)) + bytes(UInt16(index)) + name + [9])
    }

    private func sendText(_ severity: UInt8, _ text: String) {
        var field = Array(text.utf8.prefix(50))
        field += [UInt8](repeating: 0, count: 50 - field.count)
        sendController(MAVLinkDialect.statusText, [severity] + field)
    }

    // MARK: Telemetry

    private func currentState() -> Simulation {
        Simulation(scenario: options.scenario, t: Date().timeIntervalSince(started), armedOverride: options.armed)
    }

    private func tick() {
        if let until = rebootUntil, Date() >= until {
            rebootUntil = nil
            started = Date()            // the bridge is back; the controller never restarted, its clock runs on
        }
        guard !silent, !cut, !isRebooting, !(clients.isEmpty && udpClients.isEmpty) else { return }
        let t = Date().timeIntervalSince(started)
        if isRelay {
            // Only the bridge's own voice: its heartbeat and how well it hears the Wi-Fi.
            if t >= nextBridgeBeat {
                nextBridgeBeat = t + 1
                sendBridge(0, [0, 0, 0, 0, 18, 8, 0, 4, 3])
                sendBridge(MAVLinkDialect.radioStatus, bytes(UInt16(0)) + bytes(UInt16(0)) + [255, UInt8(bitPattern: -47), 0, 255, 255])
            }
            return
        }
        if options.scenario == .flaky, t.truncatingRemainder(dividingBy: 20) > 17.5 { return }
        let state = Simulation(scenario: options.scenario, t: t, armedOverride: options.armed)
        let bootMs = UInt32((options.uptimeAtStart + t) * 1000)

        for (messageID, interval) in intervals.sorted(by: { $0.key < $1.key }) where t >= nextDue[messageID, default: 0] {
            nextDue[messageID] = t + interval
            switch messageID {
            case 0:
                sendController(0, bytes(state.mode) + [2, 3, state.armed ? 209 : 81, state.armed ? 4 : 3, 3])
            case 1:
                let health: UInt32 = (state.preArmOK ? SysStatus.preArmCheckBit : 0) | 0x0320_FC2F
                var p = bytes(UInt32(0x1320_FC2F)) + bytes(UInt32(0x1320_FC2F)) + bytes(health)
                p += bytes(UInt16(140 + Int(t) % 30)) + bytes(UInt16(state.voltage * 1000)) + bytes(UInt16(bitPattern: -1))
                p += [UInt8](repeating: 0, count: 12) + [UInt8(bitPattern: -1)]
                sendController(1, p)
            case 2:
                sendController(2, bytes(UInt64(Date().timeIntervalSince1970 * 1e6)) + bytes(bootMs))
            case 24:
                // Indoors: the receiver is there, it sees a few satellites and has no fix.
                var p = bytes(UInt64(bootMs) * 1000) + bytes(Int32(0)) + bytes(Int32(0)) + bytes(Int32(0))
                p += bytes(UInt16(999)) + bytes(UInt16(999)) + bytes(UInt16(0)) + bytes(UInt16(0)) + [1, UInt8(3 + Int(t / 7) % 3)]
                sendController(24, p)
            case 27:
                let g = 1000.0
                let values: [Double] = [g * sin(state.pitch * .pi / 180), -g * sin(state.roll * .pi / 180), -g, 2 * sin(t), 2 * cos(t), 1, 182, -44, 391]
                sendController(27, bytes(UInt64(bootMs) * 1000) + values.flatMap { bytes(Int16($0)) })
            case 29:
                sendController(29, bytes(bootMs) + bytes(Float(1013.2 - state.height * 0.12)) + bytes(Float(0)) + bytes(Int16(3410 + Int(t) % 40)))
            case 30:
                let p = bytes(bootMs) + bytes(Float(state.roll * .pi / 180)) + bytes(Float(state.pitch * .pi / 180)) + bytes(Float(state.yaw * .pi / 180))
                    + bytes(Float(0)) + bytes(Float(0)) + bytes(Float(0))
                sendController(30, p)
            case 33:
                let p = bytes(bootMs) + bytes(Int32(0)) + bytes(Int32(0)) + bytes(Int32(state.height * 1000) + 3200) + bytes(Int32(state.height * 1000))
                    + bytes(Int16(0)) + bytes(Int16(0)) + bytes(Int16(0)) + bytes(UInt16(state.yaw < 0 ? (state.yaw + 360) * 100 : state.yaw * 100))
                sendController(33, p)
            case 36:
                var p = bytes(UInt32(truncatingIfNeeded: UInt64(bootMs) * 1000))
                for output in state.outputs + [0, 0, 0, 0] { p += bytes(UInt16(output)) }
                sendController(36, p + [0])
            case 65:
                var p = bytes(bootMs)
                for channel in 0..<16 { p += bytes(UInt16(channel == 2 ? 1000 + state.throttle * 10 : 1500)) }
                sendController(65, p + bytes(UInt16(0)) + bytes(UInt16(0)) + [16, 255])
            case 74:
                let heading = Int16(state.yaw < 0 ? state.yaw + 360 : state.yaw)
                let p = bytes(Float(0)) + bytes(Float(0)) + bytes(Float(0)) + bytes(Float(state.climb)) + bytes(heading) + bytes(UInt16(state.throttle))
                sendController(74, p)
            case 125:
                sendController(125, bytes(UInt16(5031 + Int(t) % 9)) + bytes(UInt16(0)) + bytes(UInt16(0)))
            case 147:
                var p = bytes(Int32(-1)) + bytes(Int32(-1)) + bytes(Int16.max) + bytes(UInt16(state.voltage * 1000))
                for _ in 0..<9 { p += bytes(UInt16.max) }
                sendController(147, p + bytes(Int16(-1)) + [0, 0, 0, UInt8(bitPattern: -1)])
            case 152:
                sendController(152, bytes(UInt16(0)) + bytes(UInt16(48_400)) + bytes(UInt32(48_400 - UInt32(t) % 300)))
            case 165:
                sendController(165, bytes(UInt16(3290)) + [0])
            case 193:
                let wobble = state.armed ? 0.12 : 0.02
                var p = bytes(Float(0.03 + wobble * abs(sin(t * 0.7)))) + bytes(Float(0.02 + wobble * abs(sin(t * 0.5))))
                p += bytes(Float(0.04 + wobble * abs(cos(t * 0.4)))) + bytes(Float(0.05 + 0.03 * abs(sin(t * 0.3)))) + bytes(Float(0))
                sendController(193, p + bytes(UInt16(state.preArmOK ? 0x00A7 : 0x0400)))
            case 241:
                let p = bytes(UInt64(bootMs) * 1000) + bytes(Float(state.vibration.x)) + bytes(Float(state.vibration.y)) + bytes(Float(state.vibration.z))
                    + bytes(UInt32(0)) + bytes(UInt32(0)) + bytes(UInt32(0))
                sendController(241, p)
            case 11039:
                sendController(11039, bytes(Int16(4120 + Int(t * 3) % 90)) + bytes(UInt16(3291)) + bytes(UInt16(3270)) + bytes(UInt16(3305)) + [0])
            default:
                break       // 11030 (ESC telemetry): plain speed controllers never report
            }
        }

        // The bridge's own voice, once a second: its heartbeat and how well it hears the Wi-Fi.
        if t >= nextBridgeBeat {
            nextBridgeBeat = t + 1
            sendBridge(0, [0, 0, 0, 0, 18, 8, 0, 4, 3])
            let rssi = UInt8(bitPattern: Int8(-47 + Int(4 * sin(t * 0.4))))
            sendBridge(MAVLinkDialect.radioStatus, bytes(UInt16(0)) + bytes(UInt16(0)) + [255, rssi, 0, 255, 255])   // as captured from the real bridge
        }

        // A parameter list or a log being read out.
        if let index = parameterListIndex {
            for i in index..<min(index + 4, Self.parameters.count) { sendParameter(i) }
            parameterListIndex = index + 4 < Self.parameters.count ? index + 4 : nil
        }
        if var transfer = logTransfer {
            if state.armed {
                logTransfer = nil
            } else {
                for _ in 0..<options.logPacketsPerTick where transfer.offset < transfer.end {
                    let count = min(90, transfer.end - transfer.offset)
                    var data = (0..<count).map { Self.logByte(id: transfer.id, offset: transfer.offset + $0) }
                    data += [UInt8](repeating: 0, count: 90 - count)
                    sendController(MAVLinkDialect.logData, bytes(UInt32(transfer.offset)) + bytes(UInt16(transfer.id)) + [UInt8(count)] + data, trim: false)
                    transfer.offset += count
                }
                logTransfer = transfer.offset < transfer.end ? transfer : nil
            }
        }

        let texts = Simulation.texts(for: options.scenario)
        while textsSent < texts.count, t >= texts[textsSent].at {
            sendText(texts[textsSent].severity, texts[textsSent].text)
            textsSent += 1
        }
        // The controller repeats its pre-arm complaint every 30 s while it stands.
        if let complaint = state.preArmComplaint, t >= nextDue[253, default: 4] {
            nextDue[253] = t + 30
            sendText(2, complaint)
        }
    }

    private func sendController(_ messageID: UInt32, _ payload: [UInt8], trim: Bool = true) {
        framesBuilt += 1
        let number = sequence
        sequence &+= 1
        if options.dropEvery > 0, framesBuilt % options.dropEvery == 0 { return }   // numbered, never sent: a lost packet
        guard let frame = MAVLinkEncoder.encode(messageID: messageID, payload: payload, sequence: number, systemID: 1, componentID: 1,
                                                trimTrailingZeros: trim) else { return }
        serialBytes += frame.count
        serialMessages += 1
        deliver(frame)
    }

    private func sendBridge(_ messageID: UInt32, _ payload: [UInt8]) {
        guard let frame = MAVLinkEncoder.encode(messageID: messageID, payload: payload, sequence: bridgeSequence, systemID: 1, componentID: 68) else { return }
        bridgeSequence &+= 1
        deliver(frame)
    }

    private func deliver(_ frame: [UInt8]) {
        for client in clients.values {
            client.connection.send(content: Data(frame), completion: .contentProcessed { _ in })
        }
        for var address in udpClients.values {
            _ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(udpSocket, frame, frame.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        }
    }

    // MARK: The bridge's web server

    private func acceptHTTP(_ connection: NWConnection) {
        guard !isRebooting, !cut else { connection.cancel(); return }
        connection.start(queue: queue)
        readRequest(from: Client(connection))
    }

    private func readRequest(from client: Client) {
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data { client.request.append(data) }
            if let headEnd = client.request.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: client.request[client.request.startIndex..<headEnd.lowerBound], as: UTF8.self)
                var length = 0
                for line in head.split(separator: "\r\n") where line.lowercased().hasPrefix("content-length:") {
                    length = Int(line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) ?? 0
                }
                let body = client.request[headEnd.upperBound...]
                if body.count >= length {
                    self.httpRequests.append(client.request)
                    let (status, answer) = self.respond(to: String(head.split(separator: "\r\n").first ?? ""), body: Data(body))
                    let text = status.isEmpty ? "" : "HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nContent-Length: \(answer.utf8.count)\r\n\r\n" + answer
                    // Like the bridge's server, the connection is left open after the answer.
                    client.connection.send(content: Data(text.utf8), completion: .contentProcessed { _ in })
                    client.request = Data()
                }
            }
            if isComplete || error != nil { client.connection.cancel() } else { self.readRequest(from: client) }
        }
    }

    private func respond(to requestLine: String, body: Data) -> (status: String, body: String) {
        let ok = "200 OK"
        func json(_ object: Any) -> String { String(decoding: (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data(), as: UTF8.self) }
        guard options.isBridge else {
            return requestLine.hasPrefix("GET /api/system/info ") ? (ok, #"{"device":"something else"}"#) : ("404 Not Found", #"{"error":"not found"}"#)
        }
        switch requestLine {
        case "GET /api/system/info HTTP/1.1":
            return (ok, Self.infoBody)
        case "GET /api/system/stats HTTP/1.1":
            return (ok, json(["read_bytes": serialBytes, "serial_dec_mav_msgs": serialMessages, "tcp_connected": clients.count,
                              "udp_connected": udpClients.count, "udp_clients": udpClients.keys.sorted(), "current_client_ip": options.host,
                              "esp_rssi": -47]))
        case "GET /api/system/clients HTTP/1.1":
            return (ok, json(["udp_clients": udpClients.keys.sorted()]))
        case "GET /api/settings HTTP/1.1":
            return (ok, json(settings))
        case "POST /api/settings/clients/udp HTTP/1.1":
            guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any], let ip = object["udp_client_ip"] as? String,
                  let port = object["udp_client_port"] as? Int, addUDPClient(ip: ip, port: UInt16(clamping: port)) else {
                return (ok, #"{"status":"failed","msg":"Failed to add UDP connection!"}"#)
            }
            return (ok, #"{"status":"success","msg":"Added UDP connection!"}"#)
        case "DELETE /api/settings/clients/clear_udp HTTP/1.1":
            udpClients.removeAll()
            udpParsers.removeAll()
            return ("", "")         // like DroneBridge 2.4.1: done, and no answer at all
        case "POST /api/settings HTTP/1.1":
            guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return ("400 Bad Request", #"{"status":"failed"}"#) }
            settingsBodies.append(body)
            // Like DroneBridge 2.2 and later: only the keys that came change, and a password under 8 characters is ignored.
            for (key, value) in object where settings[key] != nil {
                if key == "wifi_pass", (value as? String ?? "").count < 8 { continue }
                settings[key] = value
            }
            // It answers, then restarts two seconds later (here: at once, for `rebootSeconds`).
            queue.asyncAfter(deadline: .now() + .milliseconds(150)) { [weak self] in self?.reboot() }
            return (ok, #"{"status":"success","msg":"Settings changed! Rebooting ..."}"#)
        default:
            return ("404 Not Found", #"{"error":"not found"}"#)
        }
    }

    private func reboot() {
        restarts += 1
        rebootUntil = Date().addingTimeInterval(options.rebootSeconds)
        for client in clients.values { client.connection.forceCancel() }
        clients.removeAll()
        udpClients.removeAll()
        udpParsers.removeAll()
        logTransfer = nil
        parameterListIndex = nil
    }
}

/// The values of one moment of a scenario.
struct Simulation {
    var mode: UInt32 = 0
    var armed = false
    var preArmOK = true
    var preArmComplaint: String?
    var voltage = 12.3
    var roll = 0.0, pitch = 0.0, yaw = 0.0
    var height = 0.0, climb = 0.0
    var throttle = 0
    var vibration = (x: 0.5, y: 0.6, z: 0.9)

    /// Pulse widths of outputs 1...4. The outputs drive motors 3, 2, 4, 1 (the aircraft's SERVOn_FUNCTION):
    /// front left, rear left, rear right, front right.
    var outputs: [Int] {
        guard armed else { return [1000, 1000, 1000, 1000] }
        let base = 1100.0 + Double(throttle) * 8
        let r = roll * 5, p = pitch * 5
        return [base + r + p, base + r - p, base - r - p, base - r + p].map { Int(min(2000, max(1100, $0))) }
    }

    init(scenario: FakeAircraft.Scenario, t: TimeInterval, armedOverride: Bool?) {
        switch scenario {
        case .bench, .flaky:
            preArmOK = t > 12
            preArmComplaint = preArmOK ? nil : "PreArm: EKF attitude is bad"
            voltage = 12.31 - 0.0004 * t + 0.01 * sin(t * 1.3)
            roll = 0.4 * sin(t * 0.7)
            pitch = -0.3 + 0.3 * sin(t * 0.5)
            yaw = 171 + 0.5 * sin(t * 0.2)
            height = 0.03 * sin(t * 0.31)
            climb = 0.03 * 0.31 * cos(t * 0.31)
            vibration = (0.4 + 0.1 * sin(t), 0.5 + 0.1 * cos(t * 1.1), 0.9 + 0.15 * sin(t * 0.9))
        case .hover:
            armed = t > 3
            mode = 2
            let up = min(max((t - 4) / 2.5, 0), 1)             // take-off between 4 s and 6.5 s
            height = 0.62 * up + (up == 1 ? 0.07 * sin(t * 0.9) + 0.03 * sin(t * 2.3) : 0)
            climb = up < 1 && t > 4 ? 0.25 : 0.07 * 0.9 * cos(t * 0.9)
            voltage = (armed ? 11.62 : 12.21) - 0.002 * t + 0.03 * sin(t * 2.1)
            roll = armed ? 2.6 * sin(t * 0.8) + 0.8 * sin(t * 3.1) : 0.2
            pitch = armed ? -1.4 + 2.2 * sin(t * 0.6 + 1) : -0.3
            yaw = -24 + 3 * sin(t * 0.25)
            throttle = armed ? 24 + Int(3 * sin(t * 0.9)) : 0
            vibration = armed ? (9 + 3 * sin(t * 1.7), 11 + 3 * cos(t * 1.3), 17 + 4 * sin(t * 2.2)) : (0.5, 0.6, 0.9)
        case .flight:
            armed = t > 4 && t < 26
            mode = 2
            let up = min(max((t - 5) / 2.5, 0), 1), down = min(max((t - 21) / 4, 0), 1)
            let level = 0.62 * up * (1 - down)
            height = level + (armed && up == 1 && down == 0 ? 0.07 * sin(t * 0.9) : 0)
            climb = up < 1 && t > 5 ? 0.25 : (down > 0 && down < 1 ? -0.155 : (armed ? 0.06 * cos(t * 0.9) : 0))
            voltage = (armed ? 11.62 : 12.21) - 0.004 * t + 0.03 * sin(t * 2.1)
            roll = armed ? 2.6 * sin(t * 0.8) + 0.8 * sin(t * 3.1) : 0.2
            pitch = armed ? -1.4 + 2.2 * sin(t * 0.6 + 1) : -0.3
            yaw = -24 + 3 * sin(t * 0.25)
            throttle = armed ? (down > 0 ? 21 : 24 + Int(3 * sin(t * 0.9))) : 0
            vibration = armed ? (9 + 3 * sin(t * 1.7), 11 + 3 * cos(t * 1.3), 17 + 4 * sin(t * 2.2)) : (0.5, 0.6, 0.9)
        }
        if let armedOverride { armed = armedOverride }
    }

    static func texts(for scenario: FakeAircraft.Scenario) -> [(at: TimeInterval, severity: UInt8, text: String)] {
        var texts: [(TimeInterval, UInt8, String)] = [
            (0.4, 6, "ArduCopter V4.7.3 (d9c5097c)"),
            (0.5, 6, "ChibiOS: 88b84600"),
            (0.6, 6, "MatekF405-TE 003A0031 31335105 36383931"),
            (0.7, 6, "Frame: QUAD/X"),
        ]
        switch scenario {
        case .bench, .flaky:
            texts += [(9, 6, "EKF3 IMU0 initialised"), (11, 6, "AHRS: EKF3 active"), (12.5, 6, "EKF3 IMU0 tilt alignment complete")]
        case .hover:
            texts += [(3, 6, "Arming motors"), (6.6, 5, "EKF3 IMU0 MAG0 in-flight yaw alignment complete")]
        case .flight:
            texts += [(4, 6, "Arming motors"), (7.6, 5, "EKF3 IMU0 MAG0 in-flight yaw alignment complete"), (26, 6, "Disarming motors")]
        }
        return texts
    }
}

/// A flag that can be set once, from any thread.
final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var isSet = false

    func setOnce() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if isSet { return false }
        isSet = true
        return true
    }
}

func bytes<T: FixedWidthInteger>(_ value: T) -> [UInt8] {
    withUnsafeBytes(of: value.littleEndian) { Array($0) }
}

func bytes(_ value: Float) -> [UInt8] {
    bytes(value.bitPattern)
}
