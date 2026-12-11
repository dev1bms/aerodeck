import Foundation

// THE AIRCRAFT AS THE FLIGHT LOOP SEES IT: the `Drone` class of `ground/fly_keys.py`, moved here method by method.
//
// Same decoding, same timing numbers, same repeat rules (decisions D50, D51), same STOP. Two things differ:
//   - every frame goes through `OutboundGate.approve(flight:sequence:permit:)`: without the fly permission nothing
//     is sent, and an arm command also needs the bridge's word that no other program is connected;
//   - a frame written while the connection is still being set up is thrown away after a quarter of a second
//     instead of being delivered late (Python leaves it in the pipe to `nc`): an old command never arrives late.

/// The bytes side of a flight link: what `mav_params.Link` does with `nc`.
public protocol FlightTransport: AnyObject, Sendable {
    /// Throws `FlightLinkError.broken` when the connection is closed.
    func send(_ approved: ApprovedBytes) throws
    /// Everything received since the last call.
    func drain() -> [UInt8]
    func close()
    /// "address:port" this device sends from when the link is UDP and up: how the bridge lists it.
    var localEndpoint: String? { get }
}

/// A `ByteChannel` (UDP or TCP) as a flight transport.
public final class ChannelTransport: FlightTransport, @unchecked Sendable {
    /// A frame older than this is not sent when the connection comes up.
    static let waitLimit = 0.25

    private let channel: any ByteChannel
    private let endpoint: @Sendable () -> String?
    private let lock = NSLock()
    private var inbox: [UInt8] = []
    private var ready = false
    private var closed = false
    private var waiting: [(bytes: ApprovedBytes, at: DispatchTime)] = []
    private var reader: Task<Void, Never>?

    public init(channel: any ByteChannel, localEndpoint: @escaping @Sendable () -> String? = { nil }) {
        self.channel = channel
        endpoint = localEndpoint
        reader = Task.detached(priority: .userInitiated) { [weak self, channel] in
            for await event in channel.events() {
                guard let self else { return }
                self.take(event)
            }
            self?.lock.withLock { self?.closed = true }
        }
    }

    public convenience init(udp channel: UDPChannel) {
        self.init(channel: channel, localEndpoint: { [weak channel] in channel?.localEndpoint().map { "\($0.address):\($0.port)" } })
    }

    private func take(_ event: TCPChannel.Event) {
        lock.withLock {
            switch event {
            case .ready:
                ready = true
                let limit = DispatchTime.now()
                for entry in waiting where Double(limit.uptimeNanoseconds - entry.at.uptimeNanoseconds) / 1e9 <= Self.waitLimit {
                    channel.send(entry.bytes)
                }
                waiting = []
            case .data(let data):
                if inbox.count < 1_000_000 { inbox.append(contentsOf: data) }
            case .closed:
                closed = true
            case .waiting:
                break
            }
        }
    }

    public func send(_ approved: ApprovedBytes) throws {
        try lock.withLock {
            if closed { throw FlightLinkError.broken }
            if ready {
                channel.send(approved)
            } else {
                waiting.append((approved, .now()))
                if waiting.count > 32 { waiting.removeFirst(waiting.count - 32) }
            }
        }
    }

    public func drain() -> [UInt8] {
        lock.withLock {
            defer { inbox = [] }
            return inbox
        }
    }

    public func close() {
        lock.withLock { closed = true }
        channel.close()
        reader?.cancel()
    }

    public var localEndpoint: String? { endpoint() }
}

@FlightActor
public final class FlightDrone: FlightVehicle {
    public enum LinkChoice: String, Sendable { case auto, udp, tcp }

    /// `mp.EXTRA` as fly_keys.py leaves it: the messages `Link.recv` checks and hands on. Any other message is
    /// skipped unread, so it does not count as "heard" either.
    static let extra: [UInt32: UInt8] = [0: 50, 20: 214, 21: 159, 22: 220, 23: 168, 1: 124, 30: 39, 33: 104, 65: 118, 70: 124, 74: 20, 76: 152, 77: 143, 241: 90, 253: 83]
    /// Read only when the flight asks for them (direct control, B29): heading, motors, estimator, barometer.
    static let directExtra: [UInt32: UInt8] = [29: 115, 36: 222, 193: 71]

    struct Frame {
        var s: UInt8, c: UInt8, m: UInt32, p: [UInt8]
    }

    private final class Link {
        let name: String
        let transport: any FlightTransport
        var seq: UInt8 = 0
        var buf: [UInt8] = []

        init(name: String, transport: any FlightTransport) {
            self.name = name
            self.transport = transport
        }
    }

    private let makeTransport: @Sendable (_ udp: Bool) -> any FlightTransport
    private let permit: FlightPermit
    private let now: @Sendable () -> Double
    private let sleep: @Sendable (Double) async -> Void

    public private(set) var udp: Bool
    private var fallback: Bool
    private var l: Link
    /// The flight controller's system and component, from its heartbeat.
    public private(set) var fc: (UInt8, UInt8)?
    public private(set) var armed = false
    public private(set) var mode: UInt32?
    public private(set) var roll = 0.0
    public private(set) var pitch = 0.0
    public private(set) var volt: Double?
    /// The four sticks as the controller reads them (message 65): shows that the overrides arrive.
    public private(set) var rc: [UInt16]?
    public private(set) var health: UInt32?
    public private(set) var sensorBits: SensorBits?
    public private(set) var yaw: Double?
    public private(set) var motors: [Int]?
    public private(set) var ekfFlags: UInt16?
    public private(set) var pressure: Double?
    public private(set) var pressureTime = 0.0
    public private(set) var hudAlt: Double?
    public private(set) var hudAltTime = 0.0
    /// Rates asked for on top of `TelemetryRates.shared` (direct control only); empty = exactly fly_keys.py.
    private let extraRates: [TelemetryRates.Rate]
    public private(set) var heartbeatTime = 0.0
    public var texts: [String] = []
    public private(set) var acks: [(command: UInt16, result: UInt8)] = []
    /// UDP: commands sent and not yet answered, oldest first: the message, when it was sent, how many times.
    private var pending: [(message: FlightMessage, t: Double, n: Int)] = []
    public private(set) var receiveTime = 0.0
    private var tRec = 0.0
    public private(set) var reconnects = 0
    private var tGcs = 0.0
    public private(set) var alt: Double?
    public private(set) var climb = 0.0
    public private(set) var vib: Double?
    public private(set) var clip = 0
    public private(set) var altTime = 0.0
    public private(set) var out: Int?
    /// Frames the gate refused (the permit was off, or an arm with another program on the bridge).
    public private(set) var refusedByGate = 0
    public private(set) var lastRefusal: OutboundRejection?
    /// Lines for the pilot that are not the controller's (`print` in `Drone.connect`).
    public var onNote: (@FlightActor (String) -> Void)?

    /// `now`: seconds on a clock that never jumps. `sleep`: waits that long.
    public init(link: LinkChoice = .auto, permit: FlightPermit, makeTransport: @escaping @Sendable (_ udp: Bool) -> any FlightTransport,
                now: @escaping @Sendable () -> Double, sleep: @escaping @Sendable (Double) async -> Void,
                extraRates: [TelemetryRates.Rate] = []) {
        self.permit = permit
        self.extraRates = extraRates
        self.makeTransport = makeTransport
        self.now = now
        self.sleep = sleep
        udp = link != .tcp
        fallback = link == .auto
        l = Link(name: link != .tcp ? "UDP 14550" : "TCP 5760", transport: makeTransport(link != .tcp))
    }

    public var linkName: String { l.name }
    public var sticksRead: [Int]? { rc.map { $0.map(Int.init) } }

    /// Tests only: takes the controller's address as known without waiting for its heartbeat.
    func assumeController(system: UInt8, component: UInt8) {
        fc = (system, component); receiveTime = now(); heartbeatTime = now()
    }
    /// "address:port" the bridge lists this link under (UDP only).
    public var localEndpoint: String? { udp ? l.transport.localEndpoint : nil }

    private var notedEndpoint: String?
    private var notedTCP = false

    private func newLink() -> Link {
        Link(name: udp ? "UDP 14550" : "TCP 5760", transport: makeTransport(udp))
    }

    // MARK: Sending: only through the gate

    private func send(_ message: FlightMessage) throws {
        let approved: ApprovedBytes
        do {
            approved = try OutboundGate.approve(flight: message, sequence: l.seq, permit: permit)
        } catch {
            refusedByGate += 1; lastRefusal = error
            return
        }
        l.seq &+= 1
        try l.transport.send(approved)
    }

    /// `Link.recv(0)`: cuts what has arrived into frames, by the rules of `mav_params.Link.recv`.
    private func recv() -> [Frame] {
        l.buf.append(contentsOf: l.transport.drain())
        var out: [Frame] = []; let b = l.buf; var i = 0
        while i + 12 <= b.count {
            if b[i] != 0xFD { i += 1; continue }
            let n = Int(b[i + 1])
            if i + 12 + n > b.count { break }
            let msgid = UInt32(b[i + 7]) | UInt32(b[i + 8]) << 8 | UInt32(b[i + 9]) << 16
            let crc = UInt16(b[i + 10 + n]) | UInt16(b[i + 11 + n]) << 8
            if let extra = Self.extra[msgid] ?? (extraRates.isEmpty ? nil : Self.directExtra[msgid]) {
                if X25.checksum(b[(i + 1)..<(i + 10 + n)] + [extra]) == crc {
                    out.append(Frame(s: b[i + 5], c: b[i + 6], m: msgid, p: Array(b[(i + 10)..<(i + 10 + n)]))); i += 12 + n
                } else {
                    i += 1
                }
            } else {
                i += 12 + n
            }
        }
        l.buf = Array(b[i...])
        return out
    }

    // MARK: The methods of `Drone`

    /// Over UDP the bridge only sends to a program that sends: a ground-station heartbeat at least once a second
    /// (the same one `override` sends). A send that fails is left to `revive`: no data for 2 s = new attempt.
    private func keepalive() {
        if udp && now() - tGcs > 1 {
            try? send(.heartbeat)
            tGcs = now()
        }
    }

    public func poll() {
        // The bridge lists this link among its clients: the permit must know it as the app's own.
        let endpoint = localEndpoint
        if endpoint != notedEndpoint || udp == notedTCP {
            notedEndpoint = endpoint; notedTCP = !udp
            permit.noteOwnLink(udpEndpoint: endpoint, tcp: !udp)
        }
        keepalive()
        for frame in recv() { apply(frame) }
        resend()
    }

    private func apply(_ frame: Frame) {
        let (s, c, m, p) = (frame.s, frame.c, frame.m, frame.p)
        receiveTime = now()
        if m == 0 && c == 1 {
            let q = PayloadReader(p, fullLength: 9); fc = (s, c); heartbeatTime = now()
            mode = q.u32(0); armed = q.u8(6) & 128 != 0
        } else if m == 30 {
            let q = PayloadReader(p, fullLength: 28); roll = Self.degrees(q.f32(4)); pitch = Self.degrees(q.f32(8))
            if !extraRates.isEmpty { yaw = Self.degrees(q.f32(12)) }
        } else if m == 1 {
            let q = PayloadReader(p, fullLength: 31); health = q.u32(8); volt = Double(q.u16(14)) / 1000
            if !extraRates.isEmpty { sensorBits = SensorBits(present: q.u32(0), enabled: q.u32(4), healthy: q.u32(8)) }
        } else if m == 36 && c == 1 {
            let q = PayloadReader(p, fullLength: 21); motors = q.u16s(4, count: 4).map(Int.init)
        } else if m == 193 && c == 1 {
            let q = PayloadReader(p, fullLength: 26); ekfFlags = q.u16(20)
        } else if m == 29 && c == 1 {
            let q = PayloadReader(p, fullLength: 14); let hpa = Double(q.f32(4))
            if hpa.isFinite && hpa > 300 && hpa < 1200 { pressure = hpa; pressureTime = now() }
        } else if m == 65 {
            let q = PayloadReader(p, fullLength: 42); rc = q.u16s(4, count: 4)
        } else if m == 33 && c == 1 {      // height above the start point; VFR_HUD alt stays at 0.00 on this aircraft (no GPS fix)
            let q = PayloadReader(p, fullLength: 28); alt = Double(q.i32(16)) / 1000.0; altTime = now()
        } else if m == 74 && c == 1 {      // climb rate (the vz of message 33 reads 0 here); alt for K43 only
            let q = PayloadReader(p, fullLength: 20); climb = Double(q.f32(12)); out = Int(q.u16(18))
            let a = Double(q.f32(8)); if a.isFinite { hudAlt = a; hudAltTime = now() }      // K43 (D87): see FlightVehicle.hudAlt
        } else if m == 241 && c == 1 {
            let q = PayloadReader(p, fullLength: 32)
            vib = Self.pyMax([Double(q.f32(8)), Double(q.f32(12)), Double(q.f32(16))]); clip = Int(q.u32(20)) + Int(q.u32(24)) + Int(q.u32(28))
        } else if m == 253 {
            let text = p.dropFirst().prefix { $0 != 0 }
            texts.append(String(text.map { $0 < 128 ? Character(Unicode.Scalar($0)) : "\u{FFFD}" }))
        } else if m == 77 {
            let q = PayloadReader(p, fullLength: p.count + 3); acks.append((q.u16(0), q.u8(2)))
            let command = q.u16(0)
            pending.removeAll { $0.message.repeatedCommand == command }
        }
    }

    /// `math.degrees` of a 32-bit float.
    private static func degrees(_ radians: Float) -> Double { Double(radians) * (180.0 / Double.pi) }

    /// Python's `max` of a list: the first one stays unless a later one is greater (a NaN never is).
    private static func pyMax(_ values: [Double]) -> Double {
        var best = values[0]
        for value in values.dropFirst() where value > best { best = value }
        return best
    }

    /// Reads one of the controller's parameters: four tries of 1.5 s. Other messages that arrive meanwhile are
    /// still taken in (fly_keys.py drops them).
    public func param(_ name: String) async -> Double? {
        guard let fc else { return nil }
        for _ in 0..<4 {
            try? send(.paramRequestRead(name: name, targetSystem: fc.0, targetComponent: fc.1)); let t = now()
            while now() - t < 1.5 {
                await sleep(0.1)
                var found: Double?
                for frame in recv() {
                    if frame.m == 22, found == nil {
                        let q = PayloadReader(frame.p, fullLength: 25)
                        var field = q.u8s(8, count: 16)
                        while field.last == 0 { field.removeLast() }
                        if String(decoding: field, as: UTF8.self) == name { found = Double(q.f32(0)); continue }
                    }
                    apply(frame)
                }
                if let found { return found }
            }
        }
        return nil
    }

    public func setMode(_ mode: UInt32) {
        guard let fc else { return }
        cmd(.setMode(mode, targetSystem: fc.0, targetComponent: fc.1))
    }

    public func arm() {
        guard let fc else { return }
        cmd(.arm(targetSystem: fc.0, targetComponent: fc.1))
    }

    public func disarm() {
        guard let fc else { return }
        cmd(.disarm(forced: false, targetSystem: fc.0, targetComponent: fc.1))
    }

    public func armRefusal() -> String? {
        guard permit.isOn else { return "the fly permission is off" }
        do { try permit.checkMayArm(); return nil } catch { return error.explanation }
    }

    /// `Drone.cmd`. Mode change and arm / disarm are sent again over UDP until the controller answers.
    private func cmd(_ message: FlightMessage) {
        sendCmd(message)
        if udp, let command = message.repeatedCommand {
            pending.removeAll { $0.message.repeatedCommand == command }      // the newest command of a kind wins: an arm
            pending.append((message, now(), 1))                              // still waiting must never be sent again after a stop
        }
    }

    private func sendCmd(_ message: FlightMessage) {
        do { try send(message) } catch { _ = revive(force: true) }       // a dead connection must not end the program in the middle of a landing
    }

    /// A lost UDP datagram loses the command in it. No COMMAND_ACK within 0.5 s = send it again, at most twice more;
    /// an answer of any kind (also a refusal) ends it, so a refused arming is never retried.
    private func resend() {
        let now = now()
        for entry in pending {
            guard let index = pending.firstIndex(where: { $0.message == entry.message }) else { continue }
            if now - entry.t < 0.5 { continue }
            if entry.n >= 3 { pending.remove(at: index); continue }
            pending[index] = (entry.message, now, entry.n + 1); sendCmd(entry.message)
        }
    }

    public func override(roll: Int, pitch: Int, throttle: Int, yaw: Int) throws {
        guard let fc else { return }
        try send(.override(roll: UInt16(clamping: roll), pitch: UInt16(clamping: pitch), throttle: UInt16(clamping: throttle), yaw: UInt16(clamping: yaw),
                           targetSystem: fc.0, targetComponent: fc.1))
        if now() - tGcs > 1 {
            try send(.heartbeat); tGcs = now()
        }
    }

    public func release() async {
        guard let fc else { return }
        for _ in 0..<3 {
            do { try send(.release(targetSystem: fc.0, targetComponent: fc.1)) } catch { return }
            await sleep(0.05)
        }
    }

    /// Waits up to 10 s for the controller's heartbeat (UDP first, TCP after 3 s of nothing when the link is "auto"),
    /// then asks for the six telemetry rates. False: no heartbeat.
    public func connect() async -> Bool {
        let t = now()
        while now() - t < 10 && fc == nil {
            poll(); await sleep(0.05)
            if udp && fallback && fc == nil && now() - t > 3 {
                onNote?("nothing over UDP in 3 s: using TCP 5760")
                closeLink(); udp = false; l = newLink()
            }
        }
        guard let fc else { return false }
        onNote?("link: \(l.name)")
        for rate in TelemetryRates.shared + extraRates {
            for _ in 0..<(udp ? 3 : 1) {      // over UDP each request waits for its own answer (up to 3 tries)
                let n = acks.count
                cmd(.setMessageInterval(messageID: rate.messageID, intervalMicroseconds: rate.intervalMicroseconds, targetSystem: fc.0, targetComponent: fc.1))
                let t = now()
                while udp && now() - t < 0.4 && !acks[n...].contains(where: { $0.command == 511 }) {
                    poll(); await sleep(0.02)
                }
                if acks[n...].contains(where: { $0.command == 511 }) { break }
            }
        }
        return true
    }

    private func closeLink() {
        l.transport.close()
    }

    /// The end of the program: the connection is closed, nothing more is sent.
    public func close() {
        closeLink()
    }

    public func reconnect() {
        closeLink(); l = newLink(); reconnects += 1
    }

    /// New connection when the old one is silent for 2 s (at most every 3 s) or broken (force: at most every second).
    /// 2026-12-10: a silent connection never came back by itself, for up to 120 s, so no command could arrive.
    public func revive(force: Bool) -> Bool { revive(force: force, every: nil) }

    private func revive(force: Bool, every: Double?) -> Bool {
        let now = now()
        if (force || now - max(receiveTime, heartbeatTime) > 2) && now - tRec > (every ?? (force ? 1.0 : 3.0)) {
            tRec = now; reconnect(); return true
        }
        return false
    }

    /// Motors off now: zero throttle + forced disarm, repeated until the controller reports disarmed.
    public func stop() async {
        let t = now()
        while now() - t < 3 {
            _ = revive(force: false, every: 1.0)
            do {
                try override(roll: 1500, pitch: 1500, throttle: 1000, yaw: 1500)
                if let fc { cmd(.disarm(forced: true, targetSystem: fc.0, targetComponent: fc.1)) }
            } catch {
                _ = revive(force: true)
            }
            await sleep(0.05); poll()
            if !armed && now() - t > 0.3 { break }
        }
    }
}

extension FlightMessage {
    /// 176 (mode change) or 400 (arm / disarm): the commands `Drone.SURE` repeats over UDP until they are answered.
    var repeatedCommand: UInt16? {
        switch self {
        case .setMode: OutboundGate.commandSetMode
        case .arm, .disarm: OutboundGate.commandArmDisarm
        default: nil
        }
    }
}
