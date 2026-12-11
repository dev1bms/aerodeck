import Foundation

/// What `aerodeck analyze` reads from an onboard DataFlash log (phase E2). A port of the analysis behind the onboard-log
/// findings of 10 December 2026 (docs/engineering/AERODECK_DATAFLASH_FINDINGS.md F1, F3, F6-F8 and the D80 correction):
/// armed stretches, modes and errors, heights, battery, vibration and clipping, motor outputs mapped to motors through
/// the log's own SERVOn_FUNCTION (D80), steady-hover balance and the compass field against throttle.
///
/// Positions are never read out, and the controller's texts are cleaned of device identifiers (the board's unique id,
/// hardware and network addresses) before they reach a report.
public struct DataFlashReport: Codable, Equatable, Sendable {
    public struct Event: Codable, Equatable, Sendable {
        public var t: Double
        public var text: String
    }

    public struct Steady: Codable, Equatable, Sendable {
        public var seconds: Double
        public var throttle: Double
        public var volts: Double
        public var heightMedian: Double
        /// Mean output of motors 1-4 in µs (motor order, D80).
        public var motors: [Double]
        /// Right minus left, front minus back, counter-clockwise (M1, M2) minus clockwise (M3, M4): µs and % of the mean
        /// output above the minimum.
        /// Nil when the log does not say which output drives which motor, or the frame is not a quad X.
        public var rightLeft: Double?, frontBack: Double?, ccwMinusCw: Double?
        public var rightLeftPercent: Double?, frontBackPercent: Double?, ccwMinusCwPercent: Double?
    }

    public struct Compass: Codable, Equatable, Sendable {
        public var samples: Int
        public var throttleMin: Double, throttleMax: Double
        /// mGauss per unit of throttle out, body X, Y, Z, and the correlation of each fit.
        public var slope: [Double]
        public var r: [Double]
        public var magnitude: Double
        public var horizontal: Double
        /// The motors' field at ThO 0.30, about the reference aircraft's hover (the Earth's is 250-650 mGauss).
        public var atHoverThrottle: Double { 0.3 * magnitude }
    }

    public struct Span: Codable, Equatable, Sendable {
        public var index: Int
        public var start: Double, end: Double
        public var disarm: String
        public var modes: [String]
        public var heightEstimateMax: Double?, barometerMax: Double?
        public var batteryStart: Double?, batteryMin: Double?, batteryEnd: Double?
        public var throttleMedian: Double?, throttleMax: Double?, hoverEstimateEnd: Double?
        /// Largest vibration per axis (m/s²) and clipping events added in the stretch.
        public var vibrationMax: [Double]?
        public var clipping: Int?
        /// Highest output of motors 1-4 (µs, motor order) and the seconds each spent at the output limit.
        public var motorMax: [Double]?
        public var secondsAtLimit: [Double]?
        public var steady: Steady?
        public var compass: Compass?
        public var seconds: Double { end - start }
    }

    public var file: String
    public var bytes: Int
    public var resyncs: Int
    /// Seconds after boot of the last record.
    public var seconds: Double
    public var vehicle: String?
    public var frame: String?
    /// The motor driven by outputs 1-4 (SERVOn_FUNCTION 33-36), nil when the log does not say.
    public var motorOfOutput: [Int]?
    /// The highest motor output the controller sends: MOT_PWM_MIN + MOT_SPIN_MAX x (MOT_PWM_MAX - MOT_PWM_MIN).
    public var outputLimit: Double?
    public var parameters: [String: Double]
    public var spans: [Span]
    public var events: [Event]
    public var gps: String?
    public var notes: [String]
}

public enum DataFlashAnalysis {
    /// Parameters shown in the report, at boot (first value in the log).
    public static let keyParameters = ["FRAME_CLASS", "FRAME_TYPE", "MOT_PWM_MIN", "MOT_PWM_MAX", "MOT_SPIN_ARM", "MOT_SPIN_MIN", "MOT_SPIN_MAX",
                                       "MOT_THST_HOVER", "MOT_HOVER_LEARN", "FS_THR_ENABLE", "FS_GCS_ENABLE", "FENCE_ENABLE", "FENCE_ALT_MAX",
                                       "BATT_LOW_VOLT", "BATT_CRT_VOLT", "BATT_FS_LOW_ACT", "BATT_FS_CRT_ACT", "COMPASS_USE", "EK3_SRC1_YAW",
                                       "RC_OVERRIDE_TIME", "DEV_OPTIONS", "SERVO1_FUNCTION", "SERVO2_FUNCTION", "SERVO3_FUNCTION", "SERVO4_FUNCTION"]

    static let modes: [Int: String] = [0: "STABILIZE", 1: "ACRO", 2: "ALT_HOLD", 3: "AUTO", 4: "GUIDED", 5: "LOITER", 6: "RTL", 7: "CIRCLE", 9: "LAND",
                                       11: "DRIFT", 13: "SPORT", 15: "AUTOTUNE", 16: "POSHOLD", 17: "BRAKE", 18: "THROW", 20: "GUIDED_NOGPS", 21: "SMART_RTL"]
    static let reasons: [Int: String] = [0: "unknown", 1: "RC", 2: "GCS command", 3: "radio failsafe", 4: "battery failsafe", 5: "GCS failsafe",
                                         6: "EKF failsafe", 10: "fence", 19: "crash failsafe", 25: "failsafe", 26: "initialised", 31: "startup"]
    static let subsystems: [Int: String] = [1: "MAIN", 2: "RADIO", 3: "COMPASS", 5: "FAILSAFE_RADIO", 6: "FAILSAFE_BATT", 7: "FAILSAFE_GPS",
                                            8: "FAILSAFE_GCS", 9: "FAILSAFE_FENCE", 10: "FLIGHT_MODE", 11: "GPS", 12: "CRASH_CHECK", 16: "EKFCHECK",
                                            17: "FAILSAFE_EKFINAV", 18: "BARO", 19: "CPU", 24: "EKF_PRIMARY", 25: "THRUST_LOSS_CHECK",
                                            26: "FAILSAFE_SENSORS", 28: "PILOT_INPUT", 29: "FAILSAFE_VIBE", 30: "INTERNAL_ERROR"]
    static let events: [Int: String] = [15: "AUTO_ARMED", 17: "LAND_MAYBE", 18: "LAND_COMPLETE", 19: "LOST_GPS", 25: "SET_HOME", 28: "NOT_LANDED",
                                        54: "MOTORS_EMERGENCY_STOPPED", 55: "ESTOP_CLEARED", 56: "INTERLOCK_DISABLED", 57: "INTERLOCK_ENABLED",
                                        60: "EKF_ALT_RESET", 62: "EKF_YAW_RESET"]
    static let methods: [Int: String] = [0: "rudder", 1: "MAVLink", 3: "motor test", 7: "battery failsafe", 12: "crash", 13: "landed",
                                         16: "radio failsafe", 17: "disarm delay", 18: "GCS failsafe", 24: "EKF failsafe", 28: "auto landed",
                                         29: "pilot input failsafe", 32: "landing", 100: "unknown"]

    // Steady hover (hover.py): throttle out 0.12-0.75, both heights above 0.3 m, roll and pitch under 8°, vertical
    // vibration under 15 m/s², 1.5 s after the last NOT_LANDED event, no clipping added in the last second, 20 samples.
    static let steadyThrottle = 0.12...0.75, steadyHeight = 0.3, steadyTilt = 8.0, steadyVibration = 15.0, afterNotLanded = 1.5, steadySamples = 20
    // Compass against throttle (hover.py): heading within 15° of its value at arming, roll and pitch under 5°, 30 samples,
    // a throttle range of at least 0.1.
    static let compassHeading = 15.0, compassTilt = 5.0, compassSamples = 30, compassRange = 0.1

    public static func analyze(_ log: DataFlashLog, file: String) -> DataFlashReport {
        var notes: [String] = []
        // Parameters: the value at boot, and the last SERVOn_FUNCTION for the motor map (hover.py, D80).
        var boot: [String: Double] = [:], last: [String: Double] = [:]
        for row in log.rows("PARM") {
            guard let name = row["Name"]?.text, let value = row["Value"]?.number else { continue }
            if boot[name] == nil { boot[name] = value }
            last[name] = value
        }
        let parameters = boot.filter { keyParameters.contains($0.key) }
        var motorOfOutput: [Int]?
        let functions = (1...4).compactMap { last["SERVO\($0)_FUNCTION"] }.map { Int($0) - 32 }
        if functions.count == 4, functions.sorted() == [1, 2, 3, 4] {
            motorOfOutput = functions
        } else {
            notes.append("SERVO1-4_FUNCTION do not give one motor per output in this log: outputs are not turned into motors")
        }
        let isQuadX = boot["FRAME_CLASS"] == 1 && boot["FRAME_TYPE"] == 1
        if !isQuadX { notes.append("not a quad X (FRAME_CLASS 1, FRAME_TYPE 1) by the log's parameters: no front/back or left/right balance") }
        let pwmMin = boot["MOT_PWM_MIN"].flatMap { $0 > 0 ? $0 : nil }, pwmMax = boot["MOT_PWM_MAX"].flatMap { $0 > 0 ? $0 : nil }
        let outputLimit = pwmMin.flatMap { lo in pwmMax.map { hi in lo + (boot["MOT_SPIN_MAX"] ?? 0.95) * (hi - lo) } }

        // The controller's texts: the vehicle line and the frame, then the rest for the time line.
        var vehicle: String?, frame: String?
        var timeline: [DataFlashReport.Event] = []
        for row in log.rows("MSG") {
            guard let text = row["Message"]?.text, let t = row["TimeUS"]?.number.map({ $0 / 1e6 }) else { continue }
            if vehicle == nil, text.hasPrefix("Ardu") { vehicle = text; continue }
            if frame == nil, text.hasPrefix("Frame: ") { frame = String(text.dropFirst(7)); continue }
            timeline.append(.init(t: t, text: "MSG " + redact(text)))
        }
        for row in log.rows("ARM") {
            guard let t = row["TimeUS"]?.number.map({ $0 / 1e6 }), let state = row["ArmState"]?.number else { continue }
            let method = row["Method"]?.number.map { methods[Int($0)] ?? "\(Int($0))" } ?? "?"
            timeline.append(.init(t: t, text: (state != 0 ? "ARM" : "DISARM") + " method=\(method)" + (row["Forced"]?.number == 1 ? " forced" : "")))
        }
        for row in log.rows("MODE") {
            guard let t = row["TimeUS"]?.number.map({ $0 / 1e6 }), let mode = row["ModeNum"]?.number else { continue }
            let reason = row["Rsn"]?.number.map { reasons[Int($0)] ?? "\(Int($0))" } ?? "?"
            timeline.append(.init(t: t, text: "MODE \(modes[Int(mode)] ?? "\(Int(mode))") (\(reason))"))
        }
        for row in log.rows("ERR") {
            guard let t = row["TimeUS"]?.number.map({ $0 / 1e6 }), let sub = row["Subsys"]?.number, let code = row["ECode"]?.number else { continue }
            timeline.append(.init(t: t, text: "ERR \(subsystems[Int(sub)] ?? "\(Int(sub))") code \(Int(code))\(code == 0 ? " (resolved)" : "")"))
        }
        for row in log.rows("EV") {
            guard let t = row["TimeUS"]?.number.map({ $0 / 1e6 }), let id = row["Id"]?.number, ![10, 11].contains(Int(id)) else { continue }
            timeline.append(.init(t: t, text: "EV \(events[Int(id)] ?? "\(Int(id))")"))
        }
        timeline.sort { $0.t < $1.t }

        let end = log.tables.values.compactMap { table -> Double? in
            guard let k = table.index("TimeUS") else { return nil }
            return table.rows.last.flatMap { $0[k].number }
        }.max().map { $0 / 1e6 } ?? 0

        // Armed stretches (ARM records; a log that opens armed starts at its first ATT record).
        let first = log.series("ATT", "Roll").t.first ?? 0
        var spans: [(Double, Double, String)] = []
        var armedAt: Double?
        let arms = log.rows("ARM")
        if let s = arms.first?["ArmState"]?.number, s == 0 { armedAt = first }
        for row in arms {
            guard let t = row["TimeUS"]?.number.map({ $0 / 1e6 }), let state = row["ArmState"]?.number else { continue }
            if state != 0, armedAt == nil { armedAt = t }
            else if state == 0, let a = armedAt {
                spans.append((a, t, row["Method"]?.number.map { methods[Int($0)] ?? "\(Int($0))" } ?? "?"))
                armedAt = nil
            }
        }
        if let a = armedAt { spans.append((a, end, "log ends armed")) }

        let s = Series(log)
        let notLanded = log.rows("EV").compactMap { r -> Double? in r["Id"]?.number == 28 ? r["TimeUS"]?.number.map { $0 / 1e6 } : nil }
        var out: [DataFlashReport.Span] = []
        for (k, (a, b, how)) in spans.enumerated() {
            var span = DataFlashReport.Span(index: k + 1, start: a, end: b, disarm: how,
                                            modes: timeline.filter { $0.t >= a - 0.01 && $0.t <= b + 0.5 && $0.text.hasPrefix("MODE") }.map { String($0.text.dropFirst(5)) })
            let alt = s.ctunAlt.window(a, b).v, balt = s.ctunBAlt.window(a, b).v, volts = s.volts.window(a, b).v
            let tho = s.throttle.window(a, b).v, thh = s.hover.window(a, b).v
            span.heightEstimateMax = alt.max(); span.barometerMax = balt.max()
            span.batteryStart = volts.first; span.batteryMin = volts.min(); span.batteryEnd = volts.last
            span.throttleMedian = median(Array(tho)); span.throttleMax = tho.max(); span.hoverEstimateEnd = thh.last
            let vx = s.vibeX.window(a, b).v, vy = s.vibeY.window(a, b).v, vz = s.vibeZ.window(a, b).v, clip = s.clip.window(a, b).v
            if !vx.isEmpty { span.vibrationMax = [vx.max()!, vy.max() ?? 0, vz.max() ?? 0] }
            if let c0 = clip.first, let c1 = clip.last { span.clipping = Int(c1 - c0) }
            // Highest output and time at the limit, per motor.
            let outputs = s.outputs.map { $0.window(a, b) }
            if outputs.allSatisfy({ !$0.v.isEmpty }) {
                let dt = median(zip(outputs[0].t.dropFirst(), outputs[0].t).map { $0 - $1 }) ?? 0.1
                var maxima = outputs.map { $0.v.max()! }, atLimit = outputs.map { o in Double(o.v.filter { value in outputLimit.map { value >= $0 - 2 } ?? false }.count) * dt }
                if let order = motorOfOutput {
                    var m = [Double](repeating: 0, count: 4), l = [Double](repeating: 0, count: 4)
                    for (i, motor) in order.enumerated() { m[motor - 1] = maxima[i]; l[motor - 1] = atLimit[i] }
                    maxima = m; atLimit = l
                }
                span.motorMax = maxima
                span.secondsAtLimit = outputLimit == nil ? nil : atLimit
            }
            span.steady = steady(s, a, b, notLanded: notLanded, order: motorOfOutput, quadX: isQuadX, base: pwmMin ?? 1000)
            span.compass = compass(s, a, b)
            out.append(span)
        }

        var gps: String?
        let status = log.series("GPS", "Status").v, sats = log.series("GPS", "NSats").v
        if let maxStatus = status.max() { gps = "best status \(Int(maxStatus)) (3 = 3D fix), at most \(Int(sats.max() ?? 0)) satellites" }
        if log.resyncs > 0 { notes.append("\(log.resyncs) resync(s): the file has damaged or cut records") }
        return DataFlashReport(file: file, bytes: log.bytes, resyncs: log.resyncs, seconds: end, vehicle: vehicle.map(redact), frame: frame,
                               motorOfOutput: motorOfOutput, outputLimit: outputLimit, parameters: parameters, spans: out, events: timeline,
                               gps: gps, notes: notes)
    }

    /// The columns the analysis reads, as time series.
    struct Series {
        let throttle, hover, ctunAlt, ctunBAlt, volts, roll, pitch, yaw, vibeX, vibeY, vibeZ, clip: TimeSeries
        let outputs: [TimeSeries]
        let mag: [TimeSeries]

        init(_ log: DataFlashLog) {
            throttle = log.series("CTUN", "ThO"); hover = log.series("CTUN", "ThH")
            ctunAlt = log.series("CTUN", "Alt"); ctunBAlt = log.series("CTUN", "BAlt")
            volts = log.series("BAT", "Volt", instance: ("Inst", 0))
            roll = log.series("ATT", "Roll"); pitch = log.series("ATT", "Pitch"); yaw = log.series("ATT", "Yaw")
            vibeX = log.series("VIBE", "VibeX", instance: ("IMU", 0)); vibeY = log.series("VIBE", "VibeY", instance: ("IMU", 0))
            vibeZ = log.series("VIBE", "VibeZ", instance: ("IMU", 0)); clip = log.series("VIBE", "Clip", instance: ("IMU", 0))
            outputs = (1...4).map { log.series("RCOU", "C\($0)") }
            mag = ["MagX", "MagY", "MagZ"].map { log.series("MAG", $0, instance: ("I", 0)) }
        }
    }

    static func steady(_ s: Series, _ a: Double, _ b: Double, notLanded: [Double], order: [Int]?, quadX: Bool, base: Double) -> DataFlashReport.Steady? {
        var steady: [Double] = []
        for t in s.throttle.window(a, b).t {
            guard let lastNotLanded = notLanded.last(where: { $0 <= t }), t - lastNotLanded >= afterNotLanded,
                  let tho = s.throttle.at(t), steadyThrottle.contains(tho),
                  let alt = s.ctunAlt.at(t), let balt = s.ctunBAlt.at(t), min(alt, balt) > steadyHeight,
                  let roll = s.roll.at(t), let pitch = s.pitch.at(t), abs(roll) < steadyTilt, abs(pitch) < steadyTilt,
                  (s.vibeZ.at(t) ?? 0) < steadyVibration, (s.clip.at(t) ?? 0) <= (s.clip.at(t - 1.0) ?? 0) else { continue }
            steady.append(t)
        }
        guard steady.count >= steadySamples, s.outputs.allSatisfy({ !$0.isEmpty }) else { return nil }
        func mean(_ x: [Double]) -> Double { x.reduce(0, +) / Double(max(1, x.count)) }
        let out = s.outputs.map { series in mean(steady.compactMap { series.at($0) }) }
        var m = out
        if let order { m = [Double](repeating: 0, count: 4); for (i, motor) in order.enumerated() { m[motor - 1] = out[i] } }
        let dt = median(zip(steady.dropFirst(), steady).map { $0 - $1 }) ?? 0.1
        let average = mean(m) - base
        func pct(_ x: Double) -> Double { average > 0 ? 100 * x / average : 0 }
        // Quad X: M1 front-right CCW, M2 rear-left CCW, M3 front-left CW, M4 rear-right CW.
        let rl = (m[0] + m[3] - m[1] - m[2]) / 2, fb = (m[0] + m[2] - m[1] - m[3]) / 2, yaw = (m[0] + m[1] - m[2] - m[3]) / 2
        let balanced = order != nil && quadX
        return DataFlashReport.Steady(seconds: Double(steady.count) * dt, throttle: mean(steady.compactMap { s.throttle.at($0) }),
                                      volts: mean(steady.compactMap { s.volts.at($0) }), heightMedian: median(steady.compactMap { s.ctunBAlt.at($0) }) ?? 0,
                                      motors: m, rightLeft: balanced ? rl : nil, frontBack: balanced ? fb : nil, ccwMinusCw: balanced ? yaw : nil,
                                      rightLeftPercent: balanced ? pct(rl) : nil, frontBackPercent: balanced ? pct(fb) : nil, ccwMinusCwPercent: balanced ? pct(yaw) : nil)
    }

    static func compass(_ s: Series, _ a: Double, _ b: Double) -> DataFlashReport.Compass? {
        let times = s.mag[0].window(a, b).t
        guard times.count >= compassSamples, let y0 = s.yaw.at(a) else { return nil }
        let selected = times.filter { t in
            guard let yaw = s.yaw.at(t), let roll = s.roll.at(t), let pitch = s.pitch.at(t) else { return false }
            return abs(wrap(yaw - y0)) < compassHeading && abs(roll) < compassTilt && abs(pitch) < compassTilt
        }
        let throttle = selected.compactMap { s.throttle.at($0) }
        guard selected.count >= compassSamples, throttle.count == selected.count, let lo = throttle.min(), let hi = throttle.max(), hi - lo >= compassRange else { return nil }
        var slopes: [Double] = [], rs: [Double] = []
        for axis in s.mag {
            let f = fit(throttle, selected.map { axis.at($0) ?? 0 })
            slopes.append(f?.slope ?? 0); rs.append(f?.r ?? 0)
        }
        return DataFlashReport.Compass(samples: selected.count, throttleMin: lo, throttleMax: hi, slope: slopes, r: rs,
                                       magnitude: (slopes.map { $0 * $0 }.reduce(0, +)).squareRoot(), horizontal: hypot(slopes[0], slopes[1]))
    }

    /// Least-squares slope and correlation (nil with fewer than 10 points or no spread), as `fit` in the scripts.
    static func fit(_ x: [Double], _ y: [Double]) -> (slope: Double, r: Double)? {
        let n = Double(x.count)
        guard x.count >= 10, x.count == y.count else { return nil }
        let mx = x.reduce(0, +) / n, my = y.reduce(0, +) / n
        var sxx = 0.0, syy = 0.0, sxy = 0.0
        for (a, b) in zip(x, y) { sxx += (a - mx) * (a - mx); syy += (b - my) * (b - my); sxy += (a - mx) * (b - my) }
        guard sxx > 0, syy > 0 else { return nil }
        return (sxy / sxx, sxy / (sxx * syy).squareRoot())
    }

    static func wrap(_ degrees: Double) -> Double {
        var d = (degrees + 180).truncatingRemainder(dividingBy: 360)
        if d < 0 { d += 360 }
        return d - 180
    }

    static func median(_ x: [Double]) -> Double? {
        guard !x.isEmpty else { return nil }
        let s = x.sorted(), n = s.count
        return n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2
    }

    /// The controller's texts without device identifiers: the board's unique id (groups of eight upper-case hex digits),
    /// hardware addresses and network addresses.
    public static func redact(_ text: String) -> String {
        text.replacing(/\b[0-9A-F]{8}\b/, with: "<id>")
            .replacing(/\b(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}\b/, with: "<hardware address>")
            .replacing(/\b\d{1,3}(?:\.\d{1,3}){3}\b/, with: "<address>")
    }
}

// MARK: Text and Markdown

public extension DataFlashReport {
    private func n(_ v: Double?, _ f: String = "%.2f") -> String { v.map { String(format: f, $0) } ?? "-" }
    private var motorNames: [String] { motorOfOutput == nil ? ["out1", "out2", "out3", "out4"] : ["M1", "M2", "M3", "M4"] }

    /// One line per armed stretch for the terminal.
    var text: String {
        var lines = ["\(file)  DataFlash  \(vehicle ?? "vehicle unknown")\(frame.map { ", \($0)" } ?? "")  \(bytes) B, \(String(format: "%.0f", seconds)) s after boot, \(spans.count) armed stretch(es), \(events.count) event(s)"]
        for s in spans {
            var line = String(format: "  #%d armed %.1f-%.1f s (%.1f s), %@", s.index, s.start, s.end, s.seconds, s.disarm)
            line += "; battery \(n(s.batteryStart)) → min \(n(s.batteryMin)) V; ThO med \(n(s.throttleMedian, "%.2f")) max \(n(s.throttleMax, "%.2f"))"
            if let v = s.vibrationMax { line += String(format: "; vibration max %.0f m/s², clipping +%d", v.max() ?? 0, s.clipping ?? 0) }
            lines.append(line)
            if let st = s.steady {
                lines.append(String(format: "     steady hover %.1f s at ThO %.3f, %.2f V: ", st.seconds, st.throttle, st.volts)
                             + zip(motorNames, st.motors).map { "\($0) \(String(format: "%.0f", $1))" }.joined(separator: " ")
                             + (st.ccwMinusCwPercent.map { yaw in String(format: " µs; right-left %+.1f %%, front-back %+.1f %%, CCW-CW %+.1f %%", st.rightLeftPercent ?? 0, st.frontBackPercent ?? 0, yaw) } ?? " µs"))
            }
            if let c = s.compass {
                lines.append(String(format: "     compass vs throttle: %.0f mG per unit ThO (%.0f mG at ThO 0.30), n %d", c.magnitude, c.atHoverThrottle, c.samples))
            }
            if let limit = outputLimit, let at = s.secondsAtLimit, at.contains(where: { $0 > 0 }) {
                lines.append("     at the output limit (\(String(format: "%.0f", limit)) µs): " + zip(motorNames, at).filter { $0.1 > 0 }.map { "\($0.0) \(String(format: "%.1f", $0.1)) s" }.joined(separator: ", "))
            }
        }
        for note in notes { lines.append("  note: \(note)") }
        return lines.joined(separator: "\n") + "\n"
    }

    var markdown: String {
        var lines = ["# \(file): onboard log", "",
                     "| | |", "|---|---|",
                     "| Firmware | \(vehicle ?? "-") |", "| Frame | \(frame ?? "-") |",
                     "| Size | \(bytes) B, \(resyncs) resync(s) |", "| Last record | \(String(format: "%.1f", seconds)) s after boot |",
                     "| Motor outputs | " + (motorOfOutput.map { $0.enumerated().map { "output \($0.offset + 1) → M\($0.element)" }.joined(separator: ", ") + " (D80)" } ?? "not in the log") + " |",
                     "| Output limit | \(outputLimit.map { String(format: "%.0f µs", $0) } ?? "-") |", "| GPS | \(gps ?? "no GPS records") |", ""]
        if !notes.isEmpty { lines += notes.map { "- " + $0 } + [""] }
        lines += ["## Armed stretches", ""]
        if spans.isEmpty { lines += ["The motors were not armed in this log.", ""] }
        for s in spans {
            lines += [String(format: "### #%d: armed %.2f-%.2f s (%.1f s), disarmed by %@", s.index, s.start, s.end, s.seconds, s.disarm), "",
                      "| | |", "|---|---|",
                      "| Modes | \(s.modes.isEmpty ? "-" : s.modes.joined(separator: ", ")) |",
                      "| Highest height | estimate \(n(s.heightEstimateMax)) m, barometer \(n(s.barometerMax)) m |",
                      "| Battery | start \(n(s.batteryStart)) V, lowest \(n(s.batteryMin)) V, end \(n(s.batteryEnd)) V |",
                      "| Throttle out | median \(n(s.throttleMedian, "%.3f")), highest \(n(s.throttleMax, "%.3f")); hover estimate at the end \(n(s.hoverEstimateEnd, "%.3f")) |"]
            if let v = s.vibrationMax { lines.append(String(format: "| Vibration | highest X %.1f, Y %.1f, Z %.1f m/s²; clipping +%d |", v[0], v[1], v[2], s.clipping ?? 0)) }
            if let m = s.motorMax {
                lines.append("| Highest motor output | " + zip(motorNames, m).map { "\($0) \(String(format: "%.0f", $1)) µs" }.joined(separator: ", ")
                             + (s.secondsAtLimit.map { at in "; at the limit: " + zip(motorNames, at).map { "\($0) \(String(format: "%.1f", $1)) s" }.joined(separator: ", ") } ?? "") + " |")
            }
            if let st = s.steady {
                lines.append(String(format: "| Steady hover | %.1f s at ThO %.3f, %.2f V, barometer height median %.2f m |", st.seconds, st.throttle, st.volts, st.heightMedian))
                lines.append("| Motors in steady hover | " + zip(motorNames, st.motors).map { "\($0) \(String(format: "%.0f", $1)) µs" }.joined(separator: ", ") + " |")
                if let rl = st.rightLeft, let rlp = st.rightLeftPercent, let fb = st.frontBack, let fbp = st.frontBackPercent,
                   let yaw = st.ccwMinusCw, let yawp = st.ccwMinusCwPercent {
                    lines.append(String(format: "| Balance | right-left %+.0f µs (%+.1f %%), front-back %+.0f µs (%+.1f %%), CCW-CW %+.0f µs (%+.1f %%) |",
                                        rl, rlp, fb, fbp, yaw, yawp))
                }
            }
            if let c = s.compass {
                lines.append(String(format: "| Compass against throttle | X %+.0f (r %+.2f), Y %+.0f (r %+.2f), Z %+.0f (r %+.2f) mG per unit ThO; total %.0f, at ThO 0.30: %.0f mG (Earth: 250-650); n %d, ThO %.2f-%.2f |",
                                    c.slope[0], c.r[0], c.slope[1], c.r[1], c.slope[2], c.r[2], c.magnitude, c.atHoverThrottle, c.samples, c.throttleMin, c.throttleMax))
            }
            lines.append("")
        }
        lines += ["## Parameters at boot", "", "| Parameter | Value |", "|---|---:|"]
        for key in DataFlashAnalysis.keyParameters { if let v = parameters[key] { lines.append("| \(key) | \(Preflight.fmtValue(v)) |") } }
        lines += ["", "## Time line (seconds after boot)", ""]
        lines += events.map { String(format: "- %.2f  ", $0.t) + $0.text.replacingOccurrences(of: "|", with: "/") }
        lines += ["", "How each number is computed: `core/Sources/AeroDeckCore/Analytics/DataFlashAnalysis.swift` (the thresholds are named there).", ""]
        return lines.joined(separator: "\n")
    }
}
