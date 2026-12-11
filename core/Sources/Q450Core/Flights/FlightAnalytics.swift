import Foundation

// Stage A4.4 (Belal's brief A4 item 5): Flights & Logs analytics. Everything here is computed from a saved
// FlightRecord, so it works the same for the app's own records and for imported fly_keys.py logs.

/// Something that happened at one moment of a flight.
public struct FlightEvent: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case armed, disarmed, mode, takeOff = "take-off", landing, failsafe, error, warning, info, linkGap = "link gap", note
    }

    /// Seconds since the record started.
    public var t: Double
    public var kind: Kind
    public var text: String
    /// Seconds the event lasted (link gaps); nil for a moment.
    public var seconds: Double?

    public var id: String { "\(kind.rawValue)@\(String(format: "%.2f", t)):\(text)" }

    public init(t: Double, kind: Kind, text: String, seconds: Double? = nil) {
        self.t = t; self.kind = kind; self.text = text; self.seconds = seconds
    }

    /// A text of the controller (STATUSTEXT) with its MAV_SEVERITY.
    public init(t: Double, controllerText text: String, severity: UInt8?) {
        self.init(t: t, kind: Self.kind(of: text, severity: severity), text: text)
    }

    /// The kind of a controller text or a line of the pilot's program: failsafes and errors stand out.
    public static func kind(of text: String, severity: UInt8?) -> Kind {
        let lower = text.lowercased()
        if lower.contains("failsafe") || (lower.contains("fence") && lower.contains("breach")) { return .failsafe }
        if let severity { return severity <= 3 ? .error : severity == 4 ? .warning : .info }
        if lower.hasPrefix("at the ceiling") { return .warning }   // the app's ceiling reached: a limit doing its job, not a fault
        if lower.contains("crash") || lower.contains("error") || lower.contains("stop") || lower.contains("lost") || lower.contains("bad") { return .error }
        if lower.contains("prearm") || lower.contains("warning") || lower.contains("low") || lower.contains("over the ceiling") { return .warning }
        return .note
    }

    public var isProblem: Bool { [.failsafe, .error, .warning, .linkGap].contains(kind) }
}

public extension FlightRecord {
    /// One time line of the flight: arming, modes, take-off and landing, the controller's texts, the program's
    /// notes and the gaps of the link, in order.
    var timeline: [FlightEvent] {
        var events: [FlightEvent] = []
        var armed: Bool?
        var mode: String?
        var airborne = false
        for s in samples {
            if armed != s.armed {
                if armed != nil || s.armed { events.append(FlightEvent(t: s.t, kind: s.armed ? .armed : .disarmed, text: s.armed ? "armed" : "disarmed")) }
                armed = s.armed
            }
            if let m = s.mode, m != mode {
                if mode != nil { events.append(FlightEvent(t: s.t, kind: m == "Land" || m == "RTL" ? .landing : .mode, text: "mode \(m)")) }
                mode = m
            }
            if let h = s.height {
                if !airborne, s.armed, h > 0.15 { airborne = true; events.append(FlightEvent(t: s.t, kind: .takeOff, text: String(format: "airborne (%.2f m)", h))) }
                else if airborne, h < 0.08 { airborne = false; events.append(FlightEvent(t: s.t, kind: .landing, text: "on the ground")) }
            }
        }
        let texts = textEvents(fromNotes: source == .flyKeys || self.events == nil)
        events += texts
        events += linkGaps.map { FlightEvent(t: $0.at, kind: .linkGap, text: String(format: "no data for %.1f s", $0.seconds), seconds: $0.seconds) }
        return events.sorted { $0.t < $1.t }
    }

    private func textEvents(fromNotes: Bool) -> [FlightEvent] {
        if !fromNotes { return self.events ?? [] }
        // Imported logs: the program's notes carry the time of their sample; repeated notes are kept once.
        var out: [FlightEvent] = []
        var last: String?
        for s in samples {
            guard let note = s.note, note != last else { continue }
            last = note
            out.append(FlightEvent(t: s.t, kind: FlightEvent.kind(of: note, severity: nil), text: note))
        }
        return out
    }

    var analytics: FlightAnalytics { FlightAnalytics(self) }
}

/// A series for a chart: time in record seconds and a value.
public struct FlightSeries: Sendable, Equatable {
    public var name: String
    public var unit: String
    public var points: [Point]

    public struct Point: Sendable, Equatable {
        public var t: Double
        public var value: Double
    }

    public var isEmpty: Bool { points.isEmpty }
    public var range: ClosedRange<Double>? { points.isEmpty ? nil : (points.map(\.value).min()!)...(points.map(\.value).max()!) }

    /// The points in runs without a hole: a reading missing for more than `gap` seconds (no target while not in height
    /// hold, a link gap) starts a new run, so a chart does not draw a straight line across the time it had nothing.
    public func segments(gap: Double = 1.0) -> [[Point]] {
        var runs: [[Point]] = []
        for point in points {
            if let last = runs.last?.last, point.t - last.t <= gap { runs[runs.count - 1].append(point) } else { runs.append([point]) }
        }
        return runs
    }
}

/// Everything the Flights & Logs screen shows about one flight.
public struct FlightAnalytics: Sendable, Equatable {
    public var summary: FlightSummary
    public var timeline: [FlightEvent]

    // Duration
    public var recordSeconds: Double
    // Battery
    public var voltageDrop: Double?
    /// mAh used during the record (when the controller measures current).
    public var milliampHoursUsed: Double?
    public var maxAmps: Double?
    public var meanAmps: Double?
    // Link
    public var linkGapCount: Int
    public var worstLoss: Double?
    public var meanLoss: Double?
    public var worstDataAge: Double?
    public var weakestSignal: Int?
    // Motors
    public var maxMotorOutput: Int?
    // Events
    public var warnings: Int
    public var errors: Int
    public var failsafes: Int
    public var modeChanges: Int
    /// D81: impacts, saturation, the height estimate, the asked height and the response to each command.
    public var review: FlightReview

    public init(_ record: FlightRecord) {
        summary = record.summary
        timeline = record.timeline
        let s = record.samples
        recordSeconds = (s.last?.t ?? 0) - (s.first?.t ?? 0)
        if let start = summary.batteryStart, let low = summary.batteryMin { voltageDrop = start - low } else { voltageDrop = nil }
        let mah = s.compactMap(\.mah)
        milliampHoursUsed = mah.count >= 2 ? (mah.last! - mah.first!) : nil
        let amps = s.filter(\.armed).compactMap(\.amps)
        maxAmps = amps.max()
        meanAmps = amps.isEmpty ? nil : amps.reduce(0, +) / Double(amps.count)
        linkGapCount = record.linkGaps.count
        let loss = s.compactMap(\.linkLoss)
        worstLoss = loss.max()
        meanLoss = loss.isEmpty ? nil : loss.reduce(0, +) / Double(loss.count)
        worstDataAge = s.compactMap(\.dataAge).max()
        weakestSignal = s.compactMap(\.rssi).min()
        maxMotorOutput = s.compactMap(\.motors).flatMap { $0 }.max()
        warnings = timeline.filter { $0.kind == .warning }.count
        errors = timeline.filter { $0.kind == .error }.count
        failsafes = timeline.filter { $0.kind == .failsafe }.count
        modeChanges = timeline.filter { $0.kind == .mode || ($0.kind == .landing && $0.text.hasPrefix("mode")) }.count
        series = Self.makeSeries(s)
        review = FlightReview(s, motorOfOutput: record.motorOfOutput)
    }

    /// The charts: height (and target), throttle, attitude, battery, current, link, vibration, motors.
    public var series: [String: FlightSeries]

    public static let chartOrder: [(key: String, title: String)] = [
        ("height", "Height"), ("target", "Target height"), ("throttle", "Throttle"), ("roll", "Roll"), ("pitch", "Pitch"),
        ("volts", "Battery"), ("amps", "Current"), ("linkLoss", "Messages lost"), ("dataAge", "Data age"), ("rssi", "Signal"),
        ("vibration", "Vibration"), ("motor1", "Motor 1"), ("motor2", "Motor 2"), ("motor3", "Motor 3"), ("motor4", "Motor 4"),
    ]

    static func makeSeries(_ samples: [FlightSample]) -> [String: FlightSeries] {
        func make(_ key: String, _ name: String, _ unit: String, _ value: (FlightSample) -> Double?) -> (String, FlightSeries) {
            (key, FlightSeries(name: name, unit: unit, points: samples.compactMap { s in value(s).map { FlightSeries.Point(t: s.t, value: $0) } }))
        }
        var all = [
            make("height", "Height", "m", \.height),
            make("target", "Target height", "m", \.target),
            make("throttle", "Throttle", "%", \.throttle),
            make("roll", "Roll", "°", \.roll),
            make("pitch", "Pitch", "°", \.pitch),
            make("volts", "Battery", "V") { $0.volts.flatMap { $0 > 1 ? $0 : nil } },
            make("amps", "Current", "A", \.amps),
            make("linkLoss", "Messages lost", "%") { $0.linkLoss.map { $0 * 100 } },
            make("dataAge", "Data age", "s", \.dataAge),
            make("rssi", "Signal", "dBm") { $0.rssi.map(Double.init) },
            make("vibration", "Vibration", "m/s²", \.vibration),
        ]
        for i in 0..<4 {
            all.append(make("motor\(i + 1)", "Motor \(i + 1)", "µs") { s in s.motors.flatMap { $0.count > i && $0[i] > 0 ? Double($0[i]) : nil } })
        }
        return Dictionary(uniqueKeysWithValues: all.filter { !$0.1.isEmpty })
    }
}

/// Two flights side by side.
public struct FlightComparison: Sendable, Equatable {
    public struct Row: Sendable, Equatable, Identifiable {
        public var name: String
        public var unit: String
        public var a: Double?
        public var b: Double?
        public var id: String { name }
        /// b - a.
        public var difference: Double? { a.flatMap { a in b.map { $0 - a } } }
    }

    public var rows: [Row]

    public init(_ a: FlightRecord, _ b: FlightRecord) {
        let x = a.analytics, y = b.analytics
        func row(_ name: String, _ unit: String, _ value: (FlightAnalytics) -> Double?) -> Row { Row(name: name, unit: unit, a: value(x), b: value(y)) }
        rows = [
            row("Armed", "s") { $0.summary.armedSeconds },
            row("Airborne", "s") { $0.summary.airborneSeconds },
            row("Highest", "m") { $0.summary.maxHeight },
            row("Hover throttle", "%") { $0.summary.hoverThrottle },
            row("Battery at start", "V") { $0.summary.batteryStart },
            row("Lowest battery", "V") { $0.summary.batteryMin },
            row("Voltage drop", "V") { $0.voltageDrop },
            row("Charge used", "mAh") { $0.milliampHoursUsed },
            row("Largest tilt", "°") { $0.summary.maxTilt },
            row("Highest vibration", "m/s²") { $0.summary.maxVibration },
            row("Motor spread", "µs") { $0.summary.motorSpread },
            row("Longest link gap", "s") { $0.summary.longestLinkGap },
            row("Worst message loss", "%") { $0.worstLoss.map { $0 * 100 } },
            row("Warnings", "") { Double($0.warnings) },
            row("Errors and failsafes", "") { Double($0.errors + $0.failsafes) },
        ]
    }
}

/// The report of one flight, to save or share: Markdown for people, CSV for spreadsheets.
public enum FlightReport {
    static func n(_ v: Double?, _ format: String = "%.1f") -> String { v.map { String(format: format, $0) } ?? "-" }

    /// `product`: the app's name in the report's header; `aircraft`: the aircraft's name.
    public static func markdown(_ record: FlightRecord, product: String, aircraft: String, generated: Date = Date()) -> String {
        let a = record.analytics, s = a.summary
        let date = record.startedAt.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day().time(includingFractionalSeconds: false).timeSeparator(.colon).dateTimeSeparator(.space))
        var lines = [
            "# \(product) flight report",
            "",
            "Aircraft: \(aircraft) · Flight: \(record.id) · Started: \(date) · Source: \(record.source == .app ? "recorded by \(product)" : "fly_keys.py log \(record.origin ?? "")")",
            "Ending: \(record.ending)",
            "",
            "## Summary",
            "",
            "| | |", "|---|---|",
            "| Record | \(n(a.recordSeconds)) s |",
            "| Armed / airborne | \(n(s.armedSeconds)) s / \(n(s.airborneSeconds)) s |",
            "| Highest | \(n(s.maxHeight, "%.2f")) m |",
            "| Hover throttle | \(n(s.hoverThrottle, "%.0f")) % |",
            "| Battery | \(n(s.batteryStart, "%.2f")) V at start, \(n(s.batteryMin, "%.2f")) V lowest, \(n(s.batteryEnd, "%.2f")) V at end |",
            "| Charge used | \(n(a.milliampHoursUsed, "%.0f")) mAh, \(n(a.meanAmps)) A mean, \(n(a.maxAmps)) A highest |",
            "| Largest tilt | \(n(s.maxTilt)) ° |",
            "| Vibration | \(n(s.maxVibration)) m/s² highest, \(s.clippingEvents.map(String.init) ?? "-") clipping events |",
            "| Motors | \(s.motorMeans.map { $0.map { String(format: "%.0f", $0) }.joined(separator: " / ") } ?? "-") µs mean, spread \(n(s.motorSpread, "%.0f")) µs |",
            "| Link | \(a.linkGapCount) gap(s), longest \(n(s.longestLinkGap)) s, worst loss \(n(a.worstLoss.map { $0 * 100 })) %, weakest signal \(a.weakestSignal.map { "\($0) dBm" } ?? "-") |",
            "| Modes | \(s.modes.joined(separator: " → ")) |",
            "| Events | \(a.failsafes) failsafe(s), \(a.errors) error(s), \(a.warnings) warning(s) |",
            "",
            "## Time line",
            "",
            "| t (s) | Kind | What |", "|---:|---|---|",
        ]
        for e in a.timeline { lines.append("| \(String(format: "%.1f", e.t)) | \(e.kind.rawValue) | \(e.text.replacingOccurrences(of: "|", with: "/")) |") }
        lines += ["", "## Review", "",
                  "From the app's own record (telemetry as received, not the onboard log). Indoors the height is the barometer's; \"worked out\" means a model or a threshold, not a reading.", ""]
        if a.review.findings.isEmpty { lines.append("Nothing unusual found.") }
        else {
            lines += ["| t (s) | Kind | What | Source |", "|---:|---|---|---|"]
            for f in a.review.findings {
                lines.append("| \(String(format: "%.2f", f.t)) | \(f.kind.rawValue) | \(f.text.replacingOccurrences(of: "|", with: "/")) | \(f.inferred ? "worked out" : "read") |")
            }
        }
        lines += ["", "Generated \(generated.formatted(Date.ISO8601FormatStyle(timeZone: .current))) by \(product). Numbers come from the aircraft's telemetry as received on the ground; gaps in the link are gaps in the data."]
        return lines.joined(separator: "\n") + "\n"
    }

    /// Every sample, one line each.
    public static func csv(_ record: FlightRecord) -> String {
        var out = "t,armed,mode,height_m,target_m,climb_ms,roll_deg,pitch_deg,throttle_pct,volts,amps,mah,motor1_us,motor2_us,motor3_us,motor4_us,vibration_ms2,clipping,link_loss_pct,data_age_s,rssi_dbm,note\n"
        func f(_ v: Double?, _ format: String = "%.3f") -> String { v.map { String(format: format, $0) } ?? "" }
        for s in record.samples {
            let m = (0..<4).map { i in s.motors.flatMap { $0.count > i ? String($0[i]) : nil } ?? "" }
            let note = (s.note ?? "").replacingOccurrences(of: "\"", with: "'")
            out += [f(s.t), s.armed ? "1" : "0", s.mode ?? "", f(s.height), f(s.target), f(s.climb), f(s.roll, "%.2f"), f(s.pitch, "%.2f"),
                    f(s.throttle, "%.1f"), f(s.volts), f(s.amps, "%.2f"), f(s.mah, "%.0f")].joined(separator: ",")
            out += "," + m.joined(separator: ",") + ","
            out += [f(s.vibration, "%.2f"), s.clipping.map(String.init) ?? "", f(s.linkLoss.map { $0 * 100 }, "%.1f"), f(s.dataAge), s.rssi.map(String.init) ?? "",
                    note.isEmpty ? "" : "\"\(note)\""].joined(separator: ",")
            out += "\n"
        }
        return out
    }
}
