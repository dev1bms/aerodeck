import Foundation
import Testing
@testable import AeroDeckCore
import AeroDeckFake

/// Stage A4.4: Flights & Logs analytics (brief A4 item 5).
@Suite struct FlightAnalyticsOfALog {
    static var record: FlightRecord {
        try! FlyKeysLog.read(FlyKeysLogs.csv, fileName: "2026-12-10_104123.csv", timeZone: TimeZone(identifier: "Europe/Madrid")!)
    }

    @Test func oneTimeLineInOrder() {
        let timeline = Self.record.timeline
        #expect(timeline.map(\.t) == timeline.map(\.t).sorted())
        let kinds = timeline.map(\.kind)
        #expect(kinds.first == .note, "press a to arm")
        #expect(kinds.contains(.armed) && kinds.contains(.disarmed) && kinds.contains(.takeOff) && kinds.contains(.linkGap))
        #expect(timeline.contains { $0.kind == .mode && $0.text == "mode AltHold" })
        #expect(timeline.contains { $0.kind == .error && $0.text.hasPrefix("link lost") }, "a lost link stands out")
        let gap = timeline.first { $0.kind == .linkGap }
        #expect(gap.map { abs(($0.seconds ?? 0) - 1.53) < 0.01 } == true)
    }

    @Test func theNumbersOfTheFlight() {
        let a = Self.record.analytics
        #expect(abs(a.voltageDrop! - 0.80) < 1e-9)
        #expect(a.milliampHoursUsed == nil && a.maxAmps == nil, "fly_keys logs no current")
        #expect(a.linkGapCount == 1 && a.errors == 1 && a.failsafes == 0)
        #expect(a.series["height"]?.points.count == 5, "the two first lines have no height")
        #expect(a.series["target"]?.points.first?.value == 0.6, "target heights of height hold are charted")
        #expect(a.series["amps"] == nil && a.series["motor1"] == nil, "no empty charts")
        #expect(a.series["volts"]?.range == 11.49...12.29)
    }

    @Test func twoFlightsSideBySide() {
        let a = Self.record
        var b = a
        b.samples = b.samples.map { var s = $0; s.height = s.height.map { $0 * 2 }; s.volts = s.volts.map { $0 - 0.2 }; return s }
        let rows = FlightComparison(a, b).rows
        let highest = rows.first { $0.name == "Highest" }
        #expect(highest?.a == 0.62 && highest?.b == 1.24 && abs((highest?.difference ?? 0) - 0.62) < 1e-9)
        #expect(rows.first { $0.name == "Lowest battery" }.map { abs(($0.difference ?? 0) + 0.2) < 1e-9 } == true)
        #expect(rows.count == 15)
    }

    @Test func theReportForPeopleAndForSpreadsheets() {
        let record = Self.record
        let md = FlightReport.markdown(record, product: "AeroDeck", aircraft: "Q450-P1")
        #expect(md.hasPrefix("# AeroDeck flight report"))
        #expect(md.contains("Aircraft: Q450-P1") && md.contains("## Summary") && md.contains("## Time line"))
        #expect(md.contains("| Highest | 0.62 m |"))
        #expect(md.contains("link gap"))
        let csv = FlightReport.csv(record)
        let lines = csv.split(separator: "\n")
        #expect(lines.count == record.samples.count + 1)
        #expect(lines.first?.hasPrefix("t,armed,mode,height_m,target_m") == true)
        #expect(lines.last?.contains("\"link lost") == false, "the note of the last sample is empty")
        #expect(csv.contains("\"link lost (nothing heard for 2 s): landing, motors NOT cut\""), "a note with commas stays one field")
    }

    @Test func recordsSavedBeforeStageA4StillRead() throws {
        // A record as the app saved it before: none of the new fields.
        let old = """
        {"id":"app-old","source":"app","startedAt":800000000,"samples":[{"t":0,"armed":true,"height":0.5,"volts":12.1}],
         "texts":["Disarming motors"],"linkGaps":[],"ending":"disarmed"}
        """
        let record = try JSONDecoder().decode(FlightRecord.self, from: Data(old.utf8))
        #expect(record.events == nil && record.samples.first?.amps == nil && record.samples.first?.linkLoss == nil)
        #expect(record.analytics.summary.maxHeight == 0.5)
        // And a new one goes through storage unchanged.
        var new = record
        new.events = [FlightEvent(t: 1, controllerText: "Crash: Disarming", severity: 2)]
        new.samples[0].amps = 9.5
        new.samples[0].rssi = -55
        let back = try JSONDecoder().decode(FlightRecord.self, from: JSONEncoder().encode(new))
        #expect(back == new && back.events?.first?.kind == .error)
    }

    @Test func controllerTextsAreSortedBySeverity() {
        #expect(FlightEvent.kind(of: "Radio Failsafe - Disarming", severity: 2) == .failsafe)
        #expect(FlightEvent.kind(of: "Fence Breached", severity: 2) == .failsafe)
        #expect(FlightEvent.kind(of: "Crash: Disarming", severity: 2) == .error)
        #expect(FlightEvent.kind(of: "PreArm: Battery low", severity: 3) == .error)
        #expect(FlightEvent.kind(of: "EKF3 IMU0 is using GPS", severity: 6) == .info)
        #expect(FlightEvent.kind(of: "0.2 m over the ceiling: pushing down", severity: nil) == .warning)
        #expect(FlightEvent.kind(of: "at the ceiling (1.2 m): climb stopped", severity: nil) == .warning)
        #expect(FlightEvent.kind(of: "STOP key: motors off", severity: nil) == .error)
    }
}

@MainActor
@Suite(.serialized)
struct FlightAnalyticsOfARecording {
    @Test func theRecorderKeepsCurrentLinkAndTimedTexts() async throws {
        var options = FakeAircraft.Options()
        options.scenario = .flight
        let fake = FakeAircraft(options: options)
        let ports = try await fake.start()
        defer { fake.stop() }
        var config = quick(.demo(mavlinkPort: ports.mavlink, httpPort: ports.http))
        config.silenceLimit = 5
        let session = AircraftSession(config: config, store: MemoryAddressStore(), log: OutboundLog(directory: nil))
        var records: [FlightRecord] = []
        let recorder = FlightRecorder { records.append($0) }
        session.onTick { telemetry, link, now in recorder.feed(telemetry, link: link, at: now) }
        session.start()
        defer { session.stop() }
        // The flight scenario disarms 26 s after the fake starts and the record closes postRoll (3 s) later: about 29 s.
        // 45 s leaves room on a busy CI machine; a passing run returns as soon as the record is there.
        #expect(await waitUntil(45) { !records.isEmpty })
        let record = try #require(records.first)
        #expect(record.samples.contains { $0.linkLoss != nil } && record.samples.allSatisfy { ($0.dataAge ?? 0) < 1.5 })
        let disarm = record.events?.first { $0.text == "Disarming motors" }
        #expect(disarm != nil && (disarm?.t ?? 0) > 20, "the text keeps its moment: \(disarm?.t ?? -1) s")
        let timeline = record.timeline
        #expect(timeline.filter { $0.kind == .armed }.count == 1 && timeline.filter { $0.kind == .disarmed }.count == 1)
        #expect(timeline.contains { $0.kind == .takeOff } && timeline.contains { $0.kind == .landing && $0.text == "on the ground" })
        let a = record.analytics
        #expect(a.series["motor1"] != nil && a.series["linkLoss"] != nil && a.maxMotorOutput != nil)
    }
}

/// A chart line breaks where a reading is missing (seen on the real flight of 10:21: no target for two minutes).
@Suite struct FlightSeriesRuns {
    @Test func aHoleStartsANewRun() {
        let points = [0.0, 0.2, 0.4, 3.0, 3.2, 10.0].map { FlightSeries.Point(t: $0, value: 1) }
        let runs = FlightSeries(name: "target", unit: "m", points: points).segments()
        #expect(runs.map(\.count) == [3, 2, 1])
        #expect(FlightSeries(name: "x", unit: "", points: []).segments().isEmpty)
    }

    /// fly_keys.py adds "_dry" to a dry run's log name; the date must still be read (it showed 1 Jan 1970).
    @Test func aDryRunLogKeepsItsDate() {
        let utc = TimeZone(identifier: "UTC")!
        let plain = FlyKeysLog.startDate(fileName: "2026-12-10_172247.csv", timeZone: utc)
        #expect(plain != nil)
        #expect(FlyKeysLog.startDate(fileName: "2026-12-10_172247_dry.csv", timeZone: utc) == plain)
        #expect(FlyKeysLog.startDate(fileName: "notes.csv", timeZone: utc) == nil)
    }
}
