import Foundation
import AeroDeckCore
import AeroDeckFake

// Stage A3.3: the app's flight code against ArduPilot SITL (the real ArduCopter 4.7.3 code, built for this
// computer and flying a simulated quadcopter). Everything here talks to 127.0.0.1 only.
//
//   SITL (TCP 5760)  <->  bridge stand-in (FakeAircraft in relay mode: UDP, TCP and the bridge's web pages)  <->  the app's code
//
// The stand-in is what DroneBridge is on the aircraft: it copies the controller's stream to every client, keeps
// a list of UDP clients and answers "who is connected". It also has a switch that takes the Wi-Fi away.

/// What the simulated aircraft really did, read from the controller's own stream BEHIND the bridge: it keeps
/// reading while the link to the app is cut.
final class Truth: @unchecked Sendable {
    struct State: Sendable {
        var armed = false
        var mode: UInt32 = 0
        var height: Double?
        var roll = 0.0, pitch = 0.0, yaw = 0.0
        var latitude: Int32?, longitude: Int32?
        var heartbeat: Date?
        var sticks: [Int] = []
        var motors: [Int] = []
        /// GPS fix as the controller reports it (0/1 = none, 3 = 3D); nil = not reported.
        var gpsFix: Int?
        /// K43: VFR_HUD alt (the EKF height above the arming point when DEV_OPTIONS has value 2) and climb.
        var hudAlt: Double?, hudClimb: Double?
        /// K43: the simulator's own state (SIM_STATE 108), only when the rig asked for it: true altitude above sea
        /// level and true climb rate. Never printed as a position.
        var simAlt: Double?, simClimb: Double?
        /// S2-S4 study: true horizontal velocity north/east (m/s) and position (degE7, only for metres; never printed).
        var simVN = 0.0, simVE = 0.0
        var simLat: Int32?, simLon: Int32?
    }

    /// K43: every height-related message, with the time it arrived, while a scenario records them.
    struct Sample: Sendable { let time: Date; let message: UInt32; let value: Double; let second: Double }
    private var series: [Sample]?
    func startSeries() { lock.lock(); series = []; lock.unlock() }
    func stopSeries() -> [Sample] { lock.lock(); defer { lock.unlock() }; let s = series ?? []; series = nil; return s }

    private let lock = NSLock()
    private var state = State()
    private var texts: [(date: Date, text: String)] = []

    var now: State { lock.lock(); defer { lock.unlock() }; return state }
    func texts(since date: Date) -> [String] { lock.lock(); defer { lock.unlock() }; return texts.filter { $0.date >= date }.map(\.text) }

    func feed(_ frame: MAVLinkFrame) {
        guard frame.systemID == 1, frame.componentID == 1 else { return }
        let p = frame.payload + [UInt8](repeating: 0, count: 64)
        func u16(_ o: Int) -> UInt16 { UInt16(p[o]) | UInt16(p[o + 1]) << 8 }
        func u32(_ o: Int) -> UInt32 { UInt32(u16(o)) | UInt32(u16(o + 2)) << 16 }
        func f32(_ o: Int) -> Double { Double(Float(bitPattern: u32(o))) }
        lock.lock(); defer { lock.unlock() }
        switch frame.messageID {
        case 0:
            state.armed = p[6] & 0x80 != 0
            state.mode = u32(0)
            state.heartbeat = Date()
        case 24:
            state.gpsFix = Int(p[28])
        case 30:
            state.roll = f32(4) * 180 / .pi; state.pitch = f32(8) * 180 / .pi; state.yaw = f32(12) * 180 / .pi
        case 33:
            state.latitude = Int32(bitPattern: u32(4)); state.longitude = Int32(bitPattern: u32(8))
            state.height = Double(Int32(bitPattern: u32(16))) / 1000
            series?.append(Sample(time: Date(), message: 33, value: state.height!, second: Double(Int16(bitPattern: u16(24))) / -100))
        case 62:
            series?.append(Sample(time: Date(), message: 62, value: f32(8), second: 0))      // alt_error: target - estimate
        case 74:
            state.hudAlt = f32(8); state.hudClimb = f32(12)
            series?.append(Sample(time: Date(), message: 74, value: f32(8), second: f32(12)))
        case 108:
            state.simAlt = f32(60); state.simClimb = -f32(80)
            state.simVN = f32(72); state.simVE = f32(76)
            state.simLat = Int32(bitPattern: u32(84)); state.simLon = Int32(bitPattern: u32(88))
            series?.append(Sample(time: Date(), message: 108, value: f32(60), second: -f32(80)))
        case 36:
            state.motors = (0..<4).map { Int(u16(4 + $0 * 2)) }
        case 65:
            state.sticks = (0..<4).map { Int(u16(4 + $0 * 2)) }
        case 253:
            let text = String(decoding: p[1..<51].prefix { $0 != 0 }, as: UTF8.self)
            texts.append((Date(), text))
            // The heartbeat comes once a second; the controller's own words come at once.
            if text.hasPrefix("Disarming motors") { state.armed = false }
            if text.hasPrefix("Arming motors") { state.armed = true }
        default:
            break
        }
    }

    /// Metres north and east of `origin`.
    static func offset(_ s: State, from origin: State) -> (north: Double, east: Double)? {
        guard let a = s.latitude, let b = s.longitude, let c = origin.latitude, let d = origin.longitude, c != 0 || d != 0 else { return nil }
        let north = Double(a - c) * 1e-7 * 111_320
        let east = Double(b - d) * 1e-7 * 111_320 * cos(Double(c) * 1e-7 * .pi / 180)
        return (north, east)
    }
}

/// A second ground program on the bridge: one UDP socket that says hello.
final class Stranger {
    private var fd: Int32 = -1
    private(set) var port: UInt16 = 0

    /// `preferred`: the port to send from (14560 = what ground/fly_keys.py uses); any free one if it is taken.
    init?(preferred: UInt16) {
        for candidate in [preferred, 0] {
            let fd = socket(AF_INET, SOCK_DGRAM, 0)
            guard fd >= 0 else { return nil }
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = candidate.bigEndian
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
            if bound == 0 {
                var actual = sockaddr_in()
                var length = socklen_t(MemoryLayout<sockaddr_in>.size)
                _ = withUnsafeMutablePointer(to: &actual) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) } }
                self.fd = fd
                port = UInt16(bigEndian: actual.sin_port)
                return
            }
            close(fd)
        }
        return nil
    }

    /// A ground station's heartbeat (station 250) to the bridge's UDP port: the bridge lists the sender from then on.
    func hello(bridgePort: UInt16) {
        let frame = MAVLinkEncoder.encode(messageID: 0, payload: [0, 0, 0, 0, 6, 8, 0, 0, 3], sequence: 0, systemID: 250, componentID: 190) ?? []
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = bridgePort.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        _ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(fd, frame, frame.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
    }

    func leave() { if fd >= 0 { close(fd); fd = -1 } }
    deinit { leave() }
}

struct FlightCounts {
    var arms = 0, disarms = 0, forcedDisarms = 0, overrides = 0, releases = 0, heartbeats = 0, other = 0
    var modes: [UInt32] = []
    var maxThrottle = 0

    init(_ entries: [OutboundLog.Entry]) {
        for entry in entries where entry.kind == .flight {
            guard let kind = try? OutboundGate.classify(flightFrame: entry.data) else { other += 1; continue }
            switch kind {
            case .arm: arms += 1
            case .disarm: disarms += 1
            case .forcedDisarm: forcedDisarms += 1
            case .override:
                overrides += 1
                let d = [UInt8](entry.data)
                if d.count >= 16 { maxThrottle = max(maxThrottle, Int(d[14]) | Int(d[15]) << 8) }
            case .release: releases += 1
            case .heartbeat: heartbeats += 1
            case .modeChange(let mode): modes.append(mode)
            default: other += 1
            }
        }
    }

    var text: String {
        "arm \(arms), disarm \(disarms), forced disarm \(forcedDisarms), overrides \(overrides) (highest throttle \(maxThrottle)), releases \(releases), modes asked \(Set(modes).sorted())"
    }
}

@MainActor
final class SITLRig {
    let fake: FakeAircraft
    let ports: FakeAircraft.Ports
    let truth = Truth()
    let log: OutboundLog
    let session: AircraftSession
    let flight: FlightControl
    let out: URL
    let gps: Bool
    private let started = Date()
    private var transcript: FileHandle?
    private var samples: FileHandle?
    private(set) var checks: [(scenario: String, name: String, ok: Bool, detail: String)] = []
    private var scenario = "start"
    private var cut = false
    private var mark = 0
    private var scenarioStart = Date()

    init(fake: FakeAircraft, ports: FakeAircraft.Ports, out: URL, gps: Bool) {
        self.fake = fake
        self.ports = ports
        self.out = out
        self.gps = gps
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        log = OutboundLog(directory: out.appendingPathComponent("outbound", isDirectory: true))
        var config = FinderConfig.demo(host: "127.0.0.1", mavlinkPort: ports.mavlink, httpPort: ports.http)
        config.udpPort = ports.udp
        session = AircraftSession(config: config, store: MemoryAddressStore(), log: log)
        flight = FlightControl(log: log, logDirectory: out.appendingPathComponent("fly-logs", isDirectory: true))
        let truth = self.truth
        fake.onUpstreamFrame { truth.feed($0) }
        let session = self.session
        flight.connect(pause: { session.stop() }, resume: { session.start() }, finished: { _ in })
        for name in ["transcript.txt", "truth.csv"] { FileManager.default.createFile(atPath: out.appendingPathComponent(name).path, contents: nil) }
        transcript = try? FileHandle(forWritingTo: out.appendingPathComponent("transcript.txt"))
        samples = try? FileHandle(forWritingTo: out.appendingPathComponent("truth.csv"))
        samples?.write(Data("t,scenario,link_cut,sim_armed,sim_mode,sim_height,sim_roll,sim_pitch,sim_yaw,sim_rc_roll,sim_rc_pitch,sim_rc_throttle,sim_rc_yaw,app_phase,app_armed,app_throttle_stick,app_height\n".utf8))
    }

    var t: Double { Date().timeIntervalSince(started) }

    var target: FlightControl.Target {
        FlightControl.Target(host: "127.0.0.1", httpPort: ports.http, udpPort: ports.udp, tcpPort: ports.mavlink, link: .auto, localUDPPort: 14561)
    }

    func note(_ text: String) {
        let line = String(format: "%7.2f  [%@] %@", t, scenario, text)
        print(line)
        fflush(stdout)
        transcript?.write(Data((line + "\n").utf8))
    }

    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        checks.append((scenario, name, ok, detail))
        note("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  (\(detail))")")
    }

    func begin(_ name: String) {
        scenario = name
        mark = log.entries.count
        scenarioStart = Date()
        note("---- scenario \(name) ----  bridge's UDP list: \(fake.udpClientList), TCP clients: \(fake.clientCount)")
    }

    /// What the app sent under the fly permission since the scenario began, read from the log file (the log keeps
    /// only its last 2000 lines in memory).
    var sent: FlightCounts {
        let all = log.fileURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) }.flatMap { try? OutboundLog.parse($0) } ?? log.entries
        let from = scenarioStart.addingTimeInterval(-0.002)
        return FlightCounts(all.filter { $0.date >= from })
    }
    var simTexts: [String] { truth.texts(since: scenarioStart) }

    func setCut(_ value: Bool) {
        cut = value
        fake.setCut(value)
        note(value ? "LINK CUT: the stand-in bridge passes nothing" : "link restored")
    }

    // K43: the rig's own frames to the simulated controller, as system 250 component 190 (never the app's bytes:
    // those go through the bridge's client ports and the outbound check).
    private var rigSequence: UInt8 = 0
    private func toSimulator(_ messageID: UInt32, _ payload: [UInt8]) {
        guard let bytes = MAVLinkEncoder.encode(messageID: messageID, payload: payload, sequence: rigSequence, systemID: 250, componentID: 190) else { return }
        rigSequence &+= 1
        fake.sendUpstream(Data(bytes))
    }
    private static func le(_ v: Float) -> [UInt8] { withUnsafeBytes(of: v.bitPattern.littleEndian, Array.init) }

    /// SET_MESSAGE_INTERVAL (COMMAND_LONG 511) for one message on the simulator's link: SIM_STATE (108) is the
    /// simulator's true state.
    func askSimulator(_ messageID: UInt32, hz: Double) {
        var p: [UInt8] = []
        for v in [Float(messageID), Float(1_000_000 / hz), 0, 0, 0, 0, 0] { p += Self.le(v) }
        p += [UInt8(511 & 0xFF), UInt8(511 >> 8), 1, 1, 0]
        toSimulator(76, p)
    }

    /// PARAM_SET of one setting of the SIMULATED controller: a simulator setting (SIM_*) or, for K43, DEV_OPTIONS.
    func setSimulator(_ name: String, _ value: Float) {
        let id = Array(name.utf8.prefix(16))
        toSimulator(23, Self.le(value) + [1, 1] + id + [UInt8](repeating: 0, count: 16 - id.count) + [9])
        note("simulated controller only: \(name) = \(value)")
    }

    /// Ten lines a second of the simulator's truth and the app's view, and a status line every second.
    func record() {
        Task { @MainActor in
            var n = 0
            var lastLine = 0
            while true {
                let s = truth.now
                let phase: String = switch flight.phase {
                case .off: "off"
                case .taking: "taking"
                case .flying: "flying"
                case .leaving: "leaving"
                }
                let rc = s.sticks + [0, 0, 0, 0]
                let row = String(format: "%.2f,%@,%d,%d,%d,%@,%.1f,%.1f,%.1f,%d,%d,%d,%d,%@,%d,%d,%@\n", t, scenario, cut ? 1 : 0, s.armed ? 1 : 0, Int(s.mode),
                                 s.height.map { String(format: "%.2f", $0) } ?? "", s.roll, s.pitch, s.yaw, rc[0], rc[1], rc[2], rc[3], phase,
                                 flight.snapshot.armed ? 1 : 0, flight.snapshot.stickThrottle, flight.snapshot.height.map { String(format: "%.2f", $0) } ?? "")
                samples?.write(Data(row.utf8))
                for line in flight.lines where line.id > lastLine {
                    note("app says: \(line.text)")
                    lastLine = line.id
                }
                n += 1
                if n % 10 == 0, flight.isFlying {
                    note("sim \(s.armed ? "ARMED" : "disarmed") mode \(s.mode) height \(s.height.map { String(format: "%+.2f", $0) } ?? "-") m | app: \(flight.statusLine)")
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    func wait(_ seconds: Double) async { try? await Task.sleep(for: .milliseconds(Int(seconds * 1000))) }

    /// Seconds until `condition` holds, or nil after `timeout`.
    func until(_ timeout: Double, _ condition: () -> Bool) async -> Double? {
        let start = Date()
        while Date().timeIntervalSince(start) < timeout {
            if condition() { return Date().timeIntervalSince(start) }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition() ? timeout : nil
    }

    func press(_ key: String, times: Int = 1, every: Double = 0.1) async {
        for _ in 0..<times {
            flight.key(key)
            await wait(every)
        }
    }

    func online(_ timeout: Double = 30) async -> Bool {
        await until(timeout) { self.session.isOnline && self.session.telemetry.isArmed == false } != nil
    }

    /// The pilot's click on "Take the controls". True: the flight loop runs.
    func take(_ change: (inout FlightSettings) -> Void, link: FlightDrone.LinkChoice = .auto) async -> Bool {
        var settings = FlightSettings()
        settings.minVolt = 11.5
        // The simulated quadcopter lifts off at a higher motor command than the Q450-P1 (about 40 %): with the
        // usual 50 % the loop's own "no lift" stop fires on some take-offs (seen in the first runs).
        settings.liftMax = 65
        change(&settings)
        flight.settings = settings
        var target = self.target
        target.link = link
        let start = Date()
        flight.take(target)
        _ = await until(40) { self.flight.isFlying || (self.flight.isOff && self.flight.lastResult != nil) }
        note(flight.isFlying ? String(format: "controls taken in %.1f s over %@", Date().timeIntervalSince(start), flight.linkName)
                             : "controls not taken: \(flight.lastResult ?? "?")")
        note("bridge's UDP list: \(fake.udpClientList), TCP clients: \(fake.clientCount); the flight link sends from \(flight.ownEndpoint ?? "-")")
        return flight.isFlying
    }

    /// The a key, again every 4 s while the controller's pre-arm checks still refuse (the simulator's EKF needs
    /// about half a minute after its start).
    func arm(_ timeout: Double = 90) async -> Bool {
        let start = Date()
        while Date().timeIntervalSince(start) < timeout {
            flight.key("a")
            if await until(4, { self.truth.now.armed }) != nil { return true }
        }
        return false
    }

    /// The controller's safety settings as the read-only link last read them.
    func safetyValues(_ names: Set<String> = ControllerSafety.writable) -> [String: Double] {
        var values: [String: Double] = [:]
        for name in names { if let v = session.telemetry.parameters[name] { values[name] = Double(v) } }
        return values
    }

    /// The pilot's "Apply safety settings" with these values (decision D65): opens a permit for exactly them, lets
    /// the read-only link write them, and waits for the read-back.
    func writeSafety(_ values: [String: Double], _ what: String) async -> Bool {
        guard await online() else { check("\(what): the read-only link is up before writing", false); return false }
        let permit = SafetyWritePermit()
        permit.open(values)
        session.applySafetySettings(values, permit: permit)
        _ = await until(30) { self.session.safetyWrite?.state != .writing }
        let state = session.safetyWrite?.state
        let read = safetyValues(Set(values.keys))
        let same = values.allSatisfy { abs((read[$0.key] ?? .nan) - $0.value) <= 0.001 }
        check("\(what): written and read back", state == .done && same,
              "\(state.map { "\($0)" } ?? "-"); read back " + values.keys.sorted().map { "\($0)=\(read[$0].map { Preflight.fmtValue($0) } ?? "?")" }.joined(separator: " "))
        check("\(what): the permit is closed afterwards", !permit.isOpen)
        return state == .done && same
    }

    /// q, then the read-only link must come back.
    func giveBack() async {
        if truth.now.armed {
            check("the aircraft was disarmed before the controls were given back", false, "still armed: STOP pressed by the rig")
            flight.stopNow()
            _ = await until(5) { !self.truth.now.armed }
        }
        if flight.isFlying {
            _ = await until(8) { !self.flight.isArmed }
            flight.leave()
        }
        let off = await until(15) { self.flight.isOff }
        check("controls given back, fly permission off", off != nil && !flight.permit.isOn, flight.lastResult ?? "")
        let back = await online(30)
        check("the read-only link came back afterwards", back)
        note("sent under the fly permission in this scenario: \(sent.text)")
        note("bridge's UDP list after the hand-back: \(fake.udpClientList), TCP clients: \(fake.clientCount)")
    }
}

// MARK: The flights

@MainActor
func flyScenarios(_ rig: SITLRig, only: Set<String>) async {
    func wanted(_ name: String) -> Bool { only.isEmpty || only.contains(name) }
    func takeOff(_ rig: SITLRig, to height: Double = 0.4) async -> Bool {
        guard await rig.arm() else { rig.check("armed with the a key", false, rig.simTexts.suffix(3).joined(separator: " | ")); return false }
        rig.check("armed with the a key", true)
        // The app learns of the arming from the next heartbeat (about 1 Hz): a j before that is ignored.
        _ = await rig.until(3) { rig.flight.snapshot.armed }
        await rig.wait(0.5)
        rig.flight.key("j")
        let up = await rig.until(15) { (rig.truth.now.height ?? 0) >= height }
        rig.check("took off with the j key", up != nil, up.map { String(format: "%.2f m after %.1f s", rig.truth.now.height ?? 0, $0) } ?? "height \(rig.truth.now.height ?? 0)")
        return up != nil
    }
    func landed(_ rig: SITLRig, within timeout: Double, _ name: String) async {
        let start = Date()
        let down = await rig.until(timeout) { !rig.truth.now.armed }
        rig.check(name, down != nil, down.map { String(format: "disarmed %.1f s later at %+.2f m", $0, rig.truth.now.height ?? 0) } ?? "still armed after \(Int(Date().timeIntervalSince(start))) s")
    }

    // 1. A whole flight in height hold: take-off, hold, move, turn, up and down, land.
    if wanted("flight") {
        rig.begin("flight")
        if await rig.take({ $0.hold = true }) {
            if await takeOff(rig) {
                await rig.wait(5)
                let h = rig.truth.now.height ?? 0
                rig.check("holds its height", h > 0.3 && h < 1.0, String(format: "%.2f m after 5 s, target 0.6 m", h))
                let before = rig.truth.now
                var peak = 0.0
                for _ in 0..<20 { rig.flight.key(FlightKeys.arrowUp); await rig.wait(0.1); peak = min(peak, rig.truth.now.pitch) }
                await rig.wait(1.0)
                let moved = Truth.offset(rig.truth.now, from: before).map { ($0.north * $0.north + $0.east * $0.east).squareRoot() }
                rig.check("arrow up tilts it forward", peak < -3, String(format: "pitch down to %.1f deg%@", peak, moved.map { String(format: ", moved %.1f m", $0) } ?? ""))
                var roll = 0.0
                for _ in 0..<12 { rig.flight.key(FlightKeys.arrowLeft); await rig.wait(0.1); roll = min(roll, rig.truth.now.roll) }
                rig.check("arrow left tilts it left", roll < -3, String(format: "roll to %.1f deg", roll))
                await rig.wait(1.0)
                let yaw0 = rig.truth.now.yaw
                await rig.press("x", times: 20)
                await rig.wait(0.5)
                var turned = rig.truth.now.yaw - yaw0
                if turned > 180 { turned -= 360 }; if turned < -180 { turned += 360 }
                rig.check("x turns it right", turned > 25, String(format: "%.0f deg in 2 s of the key", turned))
                let yaw1 = rig.truth.now.yaw
                await rig.press("z", times: 10)
                await rig.wait(0.5)
                var back = rig.truth.now.yaw - yaw1
                if back > 180 { back -= 360 }; if back < -180 { back += 360 }
                rig.check("z turns it left", back < -10, String(format: "%.0f deg in 1 s of the key", back))
                let h0 = rig.truth.now.height ?? 0
                await rig.press("w", times: 3, every: 0.3)
                await rig.wait(3)
                let h1 = rig.truth.now.height ?? 0
                rig.check("w climbs", h1 - h0 > 0.12, String(format: "%.2f -> %.2f m after three presses", h0, h1))
                await rig.press("s", times: 3, every: 0.3)
                await rig.wait(3)
                let h2 = rig.truth.now.height ?? 0
                rig.check("s descends", h1 - h2 > 0.12, String(format: "%.2f -> %.2f m after three presses", h1, h2))
                rig.flight.key("l")
                await landed(rig, within: 40, "l lands and the motors stop")
                rig.check("no STOP was needed", rig.sent.forcedDisarms == 0, rig.sent.text)
            }
            await rig.giveBack()
        } else { rig.check("controls taken", false, rig.flight.lastResult ?? "") }
    }

    // 1b. Direct control (B29 / D75): the pilot asks for movement, ALT_HOLD holds. Touch sticks as the iPhone sends them.
    if wanted("direct") {
        rig.begin("direct")
        // Indoors the screens lean at most 4 degrees, built up over 0.7 s (S1, D84): fly with those values.
        if await rig.take({ $0.hold = true; $0.direct = true; $0.tilt = FlightProfile.indoorLean; $0.leanRise = FlightProfile.indoorLeanRise }) {
            if await takeOff(rig) {
                func hold(_ seconds: Double, roll: Double = 0, pitch: Double = 0, yaw: Double = 0, vertical: Double = 0) async {
                    let end = Date().addingTimeInterval(seconds)
                    while Date() < end { rig.flight.sticks(roll: roll, pitch: pitch, yaw: yaw, vertical: vertical); await rig.wait(0.08) }
                }
                func angle(_ a: Double) -> Double { var x = a; while x > 180 { x -= 360 }; while x < -180 { x += 360 }; return x }
                var falseAlarms: [String] = []
                // A lifted finger: the iPhone keeps sending centred sticks every 80 ms (TouchFlyView). `frozen`: nothing
                // is sent (a stalled screen), so the loop keeps the last reading for 0.3 s (D68) before it centres.
                func watch(_ seconds: Double, frozen: Bool = false) async -> (minH: Double, maxH: Double, centred: Bool) {
                    var lo = 99.0, hi = -99.0, centred = true
                    let end = Date().addingTimeInterval(seconds)
                    while Date() < end {
                        if !frozen { rig.flight.sticks(roll: 0, pitch: 0, yaw: 0, vertical: 0) }
                        let h = rig.truth.now.height ?? 0; lo = min(lo, h); hi = max(hi, h)
                        let s = rig.flight.snapshot
                        if s.stickThrottle != 1500 || s.stickRoll != 1500 || s.stickPitch != 1500 || s.stickYaw != 1500 { centred = false }
                        falseAlarms += s.warnings.filter { !falseAlarms.contains($0) }
                        await rig.wait(0.1)
                    }
                    return (lo, hi, centred)
                }
                _ = await rig.until(15) { !rig.flight.snapshot.takingOff }
                await rig.wait(3)
                let rest = await watch(8)
                rig.check("hands off: every stick in the middle", rest.centred)
                rig.check("hands off: the controller holds the height", rest.maxH - rest.minH < 0.15, String(format: "%.2f-%.2f m over 8 s", rest.minH, rest.maxH))
                let yaw0 = rig.truth.now.yaw
                _ = await watch(6)
                rig.check("hands off: the heading holds", abs(angle(rig.truth.now.yaw - yaw0)) < 5, String(format: "%+.1f deg in 6 s", angle(rig.truth.now.yaw - yaw0)))
                // climb stick 1.5 s, then let go
                let h0 = rig.truth.now.height ?? 0
                await hold(1.5, vertical: 1)
                let hRel = rig.truth.now.height ?? 0
                let after = await watch(4)
                rig.check("climb stick climbs", hRel - h0 > 0.2, String(format: "%.2f -> %.2f m in 1.5 s", h0, hRel))
                rig.check("let go: the climb stops within 0.35 m", after.maxH - hRel < 0.35, String(format: "rose %.2f m more", after.maxH - hRel))
                // roll stick 1.5 s, then let go
                var peak = 0.0
                let end = Date().addingTimeInterval(1.5)
                while Date() < end { rig.flight.sticks(roll: 1, pitch: 0, yaw: 0, vertical: 0); peak = max(peak, rig.truth.now.roll); await rig.wait(0.08) }
                await rig.wait(1.5)
                rig.check("roll stick leans right", peak > 3, String(format: "%.1f deg", peak))
                rig.check("the lean stays within the 4 degrees of indoors", peak < 4.6, String(format: "peak %.1f deg", peak))
                rig.check("let go: level again", abs(rig.truth.now.roll) < 1.5, String(format: "roll %.1f deg 1.5 s later", rig.truth.now.roll))
                // yaw stick 2 s, then let go
                let y1 = rig.truth.now.yaw
                await hold(2, yaw: 1)
                let turned = angle(rig.truth.now.yaw - y1)
                let y2 = rig.truth.now.yaw
                _ = await watch(5)
                let overrun = angle(rig.truth.now.yaw - y2)
                rig.check("yaw stick turns", turned > 30, String(format: "%.0f deg in 2 s", turned))
                rig.check("let go: the turn stops (under 15 deg more)", abs(overrun) < 15, String(format: "%+.0f deg after release", overrun))
                // The same two releases with a stalled screen, measured for the record (no pass mark: D68 bounds it).
                let h3 = rig.truth.now.height ?? 0
                await hold(1.5, vertical: 1)
                let h4 = rig.truth.now.height ?? 0
                let frozenClimb = await watch(4, frozen: true)
                rig.note(String(format: "stalled screen after a climb: %.2f -> %.2f m, then rose %.2f m more", h3, h4, frozenClimb.maxH - h4))
                let y3 = rig.truth.now.yaw
                await hold(2, yaw: -1)
                let y4 = rig.truth.now.yaw
                _ = await watch(5, frozen: true)
                rig.note(String(format: "stalled screen after a turn: %+.0f deg in 2 s, then %+.0f deg more", angle(y4 - y3), angle(rig.truth.now.yaw - y4)))
                rig.check("no health warning in a normal flight", falseAlarms.isEmpty, falseAlarms.joined(separator: " | "))
                // descend until the app hands over to LAND near the floor
                await hold(12, vertical: -1)
                await landed(rig, within: 30, "descent near the floor lands (LAND) and disarms")
                rig.check("no STOP was needed", rig.sent.forcedDisarms == 0, rig.sent.text)
            }
            await rig.giveBack()
        } else { rig.check("controls taken", false, rig.flight.lastResult ?? "") }
    }

    // 2. STOP in the air: the b key / the STOP button.
    if wanted("stop") {
        rig.begin("stop")
        if await rig.take({ $0.hold = true }) {
            if await takeOff(rig) {
                await rig.wait(2)
                let height = rig.truth.now.height ?? 0
                let start = Date()
                rig.flight.stopNow()
                let off = await rig.until(3) { !rig.truth.now.armed }
                rig.check("STOP cuts the motors at once", (off ?? 9) < 0.5, off.map { String(format: "disarmed %.0f ms after the button, at %.2f m", $0 * 1000, height) } ?? "still armed after 3 s")
                _ = start
                await rig.wait(2)
                rig.check("a forced disarm was sent", rig.sent.forcedDisarms >= 1, rig.sent.text)
                rig.check("it stays disarmed", !rig.truth.now.armed)
            }
            await rig.giveBack()
        } else { rig.check("controls taken", false, rig.flight.lastResult ?? "") }
    }

    // 3. The link is cut in flight: the controller lands by itself, the app never cuts the motors, and when
    //    the link is back the app goes on landing.
    if wanted("linkcut") {
        rig.begin("linkcut")
        if await rig.take({ $0.hold = true }) {
            if await takeOff(rig) {
                await rig.wait(3)
                let before = rig.sent
                rig.note("GPS fix reported by the controller: \(rig.truth.now.gpsFix.map(String.init) ?? "not reported")")
                rig.setCut(true)
                let cutAt = Date()
                let failsafe = await rig.until(8) { rig.truth.now.mode != 2 }
                let mode = rig.truth.now.mode
                rig.check("the controller's own failsafe takes over", failsafe != nil,
                          failsafe.map { String(format: "mode %d (%@) %.1f s after the cut", Int(mode), mode == 9 ? "LAND" : mode == 6 ? "RTL" : "other", $0) } ?? "still AltHold after 8 s")
                if !rig.gps { rig.check("without a GPS fix (indoors) the failsafe is LAND", mode == 9, "mode \(mode)") }
                rig.check("still armed and flying under its own failsafe (no cut)", rig.truth.now.armed)
                await rig.wait(max(0, 6 - Date().timeIntervalSince(cutAt)))
                let during = rig.sent
                rig.check("the app tried no forced disarm while the link was gone", during.forcedDisarms == before.forcedDisarms, during.text)
                rig.setCut(false)
                let again = await rig.until(8) { rig.flight.snapshot.note.isEmpty || !rig.flight.snapshot.note.lowercased().contains("link") }
                rig.note("app after the link came back: \(rig.flight.statusLine)")
                _ = again
                await landed(rig, within: 90, "it lands and the motors stop")
                let after = rig.sent
                rig.check("the app asked only for LAND after the cut", Set(after.modes.dropFirst(before.modes.count)).isSubset(of: [9]), after.text)
                rig.check("the app never cut the motors in the air", after.forcedDisarms == before.forcedDisarms || (rig.truth.now.height ?? 0) < 0.3, after.text)
            }
            await rig.giveBack()
        } else { rig.check("controls taken", false, rig.flight.lastResult ?? "") }
    }

    // 4. The window is no longer in front: it lands.
    if wanted("focus") {
        rig.begin("focus")
        if await rig.take({ $0.hold = true }) {
            if await takeOff(rig) {
                await rig.wait(2)
                rig.flight.windowLostFocus()
                let landing = await rig.until(3) { rig.flight.snapshot.landing || rig.truth.now.mode == 9 }
                rig.check("losing the front starts a landing", landing != nil, landing.map { String(format: "%.2f s later", $0) } ?? "")
                await landed(rig, within: 40, "it lands and the motors stop")
                rig.check("no STOP was needed", rig.sent.forcedDisarms == 0, rig.sent.text)
            }
            await rig.giveBack()
        } else { rig.check("controls taken", false, rig.flight.lastResult ?? "") }
    }

    // 5. The time limit.
    if wanted("maxtime") {
        rig.begin("maxtime")
        if await rig.take({ $0.hold = true; $0.maxTime = 12 }) {
            if await takeOff(rig) {
                let start = Date()
                await landed(rig, within: 50, "it lands by itself after the time limit of 12 s")
                rig.note(String(format: "disarmed %.1f s after the take-off was confirmed", Date().timeIntervalSince(start)))
            }
            await rig.giveBack()
        } else { rig.check("controls taken", false, rig.flight.lastResult ?? "") }
    }

    // 6. Stabilize (no height hold): manual throttle, jump, landing ramp.
    if wanted("stabilize") {
        rig.begin("stabilize")
        // In Stabilize the middle of the stick is the hover throttle: the j key must go above 50 % to lift this model.
        if await rig.take({ $0.hold = false; $0.jump = 58; $0.maxThrottle = 60 }) {
            if await rig.arm() {
                rig.check("armed with the a key", true)
                await rig.wait(1)
                rig.flight.key("j")
                let up = await rig.until(12) { (rig.truth.now.height ?? 0) >= 0.3 }
                rig.check("j lifts it in Stabilize", up != nil, String(format: "height %.2f m, throttle stick %d", rig.truth.now.height ?? 0, rig.flight.snapshot.stickThrottle))
                rig.flight.key("l")
                await landed(rig, within: 40, "l lands and the motors stop")
                rig.check("throttle never above the limit of 60 %", rig.sent.maxThrottle <= 1600, "highest throttle sent \(rig.sent.maxThrottle)")
            } else { rig.check("armed with the a key", false, rig.simTexts.suffix(3).joined(separator: " | ")) }
            await rig.giveBack()
        } else { rig.check("controls taken", false, rig.flight.lastResult ?? "") }
    }

    // 7. Dry run: throttle limited to 15 %.
    if wanted("dry") {
        rig.begin("dry")
        if await rig.take({ $0.dry = true; $0.hold = false }) {
            if await rig.arm() {
                rig.check("armed with the a key", true)
                await rig.press("w", times: 40, every: 0.05)
                await rig.wait(2)
                rig.check("dry run: throttle never above 15 %", rig.sent.maxThrottle <= 1150 && rig.sent.maxThrottle > 1000, "highest throttle sent \(rig.sent.maxThrottle)")
                rig.check("it stays on the ground", (rig.truth.now.height ?? 0) < 0.15, String(format: "height %.2f m", rig.truth.now.height ?? 0))
                rig.flight.key("b")
                let off = await rig.until(3) { !rig.truth.now.armed }
                rig.check("b cuts the motors", off != nil, off.map { String(format: "%.0f ms", $0 * 1000) } ?? "")
            } else { rig.check("armed with the a key", false, rig.simTexts.suffix(3).joined(separator: " | ")) }
            await rig.giveBack()
        } else { rig.check("controls taken", false, rig.flight.lastResult ?? "") }
    }

    // 7b. The link is cut while armed on the ground in a dry run (what the first step on the real aircraft will try):
    //     the controller's own failsafe must stop the motors without any command from the app.
    if wanted("groundcut") {
        rig.begin("groundcut")
        if await rig.take({ $0.dry = true; $0.hold = false }) {
            if await rig.arm() {
                rig.check("armed with the a key", true)
                await rig.press("w", times: 40, every: 0.05)
                await rig.wait(2)
                let before = rig.sent
                rig.setCut(true)
                let off = await rig.until(10) { !rig.truth.now.armed }
                rig.check("link cut on the ground: the controller stops the motors by itself", off != nil,
                          off.map { String(format: "disarmed %.1f s after the cut, mode %d", $0, Int(rig.truth.now.mode)) } ?? "still armed after 10 s")
                await rig.wait(2)
                rig.setCut(false)
                await rig.wait(4)
                let after = rig.sent
                rig.check("it stays disarmed when the link is back", !rig.truth.now.armed)
                rig.check("the app sent no arm command after the cut", after.arms == before.arms, after.text)
                rig.note("app after the link came back: \(rig.flight.statusLine)")
            } else { rig.check("armed with the a key", false, rig.simTexts.suffix(3).joined(separator: " | ")) }
            await rig.giveBack()
        } else { rig.check("controls taken", false, rig.flight.lastResult ?? "") }
    }

    // 8. Another program on the bridge.
    if wanted("intruder") {
        rig.begin("intruder")
        _ = await rig.online()
        if let stranger = Stranger(preferred: FlightPermit.flyKeysPort) {
            stranger.hello(bridgePort: rig.ports.udp)
            await rig.wait(0.5)
            rig.note("a second program is on the bridge from UDP port \(stranger.port): \(rig.fake.udpClientList)")
            let taken = await rig.take({ $0.hold = true })
            rig.check("controls NOT taken with another program on the bridge", !taken && (rig.flight.lastResult ?? "").contains("another ground program is"), rig.flight.lastResult ?? "")
            rig.check("nothing was sent under the fly permission", rig.sent.overrides + rig.sent.arms + rig.sent.heartbeats + rig.sent.modes.count + rig.sent.other == 0, rig.sent.text)
            if taken { await rig.giveBack() }
            stranger.leave()
            rig.fake.clearUDPClients()        // on the aircraft: a power cycle of the bridge
            _ = await rig.online()
            await rig.wait(1)
            if await rig.take({ $0.hold = true }) {
                // The pre-arm checks may need a moment: arm once to see that it works, stop, then bring the stranger.
                let armed = await rig.arm()
                rig.check("alone on the bridge: arming works", armed)
                rig.flight.key("b")
                _ = await rig.until(3) { !rig.truth.now.armed }
                await rig.wait(1)
                let before = rig.sent.arms
                if let second = Stranger(preferred: FlightPermit.flyKeysPort) {
                    second.hello(bridgePort: rig.ports.udp)
                    let seen = await rig.until(6) { !rig.flight.others.isEmpty }
                    rig.check("the app sees the other program within seconds", seen != nil, seen.map { String(format: "%.1f s: %@", $0, rig.flight.others.joined(separator: ", ")) } ?? "")
                    for _ in 0..<3 { rig.flight.key("a"); await rig.wait(1.5) }
                    rig.check("arming is refused while it is there", !rig.truth.now.armed && rig.sent.arms == before,
                              "arm commands sent: \(rig.sent.arms - before); app: \(rig.flight.lines.last?.text ?? "")")
                    second.leave()
                    rig.fake.clearUDPClients()
                    let clear = await rig.until(8) { rig.flight.others.isEmpty }
                    rig.check("alone again after the bridge's list is cleared", clear != nil)
                    let again = await rig.arm(20)
                    rig.check("arming works again", again)
                    rig.flight.key("b")
                    _ = await rig.until(3) { !rig.truth.now.armed }
                }
                await rig.giveBack()
            } else { rig.check("controls taken when alone again", false, rig.flight.lastResult ?? "") }
        }
    }

    // 9. The app is quit while it flies: motors off first.
    if wanted("quit") {
        rig.begin("quit")
        if await rig.take({ $0.hold = true }) {
            if await takeOff(rig) {
                await rig.wait(1)
                let start = Date()
                async let done: Void = rig.flight.shutdown()
                let off = await rig.until(3) { !rig.truth.now.armed }
                await done
                rig.check("quitting the app cuts the motors first", (off ?? 9) < 0.6, off.map { String(format: "disarmed after %.0f ms; app finished after %.1f s", $0 * 1000, Date().timeIntervalSince(start)) } ?? "")
                rig.check("the app let go of the controls", rig.flight.isOff && !rig.flight.permit.isOn)
            }
            await rig.giveBack()
        } else { rig.check("controls taken", false, rig.flight.lastResult ?? "") }
    }

    // 10. The same over TCP (the bridge's other door).
    if wanted("tcp") {
        rig.begin("tcp")
        if await rig.take({ $0.hold = true }, link: .tcp) {
            rig.check("flight link over TCP", rig.flight.linkName.contains("TCP"), rig.flight.linkName)
            if await takeOff(rig) {
                await rig.wait(3)
                rig.flight.key("l")
                await landed(rig, within: 40, "l lands and the motors stop")
            }
            await rig.giveBack()
        } else { rig.check("controls taken", false, rig.flight.lastResult ?? "") }
    }
}

// MARK: Stage A4 (decisions D64, D65): the controller's own safety settings

@MainActor
func safetyScenarios(_ rig: SITLRig, only: Set<String>) async {
    func wanted(_ name: String) -> Bool { only.contains(name) || only.contains("a4") }
    func values(_ p: FlightProfile) -> [String: Double] { Dictionary(uniqueKeysWithValues: ControllerSafety(for: p).settings.map { ($0.name, $0.wanted) }) }
    func modeName(_ m: UInt32) -> String { [0: "Stabilize", 2: "AltHold", 6: "RTL", 9: "LAND"][m] ?? "mode \(m)" }
    func armAndRise(_ rig: SITLRig, key: String, to height: Double, within: Double = 15) async -> Bool {
        guard await rig.arm() else { rig.check("armed with the a key", false, rig.simTexts.suffix(3).joined(separator: " | ")); return false }
        rig.check("armed with the a key", true)
        _ = await rig.until(3) { rig.flight.snapshot.armed }   // the app sees the arming with the next heartbeat
        await rig.wait(0.5)
        rig.flight.key(key)
        let up = await rig.until(within) { (rig.truth.now.height ?? 0) >= height }
        rig.check("rose to \(height) m", up != nil, String(format: "%.2f m", rig.truth.now.height ?? 0))
        return up != nil
    }
    func landedAndStayed(_ rig: SITLRig, _ armsBefore: Int, within: Double = 60) async {
        let down = await rig.until(within) { !rig.truth.now.armed }
        rig.check("it lands and the motors stop", down != nil, down.map { String(format: "disarmed after %.1f s", $0) } ?? "still armed")
        await rig.wait(3)
        rig.check("no new arm command after the link came back (no automatic re-arm)", rig.sent.arms == armsBefore && !rig.truth.now.armed, rig.sent.text)
    }

    _ = await rig.online()
    _ = await rig.until(30) { ControllerSafety.writable.isSubset(of: Set(rig.session.telemetry.parameters.keys)) }
    let original = rig.safetyValues()
    rig.note("safety settings of the simulated controller before A4: " + original.keys.sorted().map { "\($0)=\(Preflight.fmtValue(original[$0]!))" }.joined(separator: " "))

    // A4-1. Indoors: height hold cannot climb past FENCE_ALT_MAX - FENCE_MARGIN, whatever the app asks; a link cut is LAND.
    if wanted("indoor") {
        rig.begin("indoor")
        if await rig.writeSafety(values(.indoor), "indoor settings") {
            // The app's own ceiling set ABOVE the fence, so only the controller can stop the climb.
            if await rig.take({ $0.hold = true; $0.ceilingLimit = 3; $0.ceiling = 2.5; $0.jumpHeight = 0.6 }) {
                if await armAndRise(rig, key: "j", to: 0.4) {
                    await rig.press("w", times: 25, every: 0.1)                 // target 2.5 m
                    var top = 0.0
                    let start = Date()
                    while Date().timeIntervalSince(start) < 14 { top = max(top, rig.truth.now.height ?? 0); await rig.wait(0.2) }
                    rig.note(String(format: "app target %.1f m; highest height in 14 s: %.2f m; mode %@", rig.flight.snapshot.target, top, modeName(rig.truth.now.mode)))
                    rig.check("AltHold stops the climb under the fence (1.7 - 0.5 = 1.2 m)", top < 1.45 && rig.truth.now.mode == 2, String(format: "highest %.2f m", top))
                    let armsBefore = rig.sent.arms
                    rig.setCut(true)
                    let failsafe = await rig.until(6) { rig.truth.now.mode != 2 }
                    let mode = rig.truth.now.mode
                    rig.check("link cut indoors: LAND, never RTL (GPS \(rig.gps ? "on" : "off"))", failsafe != nil && mode == 9,
                              failsafe.map { String(format: "%@ %.1f s after the cut", modeName(mode), $0) } ?? "still \(modeName(mode)) after 6 s")
                    await rig.wait(3)
                    rig.setCut(false)
                    await landedAndStayed(rig, armsBefore)
                }
                await rig.giveBack()
            } else { rig.check("controls taken", false, rig.flight.lastResult ?? "") }
        }
    }

    // K39 / D79: the climb stick held against the 1.2 m app ceiling for 8 s. The app stops the climb by the height it
    // asked for, so the aircraft stays under the ceiling even though the height it reads lags (flight B32 went to 1.54 m).
    // The SITL parameters carry no fence (sitl_run.sh copies no FENCE_), so only the app can stop this climb.
    if wanted("ceiling") {
        rig.begin("ceiling")
        if await rig.take({ $0.hold = true; $0.direct = true; $0.ceiling = 1.2 }) {
            if await armAndRise(rig, key: "j", to: 0.4) {
                _ = await rig.until(15) { !rig.flight.snapshot.takingOff }
                await rig.wait(2)
                var top = 0.0, sawNote = false, stoppedAt: Double?
                let start = Date(), end = Date().addingTimeInterval(8)
                while Date() < end {
                    rig.flight.sticks(roll: 0, pitch: 0, yaw: 0, vertical: 1)
                    top = max(top, rig.truth.now.height ?? 0)
                    let s = rig.flight.snapshot
                    if s.note.hasPrefix("at the ceiling") && !sawNote { sawNote = true; stoppedAt = s.height; rig.note("app: " + s.note + String(format: " (reading %.2f m after %.1f s)", s.height ?? -1, Date().timeIntervalSince(start))) }
                    await rig.wait(0.08)
                }
                let settle = Date().addingTimeInterval(5)
                while Date() < settle { rig.flight.sticks(roll: 0, pitch: 0, yaw: 0, vertical: 0); top = max(top, rig.truth.now.height ?? 0); await rig.wait(0.1) }
                rig.check("climb held 8 s: the height stays under the 1.2 m app ceiling", top <= 1.2, String(format: "highest %.2f m", top))
                rig.check("the app says it stopped at the ceiling", sawNote, stoppedAt.map { String(format: "it read %.2f m then", $0) } ?? "")
                let end2 = Date().addingTimeInterval(15)
                while Date() < end2 && rig.truth.now.armed { rig.flight.sticks(roll: 0, pitch: 0, yaw: 0, vertical: -1); await rig.wait(0.08) }
                let down = await rig.until(30) { !rig.truth.now.armed }
                rig.check("descent near the floor lands (LAND) and disarms", down != nil, String(format: "at %+.2f m", rig.truth.now.height ?? 0))
                rig.check("no STOP was needed", rig.sent.forcedDisarms == 0, rig.sent.text)
            }
        }
    }

    // K43: can the app read the controller's own height estimate without GPS, and how good is it? The rig asks
    // the simulator for its true state (SIM_STATE) and records, with arrival times, the raw-barometer height the app
    // uses today (GLOBAL_POSITION_INT.relative_alt), VFR_HUD.alt (the EKF height when DEV_OPTIONS has value 2), the
    // EKF climb rate and NAV_CONTROLLER_OUTPUT.alt_error. tools/height_sources.py measures rate, delay and error.
    // Phases: on the ground as started, DEV_OPTIONS 2 in the simulated controller, take-off, hover, a step up and
    // one down, the simulated barometer reading 0.6 m too high for 6 s (SIM_BARO_GLITCH), landing.
    if wanted("estimate") {
        rig.begin("estimate")
        rig.askSimulator(108, hz: 50)
        rig.askSimulator(62, hz: 10)
        // SITL's copter.parm sets SIM_BARO_RND 0 (no barometer noise); B32 scattered by 0.12 m. K43_BARO_RND sets it.
        if let rnd = ProcessInfo.processInfo.environment["K43_BARO_RND"].flatMap(Float.init) { rig.setSimulator("SIM_BARO_RND", rnd) }
        await rig.wait(1)
        let ground = rig.truth.now.simAlt ?? 0
        rig.truth.startSeries()
        var marks: [(name: String, t: Double)] = []
        func mark(_ name: String) { marks.append((name, rig.t)); rig.note("phase: \(name)") }
        func hold(_ vertical: Double, _ seconds: Double) async {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end { rig.flight.sticks(roll: 0, pitch: 0, yaw: 0, vertical: vertical); await rig.wait(0.08) }
        }
        let devBefore = rig.session.telemetry.parameters["DEV_OPTIONS"]
        mark("ground DEV_OPTIONS \(devBefore.map { "\(Int($0))" } ?? "?")")
        await rig.wait(5)
        rig.setSimulator("DEV_OPTIONS", 2)
        let dev = await rig.until(5) { rig.session.telemetry.parameters["DEV_OPTIONS"] == 2 }
        rig.check("the read-only link sees DEV_OPTIONS 2 in the simulated controller", dev != nil)
        mark("ground DEV_OPTIONS 2")
        await rig.wait(5)
        if await rig.take({ $0.hold = true; $0.direct = true; $0.ceiling = 2.0 }) {
            mark("take-off")
            if await armAndRise(rig, key: "j", to: 0.4) {
                _ = await rig.until(15) { !rig.flight.snapshot.takingOff }
                mark("hover"); await hold(0, 6)
                mark("climb"); await hold(1, 2)
                mark("hover high"); await hold(0, 5)
                mark("descend"); await hold(-0.6, 1.5)
                mark("hover low"); await hold(0, 5)
                rig.setSimulator("SIM_BARO_GLITCH", 0.6)
                mark("barometer +0.6 m"); await hold(0, 6)
                rig.setSimulator("SIM_BARO_GLITCH", 0)
                mark("barometer right again"); await hold(0, 8)
                mark("landing")
                let end = Date().addingTimeInterval(20)
                while Date() < end && rig.truth.now.armed { rig.flight.sticks(roll: 0, pitch: 0, yaw: 0, vertical: -1); await rig.wait(0.08) }
                let down = await rig.until(30) { !rig.truth.now.armed }
                rig.check("it lands and disarms", down != nil, String(format: "true height %+.2f m", (rig.truth.now.simAlt ?? ground) - ground))
                rig.check("no STOP was needed", rig.sent.forcedDisarms == 0, rig.sent.text)
            }
            await rig.giveBack()
        } else { rig.check("controls taken", false, rig.flight.lastResult ?? "") }
        mark("end")
        let series = rig.truth.stopSeries()
        rig.setSimulator("SIM_BARO_GLITCH", 0)
        rig.setSimulator("SIM_BARO_RND", 0)
        rig.setSimulator("DEV_OPTIONS", devBefore.map { Float($0) } ?? 0)
        let now = Date(), tNow = rig.t
        var csv = "t,message,value,second\n"
        for x in series { csv += String(format: "%.4f,%d,%.4f,%.4f\n", tNow - now.timeIntervalSince(x.time), x.message, x.value, x.second) }
        try? Data(csv.utf8).write(to: rig.out.appendingPathComponent("estimate.csv"))
        try? Data(("t,phase\n" + marks.map { String(format: "%.3f,%@", $0.t, $0.name) }.joined(separator: "\n") + "\n").utf8)
            .write(to: rig.out.appendingPathComponent("estimate_phases.csv"))
        let count = { (id: UInt32) in series.filter { $0.message == id }.count }
        rig.check("the simulator's true state arrived (SIM_STATE)", count(108) > 500, "\(count(108)) SIM_STATE, \(count(33)) GLOBAL_POSITION_INT, \(count(74)) VFR_HUD, \(count(62)) NAV_CONTROLLER_OUTPUT")
    }

    // D86: a fall onto the floor. In the air at about 1 m the simulated motors lose thrust (simulator settings
    // SIM_ENGINE_FAIL / SIM_ENGINE_MUL, nothing of the aircraft's): all four down to 30 % (it sinks upright and lands
    // with the controller pushing), then one motor stopped (it tips over). The app must cut the motors by itself.
    if wanted("fall") {
        for (name, mask, mul) in [("fall-upright", Float(15), Float(0.3)), ("fall-one-motor", Float(1), Float(0))] {
            rig.begin(name)
            rig.askSimulator(108, hz: 50)
            _ = await rig.until(3) { rig.truth.now.simAlt != nil }
            let ground = rig.truth.now.simAlt ?? 0
            if await rig.take({ $0.hold = true; $0.direct = true; $0.ceiling = 2.0 }) {
                if await armAndRise(rig, key: "j", to: 0.4) {
                    _ = await rig.until(15) { !rig.flight.snapshot.takingOff }
                    let up = Date().addingTimeInterval(1.5)
                    while Date() < up { rig.flight.sticks(roll: 0, pitch: 0, yaw: 0, vertical: 1); await rig.wait(0.08) }
                    let still = Date().addingTimeInterval(2.5)
                    while Date() < still { rig.flight.sticks(roll: 0, pitch: 0, yaw: 0, vertical: 0); await rig.wait(0.08) }
                    let h0 = (rig.truth.now.simAlt ?? ground) - ground
                    rig.check("no STOP before the failure", rig.sent.forcedDisarms == 0, String(format: "true height %.2f m", h0))
                    rig.setSimulator("SIM_ENGINE_MUL", mul)
                    rig.setSimulator("SIM_ENGINE_FAIL", mask)
                    let tFail = Date()
                    var tFloor: Date?, tilt = 0.0, seen: [String] = []
                    while Date().timeIntervalSince(tFail) < 8 && rig.truth.now.armed {
                        rig.flight.sticks(roll: 0, pitch: 0, yaw: 0, vertical: 0)
                        let n = rig.flight.snapshot.note
                        if (n.contains("STOP") || n.contains("landing")) && !seen.contains(n) { seen.append(n); rig.note(String(format: "app at %.2f s after the failure: ", Date().timeIntervalSince(tFail)) + n) }
                        let s = rig.truth.now
                        tilt = max(tilt, abs(s.roll), abs(s.pitch))
                        if tFloor == nil, let a = s.simAlt, a - ground < 0.08 { tFloor = Date(); rig.note(String(format: "on the floor %.2f s after the failure", Date().timeIntervalSince(tFail))) }
                        await rig.wait(0.05)
                    }
                    let tOff = Date()
                    _ = await rig.until(1) { let n = rig.flight.snapshot.note; return n.contains("STOP") || n.contains("landing") }
                    let last = rig.flight.snapshot.note
                    if (last.contains("STOP") || last.contains("landing")) && !seen.contains(last) { seen.append(last) }
                    let notes = Set(seen + rig.flight.lines.filter { $0.date >= tFail }.map(\.text).filter { $0.contains("STOP") || $0.contains("landing") })
                    rig.note("app: " + notes.sorted().joined(separator: " | "))
                    rig.check("the motors stopped by themselves after the fall", !rig.truth.now.armed,
                              String(format: "%@; disarmed %.2f s after the failure%@; largest tilt %.0f deg", notes.sorted().joined(separator: " | "),
                                     tOff.timeIntervalSince(tFail), tFloor.map { String(format: ", %.2f s after reaching the floor", tOff.timeIntervalSince($0)) } ?? ", the floor not reached", tilt))
                    if !rig.truth.now.armed { rig.check("not before the floor (no cut in the air)", tFloor == nil || tOff >= tFloor!.addingTimeInterval(-0.3) || tilt > 30,
                                                        tFloor.map { String(format: "%.2f s from the floor", tOff.timeIntervalSince($0)) } ?? "") }
                    if rig.truth.now.armed { rig.flight.stopNow(); _ = await rig.until(5) { !rig.truth.now.armed } }
                }
                rig.setSimulator("SIM_ENGINE_FAIL", 0)
                rig.setSimulator("SIM_ENGINE_MUL", 0)
                await rig.giveBack()
            } else { rig.check("controls taken", false, rig.flight.lastResult ?? "") }
        }
    }

    // K44: the motion smoothing options measured, nothing of them built into the app. From a hover, a full right (then
    // left) lean held 1 s with the indoor lean (S1: 4 degrees over 0.7 s), then released in one of these ways, driven by
    // the rig: S1 as now; S3 the stick brought back over 0.4 s; S2 an opposite lean for 1.0 s or 0.6 s (counter-lean,
    // open loop); S4 the simulated controller's ATC_INPUT_TC raised from 0.1 (the aircraft's) to 0.2. The simulator's
    // true velocity gives the speed and the distance (metres only). A generic simulated quad, not the Q450: the numbers
    // compare the options, they do not predict the aircraft.
    if wanted("smooth") {
        // Each option in its own flight, so that each lean starts from rest (the simulated quad keeps a speed for long:
        // nothing but air drag slows it, as indoors without a position sensor).
        let variants: [(name: String, release: (Double) -> Double, tc: Float)] = [
            ("S1 release", { _ in 0 }, 0.1),
            ("S3 return 0.4 s", { dt in max(0, 1 - dt / 0.4) }, 0.1),
            ("S2 counter 1.0 s", { dt in dt < 1.0 ? -1 : 0 }, 0.1),
            ("S2 counter 0.6 s", { dt in dt < 0.6 ? -1 : 0 }, 0.1),
            ("S4 ATC_INPUT_TC 0.2", { _ in 0 }, 0.2),
        ]
        // With the sticks centred the simulated quad drifts (0.07-0.14 m/s in the first run: nothing holds its
        // position, as indoors). The drift is measured over the last second before each lean and taken away, and each
        // option is flown to the right and to the left.
        var csv = "variant,t,vn,ve,along_m,along_rel_m,v_along_rel_ms,roll_deg,stick_roll\n"
        for v in variants { for side in [1.0, -1.0] {
            let name = "\(v.name) \(side > 0 ? "right" : "left")"
            rig.begin("smooth \(name)")
            rig.askSimulator(108, hz: 50)
            rig.setSimulator("ATC_INPUT_TC", v.tc)
            guard await rig.take({ $0.hold = true; $0.direct = true; $0.ceiling = 2.0; $0.maxTime = 300
                                   $0.tilt = FlightProfile.indoorLean; $0.leanRise = FlightProfile.indoorLeanRise }) else {
                rig.check("controls taken", false, rig.flight.lastResult ?? ""); continue
            }
            if await armAndRise(rig, key: "j", to: 0.4) {
                _ = await rig.until(15) { !rig.flight.snapshot.takingOff }
                var drift: [(Double, Double)] = []
                let calm = Date().addingTimeInterval(4)
                while Date() < calm {
                    rig.flight.sticks(roll: 0, pitch: 0, yaw: 0, vertical: 0)
                    if calm.timeIntervalSinceNow < 1 { drift.append((rig.truth.now.simVN, rig.truth.now.simVE)) }
                    await rig.wait(0.05)
                }
                let s0 = rig.truth.now
                guard let la0 = s0.simLat, let lo0 = s0.simLon, !drift.isEmpty else { rig.check("\(name): true position", false); continue }
                let yaw0 = s0.yaw * .pi / 180
                let ax = (n: -sin(yaw0) * side, e: cos(yaw0) * side)          // the lean direction in north/east
                let vn0 = drift.map(\.0).reduce(0, +) / Double(drift.count), ve0 = drift.map(\.1).reduce(0, +) / Double(drift.count)
                let drift0 = vn0 * ax.n + ve0 * ax.e
                func along() -> Double {
                    let s = rig.truth.now
                    guard let la = s.simLat, let lo = s.simLon else { return .nan }
                    let n = Double(la - la0) * 1e-7 * 111_320, e = Double(lo - lo0) * 1e-7 * 111_320 * cos(Double(la0) * 1e-7 * .pi / 180)
                    return n * ax.n + e * ax.e
                }
                let t0 = Date()
                var peak = 0.0, peakRoll = 0.0, far = -Double.infinity, tStop: Double?, atRelease = 0.0, vAtRelease = 0.0
                var rel = 0.0, vRel = 0.0
                func sample(_ st: Double, released: Double?) {
                    let s = rig.truth.now, t = Date().timeIntervalSince(t0)
                    let a = along()
                    rel = a - drift0 * t
                    vRel = s.simVN * ax.n + s.simVE * ax.e - drift0
                    peak = max(peak, vRel); peakRoll = max(peakRoll, abs(s.roll)); far = max(far, rel)
                    if let r = released, t > r + 0.3, tStop == nil, abs(vRel) < 0.1 { tStop = t - r }
                    csv += String(format: "%@,%.2f,%.3f,%.3f,%.3f,%.3f,%.3f,%.1f,%.2f\n", name, t, s.simVN, s.simVE, a, rel, vRel, s.roll, st * side)
                }
                while Date().timeIntervalSince(t0) < 1.0 { rig.flight.sticks(roll: side, pitch: 0, yaw: 0, vertical: 0); sample(1, released: nil); await rig.wait(0.04) }
                let tRelease = Date().timeIntervalSince(t0)
                atRelease = rel; vAtRelease = vRel
                while Date().timeIntervalSince(t0) < tRelease + 7 {
                    let st = side * v.release(Date().timeIntervalSince(t0) - tRelease)
                    rig.flight.sticks(roll: st, pitch: 0, yaw: 0, vertical: 0)
                    sample(st, released: tRelease)
                    await rig.wait(0.04)
                }
                let stop = tStop.map { String(format: "%.1f s", $0) } ?? "not within 7 s"
                rig.note(String(format: "%@: drift before %.2f m/s (%.2f along the lean); after the drift is taken away: %.2f m/s and %.2f m at the release, peak %.2f m/s, peak roll %.1f deg, farthest %.2f m, %.2f m and %.2f m/s after 7 s, under 0.1 m/s %@ after the release",
                                name, hypot(vn0, ve0), drift0, vAtRelease, atRelease, peak, peakRoll, far, rel, vRel, stop))
                rig.check("\(name): measured", peak > 0.1 && hypot(vn0, ve0) < 0.3,
                          String(format: "drift %.2f m/s; peak %.2f m/s; farthest %.2f m; at 7 s %.2f m, %.2f m/s; under 0.1 m/s %@", hypot(vn0, ve0), peak, far, rel, vRel, stop))
                let down = Date().addingTimeInterval(20)
                while Date() < down && rig.truth.now.armed { rig.flight.sticks(roll: 0, pitch: 0, yaw: 0, vertical: -1); await rig.wait(0.08) }
                _ = await rig.until(30) { !rig.truth.now.armed }
            }
            rig.setSimulator("ATC_INPUT_TC", 0.1)
            await rig.giveBack()
        } }
        try? Data(csv.utf8).write(to: rig.out.appendingPathComponent("smooth.csv"))
    }

    // A4-2. Stabilize: the fence is only a backup. How far over it does the aircraft get before LAND takes over?
    // Two throttles: the crash of D60 (hover + 23 points) and a gentle climb (hover + 6). The simulated quad hovers
    // at about 50 % (46 % does not lift it).
    if wanted("fence") {
        for jump in [63.0, 55.0] {
            rig.begin(String(format: "fence-%.0f", jump))
            guard await rig.writeSafety(values(.indoor), "indoor settings") else { break }
            if await rig.take({ $0.hold = false; $0.jump = jump; $0.maxThrottle = 70 }) {
                if await armAndRise(rig, key: "j", to: 0.3, within: 15) {
                    let armsBefore = rig.sent.arms
                    var top = 0.0, breachAt: Date?, breachHeight = 0.0
                    let start = Date()
                    while Date().timeIntervalSince(start) < 25 {
                        let h = rig.truth.now.height ?? 0
                        top = max(top, h)
                        if breachAt == nil, rig.truth.now.mode == 9 { breachAt = Date(); breachHeight = h; rig.note(String(format: "LAND at %.2f m", h)) }
                        if breachAt != nil, !rig.truth.now.armed { break }
                        await rig.wait(0.1)
                    }
                    rig.check("the fence switches Stabilize to LAND", breachAt != nil, String(format: "at %.2f m", breachHeight))
                    rig.check("overshoot over the 1.7 m fence measured", true, String(format: "j = %.0f %%: highest %.2f m = %.2f m over the fence", jump, top, top - 1.7))
                    await landedAndStayed(rig, armsBefore)
                }
                await rig.giveBack()
            } else { rig.check("controls taken", false, rig.flight.lastResult ?? "") }
        }
    }

    // A4-3. Outdoors with RTL chosen and a GPS fix: a link cut is RTL; with the link back the app asks for LAND.
    if wanted("outdoor") {
        rig.begin("outdoor")
        var p = FlightProfile.outdoor
        p.maxAltitude = 10
        p.linkLoss = .returnToLaunch
        p.returnHeight = 5
        if !rig.gps {
            rig.check("outdoor RTL needs the GPS run (--gps on)", true, "skipped without GPS")
        } else if await rig.writeSafety(values(p), "outdoor RTL settings") {
            if await rig.take({ $0.hold = true; $0.ceilingLimit = 118; $0.ceiling = 3; $0.jumpHeight = 1.0 }) {
                if await armAndRise(rig, key: "j", to: 0.8) {
                    await rig.wait(3)
                    let armsBefore = rig.sent.arms
                    rig.setCut(true)
                    let failsafe = await rig.until(6) { rig.truth.now.mode != 2 }
                    let mode = rig.truth.now.mode
                    rig.check("link cut outdoors with a fix: RTL", failsafe != nil && mode == 6,
                              failsafe.map { String(format: "%@ %.1f s after the cut", modeName(mode), $0) } ?? "still \(modeName(mode))")
                    var top = 0.0
                    let start = Date()
                    while Date().timeIntervalSince(start) < 8 { top = max(top, rig.truth.now.height ?? 0); await rig.wait(0.2) }
                    rig.check("RTL climbs toward the return height, under the fence", top > 1.5 && top < 10, String(format: "highest %.1f m (return height 5 m, fence 10 m)", top))
                    rig.setCut(false)
                    await landedAndStayed(rig, armsBefore, within: 90)
                }
                await rig.giveBack()
            } else { rig.check("controls taken", false, rig.flight.lastResult ?? "") }
        }
    }

    // Put back what the simulated controller held before.
    if !original.isEmpty, only.contains("a4") || only.contains("indoor") || only.contains("fence") || only.contains("outdoor") {
        rig.begin("restore")
        _ = await rig.writeSafety(original, "settings of before A4")
    }
}

// MARK: Commands

/// aerodeck sitl --upstream 5760 --out DIR [--only flight,stop,...] [--gps on|off]
func runSITL(upstream: UInt16, out: URL, only: Set<String>, gps: Bool, ports wanted: (mav: UInt16, http: UInt16, udp: UInt16)) {
    Task { @MainActor in
        var options = FakeAircraft.Options()
        options.upstreamPort = upstream
        options.mavlinkPort = wanted.mav
        options.httpPort = wanted.http
        options.udpPort = wanted.udp
        let fake = FakeAircraft(options: options)
        guard let ports = try? await fake.start() else { fail("the stand-in bridge could not listen on its ports") }
        let rig = SITLRig(fake: fake, ports: ports, out: out, gps: gps)
        rig.record()
        rig.note("stand-in bridge on 127.0.0.1: MAVLink TCP \(ports.mavlink), UDP \(ports.udp), pages http \(ports.http); controller program at TCP \(upstream); GPS in the simulator: \(gps ? "on" : "off (as indoors)")")
        guard await rig.until(30, { fake.isUpstreamConnected }) != nil else { fail("no flight controller program on 127.0.0.1:\(upstream): start SITL first (tools/sitl_run.sh)") }
        rig.session.start()
        let found = await rig.online(60)
        rig.check("the read-only link finds the simulated aircraft through the stand-in bridge", found)
        guard found else { exit(1) }
        await flyScenarios(rig, only: only.subtracting(["a4", "indoor", "fence", "outdoor", "ceiling", "estimate", "fall", "smooth"]).isEmpty && !only.isEmpty ? ["none"] : only)
        if !only.intersection(["a4", "indoor", "fence", "outdoor", "ceiling", "estimate", "fall", "smooth"]).isEmpty { await safetyScenarios(rig, only: only) }

        rig.begin("end")
        rig.session.stop()
        await rig.wait(1.5)
        let audit = (rig.log.fileURL.flatMap { try? OutboundLog.audit(fileAt: $0) }) ?? OutboundLog.audit(rig.log.entries)
        rig.check("every byte the app's code sent passes the outbound check", audit.isClean, audit.violations.first ?? "")
        rig.note("all bytes sent: \(audit.summary)")
        var verdict = ""
        for c in rig.checks { verdict += "\(c.ok ? "PASS" : "FAIL")\t\(c.scenario)\t\(c.name)\t\(c.detail)\n" }
        let failed = rig.checks.filter { !$0.ok }.count
        verdict += "\(rig.checks.count - failed) of \(rig.checks.count) checks passed\n"
        try? Data(verdict.utf8).write(to: out.appendingPathComponent("verdict.txt"))
        rig.note("\(rig.checks.count - failed) of \(rig.checks.count) checks passed; evidence in \(out.path)")
        fake.stop()
        exit(failed == 0 ? 0 : 1)
    }
    RunLoop.main.run()
}

/// aerodeck relay --upstream 5760 [--mav-port N --http-port N --udp-port N]
/// The stand-in bridge alone, for the app's window (demo arguments). SIGUSR1 takes the link away or brings it back.
func runRelay(upstream: UInt16, ports wanted: (mav: UInt16, http: UInt16, udp: UInt16)) {
    var options = FakeAircraft.Options()
    options.upstreamPort = upstream
    options.mavlinkPort = wanted.mav
    options.httpPort = wanted.http
    options.udpPort = wanted.udp
    let fake = FakeAircraft(options: options)
    let truth = Truth()
    fake.onUpstreamFrame { truth.feed($0) }
    signal(SIGUSR1, SIG_IGN)
    nonisolated(unsafe) var cut = false
    let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
    source.setEventHandler {
        cut.toggle()
        fake.setCut(cut)
        print(cut ? "LINK CUT" : "link restored")
        fflush(stdout)
    }
    source.resume()
    Task {
        guard let ports = try? await fake.start() else { fail("the stand-in bridge could not listen on its ports") }
        print("stand-in bridge on 127.0.0.1: MAVLink TCP \(ports.mavlink), UDP \(ports.udp), pages http \(ports.http); controller program at TCP \(upstream). kill -USR1 \(getpid()) cuts or restores the link.")
        fflush(stdout)
        while true {
            try? await Task.sleep(for: .seconds(1))
            let s = truth.now
            print(String(format: "sim %@ mode %d height %@ m  rc %@  clients UDP %@ TCP %d", s.armed ? "ARMED" : "disarmed", Int(s.mode),
                         s.height.map { String(format: "%+.2f", $0) } ?? "-", "\(s.sticks)", "\(fake.udpClientList)", fake.clientCount))
            fflush(stdout)
        }
    }
    RunLoop.main.run()
}
