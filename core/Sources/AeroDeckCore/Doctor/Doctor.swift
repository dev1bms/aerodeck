import Foundation

/// AeroDeck Doctor (phase E2 of docs/ROADMAP.md): one read-only report that answers "is this aircraft and this link
/// ready?". It judges with the rules the app itself uses before a flight (`Preflight`, `RestCheck`, `ControllerSafety`)
/// and adds a few checks of its own, each from a decision of the engineering record (D46 bridge packets, D80 motor
/// outputs, D90 height estimate). It never arms, changes a mode or writes a parameter: the session it reads through can
/// only send what the outbound gate allows for reading, and the report ends with the audit of everything that was sent.
///
/// The report leaves out what identifies a network or a device: addresses, the bridge's hardware address, network names,
/// passwords and positions. It can be attached to an issue as it is.
public enum Doctor {
    public enum Level: String, Codable, Sendable, Comparable, CaseIterable {
        case ok, warning, critical

        var rank: Int {
            switch self {
            case .ok: 0
            case .warning: 1
            case .critical: 2
            }
        }

        public static func < (a: Level, b: Level) -> Bool { a.rank < b.rank }

        init(_ level: Preflight.Level) {
            switch level {
            case .ok: self = .ok
            case .warning: self = .warning
            case .critical: self = .critical
            }
        }

        /// A rest-check "problem" blocks like a critical item: the check itself failed or a sensor is broken.
        init(_ level: RestCheck.Level) {
            switch level {
            case .ok: self = .ok
            case .advice: self = .warning
            case .problem: self = .critical
            }
        }

        public var mark: String {
            switch self {
            case .ok: "ok"
            case .warning: "WARNING"
            case .critical: "CRITICAL"
            }
        }
    }

    public struct Item: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var group: String
        public var title: String
        public var detail: String
        public var level: Level

        public init(_ id: String, _ group: String, _ title: String, _ detail: String, _ level: Level) {
            self.id = id; self.group = group; self.title = title; self.detail = detail; self.level = level
        }
    }

    /// A measured value without a verdict.
    public struct Fact: Codable, Equatable, Sendable {
        public var name: String
        public var value: String

        public init(_ name: String, _ value: String) { self.name = name; self.value = value }
    }

    /// Everything the report judges, taken at one moment.
    public struct Input: Sendable {
        public var now: Date
        public var telemetry: TelemetryState
        public var link: LinkStats
        public var profile: FlightProfile
        /// A heartbeat of the flight controller arrived during the run.
        public var heard: Bool
        /// The controller confirmed the message rates the session asked for.
        public var ratesConfirmed: Bool
        public var othersOnBridge: [String]?
        public var bridgeSettings: BridgeLinkSettings?
        /// The 20 s rest check, when it was run.
        public var rest: [RestCheck.Finding]?

        public init(now: Date, telemetry: TelemetryState, link: LinkStats, profile: FlightProfile, heard: Bool, ratesConfirmed: Bool,
                    othersOnBridge: [String]?, bridgeSettings: BridgeLinkSettings?, rest: [RestCheck.Finding]? = nil) {
            self.now = now; self.telemetry = telemetry; self.link = link; self.profile = profile; self.heard = heard
            self.ratesConfirmed = ratesConfirmed; self.othersOnBridge = othersOnBridge; self.bridgeSettings = bridgeSettings; self.rest = rest
        }
    }

    /// The flight controller version AeroDeck was built and tested against.
    public static let testedVersion = "4.7.3"
    /// D46: the bridge's 576-byte packets came in bursts 0.15-0.27 s apart; with 128 bytes the median gap was 0.035 s.
    public static let bridgePacketBytes = 128

    static let link = Preflight.Group.link.rawValue, controller = Preflight.Group.controller.rawValue,
               battery = Preflight.Group.battery.rawValue, bridge = Preflight.Group.bridge.rawValue, rest = "Rest check"

    /// The settings the app judges a height-hold flight with, for this place (what the Fly screen would use).
    public static func flightSettings(for profile: FlightProfile) -> FlightSettings {
        var settings = profile.apply(to: FlightSettings.forScreen())
        settings.mode = .heightHold
        return settings.clamped()
    }

    public static func evaluate(_ input: Input) -> [Item] {
        let t = input.telemetry
        guard input.heard else {
            return [Item("link.found", link, "Controller heard",
                         "no heartbeat from a flight controller during the run: is the aircraft powered, and is this computer on its network?", .critical)]
        }
        var items: [Item] = []

        // The app's own pre-flight checks for a height-hold flight in this place. The choice of flight mode is the
        // pilot's on the Fly screen, not a property of the aircraft: left out.
        let preflight = Preflight.evaluate(Preflight.Input(now: input.now, telemetry: t, link: input.link, settings: flightSettings(for: input.profile),
                                                           profile: input.profile, othersOnBridge: input.othersOnBridge))
        for p in preflight where p.id != "mode.choice" {
            items.append(Item(p.id, p.group.rawValue, p.title, p.detail, Level(p.level)))
        }

        // Link
        if !input.ratesConfirmed {
            items.append(Item("link.rates", link, "Message rates", "the controller did not confirm the message rates asked for: some readings may be missing", .warning))
        }
        if input.link.checksumFailures > 0 {
            let share = Double(input.link.checksumFailures) / Double(max(1, input.link.framesReceived + input.link.checksumFailures))
            items.append(Item("link.checksums", link, "Damaged frames", String(format: "%d frame(s) with a bad checksum (%.1f %%)", input.link.checksumFailures, share * 100),
                              share > 0.01 ? .warning : .ok))
        }

        // Controller
        if let v = t.version {
            let tested = v.versionText == testedVersion
            items.append(Item("fc.version", controller, "Firmware version",
                              "ArduCopter \(v.versionText) \(v.releaseType)" + (v.gitHash.isEmpty ? "" : " (\(v.gitHash))")
                                + (tested ? "" : ": AeroDeck is built and tested against \(testedVersion) only; read the release notes before flying"),
                              tested ? .ok : .warning))
        } else {
            items.append(Item("fc.version", controller, "Firmware version", "the controller did not send its version (AUTOPILOT_VERSION)", .warning))
        }
        items.append(motorOutputs(t))
        if let messages = controllerErrors(t), !messages.isEmpty {
            items.append(Item("fc.errors", controller, "Controller errors", messages.joined(separator: "; "), .warning))
        }
        if let backend = t.parameters["LOG_BACKEND_TYPE"] {
            items.append(backend == 0
                ? Item("fc.logging", controller, "Onboard logs", "logging is off (LOG_BACKEND_TYPE 0): no DataFlash log to analyse after a flight", .warning)
                : Item("fc.logging", controller, "Onboard logs", "on (LOG_BACKEND_TYPE \(Int(backend)))" + (t.logCount.map { ", \($0) log(s) on the card" } ?? ""), .ok))
        }

        // Battery failsafe voltages (the controller lands by itself; its actions are not read by this report)
        if let low = t.parameters["BATT_LOW_VOLT"], let critical = t.parameters["BATT_CRT_VOLT"] {
            if low > 0 && critical > 0 && low > critical {
                items.append(Item("battery.failsafe", battery, "Battery failsafe", String(format: "low %.1f V, critical %.1f V in the controller (the actions BATT_FS_LOW_ACT and BATT_FS_CRT_ACT are not read here)", low, critical), .ok))
            } else {
                items.append(Item("battery.failsafe", battery, "Battery failsafe",
                                  String(format: "BATT_LOW_VOLT %.1f, BATT_CRT_VOLT %.1f: the controller has no working battery failsafe (both set, low above critical)", low, critical), .warning))
            }
        } else {
            items.append(Item("battery.failsafe", battery, "Battery failsafe", "BATT_LOW_VOLT and BATT_CRT_VOLT not read", .warning))
        }

        // Bridge settings
        if let s = input.bridgeSettings {
            switch s.mode {
            case .accessPoint?, .accessPointLongRange?:
                items.append(Item("bridge.network", bridge, "Bridge network", "its own Wi-Fi network: only devices that know its password reach the flight controller", .ok))
            case .client?:
                items.append(Item("bridge.network", bridge, "Bridge network",
                                  "joins another Wi-Fi network: every device on that network can send MAVLink to the flight controller (MAVLink is not signed: docs/studies/MAVLINK_SIGNING.md) and read the bridge's settings page, which shows the Wi-Fi password in clear (K21). Use it only on a network you control",
                                  .warning))
            case let other?:
                items.append(Item("bridge.network", bridge, "Bridge network", "\(other.name): AeroDeck is tested with the bridge's own network and the client mode only", .warning))
            case nil:
                items.append(Item("bridge.network", bridge, "Bridge network", "mode not reported", .warning))
            }
            if let size = s.packetSize {
                items.append(size > bridgePacketBytes
                    ? Item("bridge.packets", bridge, "Bridge packet size", "\(size) bytes: the telemetry arrives in bursts (D46: 576-byte packets came 0.15-0.27 s apart, 128 bytes gave a median gap of 0.035 s). Set \(bridgePacketBytes) in the app's bridge settings", .warning)
                    : Item("bridge.packets", bridge, "Bridge packet size", "\(size) bytes", .ok))
            }
        } else {
            items.append(Item("bridge.settings", bridge, "Bridge settings", "the bridge's settings page did not answer", .warning))
        }

        // Rest check
        for f in input.rest ?? [] {
            items.append(Item("rest." + f.id, rest, f.title, f.evidence + (f.fix == .none ? "" : ". Fix: " + f.fix.rawValue), Level(f.level)))
        }
        return items
    }

    /// D80: outputs 1-4 drive the motors named by SERVOn_FUNCTION (33-36 = motors 1-4), not motor n.
    static func motorOutputs(_ t: TelemetryState) -> Item {
        let functions = (1...4).map { t.parameters["SERVO\($0)_FUNCTION"] }
        guard functions.allSatisfy({ $0 != nil }) else {
            return Item("fc.motors", controller, "Motor outputs", "SERVO1-4_FUNCTION not read", .warning)
        }
        let motors = functions.map { Int($0!) - 32 }
        let text = motors.enumerated().map { "output \($0.offset + 1) drives \((1...8).contains($0.element) ? "M\($0.element)" : "function \($0.element + 32)")" }.joined(separator: ", ")
        if Set(motors) == [1, 2, 3, 4] {
            return Item("fc.motors", controller, "Motor outputs", text + " (D80: never read output n as motor n)", .ok)
        }
        return Item("fc.motors", controller, "Motor outputs", text + ": outputs 1-4 must drive motors 1-4 once each", .critical)
    }

    /// The controller's own error texts (severity 0-3) of the run, without the pre-arm reports (`fc.prearm` has them).
    static func controllerErrors(_ t: TelemetryState) -> [String]? {
        let errors = t.messages.filter { $0.severity <= 3 && !$0.isPreArm }
        guard !errors.isEmpty else { return nil }
        return errors.suffix(5).map { $0.text + ($0.count > 1 ? " (x\($0.count))" : "") }
    }

    // MARK: The report

    public struct Report: Codable, Equatable, Sendable {
        public var tool = "aerodeck doctor"
        public var generated: Date
        /// What was checked, without its address: "aircraft found by name", "test aircraft on this computer".
        public var target: String
        /// The place the safety settings are judged for.
        public var profile: String
        public var seconds: Double
        public var facts: [Fact]
        public var items: [Item]
        /// The outbound audit of the run: everything this run sent.
        public var sent: String
        public var sentReadOnly: Bool

        public var worst: Level { items.map(\.level).max() ?? .ok }
        public var counts: [Level: Int] { Dictionary(grouping: items, by: \.level).mapValues(\.count) }

        public var verdict: String {
            if !sentReadOnly { return "NOT READ-ONLY: this run sent something outside reading (see Sent)" }
            let c = counts
            switch worst {
            case .critical: return "NOT READY: \(c[.critical] ?? 0) critical item(s), \(c[.warning] ?? 0) warning(s)"
            case .warning: return "ready with \(c[.warning] ?? 0) warning(s): read them before flying"
            case .ok: return "ready: every check passed"
            }
        }

        /// 0 ready (warnings allowed), 1 a critical item or anything sent outside reading.
        public var exitCode: Int32 { worst == .critical || !sentReadOnly ? 1 : 0 }

        public init(generated: Date, target: String, profile: String, seconds: Double, facts: [Fact], items: [Item], sent: String, sentReadOnly: Bool) {
            self.generated = generated; self.target = target; self.profile = profile; self.seconds = seconds
            self.facts = facts; self.items = items; self.sent = sent; self.sentReadOnly = sentReadOnly
        }

        private enum CodingKeys: String, CodingKey { case tool, generated, target, profile, seconds, verdict, worst, facts, items, sent, sentReadOnly }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(tool, forKey: .tool); try c.encode(generated, forKey: .generated); try c.encode(target, forKey: .target)
            try c.encode(profile, forKey: .profile); try c.encode(seconds, forKey: .seconds); try c.encode(verdict, forKey: .verdict)
            try c.encode(worst, forKey: .worst); try c.encode(facts, forKey: .facts); try c.encode(items, forKey: .items)
            try c.encode(sent, forKey: .sent); try c.encode(sentReadOnly, forKey: .sentReadOnly)
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            tool = try c.decode(String.self, forKey: .tool); generated = try c.decode(Date.self, forKey: .generated)
            target = try c.decode(String.self, forKey: .target); profile = try c.decode(String.self, forKey: .profile)
            seconds = try c.decode(Double.self, forKey: .seconds); facts = try c.decode([Fact].self, forKey: .facts)
            items = try c.decode([Item].self, forKey: .items); sent = try c.decode(String.self, forKey: .sent)
            sentReadOnly = try c.decode(Bool.self, forKey: .sentReadOnly)
        }

        public static let readOnlyNote = "Read-only: nothing was armed, no mode was changed, no parameter was written. The message-rate requests stay in the controller until it restarts."

        /// The order the groups are shown in.
        static var groupOrder: [String] { Preflight.Group.allCases.map(\.rawValue) + [Doctor.rest] }

        var groups: [(name: String, items: [Item])] {
            let names = Self.groupOrder + items.map(\.group).filter { !Self.groupOrder.contains($0) }
            var seen = Set<String>()
            return names.compactMap { name in
                guard seen.insert(name).inserted else { return nil }
                let list = items.filter { $0.group == name }
                return list.isEmpty ? nil : (name, list)
            }
        }

        static func time(_ date: Date) -> String { date.formatted(Date.ISO8601FormatStyle(timeZone: TimeZone(identifier: "UTC")!)) }

        /// For the terminal.
        public var text: String {
            var lines = ["AeroDeck Doctor  \(Self.time(generated))  \(target)  profile \(profile)  listened \(String(format: "%.0f", seconds)) s", ""]
            for (name, list) in groups {
                lines.append(name)
                for item in list { lines.append("  " + item.level.mark.padding(toLength: 9, withPad: " ", startingAt: 0) + item.title + ": " + item.detail) }
            }
            lines.append("")
            lines.append("Measured")
            for f in facts { lines.append("  \(f.name): \(f.value)") }
            lines.append("")
            lines.append("Sent by this run: \(sent)")
            lines.append(Self.readOnlyNote)
            lines.append("")
            lines.append("Verdict: \(verdict)")
            return lines.joined(separator: "\n") + "\n"
        }

        /// For a file or an issue.
        public var markdown: String {
            func cell(_ s: String) -> String { s.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ") }
            var lines = ["# AeroDeck Doctor report", "",
                         "**Verdict: \(verdict)**", "",
                         "| | |", "|---|---|",
                         "| Generated | \(Self.time(generated)) |", "| Checked | \(cell(target)) |",
                         "| Safety settings judged for | \(cell(profile)) |", "| Listened | \(String(format: "%.0f", seconds)) s |", ""]
            for (name, list) in groups {
                lines += ["## \(name)", "", "| Result | Check | Detail |", "|---|---|---|"]
                for item in list { lines.append("| \(item.level.mark) | \(cell(item.title)) | \(cell(item.detail)) |") }
                lines.append("")
            }
            lines += ["## Measured", "", "| | |", "|---|---|"]
            for f in facts { lines.append("| \(cell(f.name)) | \(cell(f.value)) |") }
            lines += ["", "## Sent by this run", "", sent, "", Self.readOnlyNote, ""]
            return lines.joined(separator: "\n")
        }

        public func json() throws -> Data {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            return try encoder.encode(self)
        }
    }

    /// The measured values of the run, without verdicts and without anything that identifies a network or a device.
    public static func facts(_ input: Input, transport: String?, route: String?, bridgeVersion: String?, bridgeStats: BridgeStats?) -> [Fact] {
        let t = input.telemetry, now = input.now
        var facts: [Fact] = []
        func n(_ v: Double?, _ format: String) -> String { v.map { String(format: format, $0) } ?? "-" }
        if let v = t.version { facts.append(Fact("Controller", "ArduCopter \(v.versionText) \(v.releaseType)" + (v.gitHash.isEmpty ? "" : ", git \(v.gitHash)"))) }
        if let u = t.controllerUptime { facts.append(Fact("Controller running for", String(format: "%.0f s", Double(u.value) / 1000))) }
        if let h = t.heartbeat { facts.append(Fact("State", (h.value.isArmed ? "ARMED" : "disarmed") + (t.mode.map { ", mode \($0.name)" } ?? ""))) }
        var link = [transport, route.map { "found by \($0)" }].compactMap { $0 }.joined(separator: ", ")
        link += String(format: "%@%.0f messages/s, %d received, %d lost", link.isEmpty ? "" : "; ", input.link.recentFramesPerSecond(at: now),
                       input.link.framesReceived, input.link.framesLost)
        if let gap = input.link.recentLongestSilence(at: now) { link += String(format: ", longest silence %.2f s in the last 10 s", gap) }
        facts.append(Fact("Link", link))
        var bridge: [String] = []
        if let bridgeVersion { bridge.append("DroneBridge \(bridgeVersion)") }
        if let rssi = bridgeStats?.rssiDBm ?? t.radio?.value.rssiDBm { bridge.append("Wi-Fi \(rssi) dBm") }
        if let s = input.bridgeSettings {
            if let mode = s.mode { bridge.append("mode: \(mode.name)") }
            if let baud = s.baud { bridge.append("serial \(baud) baud") }
            if let size = s.packetSize { bridge.append("packets \(size) B") }
        }
        if let stats = bridgeStats { bridge.append("clients TCP \(stats.tcpClients), UDP \(stats.udpClients)") }
        if !bridge.isEmpty { facts.append(Fact("Bridge", bridge.joined(separator: ", "))) }
        if let b = t.battery { facts.append(Fact("Battery", n(b.value, "%.2f V") + (t.current.map { String(format: ", %.1f A", $0.value) } ?? ""))) }
        if let a = t.attitude { facts.append(Fact("Attitude", String(format: "roll %+.1f°, pitch %+.1f°", a.value.roll, a.value.pitch))) }
        if let v = t.vibration { facts.append(Fact("Vibration", String(format: "%.1f / %.1f / %.1f m/s², clipping %d", v.value.x, v.value.y, v.value.z, v.value.clipping))) }
        if let p = t.position { facts.append(Fact("GPS", "\(p.value.fixName), \(p.value.satellites.map(String.init) ?? "-") satellites")) }
        if let dev = t.parameters["DEV_OPTIONS"] {
            facts.append(Fact("Height source", Int(dev) & 2 != 0
                ? "the controller sends its own height estimate (DEV_OPTIONS \(Int(dev))): shown and logged, used by no rule (D90)"
                : "the barometer: the controller's own estimate is not sent (DEV_OPTIONS \(Int(dev)))"))
        }
        facts.append(Fact("Parameters read", "\(t.parameters.count)" + (t.parameterCount.map { " of \($0)" } ?? "")))
        if let count = t.logCount { facts.append(Fact("Onboard logs", "\(count) on the card")) }
        let p = input.profile.clamped()
        facts.append(Fact("Judged for", "\(p.place.rawValue): fence \(Preflight.fmtValue(p.maxAltitude)) m, link loss \(p.linkLoss == .returnToLaunch ? "return to launch" : "land"), height hold"))
        return facts
    }
}
