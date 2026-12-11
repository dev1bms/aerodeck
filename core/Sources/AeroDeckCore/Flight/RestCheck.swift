import Foundation

// Calibration advisor (B29 "Intelligent Calibration", decision D75). Twenty seconds of the read-only telemetry with the
// aircraft disarmed and still on the floor, then a plain verdict per sensor: what was measured, whether it is fine, and
// which calibration would fix it. It never calibrates and never writes a parameter: the calibrations stay the pilot's
// own steps with the project's tools (`firmware/tools/mav_level.py`, `mav_compass_cal.py`) or a restart, so nothing
// is changed on the controller without Belal's approval. Only what the sensors report is judged; a surface that was
// not checked with a spirit level is not used to judge the level.

public struct RestCheck: Sendable {
    public static let duration: TimeInterval = 20

    public enum Level: Int, Sendable, Comparable {
        case ok, advice, problem
        public static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }

    /// Which fix a finding points to.
    public enum Fix: String, Sendable {
        case none
        case restartStill = "restart the controller with the aircraft still"
        case level = "level calibration (firmware/tools/mav_level.py HOST --set)"
        case accelerometer = "full accelerometer calibration (six sides)"
        case compass = "compass calibration (firmware/tools/mav_compass_cal.py HOST)"
        case baroCover = "cover the barometer with open-cell foam, away from light and airflow"
        case waitWarm = "wait for the board to warm up, then check again"
        case repeatCheck = "repeat the check"
        case hardware = "inspect the sensor and its wiring before any flight"
    }

    public struct Finding: Identifiable, Sendable, Equatable {
        public var id: String
        public var level: Level
        public var title: String
        public var evidence: String
        public var fix: Fix
    }

    // The thresholds, with their reason.
    /// Roll or pitch range during the check above this: the aircraft was touched or stood on something soft.
    static let movedRange = 1.0
    /// Mean roll or pitch on a surface checked level: ArduPilot's level calibration leaves well under 0.5°.
    static let levelAdvice = 1.0, levelProblem = 3.0
    /// |acceleration| at rest is 1 g; a calibrated accelerometer is within about 0.02 g.
    static let accelAdvice = 0.03, accelProblem = 0.08
    /// Gyro bias left after the start-up calibration is a few hundredths of a °/s when the aircraft was still.
    static let gyroAdvice = 0.3, gyroProblem = 1.0
    /// Heading change at rest (no compass indoors): above 1° in 20 s (3°/min) the heading creeps in flight.
    static let yawAdvice = 1.0
    /// Barometer noise and drift at rest, metres (1 hPa is about 8.4 m near sea level).
    static let baroNoiseAdvice = 0.10, baroDriftAdvice = 0.5
    static let metresPerHPa = 8.4
    /// Earth's field is 250-650 mGauss; well outside means interference or a bad calibration.
    static let fieldLow = 150.0, fieldHigh = 850.0

    public private(set) var start: Date?
    private var lastAttitude: Date?, lastIMU: Date?, lastPressure: Date?
    private var rolls: [Double] = [], pitches: [Double] = [], yaws: [Double] = []
    private var accel: [[Double]] = [], gyro: [[Double]] = [], field: [Double] = []
    private var pressures: [(t: Double, hPa: Double)] = []
    private var baroTemps: [Double] = []
    private var clippingStart: UInt64?, clippingEnd: UInt64?
    private var armedSeen = false
    private var failing: Set<String> = []
    private var ekfAttitude = true, ekfVertical = true, ekfSeen = false

    public init() {}

    public func progress(at now: Date) -> Double {
        guard let s = start else { return 0 }
        return min(1, now.timeIntervalSince(s) / Self.duration)
    }

    public func isComplete(at now: Date) -> Bool { progress(at: now) >= 1 }

    /// One look at the telemetry; call it a few times a second. Each reading is used once (by its time).
    public mutating func add(_ t: TelemetryState, at now: Date) {
        if start == nil { start = now }
        guard !isComplete(at: now) || start == now else { return }
        if t.isArmed == true { armedSeen = true }
        if let a = t.attitude, a.at != lastAttitude {
            lastAttitude = a.at
            rolls.append(a.value.roll); pitches.append(a.value.pitch)
            var y = a.value.yaw
            if let prev = yaws.last { while y - prev > 180 { y -= 360 }; while y - prev < -180 { y += 360 } }
            yaws.append(y)
        }
        if let i = t.inertial, i.at != lastIMU {
            lastIMU = i.at
            if i.value.acceleration.count == 3 { accel.append(i.value.acceleration) }
            if i.value.rotation.count == 3 { gyro.append(i.value.rotation) }
            if i.value.magneticField.count == 3 {
                let m = i.value.magneticField
                let b = (m[0] * m[0] + m[1] * m[1] + m[2] * m[2]).squareRoot()
                if b > 0 { field.append(b) }
            }
        }
        if let p = t.pressure, p.at != lastPressure, (300...1200).contains(p.value), let s = start {
            lastPressure = p.at
            pressures.append((p.at.timeIntervalSince(s), p.value))
            if let temp = t.barometerTemperature?.value { baroTemps.append(temp) }
        }
        if let v = t.vibration?.value {
            if clippingStart == nil { clippingStart = v.clipping }
            clippingEnd = v.clipping
        }
        if let s = t.sensors?.value { failing.formUnion(s.failing) }
        if let e = t.estimator?.value {
            ekfSeen = true
            ekfAttitude = ekfAttitude && e.attitudeOK
            ekfVertical = ekfVertical && e.verticalPositionOK
        }
    }

    /// The verdict. `levelSurface`: the pilot checked the floor under the aircraft with a spirit level.
    public func findings(levelSurface: Bool) -> [Finding] {
        var out: [Finding] = []
        func add(_ id: String, _ level: Level, _ title: String, _ evidence: String, _ fix: Fix = .none) {
            out.append(Finding(id: id, level: level, title: title, evidence: evidence, fix: fix))
        }
        if armedSeen {
            add("armed", .problem, "The motors were armed during the check", "a rest check needs the aircraft disarmed", .repeatCheck)
            return out
        }
        guard rolls.count >= 20 else {
            add("data", .problem, "Not enough readings", "\(rolls.count) attitude readings in the check: is the read-only link up?", .repeatCheck)
            return out
        }
        let rollRange = (rolls.max() ?? 0) - (rolls.min() ?? 0), pitchRange = (pitches.max() ?? 0) - (pitches.min() ?? 0)
        if max(rollRange, pitchRange) > Self.movedRange {
            add("moved", .problem, "The aircraft moved during the check",
                String(format: "roll changed %.1f°, pitch %.1f° (still: under %.1f°)", rollRange, pitchRange, Self.movedRange), .repeatCheck)
            return out
        }

        // Sensors the controller itself reports.
        let vital = failing.intersection(["Gyro", "Accelerometer", "Barometer", "AHRS"])
        if !vital.isEmpty {
            add("health", .problem, "The controller reports a failing sensor", vital.sorted().joined(separator: ", ") + " not healthy", .hardware)
        }
        if failing.contains("Compass") {
            add("compass.health", .advice, "Compass not healthy",
                "the controller reports the compass not healthy: indoors with COMPASS_USE=0 it is not used; outdoors it must be repaired first (K28)", .hardware)
        }
        if ekfSeen && !(ekfAttitude && ekfVertical) {
            add("ekf", .problem, "Estimator not settled", "the EKF's attitude or height estimate was not good during the check", .repeatCheck)
        }

        // Level.
        let roll = mean(rolls), pitch = mean(pitches), tilt = max(abs(roll), abs(pitch))
        let levelText = String(format: "at rest the controller reads roll %+.1f°, pitch %+.1f°", roll, pitch)
        if !levelSurface {
            add("level", .ok, "Level not judged", levelText + "; check the floor with a spirit level and tick it to judge the level")
        } else if tilt > Self.levelProblem {
            add("level", .problem, "Badly out of level", levelText + String(format: " on a level floor (more than %.0f°)", Self.levelProblem), .accelerometer)
        } else if tilt > Self.levelAdvice {
            add("level", .advice, "Slightly out of level", levelText + String(format: " on a level floor (more than %.0f°): it will lean and drift that way", Self.levelAdvice), .level)
        } else {
            add("level", .ok, "Level", levelText + " on a level floor")
        }

        // Accelerometer scale.
        if accel.count >= 10 {
            let g = mean(accel.map { ($0[0] * $0[0] + $0[1] * $0[1] + $0[2] * $0[2]).squareRoot() })
            let off = abs(g - 1)
            let text = String(format: "measures %.3f g at rest (should be 1.000 g)", g)
            if off > Self.accelProblem { add("accel", .problem, "Accelerometer far off", text, .accelerometer) }
            else if off > Self.accelAdvice { add("accel", .advice, "Accelerometer slightly off", text + ": height and level suffer", .accelerometer) }
            else { add("accel", .ok, "Accelerometer", text) }
        } else {
            add("accel", .advice, "Accelerometer not measured", "\(accel.count) raw IMU readings (needs 10)", .repeatCheck)
        }

        // Gyro bias.
        if gyro.count >= 10 {
            let bias = (0..<3).map { axis in mean(gyro.map { $0[axis] }) }
            let worst = bias.map(abs).max() ?? 0
            let text = String(format: "reads %+.2f / %+.2f / %+.2f °/s while still", bias[0], bias[1], bias[2])
            if worst > Self.gyroProblem { add("gyro", .problem, "Gyro reads turning while still", text, .restartStill) }
            else if worst > Self.gyroAdvice { add("gyro", .advice, "Gyro slightly off", text + ": it was probably moved while the controller started", .restartStill) }
            else { add("gyro", .ok, "Gyro", text) }
        }

        // Heading at rest.
        if let first = yaws.first, let last = yaws.last {
            let change = last - first
            let text = String(format: "heading changed %+.1f° in %.0f s at rest", change, Self.duration)
            if abs(change) > Self.yawAdvice {
                add("heading", .advice, "Heading creeps at rest", text + ": in flight it turns slowly by itself; restart still, and outdoors calibrate the compass",
                    failing.contains("Compass") ? .restartStill : .compass)
            } else { add("heading", .ok, "Heading steady", text) }
        }

        // Barometer.
        if pressures.count >= 6 {
            let ts = pressures.map(\.t), hs = pressures.map { -($0.hPa - pressures[0].hPa) * Self.metresPerHPa }
            let (slope, residual) = fit(ts, hs)
            let noise = residual, drift = slope * 60
            let temp = baroTemps.count >= 2 ? String(format: ", board %.1f→%.1f °C", baroTemps.first!, baroTemps.last!) : ""
            let text = String(format: "height noise %.2f m, drift %+.2f m/min over %d readings%@", noise, drift, pressures.count, temp)
            if abs(drift) > Self.baroDriftAdvice {
                add("baro", .advice, "Barometer drifting", text + ": the height hold will slowly climb or sink", .waitWarm)
            } else if noise > Self.baroNoiseAdvice {
                add("baro", .advice, "Barometer noisy", text, .baroCover)
            } else { add("baro", .ok, "Barometer", text) }
        } else {
            add("baro", .advice, "Barometer not measured", "\(pressures.count) pressure readings (needs 6; one comes every 2 s)", .repeatCheck)
        }

        // Compass field strength.
        if field.count >= 10 {
            let b = mean(field)
            let text = String(format: "field %.0f mGauss (Earth: 250-650)", b)
            if b < Self.fieldLow || b > Self.fieldHigh {
                add("field", .advice, "Compass field out of range", text + ": magnetic interference nearby, or the compass needs calibration", .compass)
            } else { add("field", .ok, "Compass field", text) }
        }

        // Clipping while still means a broken accelerometer reading.
        if let a = clippingStart, let b = clippingEnd, b > a {
            add("clipping", .problem, "Accelerometer clipping at rest", "\(b - a) clipping events with the motors off", .hardware)
        }
        return out.sorted { $0.level > $1.level }
    }

    public func worst(levelSurface: Bool) -> Level { findings(levelSurface: levelSurface).map(\.level).max() ?? .ok }

    private func mean(_ x: [Double]) -> Double { x.isEmpty ? 0 : x.reduce(0, +) / Double(x.count) }

    /// Least-squares line: slope and the standard deviation around it.
    private func fit(_ x: [Double], _ y: [Double]) -> (Double, Double) {
        let mx = mean(x), my = mean(y)
        let sxx = x.reduce(0) { $0 + ($1 - mx) * ($1 - mx) }
        let sxy = zip(x, y).reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) }
        let slope = sxx > 0 ? sxy / sxx : 0
        let res = zip(x, y).map { $1 - (my + slope * ($0 - mx)) }
        return (slope, (res.reduce(0) { $0 + $1 * $1 } / Double(max(1, res.count - 2))).squareRoot())
    }
}
