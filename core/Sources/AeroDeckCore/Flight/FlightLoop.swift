import Foundation

// THE FLIGHT LOOP: `fly()` of `ground/fly_keys.py`, moved here line by line.
//
// Every key, limit and stop is the one of fly_keys.py; the order of the checks is kept, because the order decides
// which stop wins. `Tests/AeroDeckCoreTests/FlightLoopTests.swift` replays recordings of the Python function, turn by
// turn, and fails on the first difference (`tools/make_flight_vectors.py` makes the recordings).
//
// What differs from the Python text, on purpose:
//   - `armRefusal()`: the app refuses to arm while another ground program is on the bridge (stage A3.1);
//   - `focusLost`: the app's window is no longer in front = landing (there is no terminal here);
//   - one key event is read on its own, so lam + alef counts as the b key only when ONE key typed both;
//   - a number that is not finite becomes 0 where Python would end with an error (and then stop the motors);
//   - `FlightInput.sticks`: the iPhone's touch sticks (stage A4), used only while fresh, armed, not landing and
//     airborne; without them every turn is the one of fly_keys.py.

/// Everything the flight code runs on: one queue of its own, so a busy screen never delays a stick command.
@globalActor
public actor FlightActor {
    public static let shared = FlightActor()
}

public enum FlightLinkError: Error, Equatable, Sendable {
    /// The connection is closed: `BrokenPipeError` of fly_keys.py.
    case broken
}

/// What the loop needs from the aircraft: the `Drone` class of fly_keys.py, member by member.
@FlightActor
public protocol FlightVehicle: AnyObject {
    var armed: Bool { get }
    /// Flight mode number of the controller; nil before the first heartbeat.
    var mode: UInt32? { get }
    var roll: Double { get }
    var pitch: Double { get }
    var volt: Double? { get }
    /// Height above the start point in metres (message 33), and when it arrived.
    var alt: Double? { get }
    var altTime: Double { get }
    var climb: Double { get }
    var vib: Double? { get }
    var clip: Int { get }
    /// Motor command in percent (message 74).
    var out: Int? { get }
    /// `hb_t`: time of the controller's last heartbeat. `rx_t`: time of its last message of any kind.
    var heartbeatTime: Double { get }
    var receiveTime: Double { get }
    /// Text lines of the controller, waiting to be shown.
    var texts: [String] { get set }
    /// `n_rec`: how many new connections were tried.
    var reconnects: Int { get }
    var linkName: String { get }
    /// Roll, pitch, throttle, yaw as the controller reads them (message 65): shows that the stick commands arrive.
    var sticksRead: [Int]? { get }

    // Readings of the direct control law (B29): heading, motor outputs, the estimator's flags, the barometer and the
    // sensor health bits. fly_keys.py reads none of them; a vehicle without them leaves them nil (see the extension).
    /// Heading in degrees (ATTITUDE yaw, -180...180).
    var yaw: Double? { get }
    /// Motor outputs 1-4 in PWM (SERVO_OUTPUT_RAW).
    var motors: [Int]? { get }
    /// EKF_STATUS_REPORT flags, and when they arrived.
    var ekfFlags: UInt16? { get }
    /// Absolute pressure in hPa (SCALED_PRESSURE), and when it arrived.
    var pressure: Double? { get }
    var pressureTime: Double { get }
    /// SYS_STATUS sensor bits: present, enabled, healthy.
    var sensorBits: SensorBits? { get }
    /// K43 (D87): VFR_HUD.alt and when it arrived. With DEV_OPTIONS value 2 the controller puts its own height estimate
    /// there (the EKF height it holds, `current_loc.alt`); otherwise, indoors without GPS, it is not a height (0.00).
    var hudAlt: Double? { get }
    var hudAltTime: Double { get }

    func param(_ name: String) async -> Double?
    /// `cmd(176, 1, mode)`.
    func setMode(_ mode: UInt32)
    /// `cmd(400, 1)`.
    func arm()
    /// `cmd(400, 0)`: not forced, the controller refuses it in the air.
    func disarm()
    /// Why the app itself would not send an arm command now (another program on the bridge), or nil.
    func armRefusal() -> String?
    func poll()
    func revive(force: Bool) -> Bool
    func override(roll: Int, pitch: Int, throttle: Int, yaw: Int) throws
    /// Motors off now: zero throttle + forced disarm, repeated until the controller reports disarmed.
    func stop() async
    func release() async
}

public extension FlightVehicle {
    var yaw: Double? { nil }
    var motors: [Int]? { nil }
    var ekfFlags: UInt16? { nil }
    var pressure: Double? { nil }
    var pressureTime: Double { 0 }
    var sensorBits: SensorBits? { nil }
    var hudAlt: Double? { nil }
    var hudAltTime: Double { 0 }
}

/// The three sensor masks of SYS_STATUS.
public struct SensorBits: Sendable, Equatable {
    public var present: UInt32
    public var enabled: UInt32
    public var healthy: UInt32
    public init(present: UInt32, enabled: UInt32, healthy: UInt32) { self.present = present; self.enabled = enabled; self.healthy = healthy }
    /// Present and enabled but not healthy.
    public func failing(_ bit: UInt32) -> Bool { present & bit != 0 && enabled & bit != 0 && healthy & bit == 0 }
}

/// The two sticks of the iPhone's touch screen (stage A4, brief item 6), each axis -1...1.
/// `pitch` +1 = stick pushed up = nose down, forward; `roll` +1 = right; `yaw` +1 = turn right; `vertical` +1 = up.
/// A reading is used only while it is fresh: the screen sends one at least every 0.1 s while a finger is down and a
/// centred one when it lifts; anything older than `freshFor` counts as centred sticks (a frozen screen cannot keep a
/// tilt or a climb going).
public struct TouchSticks: Sendable, Equatable {
    public static let freshFor = 0.3

    public var roll: Double
    public var pitch: Double
    public var yaw: Double
    public var vertical: Double
    /// The flight loop's clock when the screen read the sticks.
    public var at: Double

    public init(roll: Double = 0, pitch: Double = 0, yaw: Double = 0, vertical: Double = 0, at: Double) {
        func axis(_ v: Double) -> Double { v.isFinite ? max(-1, min(1, v)) : 0 }
        self.roll = axis(roll); self.pitch = axis(pitch); self.yaw = axis(yaw); self.vertical = axis(vertical); self.at = at
    }

    public func isFresh(at now: Double) -> Bool { now - at < Self.freshFor && now - at > -0.05 }
}

/// What happened at the keyboard since the last turn of the loop.
public struct FlightInput: Sendable, Equatable {
    /// One entry per key event, in order: the characters it typed (arrows as `FlightKeys.arrowUp` ...).
    public var keys: [String] = []
    /// The window is no longer in front.
    public var focusLost = false
    /// Why, for the pilot (iPhone: "app not in front", "screen locked", "call"). Nil: "window not in front".
    public var focusLostReason: String?
    /// Ctrl-C of fly_keys.py: stop the motors and end.
    public var interrupt = false
    /// The latest reading of the touch sticks (iPhone), if one arrived since the last turn.
    public var sticks: TouchSticks?

    public init(keys: [String] = [], focusLost: Bool = false, interrupt: Bool = false, focusLostReason: String? = nil, sticks: TouchSticks? = nil) {
        self.keys = keys
        self.focusLost = focusLost
        self.interrupt = interrupt
        self.focusLostReason = focusLostReason
        self.sticks = sticks
    }

    public var isEmpty: Bool { keys.isEmpty && !focusLost && !interrupt && sticks == nil }
    /// Something that ends the wait of the loop at once (a stick reading waits for the next turn: the loop keeps its pace).
    public var wakes: Bool { !keys.isEmpty || focusLost || interrupt }
}

public protocol FlightInputSource: AnyObject, Sendable {
    /// Returns as soon as something was typed, or empty after `timeout` seconds (`select` of fly_keys.py).
    func next(timeout: Double) async -> FlightInput
}

/// One turn of the loop, for the screen.
public struct FlightSnapshot: Sendable, Equatable {
    public var time = 0.0
    public var armed = false
    public var mode: UInt32?
    public var hold = false
    public var landing = false
    public var tookOff = false
    /// Stabilize: throttle asked, percent.
    public var throttle = 0.0
    /// Height hold: target height, metres.
    public var target = 0.0
    public var height: Double?
    public var climb = 0.0
    public var volt: Double?
    public var vibration: Double?
    public var roll = 0.0
    public var pitch = 0.0
    public var motorOutput: Int?
    public var stickRoll = 1500
    public var stickPitch = 1500
    public var stickThrottle = 1000
    public var stickYaw = 1500
    /// The four sticks as the controller reads them, when it says so.
    public var sticksRead: [Int]?
    public var note = ""
    public var linkName = ""
    // Direct control (B29): what was asked and what the monitor sees.
    public var direct = false
    public var takingOff = false
    /// Climb rate asked for, m/s (+ up); lean asked for, deg; turn rate asked for, deg/s.
    public var climbRequest = 0.0
    public var rollRequest = 0.0
    public var pitchRequest = 0.0
    public var yawRequest = 0.0
    public var heading: Double?
    /// Heading change since the last yaw request, and since take-off, deg.
    public var headingDrift: Double?
    public var headingChange: Double?
    public var baroHeight: Double?
    /// K43 (D87): the controller's own height estimate, zeroed with the height at arming; nil when not sent or stale.
    /// `estimateOn`: the controller sends it (DEV_OPTIONS value 2). Shown and logged only; no rule acts on it.
    public var estimate: Double?
    public var estimateOn = false
    public var motors: [Int]?
    public var warnings: [String] = []

    public init() {}
}

@FlightActor
public protocol FlightOutput: AnyObject {
    /// A line for the pilot (`print` and `say` of fly_keys.py).
    func say(_ text: String)
    /// The key list (h key, and once at the start).
    func showKeys(_ lines: [String])
    /// The status line, five times a second.
    func status(_ line: String)
    /// The first line of the CSV log, then one row per turn.
    func log(header: String)
    func log(row: String)
    func turn(_ snapshot: FlightSnapshot)
}

@FlightActor
public final class FlightLoop {
    public enum End: Sendable, Equatable {
        /// The q key, disarmed.
        case quit
        /// `FlightInput.interrupt`.
        case interrupted
        /// The options do not go together, or the controller did not answer: nothing was sent to fly.
        case refused(String)
    }

    /// The columns of fly_keys.py, so the Flights screen reads both.
    public static let logHeader = "t,armed,thr_pct,roll_deg,pitch_deg,volt,cmd_roll,cmd_pitch,height_m,climb_ms,vib_max_ms2,clip_total,mode,target_m,thr_pwm,cmd_yaw,note"
    /// Direct control: the same columns plus heading, motors, barometer and the climb asked for, before the note (the
    /// note stays last: it may hold commas).
    public static let directLogHeader = "t,armed,thr_pct,roll_deg,pitch_deg,volt,cmd_roll,cmd_pitch,height_m,climb_ms,vib_max_ms2,clip_total,mode,target_m,thr_pwm,cmd_yaw,yaw_deg,m1,m2,m3,m4,baro_m,climb_req,est_m,note"

    private let d: any FlightVehicle
    private let a: FlightSettings
    private let input: any FlightInputSource
    private let output: any FlightOutput
    private let clock: @Sendable () -> Double

    /// `settings` are used as given: `FlightSettings.clamped()` is the caller's job, as in `fly_keys.main()`.
    public init(vehicle: any FlightVehicle, settings: FlightSettings, input: any FlightInputSource, output: any FlightOutput,
                clock: @escaping @Sendable () -> Double) {
        d = vehicle
        a = settings
        self.input = input
        self.output = output
        self.clock = clock
    }

    /// Python's `int()` for a float: towards zero. Not finite = 0.
    private static func int(_ x: Double) -> Int {
        guard x.isFinite else { return 0 }
        return Int(max(-1e9, min(1e9, x)))
    }

    /// Python's `x or 99`.
    private static func or99(_ x: Double?) -> Double { (x == nil || x == 0) ? 99 : x! }

    public func run() async -> End {
        let d = self.d, a = self.a
        let maxThr = a.dry ? 15.0 : a.maxThrottle
        let minVolt = a.dry ? 10.8 : a.minVolt
        let hold = a.hold; let fm: UInt32 = hold ? 2 : 0          // flight mode: 2 = ALT_HOLD, 0 = Stabilize, 9 = LAND
        let direct = hold && a.direct                              // B29: the pilot asks for movement, ALT_HOLD holds
        let payload = a.payload                                   // payload test: no automatic stop on motor power (decision B18)
        if payload && !hold { return .refused("--payload goes with --hold (in Stabilize nothing stops on motor power: the throttle limit is --max)") }
        let yRead = await d.param("PILOT_Y_RATE"); let yFull = (yRead == nil || yRead == 0) ? 202.5 : yRead!
        let yDzRead = await d.param("RC4_DZ"); let yDz = yDzRead ?? 20.0
        /// Yaw stick offset in PWM for a turn rate in deg/s: dead zone RC4_DZ, then linear to PILOT_Y_RATE at full stick.
        func yoff(_ rate: Double) -> Int {
            abs(rate) < 0.5 ? 0 : Self.int(copysign(yDz + min(1.0, abs(rate) / yFull) * (500 - yDz), rate))
        }
        var spdUp = 0.0, spdDn = 0.0, dz = 0.0, tmax = 0.0
        if hold {
            if a.dry { return .refused("--hold cannot be used with --dry: without propellers the controller would run the motors up") }
            let up = await d.param("PILOT_SPD_UP"), dn = await d.param("PILOT_SPD_DN"), zone = await d.param("THR_DZ")
            guard let up, up != 0, let dn, let zone else { return .refused("could not read PILOT_SPD_UP / PILOT_SPD_DN / THR_DZ from the controller") }
            spdUp = up; spdDn = dn; dz = zone
            if spdUp > 20 { spdUp /= 100.0; spdDn /= 100.0 }          // older firmware: cm/s
            if spdDn <= 0 { spdDn = spdUp }
            tmax = a.ceiling
        }
        /// Throttle stick for a climb rate in m/s: dead zone THR_DZ around the middle, then linear to PILOT_SPD_UP / _DN.
        func ratePWM(_ v: Double) -> Int {
            let x: Double
            if v > 0 { x = 1500 + dz + v / spdUp * (500 - dz) }
            else if v < 0 { x = 1500 - dz + v / spdDn * (500 - dz) }
            else { x = 1500 }
            return Self.int(max(1000, min(2000, x)))
        }
        /// Stick offset in PWM for a lean angle: 20 PWM dead zone, then 480 PWM = 30 degrees (ATC_ANGLE_MAX).
        func off(_ deg: Double) -> Int {
            abs(deg) < 0.05 ? 0 : Self.int(copysign(20 + abs(deg) / 30.0 * 480, deg))
        }
        output.say("\(a.dry ? "DRY RUN - NO PROPELLERS" : "TETHERED TEST WITH PROPELLERS")   throttle limit \(fmt("%.0f", maxThr)) %   battery \(fmt("%.2f", d.volt ?? 0)) V")
        if direct {
            output.say("DIRECT CONTROL (controller mode ALT_HOLD holds height, level and heading): j takes off to about \(fmt("%.1f", min(tmax, a.jumpHeight))) m; hold w / s to climb / descend, arrows to move, z / x to turn; release = hold. Ceiling \(fmt("%.1f", tmax)) m. Battery \(fmt("%.2f", d.volt ?? 0)) V"
                + ((d.volt ?? 0) >= 11.4 ? "" : ": LOW, the controller lands by itself 10 s after it drops under 10.5 V"))
        } else if hold {
            output.say("HEIGHT HOLD (controller mode ALT_HOLD): take-off to \(fmt("%.1f", min(tmax, a.jumpHeight))) m with j or w, then w / s = +-0.1 m up to \(fmt("%.1f", tmax)) m. Battery \(fmt("%.2f", d.volt ?? 0)) V"
                + ((d.volt ?? 0) >= 11.4 ? "" : ": LOW, the controller lands by itself 10 s after it drops under 10.5 V"))
        }
        let keyLines = FlightKeys.lines(a)
        if payload {
            output.say("PAYLOAD TEST: no automatic stop on motor power (the no-lift cut and the landing above \(fmt("%.0f", maxThr)) % are OFF). A load that is too heavy keeps the motors at full power until you press l (land) or b (stop). Still active: tilt, lost link, battery, lost height data, ceiling, vibration, time limit.")
        }
        output.showKeys(keyLines)
        output.log(header: direct ? Self.directLogHeader : Self.logHeader); let t0 = clock()
        var thr = 0.0; var nudge = (0, 0, 0.0); var landing = false; var note = "press a to arm (link \(d.linkName))"; var tUp = 0.0; var tLine = 0.0; var wasArmed = false; var tArm = 0.0; var rampTo: Double? = nil; var tPrev = clock()
        var alt0: Double? = nil; var tArmed = 0.0
        var tgt = 0.0; var tookOff = false; var tOut = clock(); var tVib = tOut; var tLcmd = 0.0, tLand = 0.0, tStill = 0.0, tDis = 0.0
        var liftSeen = false; var tLow = 0.0   // K42 (D83): seen in the air (median height >= 0.3 m for 0.5 s) since arming
        var upPeak = 0.0; var tHit = -9.0; var clipWas = 0   // D86: fastest climb since arming (EKF); last impact or fall; clipping seen
        var tDesc = -9.0; var tMove = 0.0                     // D89: last time it went down faster than 0.3 m/s; last time it moved up or down (0.2 m/s)
        var tArrow = 0.0; var yaw = (0, 0.0); var tYawK = 0.0
        var touch: TouchSticks? = nil                           // iPhone: the latest stick reading
        var hs: [Double] = []; var tHs = 0.0; var hf: Double? = nil    // hf = median of the last 5 height readings: the barometer jumps at lift-off
        // Direct control (B29)
        let lean = StickShaper.horizontal.withRise(a.leanRise)   // S1 (D84): slower indoors
        var shRoll = lean, shPitch = lean, shYaw = StickShaper.yaw, shVert = StickShaper.vertical
        var vKey = (0, 0.0), tVKey = 0.0                         // w / s held: direction, until when
        var takingOff = false
        var asked = AskedHeight()     // K39: the height ALT_HOLD is heading for (AskedHeight.swift)
        var monitor = FlightMonitor(); var shownWarnings: Set<String> = []
        var p0: Double? = nil
        var e0: Double? = nil        // K43 (D87): the controller's estimate at the same zero as the height
        var climbReq = 0.0, rollReq = 0.0, pitchReq = 0.0, yawReq = 0.0, yawShaped = 0.0
        var end = End.quit

        d.setMode(fm)
        turns: while true {
            let typed = await input.next(timeout: 0.05)
            if typed.interrupt { end = .interrupted; break turns }
            for chunk in typed.keys {
                let keys = Array(chunk.unicodeScalars)
                var i = 0
                while i < keys.count {
                    let k = keys[i]; i += 1
                    var arrow: Unicode.Scalar? = nil
                    if k == "\u{1B}" {                       // swallow the whole escape sequence: its letters are not keys
                        if i < keys.count, keys[i] == "[" || keys[i] == "O" {
                            var j = i + 1
                            while j < keys.count && !("@" <= keys[j] && keys[j] <= "~") { j += 1 }
                            let seq = Array(keys[min(i + 1, keys.count)..<min(j + 1, keys.count)]); i = j + 1
                            if seq.count == 1, ["A", "B", "C", "D"].contains(seq[0]) { arrow = seq[0] }
                        }
                        if arrow == nil { continue }
                    }
                    if let arrow {
                        if d.armed && !landing {
                            let dirv: (Int, Int) = switch arrow { case "A": (0, -1); case "B": (0, 1); case "C": (1, 0); default: (-1, 0) }
                            let nowk = clock()
                            let fresh = dirv != (nudge.0, nudge.1) || nowk - tArrow > 0.25        // a new press, not the key repeating
                            nudge = (dirv.0, dirv.1, max(!fresh ? nudge.2 : 0.0, nowk + (fresh ? a.tap : 0.2))); tArrow = nowk
                        }
                    } else if FlightKeys.has(FlightKeys.yawLeft, k) || FlightKeys.has(FlightKeys.yawRight, k) {
                        if d.armed && !landing {
                            let yd = FlightKeys.has(FlightKeys.yawLeft, k) ? -1 : 1; let nowk = clock()
                            let fresh = yd != yaw.0 || nowk - tYawK > 0.25
                            yaw = (yd, max(!fresh ? yaw.1 : 0.0, nowk + (fresh ? a.tap : 0.2))); tYawK = nowk
                        }
                    } else if FlightKeys.has(FlightKeys.arm, k) {
                        if d.armed {
                        } else if (d.volt ?? 0) < minVolt { note = "battery \(fmt("%.2f", d.volt ?? 0)) V is under \(fmt("%.1f", minVolt)) V: charge it" }
                        else if abs(d.roll) > 10 || abs(d.pitch) > 10 { note = "not level: not arming" }
                        else if hold && d.mode != 2 {
                            d.setMode(2); note = "controller was not in ALT_HOLD: asked for it, press a again"
                        } else if let refusal = d.armRefusal() {
                            note = "not arming: \(refusal)"
                        } else {
                            thr = 0.0; tgt = 0.0; tookOff = false; landing = false; takingOff = false; d.texts.removeAll(); d.setMode(fm); d.arm(); tArm = clock(); note = "arming..."
                        }
                    } else if direct && (FlightKeys.has(FlightKeys.up, k) || FlightKeys.has(FlightKeys.down, k) || FlightKeys.has(FlightKeys.jump, k)) {
                        // Direct: j (or w on the ground) takes off; w / s held = climb / descend; release = hold.
                        let isUp = !FlightKeys.has(FlightKeys.down, k)
                        if d.armed && !landing && isUp && !tookOff {
                            tgt = min(tmax, a.jumpHeight); takingOff = true; note = "taking off to about \(fmt("%.1f", tgt)) m"
                        } else if d.armed && !landing && tookOff && !FlightKeys.has(FlightKeys.jump, k) {
                            if !isUp && takingOff { takingOff = false; note = "take-off stopped: holding" }
                            let vd = isUp ? 1 : -1; let nowk = clock()
                            let fresh = vd != vKey.0 || nowk - tVKey > 0.25
                            vKey = (vd, max(!fresh ? vKey.1 : 0.0, nowk + (fresh ? a.tap : 0.2))); tVKey = nowk
                        }
                    } else if FlightKeys.has(FlightKeys.up, k) {
                        if d.armed && !landing && clock() - tUp > 0.15 {
                            if hold { tgt = min(tmax, tgt <= 0 ? a.jumpHeight : tgt + 0.1); note = "target \(fmt("%.1f", tgt)) m" }   // no slow take-off
                            else { thr = min(maxThr, thr + 1) }
                            tUp = clock()
                        }
                    } else if FlightKeys.has(FlightKeys.jump, k) {
                        if d.armed && !landing && hold { tgt = min(tmax, a.jumpHeight); note = "target \(fmt("%.1f", tgt)) m" }
                        else if d.armed && !landing { rampTo = min(maxThr, a.jump); note = "jump to \(fmt("%.0f", rampTo!)) %" }
                    } else if FlightKeys.has(FlightKeys.down, k) {
                        thr = max(0.0, thr - 2); rampTo = nil
                        if hold && d.armed && !landing {
                            tgt = max(0.0, tgt - 0.1); note = "target \(fmt("%.1f", tgt)) m"
                            if tookOff && tgt < 0.3 { landing = true; note = "landing" }
                        }
                    } else if FlightKeys.has(FlightKeys.land, k) {
                        if d.armed { landing = true; rampTo = nil; note = "landing" }
                    } else if FlightKeys.has(FlightKeys.quit, k) && !d.armed {
                        break turns
                    } else if FlightKeys.has(FlightKeys.stop, k) || (k == FlightKeys.lam && i < keys.count && keys[i] == FlightKeys.alef) {
                        if k == FlightKeys.lam { i += 1 }
                        thr = 0.0; tgt = 0.0; landing = false; rampTo = nil; takingOff = false; await d.stop(); note = "STOP key: motors off"
                    } else if FlightKeys.has(FlightKeys.help, k) {
                        output.showKeys(keyLines)            // screen only: nothing is sent to the drone
                    }
                    // any other key: ignored
                }
            }
            if let sticks = typed.sticks { touch = sticks }
            if typed.focusLost && d.armed && !landing { landing = true; rampTo = nil; note = "\(typed.focusLostReason ?? "window not in front"): landing" }
            d.poll()
            if !d.armed && d.revive(force: false) { note = "no data from the drone: new connection attempt \(d.reconnects)" }
            for x in d.texts { output.say("controller: " + x) }
            d.texts.removeAll()
            let now = clock()
            let fresh = d.alt != nil && now - d.altTime < 1.0
            if d.armed && !wasArmed { alt0 = d.alt; tArmed = now }
            if hold && d.armed && !tookOff && fresh { alt0 = d.alt }      // the controller may re-zero its height when it arms
            if hold && d.armed && tgt > 0 && !landing { tookOff = true }
            let h: Double? = (d.alt != nil && alt0 != nil) ? d.alt! - alt0! : nil
            let flying = hold && d.armed && tookOff
            if fresh, let h, d.altTime != tHs { hs.append(h); tHs = d.altTime; if hs.count > 5 { hs.removeFirst(hs.count - 5) } }
            hf = (!hs.isEmpty && fresh && h != nil) ? hs.sorted()[hs.count / 2] : nil
            // D86: in the air needs a real climb too (B32: on the floor the EKF climb drifted to 0.12 m/s, the lift-off
            // reached 0.50; F4: the barometer read +0.52 m with the aircraft standing) and motors under the no-lift limit.
            if flying { upPeak = Swift.max(upPeak, d.climb) }
            if !flying || hf == nil || hf! < 0.3 || upPeak < 0.25 || Double(d.out ?? 0) > a.liftMax { tLow = now }
            else if now - tLow >= 0.5 { liftSeen = true }
            // D86: a hit or a fall (vibration over the touchdown level, new clipping, falling faster than 1 m/s) and then low:
            // back on the floor, so the no-lift cut works again (K42 had kept it off after any lift).
            if flying && ((d.vib ?? 0) > a.touchVib || d.clip > clipWas || d.climb < -1.0) { tHit = now }
            clipWas = d.clip
            // D89: a height reading or a tilt alone is no proof of the floor. Contact needs a downward movement (a descent
            // or a fall) that has just stopped, and with it an impact or a landing under way; the height comes on top.
            if flying && d.climb < -0.3 { tDesc = now }
            if !flying || abs(d.climb) >= 0.2 { tMove = now }
            let ended = now - tDesc < 2.0 && abs(d.climb) < 0.15
            if liftSeen, let hf, hf < 0.3, now - tHit < 2.0, ended { liftSeen = false }
            let floor = !tookOff || (ended && (landing || now - tHit < 2.0))
            let tiltLim = (hold && floor) ? 20.0 : a.maxTilt   // on the floor a tilt is a tip-over; in the air 35 deg is lost control
            if !flying || Double(d.out ?? 0) <= maxThr { tOut = now }
            if !flying || (d.vib ?? 0) <= 60 { tVib = now }
            if d.armed {
                if !wasArmed { note = "ARMED" }
                if max(abs(d.roll), abs(d.pitch)) > tiltLim {
                    let tilt = max(abs(d.roll), abs(d.pitch)); thr = 0.0; rampTo = nil; await d.stop(); note = "STOP: tilt \(fmt("%.0f", tilt)) deg (limit \(fmt("%.0f", tiltLim)))"   // K47: the angle that tripped it
                } else if now - max(d.heartbeatTime, d.receiveTime) > 2 || now - d.heartbeatTime > 5 {
                    // Lost link: land, never cut (B19). If nothing arrives there either, the controller lands by its own failsafe.
                    if !landing {
                        landing = true; rampTo = nil
                        note = "link lost (\(now - max(d.heartbeatTime, d.receiveTime) > 2 ? "nothing heard for 2 s" : "no heartbeat for 5 s")): landing, motors NOT cut"
                    }
                    if d.revive(force: false) { note = "link lost: landing, motors NOT cut - new connection attempt \(d.reconnects)" }
                } else if Self.or99(d.volt) < 10.0 && !landing {
                    landing = true; rampTo = nil; note = "battery under 10.0 V: landing"
                } else if a.maxTime > 0 && now - tArmed > a.maxTime && !landing {
                    landing = true; rampTo = nil; note = "time limit \(fmt("%.0f", a.maxTime)) s: landing"
                } else if hold && d.mode == 9 && !landing {
                    landing = true; note = "controller is landing by itself" + (Self.or99(d.volt) < 10.6 ? ": battery under 10.5 V for 10 s" : " (one of its failsafes)")
                } else if flying && !landing && !payload && !liftSeen && (hf == nil || hf! < 0.3) && Double(d.out ?? 0) > a.liftMax && now - tMove >= 0.5 {   // D89: and not moving for 0.5 s
                    let out = d.out ?? 0; thr = 0.0; tgt = 0.0; await d.stop(); note = "STOP: no lift at \(out) % motor command (normal lift-off is about 40 %): motors off"
                } else if flying && !landing {
                    if !fresh || hf == nil { landing = true; note = "height data lost: landing" }
                    else if hf! > a.ceiling + 0.5 { landing = true; note = "\(fmt("%.1f", hf!)) m, 0.5 m over the ceiling: landing" }
                    else if !payload && now - tOut > 1.0 { landing = true; note = "motor output \(d.out ?? 0) % over the limit for 1 s: landing" }
                    else if now - tVib > 1.0 { landing = true; note = "vibration over 60 for 1 s: landing" }
                    else if payload && (d.out ?? 0) >= 70 { note = "MOTORS \(d.out ?? 0) %: little reserve left - l lands, b stops" }   // screen only
                    else if payload && note.hasPrefix("MOTORS ") { note = "target \(fmt("%.1f", tgt)) m" }
                }
            } else if wasArmed {
                thr = 0.0; tgt = 0.0; tookOff = false; landing = false; takingOff = false; liftSeen = false; upPeak = 0.0; tHit = -9.0; tDesc = -9.0
                if !note.contains("STOP") { note = "disarmed" }
            } else if note == "arming..." && now - tArm > 3 {
                note = "arming refused (see the controller lines above)"
            }
            wasArmed = d.armed
            var baroH: Double? = nil
            var estH: Double? = nil
            if direct {
                // K43 (D87): the controller's own estimate, zeroed like the height (at arming, again until the take-off).
                let eFresh = a.heightEstimate && d.hudAlt != nil && now - d.hudAltTime < 1.0
                if d.armed && !tookOff && eFresh { e0 = d.hudAlt }
                if !d.armed { e0 = nil }
                if eFresh, let e = d.hudAlt, let e0 { estH = e - e0 }
                // Barometer alone, from the pressure on the ground just before take-off (hypsometric formula).
                let pFresh = d.pressure != nil && now - d.pressureTime < 1.0
                if d.armed && !tookOff && pFresh { p0 = d.pressure }
                if !d.armed { p0 = nil }
                if let p = d.pressure, let p0, pFresh, p > 0, p0 > 0 { baroH = 44330.0 * (1 - pow(p / p0, 1 / 5.255)) }
                let reading = FlightMonitor.Reading(time: now, armed: d.armed, airborne: tookOff && !landing, landing: landing, height: fresh ? h : nil,
                                                    baroHeight: baroH, yaw: d.yaw, yawCommand: yawShaped, motorOutput: d.out, motors: d.motors,
                                                    ekfFlags: d.ekfFlags, sensors: d.sensorBits, stillFor: now - tMove)
                switch monitor.update(reading) {
                case .stop(let why) where d.armed:
                    thr = 0.0; tgt = 0.0; takingOff = false; await d.stop(); note = why
                case .land(let why) where d.armed && !landing:
                    landing = true; takingOff = false; note = why
                default: break
                }
                for w in monitor.warnings where !shownWarnings.contains(w) { output.say("WARNING: " + w) }
                shownWarnings = Set(monitor.warnings)
                if !d.armed { shRoll.reset(); shPitch.reset(); shYaw.reset(); shVert.reset(); vKey = (0, 0.0) }
            }
            if landing && !hold {
                thr = max(0.0, thr - 15 * 0.05)
                if thr <= 0 && d.armed { d.disarm() }
            }
            if !d.armed || landing { rampTo = nil }
            // Touch sticks: only while fresh, armed and not landing; never on the ground in height hold (as yaw).
            if let t = touch, !t.isFresh(at: now) { touch = nil }
            let touchNow: TouchSticks? = (touch != nil && d.armed && !landing) ? touch : nil
            if direct, let t = touchNow, t.vertical > 0.5, !tookOff, !landing {
                tgt = min(tmax, a.jumpHeight); takingOff = true; tookOff = true; note = "taking off to about \(fmt("%.1f", tgt)) m"
            }
            if !direct, let t = touchNow, abs(t.vertical) > 0.05 {
                let dt = max(0, min(0.2, now - tPrev))
                if hold {
                    if tookOff { tgt = min(tmax, max(0.3, tgt + t.vertical * a.climb * dt)); note = "target \(fmt("%.1f", tgt)) m" }   // land with l
                } else {
                    rampTo = nil; thr = max(0.0, min(maxThr, thr + t.vertical * 10 * dt))     // 10 % per second at full stick
                }
            }
            if let target = rampTo {              // jump key: reach the target in about one second, not in one step
                thr = min(target, thr + a.jump * min(0.2, now - tPrev))
                if thr >= target { rampTo = nil }
            }
            let dtTurn = max(0, min(0.2, now - tPrev))
            tPrev = now
            if !d.armed { thr = 0.0 }
            var (rx, py, until) = nudge
            if now > until || !d.armed { rx = 0; py = 0 }
            _ = until
            let (tr, tp) = (d.armed && (thr > 0 || (hold && tookOff))) ? (a.trimRoll, a.trimPitch) : (0.0, 0.0)   // arming needs neutral sticks
            var pwm = Self.int(1000 + thr * 10)
            let yd = (now <= yaw.1 && d.armed && !landing && (thr > 0 || (hold && tookOff))) ? yaw.0 : 0   // never on the ground: a yaw stick there is the arm / disarm gesture
            if hold {
                if !landing { tLand = 0.0 }
                if !d.armed || !(tookOff || landing) {
                    pwm = 1000                                   // on the ground: stick at the bottom
                } else if landing {
                    if d.mode != 9 && now - tLcmd > 1.0 { d.setMode(9); tLcmd = now }      // LAND: 0.5 m/s down, disarms by itself
                    if tLand == 0 { tLand = now; tStill = now }
                    if abs(d.climb) > 0.15 { tStill = now }
                    let down = now - tStill > 2.0 && (hf == nil || hf! < 0.3 || now - tLand > 10)
                    pwm = down ? 1000 : ratePWM(-0.4)            // if LAND was refused, ALT_HOLD still comes down at 0.4 m/s
                    if down && now - tDis > 1.0 { d.disarm(); tDis = now }                 // not forced: refused unless landed
                    if now - tLand > 0.7 && (d.vib ?? 0) > a.touchVib && ended && (hf == nil || hf! < 0.5 || now - tLand > 4) {   // D89: the descent has stopped
                        pwm = 1000; await d.stop(); note = "STOP: touchdown (vibration \(fmt("%.0f", d.vib ?? 0))): motors off"   // 2026-12-08: it tipped over 0.3 s after the bump
                    }
                } else if direct {
                    // B29: a climb rate from the pilot, nothing else. Released = the stick middle = ALT_HOLD holds.
                    let keyV = now <= vKey.1 ? Double(vKey.0) : 0.0
                    let touchV = (touchNow != nil && tookOff) ? touchNow!.vertical : 0.0
                    let shaped = shVert.step(takingOff ? 0 : (abs(touchV) > 0.02 ? touchV : keyV), dt: dtTurn)
                    var v = shaped > 0 ? shaped * a.climb : shaped * a.descent
                    if takingOff {
                        if let hf, hf >= tgt - a.takeoffLead { takingOff = false; note = "take-off done: holding about \(fmt("%.1f", tgt)) m" }
                        else { v = hf == nil ? 0.0 : a.takeoffClimb }
                    }
                    if let hf {
                        let top = asked.top(measured: hf)
                        if asked.stopsClimb(v, measured: hf, ceiling: a.ceiling) {
                            v = 0
                            // a take-off ended by the ceiling hands over, or the vertical stick would stay dead
                            if takingOff { takingOff = false }
                            if !note.hasPrefix("at the ceiling") { note = "at the ceiling (\(fmt("%.1f", a.ceiling)) m): climb stopped" + (top > hf + 0.1 ? ", still rising to about \(fmt("%.1f", top)) m" : "") }
                        }
                        else if note.hasPrefix("at the ceiling") && v <= 0 && top < a.ceiling - 0.3 { note = "holding" }
                        if hf > a.ceiling + 0.2 { v = min(v, -0.2); note = "over the ceiling: coming down" }
                        if v < 0 && hf < 0.25 && !takingOff { landing = true; note = "low: landing" }    // LAND touches down at its own slow rate
                    }
                    asked.advance(v, dt: dtTurn, measured: hf, measuredClimb: d.climb, now: now)
                    climbReq = v
                    pwm = landing ? ratePWM(-0.4) : ratePWM(v)
                } else {
                    var v = hf != nil ? max(-0.4, min(a.climb, a.gain * (tgt - hf!))) : 0.0
                    if let hf, abs(tgt - hf) < 0.08 { v = 0.0 }      // close enough: stick in the middle, the controller holds
                    if let hf, hf > a.ceiling + 0.2 { v = min(v, -0.3); note = "0.2 m over the ceiling: pushing down" }
                    else if note.hasPrefix("0.2 m over") { note = "target \(fmt("%.1f", tgt)) m" }
                    pwm = ratePWM(v)
                }
            }
            if direct && (landing || !tookOff || !d.armed) { climbReq = 0; asked.reset() }
            var rollIn = Double(rx), pitchIn = Double(py), yawIn = Double(yd)
            if let t = touchNow, thr > 0 || (hold && tookOff) {
                if abs(t.roll) > 0.02 || abs(t.pitch) > 0.02 { rollIn = t.roll; pitchIn = -t.pitch }
                if abs(t.yaw) > 0.02 { yawIn = t.yaw }
            }
            if direct {
                // B29: gradual requests; nothing on the ground, while taking off below 0.3 m, or while landing.
                let free = d.armed && tookOff && !landing && !(takingOff && (hf ?? 0) < 0.3)
                let keyYaw = (now <= yaw.1 && free) ? Double(yaw.0) : 0.0
                let touchYaw = (touchNow != nil && free) ? touchNow!.yaw : 0.0
                rollIn = shRoll.step(free ? rollIn : 0, dt: dtTurn)
                pitchIn = shPitch.step(free ? pitchIn : 0, dt: dtTurn)
                yawShaped = shYaw.step(abs(touchYaw) > 0.02 ? touchYaw : keyYaw, dt: dtTurn)
                yawIn = yawShaped
                rollReq = rollIn * a.tilt; pitchReq = pitchIn * a.tilt; yawReq = yawIn * a.yawRate
            }
            let stickRoll = 1500 + off(rollIn * a.tilt + tr), stickPitch = 1500 + off(pitchIn * a.tilt + tp), stickYaw = 1500 + yoff(yawIn * a.yawRate)
            func cmd(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : fmt("%.2f", v) }
            do {
                try d.override(roll: stickRoll, pitch: stickPitch, throttle: pwm, yaw: stickYaw)
            } catch {
                if d.revive(force: true) && !landing { note = "link restarted" }
            }
            // Direct control has no height target once airborne (the controller holds the height): target_m is 0 there, so no
            // target line is drawn; during the take-off it is the take-off height the app climbs towards.
            let directCols = !direct ? "" : "\(d.yaw.map { fmt("%.1f", $0) } ?? ""),\((0..<4).map { i in d.motors.map { String($0[i]) } ?? "" }.joined(separator: ",")),"
                + "\(baroH.map { fmt("%.2f", $0) } ?? ""),\(fmt("%.2f", climbReq)),\(estH.map { fmt("%.2f", $0) } ?? ""),"
            output.log(row: "\(fmt("%.2f", now - t0)),\(d.armed ? 1 : 0),\(fmt("%.1f", hold ? Double(d.out ?? 0) : thr)),\(fmt("%.1f", d.roll)),\(fmt("%.1f", d.pitch)),\(fmt("%.2f", d.volt ?? 0)),\(cmd(rollIn)),\(cmd(pitchIn)),"
                + "\(h == nil ? "" : fmt("%.2f", h!)),\(fmt("%.2f", d.climb)),\(d.vib == nil ? "" : fmt("%.1f", d.vib!)),\(d.clip),\(d.mode.map { String($0) } ?? "None"),\(fmt("%.1f", direct && !takingOff ? 0.0 : tgt)),\(pwm),\(cmd(yawIn)),"
                + directCols + note.replacingOccurrences(of: ",", with: ";"))
            var snapshot = FlightSnapshot()
            snapshot.time = now - t0; snapshot.armed = d.armed; snapshot.mode = d.mode; snapshot.hold = hold; snapshot.landing = landing; snapshot.tookOff = tookOff
            snapshot.throttle = thr; snapshot.target = tgt; snapshot.height = h; snapshot.climb = d.climb; snapshot.volt = d.volt; snapshot.vibration = d.vib
            snapshot.roll = d.roll; snapshot.pitch = d.pitch; snapshot.motorOutput = d.out
            snapshot.stickRoll = stickRoll; snapshot.stickPitch = stickPitch; snapshot.stickThrottle = pwm; snapshot.stickYaw = stickYaw
            snapshot.note = note; snapshot.linkName = d.linkName; snapshot.sticksRead = d.sticksRead
            if direct {
                snapshot.direct = true; snapshot.takingOff = takingOff; snapshot.climbRequest = climbReq
                snapshot.rollRequest = rollReq; snapshot.pitchRequest = pitchReq; snapshot.yawRequest = yawReq
                snapshot.heading = d.yaw; snapshot.headingDrift = monitor.headingDrift; snapshot.headingChange = monitor.headingChange
                snapshot.baroHeight = baroH; snapshot.motors = d.motors; snapshot.warnings = monitor.warnings
                snapshot.estimate = estH; snapshot.estimateOn = a.heightEstimate
            }
            output.turn(snapshot)
            if now - tLine > 0.2 {
                output.status("\(d.armed ? "ARMED   " : "disarmed")  \(hold ? (direct ? "asked \(fmt("%+5.2f", climbReq)) m/s" : "target \(fmt("%.1f", tgt)) m") + "  motors \(fmt("%2ld", d.out ?? 0)) %" : "thr \(fmt("%2.0f", thr)) %")  height \(h == nil ? "  ?  " : fmt("%+5.2f", h!)) m  "
                    + "\(fmt("%.2f", d.volt ?? 0)) V  vib \(d.vib == nil ? " ? " : fmt("%3.0f", d.vib!))  roll \(fmt("%+5.1f", d.roll))  pitch \(fmt("%+5.1f", d.pitch))  | \(note)")
                tLine = now
            }
        }
        // `finally` of fly_keys.py: always zero throttle + forced disarm, then hand the sticks back.
        await d.stop()
        await d.release()
        return end
    }
}
