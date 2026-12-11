import Foundation

/// Records every flight the app hears: from a few seconds before arming to a few seconds after disarming. It only
/// listens; it is fed the session's readings four times a second.
@MainActor
public final class FlightRecorder {
    /// Seconds kept from before arming, and recorded after disarming.
    public static let preRoll: TimeInterval = 5
    public static let postRoll: TimeInterval = 3
    /// A flight whose aircraft was not heard for this long is closed as "link lost".
    public static let giveUpAfter: TimeInterval = 30

    public private(set) var current: FlightRecord?
    private var startDate = Date()
    private var buffer: [(date: Date, sample: FlightSample)] = []
    private var disarmedAt: Date?
    private var lastHeard: Date?
    private var gapStart: Date?
    private var lastMessageID = 0
    private var finished: (FlightRecord) -> Void
    private var link: LinkStats?

    public init(onFinished: @escaping (FlightRecord) -> Void) {
        finished = onFinished
    }

    /// One reading of the session. `now` is the session's clock. `link`: the link's numbers for the analytics.
    public func feed(_ telemetry: TelemetryState, link: LinkStats, at now: Date) {
        self.link = link
        feed(telemetry, at: now)
    }

    /// One reading of the session. `now` is the session's clock.
    public func feed(_ telemetry: TelemetryState, at now: Date) {
        guard let heartbeat = telemetry.heartbeat else { return }
        let fresh = heartbeat.isFresh(at: now)
        if fresh { lastHeard = now }

        if var record = current {
            // A silence while armed: kept as a gap of the link.
            if !fresh, gapStart == nil, disarmedAt == nil { gapStart = lastHeard ?? now }
            if fresh, let start = gapStart {
                let seconds = now.timeIntervalSince(start)
                if seconds > 1 { record.linkGaps.append(.init(at: start.timeIntervalSince(startDate), seconds: seconds)) }
                gapStart = nil
            }
            if fresh { record.samples.append(sample(telemetry, at: now)) }
            for message in telemetry.messages where message.id > lastMessageID {
                record.texts.append(message.text)
                record.events = (record.events ?? []) + [FlightEvent(t: message.lastAt.timeIntervalSince(startDate), controllerText: message.text, severity: message.severity)]
                lastMessageID = message.id
            }
            current = record
            if fresh, heartbeat.value.isArmed {
                disarmedAt = nil
            } else if fresh, disarmedAt == nil {
                disarmedAt = now
            }
            if let disarmedAt, now.timeIntervalSince(disarmedAt) >= Self.postRoll {
                close(ending: "disarmed")
            } else if !fresh, now.timeIntervalSince(lastHeard ?? now) >= Self.giveUpAfter {
                close(ending: "link lost")
            }
            return
        }

        guard fresh else { return }
        buffer.append((now, sample(telemetry, at: now)))
        buffer.removeAll { now.timeIntervalSince($0.date) > Self.preRoll }
        lastMessageID = telemetry.messages.last?.id ?? lastMessageID
        if heartbeat.value.isArmed {
            // Armed: the record starts with what was heard just before.
            startDate = buffer.first?.date ?? now
            let samples = buffer.map { entry -> FlightSample in
                var sample = entry.sample
                sample.t = entry.date.timeIntervalSince(startDate)
                return sample
            }
            current = FlightRecord(id: "app-" + Self.idFormatter.string(from: startDate), source: .app, startedAt: startDate,
                                   samples: samples, ending: "recording", events: [], motorOfOutput: telemetry.motorOrder)
            buffer = []
            disarmedAt = nil
            gapStart = nil
        }
    }

    /// The session stopped (the pilot switched the link off, the app quit): a flight being recorded is kept as it is.
    public func stop() {
        if current != nil { close(ending: "the app stopped listening") }
        buffer = []
    }

    private func close(ending: String) {
        guard var record = current else { return }
        if let start = gapStart { record.linkGaps.append(.init(at: start.timeIntervalSince(startDate), seconds: (lastHeard ?? start).timeIntervalSince(start))) }
        record.ending = ending
        current = nil
        gapStart = nil
        disarmedAt = nil
        finished(record)
    }

    private func sample(_ t: TelemetryState, at now: Date) -> FlightSample {
        FlightSample(t: now.timeIntervalSince(startDate), armed: t.isArmed == true, volts: t.battery?.value, height: t.height?.value,
                     climb: t.climb?.value, roll: t.attitude?.value.roll, pitch: t.attitude?.value.pitch,
                     throttle: t.throttle.map { Double($0.value) }, motors: t.motors.map { Array($0.value.microseconds.prefix(4)) },
                     vibration: t.vibration?.value.worst, clipping: t.vibration.map { Int($0.value.clipping) }, mode: t.mode?.name,
                     amps: t.current?.value ?? t.batteryDetail?.value.amperes, mah: t.batteryDetail?.value.consumedMilliampHours,
                     linkLoss: link?.recentLoss(at: now), dataAge: link?.lastByteAt.map { now.timeIntervalSince($0) },
                     rssi: t.radio?.value.rssiDBm)
    }

    static let idFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HHmmss"
        return formatter
    }()
}

/// The flights on disk: one JSON file per flight in the app's own folder.
public final class FlightStore: @unchecked Sendable {
    public let directory: URL
    private let lock = NSLock()

    public init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public func save(_ record: FlightRecord) throws {
        let encoder = JSONEncoder()
        let data = try encoder.encode(record)
        lock.lock(); defer { lock.unlock() }
        try data.write(to: directory.appendingPathComponent(Self.fileName(record.id)), options: .atomic)
    }

    /// Newest first. Files that cannot be read are skipped.
    public func all() -> [FlightRecord] {
        lock.lock(); defer { lock.unlock() }
        let decoder = JSONDecoder()
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(FlightRecord.self, from: Data(contentsOf: $0)) }
            .sorted { $0.startedAt > $1.startedAt }
    }

    static func fileName(_ id: String) -> String {
        id.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? String($0) : "_" }.joined() + ".json"
    }
}
