import Foundation

/// Brief item 4 (docs/BRIEF_AERODECK_REAL_FLIGHT.md, D81): what a flight record shows beyond its charts. Every finding
/// comes from the app's own record (telemetry as received, about 5-20 Hz, not the 400 Hz onboard log) and says whether it
/// was read straight from the record or worked out from it (a model or a threshold). Built and checked on the real record
/// of flight B32 (Tests/AeroDeckCoreTests/Vectors/flight_b32_app.csv).
/// Height: indoors (no GPS, so no EKF origin) the height the controller sends (GLOBAL_POSITION_INT.relative_alt) is the
/// raw barometer (ArduPilot 4.7.3 AP_AHRS::get_relative_position_D_home falls back to it), while the climb rate
/// (VFR_HUD.climb) is the EKF's. The review takes the median of the last five heights, as the flight loop does.
public struct FlightReview: Sendable, Equatable {
    public struct Finding: Sendable, Equatable, Identifiable {
        public enum Kind: String, Sendable, CaseIterable {
            case impact
            case saturation = "motor saturation"
            case estimate = "height estimate"
            case askedHeight = "asked height"
            case climbResponse = "climb response"
            case leanResponse = "lean response"
            case reading = "abnormal reading"
        }
        /// Record seconds.
        public var t: Double
        public var kind: Kind
        public var text: String
        /// True: worked out from the record (a model, a threshold); false: read straight from it.
        public var inferred: Bool
        public var id: String { "\(kind.rawValue)@\(String(format: "%.2f", t))" }
    }

    /// One climb the pilot asked for, and what followed.
    public struct ClimbResponse: Sendable, Equatable {
        public var start: Double
        public var seconds: Double
        /// Mean climb asked for, m/s, and the metres it adds up to.
        public var asked: Double
        public var askedGain: Double
        /// Measured height change from the start to 1.5 s after the end; highest climb rate the controller reported.
        public var measuredGain: Double?
        public var peakClimb: Double?
        /// Seconds until the reported climb rate reached half of what was asked.
        public var delay: Double?
    }

    /// The asked height's largest lead over the measured height while airborne.
    public struct Lead: Sendable, Equatable {
        public var t: Double
        public var asked: Double
        public var measured: Double
    }

    public var findings: [Finding]
    public var climbResponses: [ClimbResponse]
    public var askedLead: Lead?
    /// Highest asked height (the model of D79) and highest measured height while armed.
    public var maxAskedHeight: Double?
    public var maxMeasuredHeight: Double?

    // Thresholds, with their reason.
    /// Motor output at or above this is near the top of its range (80 %): little left to correct with.
    public static let nearTop = 1800
    /// At or above this the output is at the top (MOT_SPIN_MAX 0.95 = 1950 µs): the controller has nothing left.
    public static let atTop = 1900
    /// Vibration this many times the flight's median, and at least 20 m/s², is an impact.
    public static let impactFactor = 4.0, impactFloor = 20.0
    /// Height and climb rate that disagree by this much over one second: the height estimate moved on its own.
    public static let disagreement = 0.3

    /// `motorOfOutput` names the motors (D80); nil names outputs.
    public init(_ samples: [FlightSample], motorOfOutput: [Int]? = nil) {
        let s = samples.sorted { $0.t < $1.t }
        let armed = s.filter(\.armed)
        var found: [Finding] = []
        func name(output i: Int) -> String {
            if let m = MotorBalance.inMotorOrder([1, 2, 3, 4], motorOfOutput), let motor = m.firstIndex(of: i + 1) {
                return "\(MotorBalance.names[motor]) (output \(i + 1))"
            }
            return "output \(i + 1)"
        }

        // The height as the flight loop sees it: median of the last five readings (one spike does not move it).
        var recent: [Double] = []
        var smooth: [Double?] = []
        for x in s {
            if !x.armed { recent = [] }
            if let h = x.height { recent.append(h); if recent.count > 5 { recent.removeFirst() } }
            smooth.append(recent.isEmpty ? nil : recent.sorted()[recent.count / 2])
        }
        let median = Dictionary(zip(s.map(\.t), smooth), uniquingKeysWith: { a, _ in a })

        // Asked height (D79's model) against the measured height.
        var ask = AskedHeight(), started = false, lead: Lead?, maxAsk: Double?
        var prev: FlightSample?
        for x in s {
            defer { prev = x }
            guard x.armed else { ask.reset(); started = false; continue }
            let req = x.climbRequest ?? 0
            if !started && req == 0 { continue }
            started = true
            let dt = prev.map { max(0, min(0.3, x.t - $0.t)) } ?? 0
            let hm = median[x.t] ?? nil
            ask.advance(req, dt: dt, measured: hm, measuredClimb: x.climb ?? 0, now: x.t)
            if let a = ask.value {
                maxAsk = max(maxAsk ?? a, a)
                if let h = hm, a - h > (lead.map { $0.asked - $0.measured } ?? 0) { lead = Lead(t: x.t, asked: a, measured: h) }
            }
        }
        askedLead = lead
        maxAskedHeight = maxAsk
        maxMeasuredHeight = armed.compactMap(\.height).max()
        if let lead, lead.asked - lead.measured >= 0.3 {
            found.append(Finding(t: lead.t, kind: .askedHeight, text: String(format: "The app had asked for %.2f m while the barometer read %.2f m (%.2f m behind): the height the app receives lags the controller's target, so a ceiling must go by the asked height (D79)", lead.asked, lead.measured, lead.asked - lead.measured), inferred: true))
        }

        // Climb responses: the pilot asked to climb for at least half a second.
        var responses: [ClimbResponse] = []
        var i = 0
        while i < armed.count {
            guard (armed[i].climbRequest ?? 0) > 0.05 else { i += 1; continue }
            var j = i
            while j + 1 < armed.count, (armed[j + 1].climbRequest ?? 0) > 0.05 || ((armed[j + 1].climbRequest ?? 0) > 0 && armed[j + 1].t - armed[j].t < 0.3) { j += 1 }
            let start = armed[i].t, end = armed[j].t
            if end - start >= 0.5 {
                let part = Array(armed[i...j])
                var gain = 0.0
                for k in 1..<part.count { gain += (part[k].climbRequest ?? 0) * (part[k].t - part[k - 1].t) }
                let mean = gain / max(0.01, end - start)
                let after = armed.filter { $0.t >= start && $0.t <= end + 1.5 }
                let h0 = median[armed[i].t] ?? nil, h1 = after.last.flatMap { median[$0.t] ?? nil }
                let peak = after.compactMap(\.climb).max()
                let delay = after.first { ($0.climb ?? 0) >= 0.5 * mean }.map { $0.t - start }
                let r = ClimbResponse(start: start, seconds: end - start, asked: mean, askedGain: gain,
                                      measuredGain: (h0 != nil && h1 != nil) ? h1! - h0! : nil, peakClimb: peak, delay: delay)
                responses.append(r)
                var text = String(format: "Climb asked at %.2f m/s for %.1f s (%.2f m)", mean, end - start, gain)
                if let g = r.measuredGain { text += String(format: ": the barometer height changed %+.2f m by 1.5 s after", g) }
                if let peak { text += String(format: "; the controller reported up to %.2f m/s", peak) }
                if let delay { text += String(format: ", half the asked rate after %.1f s", delay) }
                if let peak, peak > 1.4 * mean {
                    text += ". More than asked: the controller was catching up a height that lagged its own speed estimate"
                }
                found.append(Finding(t: start, kind: .climbResponse, text: text, inferred: false))
            }
            i = j + 1
        }
        climbResponses = responses

        // Lean responses: the pilot asked to lean for at least 0.3 s; what attitude followed within 0.5 s of the end.
        for axis in [("roll", "right", "left", \FlightSample.askedRoll, \FlightSample.roll), ("pitch", "back", "forward", \FlightSample.askedPitch, \FlightSample.pitch)] {
            var k = 0
            while k < armed.count {
                guard abs(armed[k][keyPath: axis.3] ?? 0) > 0.15 else { k += 1; continue }
                let sign = (armed[k][keyPath: axis.3] ?? 0) > 0 ? 1.0 : -1.0
                var m = k
                while m + 1 < armed.count, sign * (armed[m + 1][keyPath: axis.3] ?? 0) > 0.15 { m += 1 }
                let start = armed[k].t, end = armed[m].t
                if end - start >= 0.3 {
                    let most = armed[k...m].map { abs($0[keyPath: axis.3] ?? 0) }.max() ?? 0
                    let reached = armed.filter { $0.t >= start && $0.t <= end + 0.5 }.compactMap { $0[keyPath: axis.4] }.map { sign * $0 }.max()
                    let firstHalf = reached.flatMap { r in armed.first { $0.t >= start && sign * ($0[keyPath: axis.4] ?? 0) >= 0.5 * r }.map { $0.t - start } }
                    var text = String(format: "Lean %@ asked (up to %.0f %% of the limit) for %.1f s", sign > 0 ? axis.1 : axis.2, 100 * most, end - start)
                    if let reached { text += String(format: ": %@ reached %.1f°", axis.0, reached) }
                    if let firstHalf { text += String(format: ", half of it after %.1f s", firstHalf) }
                    found.append(Finding(t: start, kind: .leanResponse, text: text, inferred: false))
                }
                k = m + 1
            }
        }

        // Motor outputs near or at the top, and impacts.
        var lastTop = -10.0
        for x in armed {
            guard let m = x.motors, m.count >= 4 else { continue }
            let hi = m.prefix(4).max()!, lo = m.prefix(4).min()!
            if hi >= Self.nearTop, x.t - lastTop > 1 {
                let idx = m.prefix(4).firstIndex(of: hi)!
                found.append(Finding(t: x.t, kind: .saturation, text: String(format: "%@ at %d µs (%@), %d µs above the lowest: %@", name(output: idx).capitalizedFirst, hi,
                                                                       hi >= Self.atTop ? "at the top: nothing left to correct with" : "near the top",
                                                                       hi - lo, hi - lo >= 300 ? "one side asked for far more thrust than the other (lost lift, a strike or a stuck propeller)" : "high throttle"),
                                     inferred: false))
                lastTop = x.t
            }
        }
        let vib = armed.compactMap(\.vibration).sorted()
        if !vib.isEmpty {
            let median = vib[vib.count / 2]
            let limit = max(Self.impactFloor, Self.impactFactor * median)
            var lastImpact = -10.0
            for x in armed where (x.vibration ?? 0) >= limit && x.t - lastImpact > 1 {
                var text = String(format: "Vibration %.0f m/s² (%.0f times the flight's median %.1f)", x.vibration!, x.vibration! / max(0.1, median), median)
                if let off = s.first(where: { $0.t > x.t && !$0.armed }) { text += String(format: "; motors off %.1f s later", off.t - x.t) }
                found.append(Finding(t: x.t, kind: .impact, text: text + ": an impact or a broken propeller", inferred: true))
                lastImpact = x.t
            }
        }
        if let lastArmed = armed.last, let tipped = s.first(where: { $0.t > lastArmed.t && $0.t <= lastArmed.t + 2 && max(abs($0.roll ?? 0), abs($0.pitch ?? 0)) > 60 }) {
            found.append(Finding(t: tipped.t, kind: .impact, text: String(format: "Ended tipped over (roll %.0f°, pitch %.0f°)", tipped.roll ?? 0, tipped.pitch ?? 0), inferred: false))
        }

        // The height estimate moving on its own: one second of measured height against the climb rate reported with it.
        var episode: (start: Double, end: Double, worst: Double)?
        func close() {
            if let e = episode {
                found.append(Finding(t: e.start, kind: .estimate, text: String(format: "From %.1f to %.1f s the barometer height and the controller's climb rate disagree by up to %.2f m over a second: the barometer moved on its own (propeller wash or ground effect); heights here are uncertain", e.start, e.end + 1, e.worst), inferred: true))
            }
            episode = nil
        }
        let air = armed.filter { $0.height != nil && $0.climb != nil }
        var a = 0
        for b in air.indices {
            while a < b && air[b].t - air[a].t > 1.0 { a += 1 }
            guard air[b].t - air[a].t >= 0.8, b > a else { continue }
            var integral = 0.0
            for k in (a + 1)...b { integral += air[k].climb! * (air[k].t - air[k - 1].t) }
            let diff = abs((air[b].height! - air[a].height!) - integral)
            if diff >= Self.disagreement {
                if let e = episode, air[a].t <= e.end + 1.0 { episode = (e.start, air[a].t, max(e.worst, diff)) } else { close(); episode = (air[a].t, air[a].t, diff) }
            }
        }
        close()

        // Abnormal readings: height jumps (merged when they come within a second of each other) and battery steps.
        var jumps: [(t: Double, size: Double)] = []
        func closeJumps() {
            guard let first = jumps.first, let last = jumps.last else { return }
            let worst = jumps.map { abs($0.size) }.max()!
            let text = jumps.count == 1
                ? String(format: "Barometer height jumped %+.2f m between two readings (no aircraft moves that fast here)", first.size)
                : String(format: "Barometer height jumped %d times by up to %.2f m between %.2f and %.2f s (no aircraft moves that fast here)", jumps.count, worst, first.t, last.t)
            found.append(Finding(t: first.t, kind: .reading, text: text + ": propeller wash or ground effect on the barometer, or an estimate reset", inferred: true))
            jumps = []
        }
        for k in armed.indices.dropFirst() {
            let p = armed[k - 1], x = armed[k]
            guard x.t - p.t <= 0.3 else { continue }
            if let h0 = p.height, let h1 = x.height, abs(h1 - h0) >= 0.35 {
                if let last = jumps.last, x.t - last.t > 1 { closeJumps() }
                jumps.append((x.t, h1 - h0))
            }
            if let v0 = p.volts, let v1 = x.volts, v0 > 1, v1 > 1, abs(v1 - v0) >= 0.6 {
                found.append(Finding(t: x.t, kind: .reading, text: String(format: "Battery reading stepped %+.2f V in %.2f s: a loose plug, a sudden load or a bad reading", v1 - v0, x.t - p.t), inferred: true))
            }
        }
        closeJumps()
        findings = found.sorted { $0.t < $1.t }
    }
}

fileprivate extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
