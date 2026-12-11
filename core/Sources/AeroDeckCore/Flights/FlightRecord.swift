import Foundation

/// One moment of a flight, as the app or `fly_keys.py` saw it.
public struct FlightSample: Codable, Sendable, Equatable {
    /// Seconds since the record started.
    public var t: Double
    public var armed: Bool
    public var volts: Double?
    public var height: Double?
    public var climb: Double?
    public var roll: Double?
    public var pitch: Double?
    /// Motor output the controller reports, percent.
    public var throttle: Double?
    /// Pulse widths of outputs 1...4 in microseconds (what each speed controller was told).
    public var motors: [Int]?
    public var vibration: Double?
    public var clipping: Int?
    public var mode: String?
    /// A line the pilot's program or the controller wrote at this moment.
    public var note: String?

    // Stage A4 (Flights & Logs analytics). Optional: records saved before have none of them.
    /// Height hold: the target height the pilot's program asked for, metres.
    public var target: Double?
    /// Battery current, amperes, and charge used since power-up, mAh (when the controller measures current).
    public var amps: Double?
    public var mah: Double?
    /// Share of the controller's messages lost on the way in the last 10 s, 0...1.
    public var linkLoss: Double?
    /// Seconds since the last data arrived when this sample was taken: how late the picture is.
    public var dataAge: Double?
    /// Wi-Fi signal at the aircraft's bridge, dBm.
    public var rssi: Int?

    // K39 / brief item 4 (direct-control logs, B29): what the pilot asked for and the barometer alone. Optional as above.
    /// Climb rate the app asked for, m/s (+ up), after its limits.
    public var climbRequest: Double?
    /// Lean asked for (roll, pitch: -1...1 of the lean limit) and turn asked for (yaw, -1...1).
    public var askedRoll: Double?
    public var askedPitch: Double?
    public var askedYaw: Double?
    /// Height from the barometer's pressure alone, metres above the take-off point (not the controller's estimate).
    public var baro: Double?

    public init(t: Double, armed: Bool, volts: Double? = nil, height: Double? = nil, climb: Double? = nil, roll: Double? = nil,
                pitch: Double? = nil, throttle: Double? = nil, motors: [Int]? = nil, vibration: Double? = nil, clipping: Int? = nil,
                mode: String? = nil, note: String? = nil, target: Double? = nil, amps: Double? = nil, mah: Double? = nil,
                linkLoss: Double? = nil, dataAge: Double? = nil, rssi: Int? = nil, climbRequest: Double? = nil,
                askedRoll: Double? = nil, askedPitch: Double? = nil, askedYaw: Double? = nil, baro: Double? = nil) {
        self.t = t; self.armed = armed; self.volts = volts; self.height = height; self.climb = climb; self.roll = roll
        self.pitch = pitch; self.throttle = throttle; self.motors = motors; self.vibration = vibration; self.clipping = clipping
        self.mode = mode; self.note = note
        self.target = target; self.amps = amps; self.mah = mah; self.linkLoss = linkLoss; self.dataAge = dataAge; self.rssi = rssi
        self.climbRequest = climbRequest; self.askedRoll = askedRoll; self.askedPitch = askedPitch; self.askedYaw = askedYaw; self.baro = baro
    }
}

/// A flight: everything between arming and disarming, a little before and after.
public struct FlightRecord: Codable, Sendable, Equatable, Identifiable {
    public enum Source: String, Codable, Sendable {
        /// Recorded by this app while it listened.
        case app
        /// Read from a CSV log of ground/fly_keys.py.
        case flyKeys
    }

    public var id: String
    public var source: Source
    public var startedAt: Date
    public var samples: [FlightSample]
    /// Texts of the controller during the flight.
    public var texts: [String]
    /// Silences of the link longer than a second while armed: (start, length) in record seconds.
    public var linkGaps: [Gap]
    /// How the record ended ("disarmed", "link lost", "log ends").
    public var ending: String
    /// Where it came from: a file name for an imported log.
    public var origin: String?
    /// Texts of the controller with their time and severity (stage A4; nil in records saved before).
    public var events: [FlightEvent]?
    /// D80: the motor number (1...4) each of outputs 1...4 drove (SERVOn_FUNCTION), as read from the aircraft; nil = not
    /// known (records saved before, logs read from a file with no aircraft connected).
    public var motorOfOutput: [Int]?

    public struct Gap: Codable, Sendable, Equatable {
        public var at: Double
        public var seconds: Double
    }

    public init(id: String, source: Source, startedAt: Date, samples: [FlightSample], texts: [String] = [], linkGaps: [Gap] = [],
                ending: String, origin: String? = nil, events: [FlightEvent]? = nil, motorOfOutput: [Int]? = nil) {
        self.id = id; self.source = source; self.startedAt = startedAt; self.samples = samples; self.texts = texts
        self.linkGaps = linkGaps; self.ending = ending; self.origin = origin; self.events = events
        self.motorOfOutput = motorOfOutput
    }

    public var summary: FlightSummary { FlightSummary(self) }
}

/// What a flight comes to, in numbers.
public struct FlightSummary: Sendable, Equatable {
    /// Seconds armed.
    public var armedSeconds: Double
    /// Seconds above 0.15 m while armed (airborne).
    public var airborneSeconds: Double
    public var maxHeight: Double?
    public var batteryStart: Double?
    public var batteryMin: Double?
    public var batteryEnd: Double?
    /// Largest roll or pitch, degrees.
    public var maxTilt: Double?
    public var maxVibration: Double?
    /// Accelerometer clipping events during the record.
    public var clippingEvents: Int?
    /// Mean throttle while airborne, percent: what the aircraft needs to hover.
    public var hoverThrottle: Double?
    /// Per output 1...4 while airborne: mean pulse width.
    public var motorMeans: [Double]?
    /// Largest difference between the outputs' means, microseconds. A big spread = a motor or propeller working
    /// harder than the others (weight off centre, a bent propeller, a weak motor).
    public var motorSpread: Double?
    /// Steady-hover motor balance with plain findings (B29), nil without enough steady samples with motor outputs.
    public var motorBalance: MotorBalance?
    public var longestLinkGap: Double?
    public var modes: [String]

    init(_ record: FlightRecord) {
        let armed = record.samples.filter(\.armed)
        let airborne = armed.filter { ($0.height ?? 0) > 0.15 }
        func span(_ samples: [FlightSample]) -> Double {
            // Sum of steps between consecutive samples that both belong to the set (gaps over 2 s do not count).
            var total = 0.0
            for (a, b) in zip(samples, samples.dropFirst()) where b.t - a.t < 2 { total += b.t - a.t }
            return total
        }
        armedSeconds = span(armed)
        airborneSeconds = span(airborne)
        maxHeight = armed.compactMap(\.height).max()
        let volts = record.samples.compactMap(\.volts).filter { $0 > 1 }
        batteryStart = volts.first
        batteryMin = armed.compactMap(\.volts).filter { $0 > 1 }.min()
        batteryEnd = volts.last
        maxTilt = armed.compactMap { s in s.roll.flatMap { r in s.pitch.map { max(abs(r), abs($0)) } } }.max()
        maxVibration = armed.compactMap(\.vibration).max()
        let clips = record.samples.compactMap(\.clipping)
        clippingEvents = clips.isEmpty ? nil : (clips.max() ?? 0) - (clips.min() ?? 0)
        let throttles = airborne.compactMap(\.throttle)
        hoverThrottle = throttles.isEmpty ? nil : throttles.reduce(0, +) / Double(throttles.count)
        let outputs = airborne.compactMap(\.motors).filter { $0.count >= 4 }
        if outputs.isEmpty {
            motorMeans = nil
            motorSpread = nil
        } else {
            let means = (0..<4).map { i in Double(outputs.map { $0[i] }.reduce(0, +)) / Double(outputs.count) }
            motorMeans = means
            motorSpread = (means.max() ?? 0) - (means.min() ?? 0)
        }
        motorBalance = MotorBalance.analyse(record.samples, motorOfOutput: record.motorOfOutput)
        longestLinkGap = record.linkGaps.map(\.seconds).max()
        var seen: [String] = []
        for mode in record.samples.compactMap(\.mode) where seen.last != mode { if !seen.contains(mode) { seen.append(mode) } }
        modes = seen
    }
}

// MARK: Logs of ground/fly_keys.py

/// Reads the CSV logs that `ground/fly_keys.py` writes into ground/logs (one file per run of the program).
public enum FlyKeysLog {
    /// Column names of the first line, as fly_keys.py writes them (2026-12-10).
    public static let columns = ["t", "armed", "thr_pct", "roll_deg", "pitch_deg", "volt", "cmd_roll", "cmd_pitch", "height_m", "climb_ms",
                                 "vib_max_ms2", "clip_total", "mode", "target_m", "thr_pwm", "cmd_yaw", "note"]

    public enum ReadError: Error, Equatable {
        case notAFlyKeysLog
        case empty
    }

    /// The start time is taken from the file name (`2026-12-10_104123.csv`, local time) when it has that form.
    public static func read(_ text: String, fileName: String, timeZone: TimeZone = .current) throws(ReadError) -> FlightRecord {
        var lines = text.split(whereSeparator: \.isNewline).map(String.init)
        guard let header = lines.first?.split(separator: ",", omittingEmptySubsequences: false).map(String.init),
              header.contains("t"), header.contains("armed") else { throw .notAFlyKeysLog }
        lines.removeFirst()
        let index = Dictionary(uniqueKeysWithValues: header.enumerated().map { ($1, $0) })
        var samples: [FlightSample] = []
        var texts: [String] = []
        var lastT = -Double.infinity
        var offset = 0.0
        for line in lines {
            // The note may hold commas: everything from the note column on is the note.
            let parts = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= header.count - 1 else { continue }
            func field(_ name: String) -> String? {
                guard let i = index[name], i < parts.count else { return nil }
                return name == "note" ? parts[i...].joined(separator: ",") : parts[i]
            }
            func double(_ name: String) -> Double? { field(name).flatMap { Double($0) } }
            // Direct control logs (B29) carry the four motor outputs.
            let motorCols = ["m1", "m2", "m3", "m4"].compactMap { field($0).flatMap { Int($0) } }
            guard var t = double("t") else { continue }
            // fly_keys restarts its clock when it reconnects; keep the record's time running forward.
            if t + offset < lastT - 0.5 { offset = lastT - t + 0.05 }
            t += offset
            lastT = t
            let note = field("note").map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
            if let note, texts.last != note { texts.append(note) }
            samples.append(FlightSample(t: t, armed: field("armed") == "1", volts: double("volt"), height: double("height_m"),
                                        climb: double("climb_ms"), roll: double("roll_deg"), pitch: double("pitch_deg"),
                                        throttle: double("thr_pct"), motors: motorCols.count == 4 ? motorCols : nil, vibration: double("vib_max_ms2"),
                                        clipping: double("clip_total").map { Int($0) }, mode: field("mode").flatMap(Int.init).map { CopterMode(number: UInt32($0)).name },
                                        note: note, target: double("target_m").flatMap { $0 > 0 ? $0 : nil },
                                        climbRequest: double("climb_req"), askedRoll: double("cmd_roll"), askedPitch: double("cmd_pitch"),
                                        askedYaw: double("cmd_yaw"), baro: double("baro_m")))
        }
        guard !samples.isEmpty else { throw .empty }
        let ending: String
        if let last = texts.last, last.lowercased().contains("link lost") { ending = "link lost: " + last } else if samples.last?.armed == true { ending = "log ends while armed" } else { ending = "disarmed" }
        return FlightRecord(id: "flykeys-" + fileName, source: .flyKeys, startedAt: startDate(fileName: fileName, timeZone: timeZone) ?? Date(timeIntervalSince1970: 0),
                            samples: samples, texts: texts, linkGaps: gaps(samples), ending: ending, origin: fileName)
    }

    static func startDate(fileName: String, timeZone: TimeZone) -> Date? {
        // fly_keys.py names its logs "yyyy-MM-dd_HHmmss.csv", and "..._dry.csv" for a dry run: only the first 17 characters are the time.
        let stem = String(fileName.prefix(17))
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd_HHmmss"
        return formatter.date(from: stem)
    }

    /// fly_keys writes a line about every 55 ms while it hears the aircraft: a longer step while armed is a gap.
    static func gaps(_ samples: [FlightSample]) -> [FlightRecord.Gap] {
        zip(samples, samples.dropFirst()).compactMap { a, b in
            a.armed && b.t - a.t > 1 ? FlightRecord.Gap(at: a.t, seconds: b.t - a.t) : nil
        }
    }
}
