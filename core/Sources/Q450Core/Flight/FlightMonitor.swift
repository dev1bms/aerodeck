import Foundation

// SENSOR HEALTH AND HEADING MONITOR of direct control (decision B29 / D75).
//
// It reads what the aircraft reports each turn and says what it sees. It never steers: a drift is shown and recorded,
// not corrected (the brief: deviations are found and explained, not hidden). Three failures end the flight the way
// the loop's own checks do: a vital sensor or the estimator gone bad lands; a height estimate below the floor while
// the motors run hard on the floor stops the motors (the 10:41 runaway, docs/AERODECK_DATAFLASH_FINDINGS.md section 6).

public struct FlightMonitor: Sendable {
    /// What the loop knows in one turn.
    public struct Reading: Sendable {
        public var time: Double
        public var armed: Bool
        /// Taken off (direct control: the take-off started) and not on the ground.
        public var airborne: Bool
        public var landing: Bool
        /// Height of the controller's estimate above the start, m (message 33).
        public var height: Double?
        /// Height from the barometer alone above the start, m (SCALED_PRESSURE), nil when old.
        public var baroHeight: Double?
        public var yaw: Double?
        /// The yaw request this turn, -1...1 (0 = no turn asked).
        public var yawCommand: Double
        /// Motor command in percent (VFR_HUD) and the four outputs in PWM.
        public var motorOutput: Int?
        public var motors: [Int]?
        public var ekfFlags: UInt16?
        public var sensors: SensorBits?
        /// D89: seconds since the controller's climb rate last reached 0.2 m/s up or down (0 before the take-off).
        public var stillFor: Double

        public init(time: Double, armed: Bool, airborne: Bool, landing: Bool, height: Double?, baroHeight: Double?, yaw: Double?, yawCommand: Double,
                    motorOutput: Int?, motors: [Int]?, ekfFlags: UInt16?, sensors: SensorBits?, stillFor: Double = 0) {
            self.time = time; self.armed = armed; self.airborne = airborne; self.landing = landing; self.height = height; self.baroHeight = baroHeight
            self.yaw = yaw; self.yawCommand = yawCommand; self.motorOutput = motorOutput; self.motors = motors; self.ekfFlags = ekfFlags; self.sensors = sensors
            self.stillFor = stillFor
        }
    }

    public enum Action: Sendable, Equatable {
        case none
        case land(String)
        case stop(String)
    }

    // Thresholds, with where they come from.
    /// Heading change without a yaw request that counts as turning by itself: 25 deg in 5 s. The real aircraft turned
    /// 40-150 deg in 10-20 s with the compass interference (F1); SITL with the gyro only: under 1 deg in 24 s.
    public static let turnLimit = 25.0, turnWindow = 5.0
    /// Estimate vs barometer: 1.0 m for 1.5 s (the propeller air moved the barometer 0.5-0.9 m near the floor, F4).
    public static let heightGap = 1.0, heightGapTime = 1.5
    /// The 10:41 pattern: estimate under -0.7 m, barometer under 0.5 m, motors at 55 % or more, for 0.7 s.
    public static let floorEstimate = -0.7, floorBaro = 0.5, floorMotor = 55, floorTime = 0.7
    /// D89: indoors the estimate and the barometer are the same sensor (D82), so the floor also needs no vertical movement
    /// for 0.5 s while the motors push (in the air that output would make it climb).
    public static let floorStill = 0.5
    /// A vital sensor or the estimator bad for 1 s: land.
    public static let badTime = 1.0
    /// A motor output at 1950 or more for 1 s: no reserve left.
    public static let fullOutput = 1950, fullTime = 1.0

    // SYS_STATUS bits (MAV_SYS_STATUS_SENSOR) and EKF_STATUS_REPORT flags (ESTIMATOR_STATUS_FLAGS).
    static let gyroBit: UInt32 = 0x01, accelBit: UInt32 = 0x02, compassBit: UInt32 = 0x04, baroBit: UInt32 = 0x08
    static let ekfAttitude: UInt16 = 0x0001, ekfVertical: UInt16 = 0x0020

    /// Lines that are true now, most serious first.
    public private(set) var warnings: [String] = []
    /// Heading change since the last yaw request, deg (nil before take-off or without a heading).
    public private(set) var headingDrift: Double?
    /// Heading change since take-off, deg.
    public private(set) var headingChange: Double?

    private var unwrapped: Double?
    private var lastYaw: Double?
    private var takeoffHeading: Double?
    private var quietFrom: Double?
    private var quietHeading: Double?
    private var history: [(t: Double, h: Double)] = []
    private var gapSince: Double?
    private var floorSince: Double?
    private var badSince: [String: Double] = [:]
    private var fullSince: [Int: Double] = [:]

    public init() {}

    private mutating func lasting(_ key: String, _ condition: Bool, _ now: Double, _ time: Double) -> Bool {
        guard condition else { badSince[key] = nil; return false }
        if badSince[key] == nil { badSince[key] = now }
        return now - badSince[key]! >= time
    }

    public mutating func update(_ r: Reading) -> Action {
        var lines: [String] = []
        var action = Action.none
        let now = r.time

        // Heading: unwrap, then compare with the heading when the last yaw request ended.
        if let yaw = r.yaw, yaw.isFinite {
            if let last = lastYaw, let u = unwrapped {
                var d = yaw - last
                while d > 180 { d -= 360 }
                while d < -180 { d += 360 }
                unwrapped = u + d
            } else {
                unwrapped = yaw
            }
            lastYaw = yaw
        }
        if r.armed && r.airborne, let u = unwrapped {
            if takeoffHeading == nil { takeoffHeading = u }
            headingChange = u - takeoffHeading!
            if abs(r.yawCommand) > 0.01 || r.landing {
                quietFrom = nil; quietHeading = nil; history.removeAll(); headingDrift = nil
            } else {
                if quietFrom == nil { quietFrom = now; quietHeading = u }
                if now - quietFrom! >= 1.0 {          // the turn asked for has stopped by then (SITL overrun about 8 deg in 1 s)
                    headingDrift = u - quietHeading!
                    history.append((now, u))
                    history.removeAll { now - $0.t > Self.turnWindow }
                    if let first = history.first, now - first.t >= Self.turnWindow * 0.8, abs(u - first.h) > Self.turnLimit {
                        lines.append("turning by itself: \(fmt("%+.0f", u - first.h)) deg in \(fmt("%.0f", now - first.t)) s without a yaw command (compass or motor torque)")
                    }
                } else {
                    quietHeading = u
                }
            }
        } else if !r.armed {
            takeoffHeading = nil; quietFrom = nil; quietHeading = nil; history.removeAll(); headingDrift = nil; headingChange = nil
        }

        // Height: the estimate against the barometer.
        if r.armed, let h = r.height, let b = r.baroHeight {
            if (r.airborne || r.landing) && abs(h - b) > Self.heightGap {
                if gapSince == nil { gapSince = now }
                if now - gapSince! >= Self.heightGapTime {
                    lines.append("height estimate \(fmt("%.1f", h)) m, barometer \(fmt("%.1f", b)) m: they disagree")
                }
            } else {
                gapSince = nil
            }
            if h < Self.floorEstimate && b < Self.floorBaro && (r.motorOutput ?? 0) >= Self.floorMotor && r.stillFor >= Self.floorStill {
                if floorSince == nil { floorSince = now }
                if now - floorSince! >= Self.floorTime {
                    action = .stop("STOP: height estimate \(fmt("%.1f", h)) m below the floor while the barometer reads \(fmt("%.1f", b)) m and the motors run at \(r.motorOutput ?? 0) %: motors off")
                }
            } else {
                floorSince = nil
            }
        } else {
            gapSince = nil; floorSince = nil
        }

        // Sensors and the estimator.
        if r.armed && (r.airborne || r.landing) {
            if let s = r.sensors {
                for (bit, name) in [(Self.gyroBit, "gyro"), (Self.accelBit, "accelerometer"), (Self.baroBit, "barometer")] {
                    if lasting(name, s.failing(bit), now, Self.badTime) {
                        if action == .none { action = .land("\(name) not healthy: landing") }
                        lines.append("\(name) NOT HEALTHY")
                    }
                }
                if s.failing(Self.compassBit) { lines.append("compass not healthy (heading may wander)") }
            }
            if let f = r.ekfFlags {
                if lasting("ekf-attitude", f & Self.ekfAttitude == 0, now, Self.badTime) {
                    if action == .none { action = .land("estimator lost the attitude: landing") }
                    lines.append("estimator: no attitude")
                }
                if lasting("ekf-height", f & Self.ekfVertical == 0, now, Self.badTime) {
                    if action == .none { action = .land("estimator lost the height: landing") }
                    lines.append("estimator: no height")
                }
            }
            if let m = r.motors, m.count == 4 {
                for (i, v) in m.enumerated() {
                    if v >= Self.fullOutput {
                        if fullSince[i] == nil { fullSince[i] = now }
                        if now - fullSince[i]! >= Self.fullTime { lines.append("motor \(i + 1) at full output: no reserve") }
                    } else {
                        fullSince[i] = nil
                    }
                }
            }
        } else {
            badSince.removeAll(); fullSince.removeAll()
        }

        warnings = lines
        return action
    }
}
