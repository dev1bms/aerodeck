import Foundation
import Testing
@testable import AeroDeckCore
import AeroDeckFake

@MainActor
final class NotifierSpy: AircraftNotifier {
    var online: [FoundAircraft] = []
    var offline = 0
    func aircraftOnline(_ aircraft: FoundAircraft) { online.append(aircraft) }
    func aircraftOffline(lastSeen: Date?) { offline += 1 }
}

@MainActor
func waitUntil(_ timeout: TimeInterval = 8, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(40))
    }
    return condition()
}

func quick(_ config: FinderConfig) -> FinderConfig {
    var config = config
    config.probeTimeout = 1
    config.retryInterval = 0.25
    config.silenceLimit = 1.5
    config.transport = .tcp     // the A1 tests: TCP; the UDP route has its own tests below
    return config
}

func foundCount(_ journal: [JournalEntry]) -> Int {
    journal.filter { if case .found = $0.kind { true } else { false } }.count
}

func lostReasons(_ journal: [JournalEntry]) -> [String] {
    journal.compactMap { if case .lost(let reason) = $0.kind { reason } else { nil } }
}

/// The finder, the link and the cockpit data against the fake aircraft on the loopback interface.
@MainActor
@Suite(.serialized)
struct SessionAgainstFakeAircraft {
    @Test func appearsByItselfAndFillsTheCockpit() async throws {
        let fake = FakeAircraft()
        let ports = try await fake.start()
        defer { fake.stop() }
        let log = OutboundLog(directory: nil)
        let store = MemoryAddressStore()
        let notifier = NotifierSpy()
        let session = AircraftSession(config: quick(.demo(host: "localhost", mavlinkPort: ports.mavlink, httpPort: ports.http)),
                                      store: store, notifier: notifier, log: log)
        #expect(session.phase == .paused)
        session.start()
        defer { session.stop() }

        #expect(await waitUntil { session.isOnline })
        let found = try #require(session.aircraft)
        #expect(found.route == .name)
        #expect(found.address == "127.0.0.1", "the name is resolved by the system; the numeric address is kept")
        #expect(found.identity == BridgeIdentity(buildVersion: "23", version: "2.4.1", hardwareAddress: "02:00:00:45:00:01"))
        #expect(store.address == "127.0.0.1")
        #expect(notifier.online.count == 1 && notifier.offline == 0)

        #expect(await waitUntil { session.rateRequests == .confirmed })
        #expect(await waitUntil {
            let t = session.telemetry
            return t.battery != nil && t.attitude != nil && t.height != nil && t.climb != nil && t.vibration != nil
                && t.preArmChecksPass != nil && t.messages.count >= 4 && !t.preArmMessages.isEmpty
        })
        let t = session.telemetry
        #expect(t.isArmed == false && t.mode?.name == "Stabilize")
        #expect((12.0...12.5).contains(t.battery?.value ?? 0))
        #expect(abs(t.height?.value ?? 9) < 0.1 && abs(t.attitude?.value.roll ?? 9) < 1)
        #expect(t.preArmChecksPass?.value == false && t.preArmMessages.first?.text == "PreArm: EKF attitude is bad")
        #expect(t.messages.first?.text == "ArduCopter V4.7.3 (d9c5097c)")
        #expect(t.intervalAcks.accepted == TelemetryRates.requested.count && t.intervalAcks.refused == 0)

        // The journal says how it was found and how long the controller had been running (the fake starts at 18 s).
        let uptime = session.journal.compactMap { if case .controllerHeard(let seconds) = $0.kind { seconds } else { nil } }
        #expect(uptime.count == 1 && (18...30).contains(uptime.first ?? 0))
        #expect(foundCount(session.journal) == 1)

        // Link numbers: after the requests the fake streams attitude and vibration at 20 Hz.
        try await Task.sleep(for: .seconds(2.5))
        let now = Date()
        #expect(session.link.framesLost == 0 && session.link.checksumFailures == 0)
        #expect(session.link.heartbeatCount >= 3)
        #expect((0.7...1.4).contains(session.link.lastHeartbeatGap ?? 0))
        #expect(session.link.recentFramesPerSecond(at: now) > 10)
        #expect(session.clock.timeIntervalSince(now) > -1)

        // Every byte the app sent is on the whitelist: in its own log and as the fake received it.
        session.stop()
        try await Task.sleep(for: .milliseconds(300))
        let audit = OutboundLog.audit(log.entries)
        #expect(audit.isClean, "\(audit.violations)")
        #expect(audit.intervalRequests == TelemetryRates.requested.count && audit.heartbeats >= 3 && audit.infoRequests >= 1)
        #expect(audit.settingsReads == 0 && audit.settingsWrites == 0, "the session never touches the bridge's settings")
        let sent = log.entries.filter { $0.kind == .mavlink }.reduce(Data()) { $0 + $1.data }
        #expect(fake.receivedMAVLinkBytes == sent, "the log is the whole truth: the fake received exactly these bytes")
        let questions: Set<UInt32> = [0, 76, 20, 21, 117, 119, 122]
        #expect(Set(fake.receivedFrames.map(\.messageID)).isSubset(of: questions) && Set(fake.receivedFrames.map(\.messageID)).isSuperset(of: [0, 76]))
        #expect(fake.receivedFrames.allSatisfy { $0.systemID == 254 && $0.componentID == 190 })
        var received = OutboundGate.Audit()
        OutboundGate.audit(mavlinkStream: fake.receivedMAVLinkBytes, into: &received)
        for request in fake.receivedHTTPRequests { OutboundGate.audit(httpRequest: request, into: &received) }
        #expect(received.isClean && received.infoRequests == fake.receivedHTTPRequests.count && received.infoRequests >= 1)
        #expect(log.byteCount == log.entries.reduce(0) { $0 + $1.data.count })
    }

    @Test func anArmedAircraftGetsNoByteFromTheApp() async throws {
        var options = FakeAircraft.Options()
        options.scenario = .hover
        options.armed = true
        let fake = FakeAircraft(options: options)
        let ports = try await fake.start()
        defer { fake.stop() }
        let log = OutboundLog(directory: nil)
        let session = AircraftSession(config: quick(.demo(mavlinkPort: ports.mavlink, httpPort: ports.http)), store: MemoryAddressStore(), log: log)
        session.start()
        defer { session.stop() }

        #expect(await waitUntil { session.isOnline && session.rateRequests == .heldWhileArmed })
        try await Task.sleep(for: .seconds(2))
        #expect(session.telemetry.isArmed == true && session.telemetry.mode?.name == "AltHold")
        #expect(session.rateRequests == .heldWhileArmed)
        // Telemetry still arrives at the controller's own rates; the app asked for nothing.
        #expect(session.telemetry.attitude != nil && session.telemetry.height != nil)
        #expect(fake.receivedMAVLinkBytes.isEmpty, "not one byte to the controller while it is armed")
        #expect(session.telemetry.intervalAcks.accepted == 0)
        #expect(log.entries.allSatisfy { $0.kind == .http }, "the only thing sent was the question to the bridge's info page")
    }

    @Test func leavesAndComesBack() async throws {
        let first = FakeAircraft()
        let ports = try await first.start()
        let log = OutboundLog(directory: nil)
        let notifier = NotifierSpy()
        let store = MemoryAddressStore()
        let session = AircraftSession(config: quick(.demo(mavlinkPort: ports.mavlink, httpPort: ports.http)), store: store, notifier: notifier, log: log)
        session.start()
        defer { session.stop() }
        #expect(await waitUntil { session.isOnline })
        #expect(session.aircraft?.route == .name)

        // Battery pulled: the sockets die.
        first.stop()
        #expect(await waitUntil { if case .searching = session.phase { true } else { false } })
        #expect(notifier.offline == 1 && lostReasons(session.journal).count == 1)
        #expect(session.lastSeen != nil && session.telemetry.battery != nil, "the last readings stay on screen, marked old by their age")
        #expect(await waitUntil { session.searchNote != nil })

        // Battery back in: same address, same ports.
        var options = FakeAircraft.Options()
        options.mavlinkPort = ports.mavlink
        options.httpPort = ports.http
        let second = FakeAircraft(options: options)
        _ = try await second.start()
        defer { second.stop() }
        #expect(await waitUntil { session.isOnline })
        #expect(foundCount(session.journal) == 2 && notifier.online.count == 2)
        #expect(store.address == "127.0.0.1")
        #expect(session.searchNote == nil)
        #expect(OutboundLog.audit(log.entries).isClean)
    }

    @Test func aSilentLinkCountsAsLost() async throws {
        let fake = FakeAircraft()
        let ports = try await fake.start()
        defer { fake.stop() }
        let session = AircraftSession(config: quick(.demo(mavlinkPort: ports.mavlink, httpPort: ports.http)), store: MemoryAddressStore(), log: OutboundLog(directory: nil))
        session.start()
        defer { session.stop() }
        #expect(await waitUntil { session.isOnline })
        // The connection stays open but nothing comes any more (a stalled link, or the aircraft out of range).
        fake.setSilent(true)
        #expect(await waitUntil { !lostReasons(session.journal).isEmpty })
        #expect(lostReasons(session.journal).first == "no data for 1 s")
        fake.setSilent(false)
        #expect(await waitUntil { session.isOnline && foundCount(session.journal) == 2 })
    }

    @Test func comesBackOnAnotherAddress() async throws {
        // First on 127.0.0.1; after the "power cycle" only on ::1. The name ("localhost") finds it again and the
        // remembered address is replaced.
        let first = FakeAircraft()
        let ports = try await first.start()
        let store = MemoryAddressStore()
        let session = AircraftSession(config: quick(.demo(host: "localhost", mavlinkPort: ports.mavlink, httpPort: ports.http)),
                                      store: store, log: OutboundLog(directory: nil))
        session.start()
        defer { session.stop() }
        #expect(await waitUntil { session.isOnline })
        #expect(store.address == "127.0.0.1")
        first.stop()
        #expect(await waitUntil { if case .searching = session.phase { true } else { false } })

        var options = FakeAircraft.Options()
        options.host = "::1"
        options.mavlinkPort = ports.mavlink
        options.httpPort = ports.http
        let second = FakeAircraft(options: options)
        _ = try await second.start()
        defer { second.stop() }
        #expect(await waitUntil { session.isOnline })
        #expect(session.aircraft?.route == .name && session.aircraft?.address == "::1")
        #expect(store.address == "::1")
        #expect(await waitUntil { session.telemetry.battery?.isFresh(at: Date()) == true })
    }
}

@Suite(.serialized)
struct FinderRoutes {
    @Test func theLastAddressIsEnoughWhenTheNameDoesNotAnswer() async throws {
        let fake = FakeAircraft()
        let ports = try await fake.start()
        defer { fake.stop() }
        // The "name" here is ::1, where nothing listens.
        let finder = AircraftFinder(config: quick(.demo(host: "::1", mavlinkPort: ports.mavlink, httpPort: ports.http)), log: OutboundLog(directory: nil))
        guard case .found(let found) = await finder.searchOnce(lastAddress: "127.0.0.1") else {
            Issue.record("not found")
            return
        }
        #expect(found.route == .lastAddress && found.address == "127.0.0.1")
    }

    @Test func anotherDeviceOnTheLastAddressIsNotTheAircraft() async throws {
        var options = FakeAircraft.Options()
        options.isBridge = false
        let other = FakeAircraft(options: options)
        let ports = try await other.start()
        defer { other.stop() }
        let log = OutboundLog(directory: nil)
        let finder = AircraftFinder(config: quick(.demo(host: "::1", mavlinkPort: ports.mavlink, httpPort: ports.http)), log: log)
        let outcome = await finder.searchOnce(lastAddress: "127.0.0.1")
        guard case .notFound(_, let denied) = outcome else {
            Issue.record("a device without db_build_version was taken for the bridge")
            return
        }
        #expect(!denied)
        #expect(other.clientCount == 0 && other.receivedMAVLinkBytes.isEmpty, "nothing is sent to the MAVLink port of an unconfirmed device")
        #expect(OutboundLog.audit(log.entries).isClean)
    }

    @Test func nothingThereIsReportedWithinTheTimeout() async {
        // A loopback port where nothing listens.
        var config = quick(.demo(host: "127.0.0.1", mavlinkPort: 1, httpPort: 9))
        config.probeTimeout = 0.8
        let finder = AircraftFinder(config: config, log: OutboundLog(directory: nil))
        let started = Date()
        let outcome = await finder.searchOnce(lastAddress: nil)
        #expect(Date().timeIntervalSince(started) < 2)
        if case .found = outcome { Issue.record("found something on the discard port") }
    }

    @Test func aClosedPortIsAnsweredAtOnceNotAfterTheTimeout() async {
        // The host answers "nothing listens here" (the bridge's web server is not up yet): the round ends at
        // once, so the next try comes after the retry interval and not after the probe timeout as well.
        var config = quick(.demo(host: "127.0.0.1", mavlinkPort: 1, httpPort: 9))
        config.probeTimeout = 5
        let finder = AircraftFinder(config: config, log: OutboundLog(directory: nil))
        let started = Date()
        let outcome = await finder.searchOnce(lastAddress: nil)
        #expect(Date().timeIntervalSince(started) < 1.5)
        guard case .notFound(let reason, let denied) = outcome else {
            Issue.record("found something on the discard port")
            return
        }
        #expect(reason.localizedCaseInsensitiveContains("refused") && !denied)
    }
}


/// The wider stage: UDP, the full instrument set, parameters, on-board logs, the bridge's settings.
@MainActor
@Suite(.serialized)
struct SessionWideReadings {
    func config(_ ports: FakeAircraft.Ports, transport: FinderConfig.Transport = .automatic) -> FinderConfig {
        var config = quick(.demo(mavlinkPort: ports.mavlink, httpPort: ports.http))
        config.udpPort = ports.udp
        config.transport = transport
        return config
    }

    @Test func theUDPListIsLeftAloneWhenAnotherProgramIsOnIt() async throws {
        let fake = FakeAircraft()
        let ports = try await fake.start()
        defer { fake.stop() }
        let log = OutboundLog(directory: nil)
        let session = AircraftSession(config: config(ports), store: MemoryAddressStore(), log: log)
        session.start()
        defer { session.stop() }
        #expect(await waitUntil { session.isOnline && session.transportInUse == .udp })
        // ground/fly_keys.py over UDP on the same Mac: same address, its own fixed port 14560.
        let other = await BridgeClient.addUDPClient(ip: "127.0.0.1", port: 14560, host: "127.0.0.1", port: ports.http, log: OutboundLog(directory: nil))
        guard case .success = other else { Issue.record("\(other)"); return }
        #expect(fake.udpClientCount == 2)
        session.stop()
        try await Task.sleep(for: .seconds(2))
        #expect(fake.udpClientCount == 2, "the app must not clear the list while another program is on it")
        #expect(OutboundLog.audit(log.entries).udpClears == 0)
    }

    @Test func udpCarriesEverything() async throws {
        let fake = FakeAircraft()
        let ports = try await fake.start()
        defer { fake.stop() }
        let log = OutboundLog(directory: nil)
        let session = AircraftSession(config: config(ports), store: MemoryAddressStore(), log: log)
        session.start()
        defer { session.stop() }

        #expect(await waitUntil { session.isOnline && session.rateRequests == .confirmed })
        #expect(session.transportInUse == .udp && fake.udpClientCount == 1 && fake.clientCount == 0)
        #expect(await waitUntil(15) {
            let t = session.telemetry
            return t.motors != nil && t.radio != nil && t.position != nil && t.estimator != nil && t.power != nil && t.version != nil
                && t.processorTemperature != nil && t.pressure != nil && t.inertial != nil && t.freeMemory != nil && t.logCount == 3
                && AircraftSession.neededParameters.allSatisfy { t.parameters[$0] != nil }
        })
        let t = session.telemetry
        #expect(t.version?.versionText == "4.7.3" && t.version?.gitHash == "d9c5097c")
        #expect(t.motors?.value.microseconds.prefix(4) == [1000, 1000, 1000, 1000])
        #expect(t.motorOfOutput == [0: 3, 1: 2, 2: 4, 3: 1], "SERVO1..4_FUNCTION 35, 34, 36, 33")
        #expect((-52 ... -42).contains(t.radio?.value.rssiDBm ?? 0), "the bridge's remrssi, as on the real one")
        #expect(t.position?.value.hasFix == false && t.position?.value.satellites != nil)
        #expect(t.logs.map(\.id).sorted() == [1, 2, 3] && t.logs.first { $0.id == 3 }?.date != nil)
        #expect(t.speedControllers == nil, "plain PWM speed controllers report nothing")
        #expect(await waitUntil(7) { session.bridgeStats != nil })
        #expect(session.bridgeStats?.value.udpClients == 1)

        session.stop()
        #expect(await waitUntil(4) { fake.udpClientCount == 0 }, "off the bridge's UDP list once the app is done")
        try await Task.sleep(for: .milliseconds(300))
        let audit = OutboundLog.audit(log.entries)
        #expect(audit.isClean, "\(audit.violations)")
        #expect(audit.udpClears == 1)
        #expect(audit.udpRegistrations == 1 && audit.messageRequests >= 1 && audit.parameterRequests >= AircraftSession.neededParameters.count - 4)
        #expect(audit.settingsReads == 0 && audit.settingsWrites == 0)
        let sent = log.entries.filter { $0.kind == .mavlink }.reduce(Data()) { $0 + $1.data }
        #expect(fake.receivedMAVLinkBytes == sent)
    }

    @Test func fallsBackToTCPWhenTheBridgeRefusesUDP() async throws {
        var options = FakeAircraft.Options()
        options.udp = false
        let fake = FakeAircraft(options: options)
        let ports = try await fake.start()
        defer { fake.stop() }
        let session = AircraftSession(config: config(ports), store: MemoryAddressStore(), log: OutboundLog(directory: nil))
        session.start()
        defer { session.stop() }
        #expect(await waitUntil(10) { session.isOnline && session.transportInUse == .tcp })
        #expect(session.journal.contains { if case .note(let text) = $0.kind { text.contains("TCP") } else { false } })
    }

    @Test func readsEveryParameter() async throws {
        let fake = FakeAircraft()
        let ports = try await fake.start()
        defer { fake.stop() }
        let session = AircraftSession(config: config(ports, transport: .tcp), store: MemoryAddressStore(), log: OutboundLog(directory: nil))
        session.start()
        defer { session.stop() }
        #expect(await waitUntil { session.rateRequests == .confirmed })
        session.readAllParameters()
        #expect(await waitUntil { session.parameterRead == .done })
        #expect(session.telemetry.parameters.count == FakeAircraft.parameters.count && session.telemetry.parameterCount == FakeAircraft.parameters.count)
        #expect(session.telemetry.parameters["MOT_THST_HOVER"] == 0.26)
    }

    @Test func downloadsALogByteForByte() async throws {
        var options = FakeAircraft.Options()
        options.logSizes = [20_011, 7_000]
        let fake = FakeAircraft(options: options)
        let ports = try await fake.start()
        defer { fake.stop() }
        let session = AircraftSession(config: config(ports), store: MemoryAddressStore(), log: OutboundLog(directory: nil))
        session.start()
        defer { session.stop() }
        // The list is first asked 3 s after the link opens and asked again every 3 s: one lost reply already needs
        // over 6 s after the bridge is found, so the default 8 s left no room on a busy CI machine.
        #expect(await waitUntil(15) { session.telemetry.logCount == 2 })
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("q450-dl-\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: file) }
        session.downloadLog(id: 1, size: 20_011, to: file)
        #expect(await waitUntil(10) { session.download?.state == .finished })
        let data = try Data(contentsOf: file)
        #expect(data.count == 20_011)
        #expect(data == Data((0..<20_011).map { FakeAircraft.logByte(id: 1, offset: $0) }))
    }

    @Test func aDownloadStopsWhenTheAircraftIsArmed() async throws {
        var options = FakeAircraft.Options()
        options.scenario = .flight          // arms at 4 s
        options.logSizes = [400_000]
        options.logPacketsPerTick = 1
        let fake = FakeAircraft(options: options)
        let ports = try await fake.start()
        defer { fake.stop() }
        let session = AircraftSession(config: config(ports, transport: .tcp), store: MemoryAddressStore(), log: OutboundLog(directory: nil))
        session.start()
        defer { session.stop() }
        #expect(await waitUntil { session.rateRequests == .confirmed })
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("q450-dl-\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: file) }
        session.downloadLog(id: 1, size: 400_000, to: file)
        #expect(await waitUntil(3) { (session.download?.received ?? 0) > 0 }, "the download runs while the aircraft stands")
        #expect(await waitUntil(8) { session.telemetry.isArmed == true })
        #expect(await waitUntil(2) { if case .failed = session.download?.state { true } else { false } })
        let framesAtArming = fake.receivedFrames.count
        try await Task.sleep(for: .seconds(1.5))
        #expect(fake.receivedFrames.count == framesAtArming, "not one byte to the controller while it is armed")
    }

    @Test func theBridgeSettingsCanBeReadAndOneKeyChanged() async throws {
        let fake = FakeAircraft()
        let ports = try await fake.start()
        defer { fake.stop() }
        let log = OutboundLog(directory: nil)
        let read = try await BridgeClient.readSettings(host: "127.0.0.1", port: ports.http, log: log).get()
        #expect(read.mode == .client && read.packetSize == 576 && read.networkName == "Fake home network")
        #expect(!read.description.contains("Fake home network") && !read.description.contains("not-a-real-password"))
        try await BridgeClient.writeSettings(BridgeSettings(fields: ["trans_pack_size": .number(128)]), host: "127.0.0.1", port: ports.http, log: log).get()
        #expect(await waitUntil(2) { fake.restartCount == 1 })
        #expect(fake.setting("trans_pack_size") == "128" && fake.setting("wifi_pass") == "not-a-real-password" && fake.setting("esp32_mode") == "2")
        let body = try #require(fake.receivedSettings.first)
        #expect(String(decoding: body, as: UTF8.self) == #"{"trans_pack_size":128}"#)
        let audit = OutboundLog.audit(log.entries)
        #expect(audit.isClean && audit.settingsReads == 1 && audit.settingsWrites == 1)
    }
}


@MainActor
@Suite(.serialized)
struct BridgeSetupAgainstFake {
    @Test func packetSizeIsChangedOnlyWhileDisarmedAndTheBridgeComesBack() async throws {
        let fake = FakeAircraft()
        let ports = try await fake.start()
        defer { fake.stop() }
        var config = quick(.demo(mavlinkPort: ports.mavlink, httpPort: ports.http))
        config.silenceLimit = 4
        let log = OutboundLog(directory: nil)
        let session = AircraftSession(config: config, store: MemoryAddressStore(), log: log)
        session.start()
        defer { session.stop() }
        #expect(await waitUntil { session.isOnline && session.telemetry.isArmed == false })
        let setup = BridgeSetup(session: session, keychainService: "Q450CockpitTests-\(UUID().uuidString)")
        await setup.read()
        #expect(setup.settings?.packetSize == 576 && setup.settings?.mode == .client)
        await setup.setPacketSize(BridgeSetup.recommendedPacketSize)
        guard case .done = setup.step else { Issue.record("\(setup.step)"); return }
        #expect(fake.setting("trans_pack_size") == "128" && fake.restartCount == 1)
        #expect(String(decoding: try #require(fake.receivedSettings.last), as: UTF8.self) == #"{"trans_pack_size":128}"#)
        #expect(await waitUntil(10) { session.isOnline }, "the session finds the restarted bridge again")
        let audit = OutboundLog.audit(log.entries)
        #expect(audit.isClean && audit.settingsWrites == 1 && audit.settingsReads == 1)
    }

    @Test func nothingIsWrittenWhileArmed() async throws {
        var options = FakeAircraft.Options()
        options.scenario = .hover
        options.armed = true
        let fake = FakeAircraft(options: options)
        let ports = try await fake.start()
        defer { fake.stop() }
        let session = AircraftSession(config: quick(.demo(mavlinkPort: ports.mavlink, httpPort: ports.http)), store: MemoryAddressStore(), log: OutboundLog(directory: nil))
        session.start()
        defer { session.stop() }
        #expect(await waitUntil { session.telemetry.isArmed == true })
        let setup = BridgeSetup(session: session, keychainService: "Q450CockpitTests-\(UUID().uuidString)")
        #expect(setup.blocked != nil)
        await setup.setPacketSize(128)
        guard case .failed = setup.step else { Issue.record("written while armed"); return }
        #expect(fake.receivedSettings.isEmpty && fake.restartCount == 0)
    }
}
