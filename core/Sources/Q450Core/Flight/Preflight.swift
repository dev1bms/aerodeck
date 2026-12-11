import Foundation

/// The pre-flight checklist (Belal's brief A4 item 2, decision D66). Automatic checks read the telemetry, the link and
/// the controller's parameters; manual checks are ticked by the pilot; the pilot's declaration is accepted last.
/// A critical item blocks "Take the controls" whatever was ticked or accepted.
public enum Preflight {
    public enum Level: Int, Comparable, Sendable {
        case ok, warning, critical
        public static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }

    public enum Group: String, CaseIterable, Sendable {
        case link = "Link", controller = "Controller", sensors = "Sensors", battery = "Battery", mode = "Flight mode",
             failsafe = "Failsafe", altitude = "Altitude limit", position = "GPS and home", bridge = "Bridge"
    }

    public struct Item: Identifiable, Equatable, Sendable {
        public var id: String
        public var group: Group
        public var title: String
        public var detail: String
        public var level: Level

        public init(_ id: String, _ group: Group, _ title: String, _ detail: String, _ level: Level) {
            self.id = id; self.group = group; self.title = title; self.detail = detail; self.level = level
        }
    }

    /// Everything the automatic checks read, taken from the app's state at one moment.
    public struct Input: Sendable {
        public var now: Date
        public var telemetry: TelemetryState
        public var link: LinkStats
        public var settings: FlightSettings
        public var profile: FlightProfile
        /// Other programs on the bridge by its last answer (nil: not asked).
        public var othersOnBridge: [String]?
        /// The touch screen of the iPhone: height hold or dry run only.
        public var touchScreen: Bool

        public init(now: Date, telemetry: TelemetryState, link: LinkStats, settings: FlightSettings, profile: FlightProfile,
                    othersOnBridge: [String]?, touchScreen: Bool = false) {
            self.now = now; self.telemetry = telemetry; self.link = link; self.settings = settings; self.profile = profile
            self.othersOnBridge = othersOnBridge; self.touchScreen = touchScreen
        }
    }

    /// MAV_TYPE_QUADROTOR and MAV_AUTOPILOT_ARDUPILOTMEGA.
    static let quadrotor: UInt8 = 2, ardupilot: UInt8 = 3

    public static func evaluate(_ input: Input) -> [Item] {
        let t = input.telemetry, now = input.now
        let dry = input.settings.dry
        var items: [Item] = []
        func add(_ id: String, _ group: Group, _ title: String, _ detail: String, _ level: Level) {
            items.append(Item(id, group, title, detail, level))
        }

        // Link
        if let age = input.link.secondsSinceHeartbeat(at: now) ?? t.heartbeat.map({ $0.age(at: now) }), age < 2 {
            // A heartbeat that arrives just after `now` was taken gives a small negative age: shown as 0.0, never "-0.1".
            add("link.heartbeat", .link, "Controller heard", String(format: "last heartbeat %.1f s ago", max(0, age)), .ok)
        } else {
            add("link.heartbeat", .link, "Controller heard", "no heartbeat in the last 2 s", .critical)
        }
        if let loss = input.link.recentLoss(at: now) {
            let level: Level = loss > 0.10 ? .critical : loss > 0.02 ? .warning : .ok
            add("link.loss", .link, "Messages lost", String(format: "%.1f %% of the last messages lost%@", loss * 100,
                                                            level == .critical ? ": the link is too poor to fly" : ""), level)
        } else {
            add("link.loss", .link, "Messages lost", "not measured yet", .warning)
        }
        if let gap = input.link.recentLongestSilence(at: now) {
            let level: Level = gap > 1.0 ? .critical : gap > 0.4 ? .warning : .ok
            add("link.silence", .link, "Longest silence", String(format: "%.2f s in the last 10 s%@", gap,
                                                                 level == .critical ? " (the controller's failsafe takes over 1 s after the commands stop)" : ""), level)
        }

        // Controller
        if let hb = t.heartbeat?.value {
            if hb.autopilot != ardupilot || hb.type != quadrotor {
                add("fc.type", .controller, "ArduCopter quad", "the controller is not an ArduCopter quadcopter", .critical)
            } else {
                add("fc.type", .controller, "ArduCopter quad", t.version.map { v in "ArduCopter \(v.flightVersion >> 24).\((v.flightVersion >> 16) & 0xFF).\((v.flightVersion >> 8) & 0xFF)" } ?? "ArduCopter", .ok)
            }
            add("fc.disarmed", .controller, "Motors disarmed", hb.isArmed ? "the controller is ARMED: another program flies it" : "disarmed",
                hb.isArmed ? .critical : .ok)
        } else {
            add("fc.type", .controller, "ArduCopter quad", "no heartbeat yet", .critical)
        }
        if let pass = t.preArmChecksPass?.value {
            let complaints = latestPreArmBatch(t.messages)
            if pass {
                add("fc.prearm", .controller, "Pre-arm checks", "passed", .ok)
            } else if !complaints.isEmpty, complaints.allSatisfy({ c in linkReasons.contains { c.contains($0) } }) {
                // This aircraft has no receiver: the controller finds "RC" in the stick commands the app sends once it
                // holds the controls, and the radio and ground-station failsafes left by an earlier program clear with
                // those commands and heartbeats; it checks everything again when it is asked to arm (seen on the real
                // aircraft and in SITL, 2026-12-10). Any other reason in the same report stays critical.
                add("fc.prearm", .controller, "Pre-arm checks",
                    "only " + complaints.map { "\"\($0.replacingOccurrences(of: "PreArm: ", with: ""))\"" }.joined(separator: ", ")
                        + ": no stick commands yet; they clear once the app takes the controls, and the controller checks again at arming",
                    .warning)
            } else {
                add("fc.prearm", .controller, "Pre-arm checks", "failing: " + (complaints.isEmpty ? "see Messages" : complaints.joined(separator: "; ")), .critical)
            }
        } else {
            add("fc.prearm", .controller, "Pre-arm checks", "not reported yet", .critical)
        }

        // Sensors
        if let sensors = t.sensors?.value {
            let failing = sensors.failing.filter { $0 != "Pre-arm checks" }
            let vital: Set<String> = ["Gyro", "Accelerometer", "Barometer", "AHRS", "Motor outputs", "Battery"]
            let critical = failing.filter(vital.contains)
            add("sensors.health", .sensors, "Sensors healthy",
                failing.isEmpty ? "gyro, accelerometer, barometer, compass and AHRS healthy" : "not healthy: " + failing.joined(separator: ", "),
                !critical.isEmpty ? .critical : failing.isEmpty ? .ok : .warning)
        } else {
            add("sensors.health", .sensors, "Sensors healthy", "not reported yet", .critical)
        }
        if let ekf = t.estimator?.value {
            let ok = ekf.attitudeOK && ekf.verticalPositionOK
            add("sensors.ekf", .sensors, "Estimator (EKF)", ok ? "attitude and height estimates good" : "attitude or height estimate not good: wait, do not move the aircraft",
                ok ? .ok : (input.settings.hold ? .critical : .warning))
        }
        if let vib = t.vibration?.value, vib.worst > 30 {
            add("sensors.vibration", .sensors, "Vibration at rest", String(format: "%.0f m/s² on the ground: something is loose or a motor runs", vib.worst), .warning)
        }

        // Battery
        if let volts = t.battery?.value {
            let floor = input.settings.armingVoltage
            let level: Level = volts < floor ? .critical : volts < 12.0 ? .warning : .ok
            add("battery.volts", .battery, "Battery", String(format: "%.2f V (3S: full 12.6 V, no arming under %.1f V)%@", volts, floor,
                                                             level == .warning ? ": short flight only" : ""), level)
        } else {
            add("battery.volts", .battery, "Battery", "voltage not reported", .critical)
        }

        // Flight mode
        switch input.settings.mode {
        case .dryRun:
            add("mode.choice", .mode, "Mode", "dry run: NO PROPELLERS, throttle limited to 15 %", .ok)
        case .heightHold:
            add("mode.choice", .mode, "Mode", String(format: "height hold, take-off to %.1f m, ceiling %.1f m", input.settings.jumpHeight, input.settings.ceiling), .ok)
        case .stabilize:
            add("mode.choice", .mode, "Mode", input.touchScreen ? "Stabilize is not offered on the touch screen: choose height hold"
                : "Stabilize: manual throttle, NO height limit in the app", input.touchScreen ? .critical : .warning)
        }

        // Failsafe and altitude limit, in the controller
        let safety = ControllerSafety(for: input.profile)
        if !safety.allRead(t.parameters) {
            add("failsafe.read", .failsafe, "Controller safety settings", "not read from the controller yet", dry ? .warning : .critical)
        } else {
            let differ = safety.differences(t.parameters)
            let failsafe = differ.filter { $0.name.hasPrefix("FS_") || $0.name.hasPrefix("RTL_") }
            let fence = differ.filter { $0.name.hasPrefix("FENCE_") }
            let place = input.profile.place == .indoor ? "Indoor" : "Outdoor"
            add("failsafe.link", .failsafe, "Link loss", failsafe.isEmpty ? (safety.settings.first?.meaning ?? "")
                : "the controller is not set for \(place): " + failsafe.map { "\($0.name) should be \(fmtValue($0.wanted))" }.joined(separator: ", ") + ". Apply the safety settings",
                failsafe.isEmpty ? .ok : (dry ? .warning : .critical))
            let limits = HeightLimits(appCeiling: input.profile.clamped().ceiling, parameters: t.parameters)
            add("altitude.fence", .altitude, "Height limits", fence.isEmpty
                ? limits.appLine + ". " + limits.controllerLine + ". Limits, not a guarantee: both act on the barometer's estimate, which can be off"
                : "not set for \(place): " + fence.map { "\($0.name) should be \(fmtValue($0.wanted))" }.joined(separator: ", ") + ". Apply the safety settings",
                fence.isEmpty ? .ok : (dry ? .warning : .critical))
        }
        if input.profile.place == .indoor, input.settings.hold {
            add("altitude.indoor", .altitude, "Height indoors", "the barometer is the only height sensor: under propellers it can be off by 0.3-0.5 m. Cover it with foam; a downward rangefinder makes it exact", .warning)
        }

        // GPS and home
        let gps = t.position?.value
        if input.profile.place == .outdoor && input.profile.linkLoss == .returnToLaunch && !dry {
            let sats = gps?.satellites ?? 0, hdop = gps?.hdop ?? 99
            let good = (gps?.fixType ?? 0) >= 3 && sats >= 8 && hdop <= 1.5 && (t.estimator?.value.horizontalPositionOK ?? false)
            add("position.rtl", .position, "GPS for RTL", good ? "3D fix, \(sats) satellites, HDOP \(fmtValue(hdop)); home is set when the motors arm here"
                : "RTL needs a 3D fix with 8+ satellites, HDOP 1.5 or better and a good position estimate (now: \(gps?.fixName ?? "no GPS"), \(sats) satellites). Wait, or choose LAND", good ? .ok : .critical)
        } else if input.profile.place == .indoor {
            add("position.indoor", .position, "GPS", "not used indoors: link loss and the fence end in LAND", .ok)
        } else {
            add("position.outdoor", .position, "GPS", gps.map { "\($0.fixName), \($0.satellites ?? 0) satellites (not needed for LAND)" } ?? "no GPS (not needed for LAND)", .ok)
        }

        // Bridge
        if let others = input.othersOnBridge {
            add("bridge.others", .bridge, "Other programs", others.isEmpty ? "this app alone on the bridge"
                : "on the bridge's list: \(others.joined(separator: ", ")). Ended programs are cleared when you take the controls; a running one blocks", others.isEmpty ? .ok : .warning)
        }
        return items
    }

    /// The controller's last report of why it refuses to arm: ArduPilot runs every pre-arm check and sends one line per
    /// failing check together, so the lines within 2 s of the newest one are that report (at most five).
    /// Pre-arm reasons that only mean "no stick commands or ground-station heartbeats yet" (D71).
    static let linkReasons = ["RC not found", "Radio failsafe on", "GCS failsafe on"]

    static func latestPreArmBatch(_ messages: [StatusMessage]) -> [String] {
        let preArm = messages.filter(\.isPreArm)
        guard let newest = preArm.map(\.lastAt).max() else { return [] }
        return preArm.filter { newest.timeIntervalSince($0.lastAt) <= 2 }.suffix(5).map(\.text)
    }

    public static func fmtValue(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v) }

    // MARK: Manual checks and the declaration

    public struct ManualCheck: Identifiable, Equatable, Sendable {
        public var id: String
        public var text: String
    }

    public static func manualChecks(_ place: FlightPlace, dry: Bool) -> [ManualCheck] {
        var list: [ManualCheck] = []
        if dry {
            list.append(ManualCheck(id: "props.off", text: "All four propellers are OFF the motors."))
        } else {
            list.append(ManualCheck(id: "props", text: "Propellers tight, undamaged, each on its motor with the right turning direction."))
        }
        list.append(contentsOf: [
            ManualCheck(id: "battery", text: "Battery charged, strapped down, plug fully in, no swelling or damage."),
            ManualCheck(id: "frame", text: "Arms, bottom plate and screws intact; nothing loose or hanging; wires clear of the propellers."),
        ])
        if place == .indoor {
            list.append(ManualCheck(id: "area", text: "Room clear: people and animals at least 3 m away, nothing loose on the floor, room height at least 1 m above the altitude limit."))
        } else {
            list.append(ManualCheck(id: "area", text: "Area clear: nobody within 10 m, no flying over people or roads; wind calm; the aircraft stays in sight; flying is allowed here."))
        }
        list.append(ManualCheck(id: "pilot", text: "I know where STOP and LAND are; this device is charged and on the aircraft's Wi-Fi."))
        return list
    }

    public static let declaration = """
        Pilot declaration. I am the pilot in command of the Q450-P1, a self-built experimental aircraft. I have checked \
        the aircraft and the flying area myself and I keep the aircraft in sight for the whole flight. I accept full \
        responsibility for this flight and for any damage or injury it may cause. I understand that this app cannot make \
        the flight safe or prevent every failure, that STOP turns the motors off and the aircraft falls, and that when the \
        link is lost the flight controller's own failsafe takes over. Accepting this declaration does not override any \
        critical check.
        """

    /// The verdict of the checklist. `ticked`: ids of the manual checks the pilot ticked.
    public struct Verdict: Equatable, Sendable {
        public var mayTakeControls: Bool
        public var blocking: [String]
    }

    public static func verdict(items: [Item], manual: [ManualCheck], ticked: Set<String>, declarationAccepted: Bool) -> Verdict {
        var blocking = items.filter { $0.level == .critical }.map { "\($0.title): \($0.detail)" }
        let missing = manual.filter { !ticked.contains($0.id) }
        if !missing.isEmpty { blocking.append("\(missing.count) manual check\(missing.count == 1 ? "" : "s") not ticked") }
        if !declarationAccepted { blocking.append("the pilot declaration is not accepted") }
        return Verdict(mayTakeControls: blocking.isEmpty, blocking: blocking)
    }
}
