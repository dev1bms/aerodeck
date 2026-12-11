import Foundation
import Testing
@testable import AeroDeckCore
import AeroDeckFake

/// Stage A4.1: the safety settings written on the pilot's confirmation, against the fake controller (decision D65).
@MainActor
@Suite(.serialized)
struct SafetyWriteAgainstFakeAircraft {
    func config(_ ports: FakeAircraft.Ports) -> FinderConfig {
        var config = quick(.demo(mavlinkPort: ports.mavlink, httpPort: ports.http))
        config.udpPort = ports.udp
        config.transport = .tcp
        return config
    }

    static func values(_ profile: FlightProfile) -> [String: Double] {
        Dictionary(uniqueKeysWithValues: ControllerSafety(for: profile).settings.map { ($0.name, $0.wanted) })
    }

    @Test func theIndoorSettingsAreWrittenReadBackAndAudited() async throws {
        let fake = FakeAircraft()
        let ports = try await fake.start()
        defer { fake.stop() }
        let log = OutboundLog(directory: nil)
        let session = AircraftSession(config: config(ports), store: MemoryAddressStore(), log: log)
        session.start()
        defer { session.stop() }
        #expect(await waitUntil { session.rateRequests == .confirmed })
        let safety = ControllerSafety(for: .indoor)
        // Read on every connection: the checklist knows the aircraft is not set for indoors.
        #expect(await waitUntil { safety.allRead(session.telemetry.parameters) })
        #expect(!safety.differences(session.telemetry.parameters).isEmpty)

        let wanted = Self.values(.indoor)
        let permit = SafetyWritePermit()
        permit.open(wanted)
        session.applySafetySettings(wanted, permit: permit)
        #expect(await waitUntil { session.safetyWrite?.state == .done })
        #expect(session.safetyWrite?.confirmed == Set(wanted.keys))
        #expect(!permit.isOpen, "the permit closes when the writing ends")
        for (name, value) in wanted { #expect(fake.parameterValue(name) == Float(value), "\(name)") }
        #expect(safety.differences(session.telemetry.parameters).isEmpty, "the read-back fills the checklist's values")
        #expect(fake.receivedParameterWrites.count == wanted.count)

        let audit = OutboundLog.audit(log.entries)
        #expect(audit.isClean && audit.flight.total == 0)
        #expect(Set(audit.safetyWrites) == Set(wanted.map { "\($0.key)=\(Preflight.fmtValue($0.value))" }))
        #expect(session.journal.contains { if case .note(let text) = $0.kind { text.hasPrefix("safety settings written and read back") } else { false } })
        #expect(session.safetyWrite?.before["FS_THR_ENABLE"] == 1 && session.safetyWrite?.before["FENCE_ALT_MAX"] == 100, "the values before, to put them back")
        #expect(session.journal.contains { if case .note(let text) = $0.kind { text.contains("; before: ") && text.contains("FS_THR_ENABLE=1") } else { false } })
    }

    @Test func nothingIsWrittenWhileTheAircraftIsArmed() async throws {
        var options = FakeAircraft.Options()
        options.scenario = .hover
        let fake = FakeAircraft(options: options)
        let ports = try await fake.start()
        defer { fake.stop() }
        let session = AircraftSession(config: config(ports), store: MemoryAddressStore(), log: OutboundLog(directory: nil))
        session.start()
        defer { session.stop() }
        #expect(await waitUntil { session.isOnline && session.telemetry.isArmed == true })
        let wanted = Self.values(.indoor)
        let permit = SafetyWritePermit()
        permit.open(wanted)
        session.applySafetySettings(wanted, permit: permit)
        if case .failed(let why) = session.safetyWrite?.state { #expect(why.contains("armed")) } else { Issue.record("not refused") }
        #expect(!permit.isOpen)
        try await Task.sleep(for: .seconds(1))
        #expect(fake.receivedParameterWrites.isEmpty)
    }

    @Test func aValueThePilotDidNotConfirmStopsTheWrite() async throws {
        let fake = FakeAircraft()
        let ports = try await fake.start()
        defer { fake.stop() }
        let session = AircraftSession(config: config(ports), store: MemoryAddressStore(), log: OutboundLog(directory: nil))
        session.start()
        defer { session.stop() }
        #expect(await waitUntil { session.rateRequests == .confirmed })
        let permit = SafetyWritePermit()
        permit.open(["FENCE_ENABLE": 1])
        session.applySafetySettings(["FENCE_ALT_MAX": 50], permit: permit)
        #expect(await waitUntil { if case .failed = session.safetyWrite?.state { true } else { false } })
        #expect(fake.receivedParameterWrites.isEmpty)
        #expect(fake.parameterValue("FENCE_ALT_MAX") == 100)
    }
}
