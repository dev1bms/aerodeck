import Foundation
import Testing
@testable import AeroDeckCore
import AeroDeckFake

@Suite struct FlyKeysLogs {
    static let csv = """
    t,armed,thr_pct,roll_deg,pitch_deg,volt,cmd_roll,cmd_pitch,height_m,climb_ms,vib_max_ms2,clip_total,mode,target_m,thr_pwm,cmd_yaw,note
    0.05,0,0.0,-0.0,-0.1,12.29,0,0,,0.00,0.0,0,0,0.0,1000,0,press a to arm
    0.11,0,0.0,-0.0,-0.1,12.29,0,0,,0.00,0.0,0,2,0.0,1000,0,press a to arm
    0.16,1,20.0,0.5,0.4,12.10,0,0,0.00,0.00,4.0,0,2,0.6,1200,0,
    0.22,1,58.0,1.5,-2.0,11.60,0,0,0.30,0.40,12.5,1,2,0.6,1336,0,
    0.27,1,57.0,-3.5,1.0,11.55,0,0,0.62,0.10,10.1,1,2,0.6,1330,0,
    1.80,1,58.0,-0.7,1.6,11.49,0,0,0.42,0.11,10.1,1,2,0.6,1336,0,link lost (nothing heard for 2 s): landing, motors NOT cut
    0.05,0,0.0,0.1,0.0,11.80,0,0,0.01,0.00,0.5,1,2,0.0,1000,0,
    """

    @Test func readsAFlyKeysLog() throws {
        let record = try FlyKeysLog.read(Self.csv, fileName: "2026-12-10_104123.csv", timeZone: TimeZone(identifier: "Europe/Madrid")!)
        #expect(record.source == .flyKeys && record.origin == "2026-12-10_104123.csv")
        #expect(record.startedAt == ISO8601DateFormatter().date(from: "2026-12-10T09:41:23Z"))
        #expect(record.samples.count == 7)
        #expect(record.samples.map(\.t) == record.samples.map(\.t).sorted(), "the restarted clock is carried forward")
        #expect(record.texts == ["press a to arm", "link lost (nothing heard for 2 s): landing, motors NOT cut"], "a note with a comma stays whole")
        #expect(record.ending.hasPrefix("link lost"))
        #expect(record.linkGaps.count == 1 && abs((record.linkGaps.first?.seconds ?? 0) - 1.53) < 0.01)
        let s = record.summary
        #expect(s.maxHeight == 0.62 && s.batteryStart == 12.29 && s.batteryMin == 11.49 && s.batteryEnd == 11.80)
        #expect(s.maxTilt == 3.5 && s.maxVibration == 12.5 && s.clippingEvents == 1)
        #expect(s.modes == ["Stabilize", "AltHold"])
        #expect(s.hoverThrottle.map { abs($0 - 57.666) < 0.01 } == true, "mean throttle above 0.15 m")
        #expect(s.motorMeans == nil, "fly_keys logs no per-motor outputs")
    }

    @Test func refusesOtherFiles() {
        #expect(throws: FlyKeysLog.ReadError.notAFlyKeysLog) { try FlyKeysLog.read("a,b\n1,2\n", fileName: "x.csv") }
        #expect(throws: FlyKeysLog.ReadError.empty) { try FlyKeysLog.read(String(Self.csv.split(separator: "\n")[0]), fileName: "x.csv") }
    }

    @Test func everyRealLogInGroundLogsReads() throws {
        // The logs fly_keys.py wrote on this machine, if they are here (they are not part of the app).
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let folder = root.appendingPathComponent("ground/logs")
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "csv" }
        for file in files {
            let record = try FlyKeysLog.read(String(contentsOf: file, encoding: .utf8), fileName: file.lastPathComponent)
            #expect(!record.samples.isEmpty, "\(file.lastPathComponent)")
        }
    }
}

@MainActor
@Suite(.serialized)
struct FlightRecording {
    @Test func recordsTheFakeFlightFromArmingToDisarming() async throws {
        var options = FakeAircraft.Options()
        options.scenario = .flight      // armed from 4 s to 26 s, 0.62 m
        let fake = FakeAircraft(options: options)
        let ports = try await fake.start()
        defer { fake.stop() }
        var config = quick(.demo(mavlinkPort: ports.mavlink, httpPort: ports.http))
        config.silenceLimit = 5
        let session = AircraftSession(config: config, store: MemoryAddressStore(), log: OutboundLog(directory: nil))
        var records: [FlightRecord] = []
        let recorder = FlightRecorder { records.append($0) }
        session.onTick { telemetry, _, now in recorder.feed(telemetry, at: now) }
        session.start()
        defer { session.stop() }

        #expect(await waitUntil(8) { recorder.current != nil }, "recording from arming")
        // The flight scenario disarms 26 s after the fake starts and the record closes postRoll (3 s) later: about 29 s.
        // 45 s leaves room on a busy CI machine; a passing run returns as soon as the record is there.
        #expect(await waitUntil(45) { !records.isEmpty }, "closed after disarming")
        let record = try #require(records.first)
        #expect(record.ending == "disarmed" && record.source == .app)
        let s = record.summary
        #expect((20...23.5).contains(s.armedSeconds), "armed \(s.armedSeconds) s")
        #expect((0.6...0.75).contains(s.maxHeight ?? 0))
        #expect((16...20).contains(s.airborneSeconds), "above 0.15 m from 5.6 s to 24.0 s: \(s.airborneSeconds) s")
        #expect(s.modes == ["AltHold"])
        #expect(s.motorMeans?.count == 4 && (s.motorMeans ?? []).allSatisfy { (1250...1400).contains($0) })
        #expect((s.motorSpread ?? 99) < 40)
        #expect(record.samples.first?.armed == false && record.samples.last?.armed == false, "a little before and after")
        #expect(record.texts.contains("Disarming motors"))
        #expect(record.linkGaps.isEmpty)

        // Saved and read back.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("q450-flights-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = FlightStore(directory: folder)
        try store.save(record)
        #expect(store.all() == [record])
    }
}
