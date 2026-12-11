import Foundation
import Testing
@testable import AeroDeckCore

/// The app only asks. These tests prove that nothing but the ground-station heartbeat, the listed message-interval
/// and message requests, parameter reads, log list and download requests, and the listed bridge pages can leave
/// the app: no arm, disarm, mode change, RC override, motor test, parameter write, log erase, reboot.
@Suite struct OutboundWhitelist {
    static let station = (system: OutboundGate.stationSystemID, component: OutboundGate.stationComponentID)

    /// A well-formed, correctly checksummed frame from the app's own station.
    static func frame(_ messageID: UInt32, _ payload: [UInt8], crcExtra: UInt8? = nil, system: UInt8 = station.system, component: UInt8 = station.component) -> Data {
        Data(MAVLinkEncoder.encode(messageID: messageID, payload: payload, sequence: 3, systemID: system, componentID: component,
                                   crcExtra: crcExtra ?? MAVLinkDialect.crcExtra[messageID] ?? 0)!)
    }

    static func command(_ command: UInt16, _ parameters: [Float] = [], confirmation: UInt8 = 0) -> Data {
        var payload = OutboundGate.commandLongPayload(command: command, parameters: parameters + [Float](repeating: 0, count: 7 - parameters.count),
                                                      targetSystem: 1, targetComponent: 1)
        payload[32] = confirmation
        return frame(76, payload)
    }

    static func rejection(_ bytes: Data) -> OutboundRejection? {
        do {
            _ = try OutboundGate.inspect(mavlinkFrame: bytes)
            return nil
        } catch {
            return error
        }
    }

    @Test func theAllowedQuestionsPass() throws {
        _ = try OutboundGate.approve(.heartbeat, sequence: 0)
        let questions: [OutboundMessage] = [
            .requestMessage(messageID: MAVLinkDialect.autopilotVersion, targetSystem: 1, targetComponent: 1),
            .paramRequestRead(name: "SERVO1_FUNCTION", targetSystem: 1, targetComponent: 1),
            .paramRequestRead(name: "BATT_LOW_VOLT", targetSystem: 1, targetComponent: 1),
            .paramRequestList(targetSystem: 1, targetComponent: 1),
            .logRequestList(targetSystem: 1, targetComponent: 1),
            .logRequestData(id: 3, offset: 5760, count: 5760, targetSystem: 1, targetComponent: 1),
            .logRequestEnd(targetSystem: 1, targetComponent: 1),
        ]
        for question in questions { _ = try OutboundGate.approve(question, sequence: 4) }
        for rate in TelemetryRates.requested {
            _ = try OutboundGate.approve(.setMessageInterval(messageID: rate.messageID, intervalMicroseconds: rate.intervalMicroseconds,
                                                             targetSystem: 1, targetComponent: 1), sequence: 9)
        }
        #expect(Self.rejection(Self.frame(0, OutboundGate.heartbeatPayload)) == nil)
        #expect(Self.rejection(Self.command(511, [30, 50_000])) == nil)
    }

    @Test func noMessageNumberButHeartbeatAndCommandLongPasses() {
        // Every message number up to 65535 (all defined MAVLink messages are below), then a spread of the rest
        // of the 24-bit range. Payload: the one that passes for a heartbeat.
        var passed: [UInt32] = []
        let high = stride(from: UInt32(65_536), through: 0xFF_FFFF, by: 9973)
        for id in Array(0...UInt32(65_535)) + Array(high) + [0xFF_FFFF] {
            if Self.rejection(Self.frame(id, OutboundGate.heartbeatPayload)) == nil { passed.append(id) }
        }
        #expect(passed == [0])
        // The same with a payload that passes for COMMAND_LONG.
        let interval = OutboundGate.commandLongPayload(command: 511, parameters: [30, 50_000, 0, 0, 0, 0, 0], targetSystem: 1, targetComponent: 1)
        passed = []
        for id in UInt32(0)...65_535 where Self.rejection(Self.frame(id, interval)) == nil { passed.append(id) }
        #expect(passed == [76])
    }

    @Test func noCommandBut511Passes() {
        var passed: [UInt16] = []
        for number in UInt16.min...UInt16.max where Self.rejection(Self.command(number, [30, 50_000])) == nil { passed.append(number) }
        #expect(passed == [511])
    }

    @Test func flightCommandsAreRefused() {
        // What fly_keys.py and the bench tools send, with the real message numbers and CRC_EXTRA bytes.
        let named: [(String, Data, OutboundRejection)] = [
            ("arm (400, 1)", Self.command(400, [1]), .commandNotAllowed(400)),
            ("disarm (400, 0)", Self.command(400, [0]), .commandNotAllowed(400)),
            ("forced disarm (400, 0, 21196)", Self.command(400, [0, 21196]), .commandNotAllowed(400)),
            ("mode change (176)", Self.command(176, [1, 2]), .commandNotAllowed(176)),
            ("motor test (209)", Self.command(209, [1, 0, 10, 4]), .commandNotAllowed(209)),
            ("pre-arm check run (401)", Self.command(401), .commandNotAllowed(401)),
            ("take-off (22)", Self.command(22, [0, 0, 0, 0, 0, 0, 1]), .commandNotAllowed(22)),
            ("land (21)", Self.command(21), .commandNotAllowed(21)),
            ("reboot (246)", Self.command(246, [1]), .commandNotAllowed(246)),
            ("calibration (241)", Self.command(241, [0, 0, 0, 0, 1]), .commandNotAllowed(241)),
            ("RC override (70)", Self.frame(70, [UInt8](repeating: 0xDC, count: 16) + [1, 1], crcExtra: 124), .messageNotAllowed(70)),
            ("parameter write (23)", Self.frame(23, [0, 0, 0x80, 0x3F, 1, 1] + Array("ARMING_CHECK".utf8) + [0, 0, 0, 0, 2], crcExtra: 168), .messageNotAllowed(23)),
            ("log erase (121)", Self.frame(121, [1, 1], crcExtra: 237), .messageNotAllowed(121)),
            ("file transfer (110)", Self.frame(110, [0, 1, 1] + [UInt8](repeating: 0, count: 251), crcExtra: 84), .messageNotAllowed(110)),
            ("reboot by request message (512, 246)", Self.command(512, [246]), .messageRequestNotAllowed),
            ("parameter read without a name", Self.frame(20, [0xFF, 0xFF, 1, 1] + [UInt8](repeating: 0, count: 16)), .parameterRequestNotAllowed),
            ("parameter read by index", Self.frame(20, [3, 0, 1, 1] + Array("ARMING_CHECK".utf8) + [0, 0, 0, 0]), .parameterRequestNotAllowed),
            ("parameter name with a stray byte", Self.frame(20, [0xFF, 0xFF, 1, 1] + Array("ARMING".utf8) + [0, 0x41] + [UInt8](repeating: 0, count: 8)), .parameterRequestNotAllowed),
            ("log data of nothing", Self.frame(119, [0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 1, 1]), .logRequestNotAllowed),
            ("SET_MODE (11)", Self.frame(11, [2, 0, 0, 0, 1, 1], crcExtra: 89), .messageNotAllowed(11)),
            ("MANUAL_CONTROL (69)", Self.frame(69, [UInt8](repeating: 0, count: 11), crcExtra: 243), .messageNotAllowed(69)),
            ("COMMAND_INT (75)", Self.frame(75, [UInt8](repeating: 0, count: 35), crcExtra: 158), .messageNotAllowed(75)),
        ]
        for (name, bytes, expected) in named {
            #expect(Self.rejection(bytes) == expected, "\(name) must be refused")
        }
    }

    @Test func intervalRequestsAreLimitedToTheListedPairs() {
        #expect(Self.rejection(Self.command(511, [65, 100_000])) == .intervalRequestNotAllowed, "pair not listed")
        #expect(Self.rejection(Self.command(511, [23, 1_000_000])) == .intervalRequestNotAllowed, "message not listed")
        #expect(Self.rejection(Self.command(511, [30, 1000])) == .intervalRequestNotAllowed, "other rate")
        #expect(Self.rejection(Self.command(511, [30, -1])) == .intervalRequestNotAllowed, "stream off")
        #expect(Self.rejection(Self.command(511, [30, 50_000, 1])) == .intervalRequestNotAllowed, "extra parameter")
        #expect(Self.rejection(Self.command(511, [30, 50_000, 0, 0, 0, 0, 2])) == .intervalRequestNotAllowed, "response target")
        #expect(Self.rejection(Self.command(511, [30, 50_000], confirmation: 1)) == .intervalRequestNotAllowed, "confirmation")
        #expect(Self.rejection(Self.command(511, [241, 50_000])) == nil)
        #expect(Self.rejection(Self.command(511, [36, 200_000])) == nil)
    }

    @Test func onlyTheVersionMayBeRequested() {
        var passed: [Float] = []
        for id in 0...12_000 where Self.rejection(Self.command(512, [Float(id)])) == nil { passed.append(Float(id)) }
        #expect(passed == [148])
        #expect(Self.rejection(Self.command(512, [148, 1])) == .messageRequestNotAllowed, "no extra parameter")
    }

    @Test func heartbeatContentIsFixed() {
        var armedFlag = OutboundGate.heartbeatPayload
        armedFlag[6] = 0x80
        #expect(Self.rejection(Self.frame(0, armedFlag)) == .heartbeatContentNotAllowed)
        #expect(Self.rejection(Self.frame(0, [0, 0, 0, 0, 2, 3, 81, 3, 3])) == .heartbeatContentNotAllowed)
        #expect(Self.rejection(Self.frame(0, [0, 0, 0, 0, 6, 8])) == .heartbeatContentNotAllowed)
    }

    @Test func theAppNeverSpeaksAsTheGroundStationThatFlies() {
        #expect(OutboundGate.stationSystemID != 255)
        #expect(Self.rejection(Self.frame(0, OutboundGate.heartbeatPayload, system: 255, component: 190)) == .wrongStation(system: 255, component: 190))
        #expect(Self.rejection(Self.frame(0, OutboundGate.heartbeatPayload, system: 1, component: 1)) == .wrongStation(system: 1, component: 1))
    }

    @Test func onlyOneWholeUnsignedFrameAtATime() {
        let heartbeat = Self.frame(0, OutboundGate.heartbeatPayload)
        #expect(Self.rejection(heartbeat + Self.command(400, [1])) == .notOneWholeFrame, "a second frame hidden behind an allowed one")
        #expect(Self.rejection(heartbeat + heartbeat) == .notOneWholeFrame)
        #expect(Self.rejection(heartbeat.dropLast()) == .notOneWholeFrame)
        #expect(Self.rejection(heartbeat + [0]) == .notOneWholeFrame)
        #expect(Self.rejection(Data()) == .notOneWholeFrame)
        var badChecksum = heartbeat
        badChecksum[badChecksum.count - 1] ^= 1
        #expect(Self.rejection(badChecksum) == .badChecksum)
        var signed = heartbeat
        signed[2] = 1
        #expect(Self.rejection(signed) == .flagsNotZero)
        var mavlink1 = heartbeat
        mavlink1[0] = 0xFE
        #expect(Self.rejection(mavlink1) == .notOneWholeFrame)
    }

    @Test func onlyTheListedPagesMayBeAskedFromTheBridge() throws {
        let ok = try OutboundGate.approveBridgeInfoRequest(host: "dronebridge.local")
        #expect(String(decoding: ok.data, as: UTF8.self) == "GET /api/system/info HTTP/1.1\r\nHost: dronebridge.local\r\nAccept: application/json\r\nConnection: close\r\n\r\n")
        #expect(ok.kind == .http)
        _ = try OutboundGate.approveBridgeInfoRequest(host: "198.51.100.46")
        _ = try OutboundGate.approveBridgeInfoRequest(host: "::1")

        func refused(_ text: String) -> Bool { (try? OutboundGate.inspect(httpRequest: Data(text.utf8))) == nil }
        let tail = "\r\nAccept: application/json\r\nConnection: close\r\n\r\n"
        #expect(!refused("GET /api/system/stats HTTP/1.1\r\nHost: dronebridge.local" + tail))
        #expect(!refused("GET /api/settings HTTP/1.1\r\nHost: dronebridge.local" + tail))
        #expect(refused("POST /api/system/info HTTP/1.1\r\nHost: dronebridge.local" + tail))
        #expect(refused("POST /api/settings HTTP/1.1\r\nHost: dronebridge.local" + tail), "a write without a body")
        #expect(refused("GET /api/system/info?x=1 HTTP/1.1\r\nHost: dronebridge.local" + tail))
        #expect(!refused("DELETE /api/settings/clients/clear_udp HTTP/1.1\r\nHost: dronebridge.local" + tail))
        #expect(refused("DELETE /api/settings HTTP/1.1\r\nHost: dronebridge.local" + tail))
        #expect(refused("POST /api/settings/espnow-secret/rotate HTTP/1.1\r\nHost: dronebridge.local" + tail))
        #expect(refused("GET / HTTP/1.1\r\nHost: dronebridge.local" + tail))
        #expect(refused("GET /api/system/info HTTP/1.1\r\nHost: a" + tail + "POST /api/settings HTTP/1.1\r\n\r\n"), "a second request behind the first")
        #expect((try? OutboundGate.approveBridgeInfoRequest(host: "a\r\nX-Evil: 1")) == nil, "no line break in the host name")
        #expect((try? OutboundGate.approveBridgeInfoRequest(host: "a b")) == nil)
        #expect((try? OutboundGate.approveBridgeInfoRequest(host: "")) == nil)
    }

    @Test func bridgeWritesAreLimited() throws {
        let udp = try OutboundGate.approve(.addUDPClient(ip: "198.51.100.32", port: 61_000), host: "198.51.100.46")
        #expect(String(decoding: udp.data, as: UTF8.self).hasSuffix("\r\n\r\n{\"udp_client_ip\":\"198.51.100.32\",\"udp_client_port\":61000,\"save\":false}"))
        #expect((try? OutboundGate.approve(.addUDPClient(ip: "198.51.100.32\",\"save\":true", port: 1), host: "a")) == nil, "no injected keys")
        #expect((try? OutboundGate.approve(.addUDPClient(ip: "dronebridge.local", port: 1), host: "a")) == nil)

        func post(_ path: String, _ body: String) -> Data {
            Data("POST \(path) HTTP/1.1\r\nHost: a\r\nAccept: application/json\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)".utf8)
        }
        func refused(_ bytes: Data) -> Bool { (try? OutboundGate.inspect(httpRequest: bytes)) == nil }
        #expect(refused(post("/api/settings/clients/udp", #"{"udp_client_ip":"1.2.3.4","udp_client_port":5,"save":true}"#)), "saved for ever")
        #expect(refused(post("/api/settings", #"{"factory_reset":1}"#)), "a key the bridge's page does not have")
        #expect(refused(post("/api/settings", "<300 bytes not logged; fields: ssid>")), "the log's placeholder is not a body to send")
        #expect(!refused(post("/api/settings", #"{"trans_pack_size":128}"#)))
        #expect((try? OutboundGate.approve(.writeSettings(fields: [:]), host: "a")) == nil, "an empty write")
        #expect((try? OutboundGate.approve(.writeSettings(fields: ["reboot": .number(1)]), host: "a")) == nil)
    }

    @Test func aSettingsWriteNeverReachesTheLogWithItsPassword() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("q450-log-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = OutboundLog(directory: directory)
        let url = try #require(log.fileURL)
        let write = try OutboundGate.approve(.writeSettings(fields: ["esp32_mode": .number(1), "ssid": .text("Q450-P1"), "wifi_pass": .text("pass-WORD-9731")]),
                                             host: "198.51.100.46")
        #expect(String(decoding: write.data, as: UTF8.self).contains("pass-WORD-9731"), "the bridge gets it")
        log.record(write, destination: "198.51.100.46:80")
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(!text.contains("pass-WORD-9731") && !text.contains(Data("pass-WORD-9731".utf8).map { String(format: "%02x", $0) }.joined()))
        #expect(!log.entries.contains { String(decoding: $0.data, as: UTF8.self).contains("pass-WORD") })
        let audit = try OutboundLog.audit(fileAt: url)
        #expect(audit.isClean && audit.settingsWrites == 1)
    }

    @Test func auditFindsWhatDoesNotBelong() {
        var clean = OutboundGate.Audit()
        let allowed = Self.frame(0, OutboundGate.heartbeatPayload) + Self.command(511, [30, 50_000]) + Self.frame(0, OutboundGate.heartbeatPayload)
        OutboundGate.audit(mavlinkStream: allowed, into: &clean)
        #expect(clean.isClean && clean.heartbeats == 2 && clean.intervalRequests == 1)

        var dirty = OutboundGate.Audit()
        OutboundGate.audit(mavlinkStream: allowed + Self.command(400, [1]) + Self.frame(0, OutboundGate.heartbeatPayload), into: &dirty)
        #expect(!dirty.isClean && dirty.violations.count == 1 && dirty.heartbeats == 3)
        #expect(dirty.violations[0].contains("message 76") && dirty.violations[0].contains("400"))

        var garbage = OutboundGate.Audit()
        OutboundGate.audit(mavlinkStream: Data([1, 2, 3]), into: &garbage)
        #expect(!garbage.isClean)
    }

    @Test func outboundLogRoundTripAndAudit() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("q450-log-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = OutboundLog(directory: directory)
        let url = try #require(log.fileURL)
        log.record(try OutboundGate.approveBridgeInfoRequest(host: "dronebridge.local"), destination: "dronebridge.local:80")
        log.record(try OutboundGate.approve(.heartbeat, sequence: 0), destination: "198.51.100.46:5760")
        log.record(try OutboundGate.approve(.setMessageInterval(messageID: 30, intervalMicroseconds: 50_000, targetSystem: 1, targetComponent: 1), sequence: 1),
                   destination: "198.51.100.46:5760")
        let audit = try OutboundLog.audit(fileAt: url)
        #expect(audit.isClean && audit.heartbeats == 1 && audit.intervalRequests == 1 && audit.infoRequests == 1)
        #expect(try OutboundLog.parse(String(contentsOf: url, encoding: .utf8)).map(\.data) == log.entries.map(\.data))
        #expect(log.byteCount == log.entries.reduce(0) { $0 + $1.data.count })

        // A log that someone else wrote with an arm command in it does not pass.
        let arm = Self.command(400, [1]).map { String(format: "%02x", $0) }.joined()
        let forged = try String(contentsOf: url, encoding: .utf8) + "2026-12-10T10:00:00.000Z mav 198.51.100.46:5760 \(arm)\n"
        #expect(try !OutboundLog.audit(OutboundLog.parse(forged)).isClean)
    }
}

/// Rules checked on the source text itself: the whitelist can only hold if there is exactly one way out.
@Suite struct SourceRules {
    static let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static func swiftFiles(in directory: URL) -> [(path: String, text: String)] {
        guard let walker = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil) else { return [] }
        var files: [(String, String)] = []
        for case let url as URL in walker where url.pathExtension == "swift" {
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                files.append((url.path.replacingOccurrences(of: directory.path + "/", with: ""), text))
            }
        }
        return files.sorted { $0.0 < $1.0 }
    }

    /// The code the app ships: the core library and the app's own sources.
    static let shipped: [(path: String, text: String)] = {
        let core = swiftFiles(in: packageRoot.appendingPathComponent("Sources/AeroDeckCore"))
        let app = swiftFiles(in: packageRoot.deletingLastPathComponent().appendingPathComponent("cockpit/Q450Cockpit"))
        return core + app.map { ("Q450Cockpit/" + $0.path, $0.text) }
    }()

    static func files(containing needle: String) -> [String] {
        shipped.filter { $0.text.contains(needle) }.map(\.path)
    }

    @Test func theCoreSourcesAreFound() {
        #expect(Self.shipped.contains { $0.path == "MAVLink/Outbound.swift" })
        #expect(Self.shipped.count >= 9)
    }

    @Test func oneSocketWritePerChannel() {
        #expect(Self.files(containing: ".send(content") == ["Link/TCPChannel.swift", "Link/UDPChannel.swift"])
        for path in ["Link/TCPChannel.swift", "Link/UDPChannel.swift"] {
            let channel = Self.shipped.first { $0.path == path }!.text
            #expect(channel.components(separatedBy: ".send(content").count == 2, "exactly one write in \(path)")
            #expect(channel.contains("public func send(_ approved: ApprovedBytes)"))
            #expect(channel.contains("connection.send(content: approved.data"))
        }
    }

    @Test func approvedBytesAreOnlyMadeByTheGate() {
        #expect(Self.files(containing: "ApprovedBytes(") == ["MAVLink/Outbound.swift"])
        let gate = Self.shipped.first { $0.path == "MAVLink/Outbound.swift" }!.text
        #expect(gate.contains("fileprivate init(kind: Kind, data: Data, logged: Data? = nil)"))
        // Made in five places only: after the MAVLink check, after the web request check, for a settings write
        // after that same check (with the password left out of what the log keeps), after the flight check, and
        // (stage A4, decision D65) after the safety-settings check.
        #expect(gate.components(separatedBy: "ApprovedBytes(kind:").count == 6)
        #expect(gate.components(separatedBy: "ApprovedBytes(kind: .flight").count == 2)
        #expect(gate.components(separatedBy: "ApprovedBytes(kind: .safety").count == 2)
    }

    /// Stage A4: the safety settings are written in one place, the read-only session, with a permit the pilot opened.
    @Test func safetyWritesHaveOneWayOut() {
        #expect(Self.files(containing: "approve(safety: ") == ["Session/AircraftSession.swift"])
        let session = Self.shipped.first { $0.path == "Session/AircraftSession.swift" }!.text
        #expect(session.components(separatedBy: "approve(safety: ").count == 2)
        // The permit is only opened by the screen (the app target), never in the library: once, in the app model's
        // `applySafetySettings()`, which the confirmation dialog of the safety card calls (and, in Debug builds, the
        // demo pilot, which only plays against a simulator on this Mac).
        #expect(Self.files(containing: "permit.open(") == ["Q450Cockpit/Q450CockpitApp.swift"])
        #expect(Self.files(containing: "Permit().open(").isEmpty)
        let app = Self.shipped.first { $0.path == "Q450Cockpit/Q450CockpitApp.swift" }!.text
        #expect(app.components(separatedBy: "permit.open(").count == 2)
        #expect(Set(Self.files(containing: "applySafetySettings()")) ==
                ["Q450Cockpit/Q450CockpitApp.swift", "Q450Cockpit/Views/SafetyViews.swift", "Q450Cockpit/DemoPilot.swift"])
        // The bridge's list is cleared only when the app's own check says so; a closure that coalesces an optional call
        // (`self?.check() ?? "refused"`) refuses every time, the bug found in the app's SITL run on 2026-12-10.
        #expect(app.contains("guard let self else { return \"the app is closing\" }"))
        #expect(!Self.shipped.contains { $0.text.contains("mayClearBridge() ?? ") })
        let pilot = Self.shipped.first { $0.path == "Q450Cockpit/DemoPilot.swift" }!.text
        #expect(pilot.hasPrefix("#if DEBUG && os(macOS)") && pilot.contains("guard model.session.config.isDemo"))
        let gate = Self.shipped.first { $0.path == "MAVLink/Outbound.swift" }!.text
        #expect(gate.contains("guard controllerDisarmed else { throw .safetyWriteNotPermitted }"))
        #expect(gate.contains("ControllerSafety.writable.contains(name)"))
    }

    /// Stage A3: where the fly permission lives. The read-only session, the finder and the setup never see it.
    @Test func theFlyPermissionIsUsedInFewPlaces() {
        // Flight frames are approved in the aircraft link of the flight code and nowhere else.
        // ("approve(flight: " with the space is a call; the comments name the function without it.)
        #expect(Self.files(containing: "approve(flight: ") == ["Flight/FlightDrone.swift"])
        let drone = Self.shipped.first { $0.path == "Flight/FlightDrone.swift" }!.text
        #expect(drone.components(separatedBy: "approve(flight: ").count == 2, "one place in the flight code sends")
        #expect(drone.components(separatedBy: ".transport.send(").count == 2)
        // The permit is made and turned on by the Fly screen's own controller, on the pilot's click.
        #expect(Set(Self.files(containing: "FlightPermit()")).isSubset(of: ["Flight/FlightControl.swift"]))
        #expect(Set(Self.files(containing: ".turnOn(")).isSubset(of: ["Flight/FlightControl.swift"]))
        for path in ["Session/AircraftSession.swift", "Finder/AircraftFinder.swift", "Finder/BridgeClient.swift", "Finder/BridgeProbe.swift", "Setup/BridgeSetup.swift",
                     "Flights/FlightRecorder.swift", "Telemetry/TelemetryState.swift", "Link/TCPChannel.swift", "Link/UDPChannel.swift"] {
            let text = Self.shipped.first { $0.path == path }!.text
            for needle in ["FlightPermit", "FlightMessage", "flightSystemID", "FlightDrone"] {
                #expect(!text.contains(needle), "\(path) must not know \(needle)")
            }
        }
        // Never remembered between runs, never switched on by a launch argument.
        for file in Self.shipped where file.path.hasPrefix("Flight/") {
            for needle in ["UserDefaults", "AppStorage", "CommandLine", "ProcessInfo.processInfo.arguments", "environment["] {
                #expect(!file.text.contains(needle), "\(file.path) must not use \(needle)")
            }
        }
        // The flight code builds no MAVLink bytes of its own.
        for file in Self.shipped where file.path.hasPrefix("Flight/") {
            #expect(!file.text.contains("MAVLinkEncoder"), "\(file.path)")
        }
    }

    @Test func noOtherWayOut() {
        for needle in ["NWConnection(", "NWConnectionGroup", "URLSession", "URLRequest", "CFStream", "OutputStream", "socket(", "NWListener", "Process("] {
            // Stage A4 (decision D63): the bridge recovery takes a UDP port on this device to see whether a program
            // still holds it. That connection goes to this computer's own discard port and never sends a byte.
            let allowed = needle == "NWConnection(" ? ["Finder/BridgeRecovery.swift", "Link/TCPChannel.swift", "Link/UDPChannel.swift"] : []
            #expect(Self.files(containing: needle) == allowed, "\(needle) must not be used outside \(allowed)")
        }
        let recovery = Self.shipped.first { $0.path == "Finder/BridgeRecovery.swift" }!.text
        #expect(recovery.components(separatedBy: "NWConnection(").count == 2)
        #expect(recovery.contains("NWConnection(host: \"127.0.0.1\", port: 9, using: parameters)"))
        #expect(!recovery.contains(".send("), "the port test sends nothing")
        #expect(Self.files(containing: "import AeroDeckFake").isEmpty, "the app does not carry the fake aircraft")
    }

    @Test func theBridgeSettingsAreTouchedInFewPlaces() {
        #expect(Self.files(containing: "\"/api/") == ["MAVLink/Outbound.swift"])
        #expect(OutboundGate.bridgeInfoPath == "/api/system/info")
        // Reading and writing the settings (they hold the Wi-Fi password): the client, and the one setup flow.
        #expect(Set(Self.files(containing: ".writeSettings(")).isSubset(of: ["MAVLink/Outbound.swift", "Finder/BridgeClient.swift", "Setup/BridgeSetup.swift"]))
        #expect(Set(Self.files(containing: ".readSettings(")).isSubset(of: ["MAVLink/Outbound.swift", "Finder/BridgeClient.swift", "Setup/BridgeSetup.swift"]))
        #expect(Set(Self.files(containing: "wifi_pass")).isSubset(of: ["MAVLink/Outbound.swift", "Finder/BridgeClient.swift", "Setup/BridgeSetup.swift"]))
        // The Keychain holds the home network for the switch back from the direct network; nothing else stores it.
        #expect(Self.files(containing: "SecItemAdd") == ["Setup/BridgeSetup.swift"])
    }

    @Test func outboundMessageHasOnlyQuestions() {
        // Compiles only while the enum has exactly these cases.
        func name(_ message: OutboundMessage) -> String {
            switch message {
            case .heartbeat: "heartbeat"
            case .setMessageInterval: "interval"
            case .requestMessage: "request"
            case .paramRequestRead: "parameter read"
            case .paramRequestList: "parameter list"
            case .logRequestList: "log list"
            case .logRequestData: "log data"
            case .logRequestEnd: "log end"
            }
        }
        #expect(name(.heartbeat) == "heartbeat")
    }
}
