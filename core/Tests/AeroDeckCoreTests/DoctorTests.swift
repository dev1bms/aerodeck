import Foundation
import Testing
@testable import AeroDeckCore
import AeroDeckFake

/// AeroDeck Doctor (phase E2): the rules of the report on fixed readings, then one run against the fake aircraft.
@Suite struct DoctorRules {
    typealias Bench = PreflightChecklist.Bench

    /// A bench set for indoors (the safety settings as the profile wants them) plus what Doctor reads on top.
    static func bench(servo: [Float] = [35, 34, 36, 33], batteryLow: Float = 10.5, batteryCritical: Float = 10.0, logging: Float = 1,
                      errors: [String] = []) -> Bench {
        var bench = Bench()
        let now = PreflightChecklist.now
        var values: [String: Float] = ["BATT_LOW_VOLT": batteryLow, "BATT_CRT_VOLT": batteryCritical, "LOG_BACKEND_TYPE": logging, "DEV_OPTIONS": 0]
        for (i, f) in servo.enumerated() { values["SERVO\(i + 1)_FUNCTION"] = f }
        for (name, value) in values {
            bench.telemetry.apply(.paramValue(ParamValue(name: name, value: value, type: 9, count: 900, index: 0)), from: PreflightChecklist.frame(22), at: now)
        }
        for text in errors {
            bench.telemetry.apply(.statusText(StatusText(severity: 3, text: text, id: 0, chunkSequence: 0)), from: PreflightChecklist.frame(253), at: now)
        }
        return bench
    }

    static func settings(_ json: String) -> BridgeLinkSettings? { BridgeSettings(json: Data(json.utf8))?.link }
    static let ownNetwork = settings(#"{"esp32_mode": 1, "trans_pack_size": 128, "baud": 57600}"#)

    static func items(_ bench: Bench, heard: Bool = true, bridge: BridgeLinkSettings? = ownNetwork, rest: [RestCheck.Finding]? = nil) -> [Doctor.Item] {
        Doctor.evaluate(Doctor.Input(now: PreflightChecklist.now, telemetry: bench.telemetry, link: bench.link, profile: .indoor, heard: heard,
                                     ratesConfirmed: true, othersOnBridge: [], bridgeSettings: bridge, rest: rest))
    }

    static func item(_ items: [Doctor.Item], _ id: String) -> Doctor.Item? { items.first { $0.id == id } }

    @Test func anAircraftSetForIndoorsHasNoCriticalItem() {
        let items = Self.items(Self.bench())
        #expect(items.filter { $0.level == .critical }.isEmpty, "\(items.filter { $0.level == .critical })")
        #expect(Self.item(items, "fc.motors")?.level == .ok)
        #expect(Self.item(items, "fc.motors")?.detail.hasPrefix("output 1 drives M3, output 2 drives M2, output 3 drives M4, output 4 drives M1") == true)
        #expect(Self.item(items, "battery.failsafe")?.level == .ok)
        #expect(Self.item(items, "bridge.network")?.level == .ok && Self.item(items, "bridge.packets")?.level == .ok)
        // The barometer is the only height sensor indoors: said, not hidden (no invented precision).
        #expect(Self.item(items, "altitude.indoor")?.level == .warning)
        // No AUTOPILOT_VERSION in this bench: the version is a warning, not a guess.
        #expect(Self.item(items, "fc.version")?.level == .warning)
    }

    @Test func theFlightModeChoiceIsThePilotsNotTheAircrafts() {
        #expect(Self.item(Self.items(Self.bench()), "mode.choice") == nil)
    }

    @Test func nothingHeardIsOneCriticalItem() {
        let items = Self.items(Self.bench(), heard: false)
        #expect(items.map(\.id) == ["link.found"] && items[0].level == .critical)
    }

    @Test func aMotorDrivenTwiceOrNotAtAllIsCritical() {
        #expect(Self.item(Self.items(Self.bench(servo: [33, 33, 35, 36])), "fc.motors")?.level == .critical)
        #expect(Self.item(Self.items(Self.bench(servo: [33, 34, 35, 0])), "fc.motors")?.detail.contains("function 0") == true)
    }

    @Test func batteryFailsafeVoltagesMustBeSetAndInOrder() {
        #expect(Self.item(Self.items(Self.bench(batteryLow: 0, batteryCritical: 0)), "battery.failsafe")?.level == .warning)
        #expect(Self.item(Self.items(Self.bench(batteryLow: 10.0, batteryCritical: 10.5)), "battery.failsafe")?.level == .warning)
    }

    @Test func loggingOffIsSaid() {
        #expect(Self.item(Self.items(Self.bench(logging: 0)), "fc.logging")?.level == .warning)
    }

    @Test func theControllersOwnErrorsAreShownButNotThePreArmReports() {
        let items = Self.items(Self.bench(errors: ["PreArm: Throttle below failsafe", "Bad AHRS"]))
        #expect(Self.item(items, "fc.errors")?.detail == "Bad AHRS")
    }

    @Test func aBridgeOnAnotherNetworkAndBigPacketsAreWarnings() {
        let items = Self.items(Self.bench(), bridge: Self.settings(#"{"esp32_mode": 2, "trans_pack_size": 576}"#))
        #expect(Self.item(items, "bridge.network")?.level == .warning)
        #expect(Self.item(items, "bridge.network")?.detail.contains("MAVLINK_SIGNING") == true)
        #expect(Self.item(items, "bridge.packets")?.level == .warning)
        #expect(Self.item(Self.items(Self.bench(), bridge: nil), "bridge.settings")?.level == .warning)
    }

    @Test func restCheckProblemsBlockAndAdviceWarns() {
        let rest = [RestCheck.Finding(id: "moved", level: .problem, title: "The aircraft moved during the check", evidence: "roll changed 2.0°", fix: .repeatCheck),
                    RestCheck.Finding(id: "baro", level: .advice, title: "Barometer noisy", evidence: "noise 0.2 m", fix: .baroCover)]
        let items = Self.items(Self.bench(), rest: rest)
        #expect(Self.item(items, "rest.moved")?.level == .critical)
        #expect(Self.item(items, "rest.baro")?.level == .warning)
        #expect(Self.item(items, "rest.baro")?.detail.hasSuffix("Fix: " + RestCheck.Fix.baroCover.rawValue) == true)
    }

    @Test func aFlakyLinkMakesTheReportNotReady() {
        var bench = Self.bench()
        for i in 0..<20 {   // every second frame missing for the last two seconds (as SafetyTests' poor link)
            let t = PreflightChecklist.now.addingTimeInterval(-2 + Double(i) * 0.1)
            bench.link.noteFrame(MAVLinkFrame(sequence: UInt8(100 + i * 2), systemID: 1, componentID: 1, messageID: 30, payload: []), at: t)
        }
        let items = Self.items(bench)
        #expect(Self.item(items, "link.loss")?.level == .critical)
        let report = Doctor.Report(generated: PreflightChecklist.now, target: "t", profile: "indoor", seconds: 1, facts: [], items: items,
                                   sent: "", sentReadOnly: true)
        #expect(report.exitCode == 1 && report.verdict.hasPrefix("NOT READY"))
    }

    @Test func theExitCodeFollowsTheWorstItemAndTheAudit() {
        func report(_ level: Doctor.Level, readOnly: Bool = true) -> Doctor.Report {
            Doctor.Report(generated: PreflightChecklist.now, target: "t", profile: "indoor", seconds: 1, facts: [],
                          items: [Doctor.Item("a", "Link", "A", "a", .ok), Doctor.Item("b", "Link", "B", "b", level)], sent: "", sentReadOnly: readOnly)
        }
        #expect(report(.ok).exitCode == 0 && report(.ok).verdict == "ready: every check passed")
        #expect(report(.warning).exitCode == 0)
        #expect(report(.critical).exitCode == 1 && report(.critical).verdict.hasPrefix("NOT READY"))
        #expect(report(.ok, readOnly: false).exitCode == 1 && report(.ok, readOnly: false).verdict.hasPrefix("NOT READ-ONLY"))
    }

    @Test func theReportSurvivesJSON() throws {
        let items = Self.items(Self.bench())
        let report = Doctor.Report(generated: PreflightChecklist.now, target: "test aircraft", profile: "indoor", seconds: 12,
                                   facts: [Doctor.Fact("Battery", "12.40 V")], items: items, sent: "clean", sentReadOnly: true)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        #expect(try decoder.decode(Doctor.Report.self, from: report.json()) == report)
        let object = try #require(try JSONSerialization.jsonObject(with: report.json()) as? [String: Any])
        #expect(object["verdict"] as? String == report.verdict && object["worst"] as? String == "warning")
        #expect(report.markdown.contains("| WARNING | Height indoors |"))
    }
}

/// One Doctor run through the app's own session against the fake aircraft (loopback): read-only, and nothing in the
/// report that identifies a network or a device.
@MainActor
@Suite(.serialized)
struct DoctorAgainstFakeAircraft {
    @Test func aRunIsReadOnlyAndNamesNoAddressNetworkOrPassword() async throws {
        let fake = FakeAircraft()
        let ports = try await fake.start()
        defer { fake.stop() }
        var config = quick(.demo(mavlinkPort: ports.mavlink, httpPort: ports.http))
        config.udpPort = ports.udp
        config.transport = .automatic
        let session = AircraftSession(config: config, store: MemoryAddressStore(), log: OutboundLog(directory: nil))
        var options = DoctorRun.Options()
        options.settle = 3
        options.grace = 8
        options.timeout = 45      // real margin for a busy CI machine (E1 lesson); a normal run ends after about 4 s
        options.target = "test aircraft"
        let report = await DoctorRun.run(session, options: options)

        #expect(!report.items.contains { $0.id == "link.found" }, "the fake was not heard: \(report.text)")
        #expect(report.sentReadOnly, "\(report.sent)")
        #expect(report.sent.contains("0 violation(s)"))
        // The fake holds the aircraft's settings of 2026-12-10: radio failsafe RTL, no fence. Not ready for indoors.
        #expect(report.items.first { $0.id == "failsafe.link" }?.level == .critical)
        #expect(report.items.first { $0.id == "altitude.fence" }?.level == .critical)
        #expect(report.exitCode == 1)
        // Its bridge joins a network with 576-byte packets.
        #expect(report.items.first { $0.id == "bridge.network" }?.level == .warning)
        #expect(report.items.first { $0.id == "bridge.packets" }?.level == .warning)
        #expect(report.items.first { $0.id == "fc.motors" }?.level == .ok)
        #expect(report.facts.contains { $0.name == "Controller" && $0.value.hasPrefix("ArduCopter 4.7.3") })

        let everything = report.text + report.markdown + String(decoding: try report.json(), as: UTF8.self)
        for secret in ["127.0.0.1", "localhost", "02:00:00:45:00:01", "Fake home network", "not-a-real-password", "192.168.2.1"] {
            #expect(!everything.contains(secret), "the report shows \(secret)")
        }
    }
}
