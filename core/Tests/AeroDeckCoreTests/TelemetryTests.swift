import Foundation
import Testing
@testable import AeroDeckCore

@Suite struct TelemetryReducer {
    static let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    static func frame(_ messageID: UInt32, component: UInt8 = 1, sequence: UInt8 = 0) -> MAVLinkFrame {
        MAVLinkFrame(sequence: sequence, systemID: 1, componentID: component, messageID: messageID, payload: [])
    }

    @Test func fillsFromTheSameMessagesFlyKeysReads() {
        var state = TelemetryState()
        #expect(state.isArmed == nil && state.mode == nil)
        state.apply(.heartbeat(Heartbeat(customMode: 2, type: 2, autopilot: 3, baseMode: 209, systemStatus: 4, mavlinkVersion: 3)), from: Self.frame(0), at: Self.t0)
        state.apply(.sysStatus(SysStatus(sensorsPresent: 0, sensorsEnabled: 0, sensorsHealth: SysStatus.preArmCheckBit, load: 0,
                                         voltageMillivolts: 11_872, currentCentiamps: -1, batteryRemaining: -1)), from: Self.frame(1), at: Self.t0)
        state.apply(.attitude(Attitude(timeBootMs: 21_500, roll: .pi / 6, pitch: -.pi / 18, yaw: 0)), from: Self.frame(30), at: Self.t0)
        state.apply(.globalPositionInt(GlobalPositionInt(timeBootMs: 21_600, latitude: 0, longitude: 0, altitudeMillimeters: 0,
                                                         relativeAltitudeMillimeters: 612, vx: 0, vy: 0, vz: 0, heading: 0)), from: Self.frame(33), at: Self.t0)
        state.apply(.vfrHUD(VFRHUD(airspeed: 0, groundspeed: 0, altitude: 0, climb: 0.25, heading: 0, throttle: 26)), from: Self.frame(74), at: Self.t0)
        state.apply(.vibration(Vibration(timeUsec: 0, x: 9, y: 11.5, z: 17, clipping0: 1, clipping1: 0, clipping2: 2)), from: Self.frame(241), at: Self.t0)

        #expect(state.controller?.system == 1 && state.controller?.component == 1)
        #expect(state.isArmed == true && state.mode?.name == "AltHold")
        #expect(state.battery?.value == 11.872 && state.batteryRemaining == nil)
        #expect(state.preArmChecksPass?.value == true)
        #expect(abs((state.attitude?.value.roll ?? 0) - 30) < 1e-4 && abs((state.attitude?.value.pitch ?? 0) + 10) < 1e-4)
        #expect(state.height?.value == 0.612 && state.climb?.value == 0.25 && state.throttle?.value == 26)
        #expect(state.vibration?.value.worst == 17 && state.vibration?.value.clipping == 3)
        #expect(state.controllerUptime?.value == 21_600)
    }

    @Test func aGroundStationHeartbeatIsNotTheAircraft() {
        var state = TelemetryState()
        // Another program's heartbeat (type 6, autopilot 8) and a heartbeat of a component that is not the autopilot.
        state.apply(.heartbeat(Heartbeat(customMode: 0, type: 6, autopilot: 8, baseMode: 0, systemStatus: 4, mavlinkVersion: 3)), from: Self.frame(0), at: Self.t0)
        state.apply(.heartbeat(Heartbeat(customMode: 0, type: 26, autopilot: 3, baseMode: 128, systemStatus: 4, mavlinkVersion: 3)), from: Self.frame(0, component: 154), at: Self.t0)
        #expect(state.heartbeat == nil && state.controller == nil && state.isArmed == nil)
        // Height from another component is ignored as well (fly_keys: `m == 33 and c == 1`).
        state.apply(.globalPositionInt(GlobalPositionInt(timeBootMs: 1, latitude: 0, longitude: 0, altitudeMillimeters: 0,
                                                         relativeAltitudeMillimeters: 5000, vx: 0, vy: 0, vz: 0, heading: 0)), from: Self.frame(33, component: 154), at: Self.t0)
        #expect(state.height == nil)
    }

    @Test func readingsGoStale() {
        let reading = Timed(12.3, at: Self.t0)
        #expect(reading.isFresh(at: Self.t0.addingTimeInterval(2.9)))
        #expect(!reading.isFresh(at: Self.t0.addingTimeInterval(3.1)))
        #expect(reading.age(at: Self.t0.addingTimeInterval(10)) == 10)
    }

    @Test func unknownVoltageIsNotShownAsZero() {
        var state = TelemetryState()
        state.apply(.sysStatus(SysStatus(sensorsPresent: 0, sensorsEnabled: 0, sensorsHealth: 0, load: 0, voltageMillivolts: .max,
                                         currentCentiamps: -1, batteryRemaining: 64)), from: Self.frame(1), at: Self.t0)
        #expect(state.battery == nil && state.batteryRemaining == 64 && state.preArmChecksPass?.value == false)
    }

    @Test func statusTextsRepeatChunksAndPreArm() {
        var state = TelemetryState()
        func text(_ s: String, severity: UInt8 = 6, id: UInt16 = 0, chunk: UInt8 = 0, after: TimeInterval) {
            state.apply(.statusText(StatusText(severity: severity, text: s, id: id, chunkSequence: chunk)), from: Self.frame(253), at: Self.t0.addingTimeInterval(after))
        }
        text("ArduCopter V4.7.3 (d9c5097c)", after: 0)
        text("PreArm: EKF attitude is bad", severity: 2, after: 1)
        text("PreArm: EKF attitude is bad", severity: 2, after: 31)
        #expect(state.messages.count == 2)
        #expect(state.messages[1].count == 2 && state.messages[1].lastAt == Self.t0.addingTimeInterval(31) && state.messages[1].isPreArm)
        #expect(state.preArmMessages.map(\.text) == ["PreArm: EKF attitude is bad"])

        let long = "PreArm: Check the compass orientation, the calibration and the field before arming"
        text(String(long.prefix(50)), severity: 2, id: 77, chunk: 0, after: 40)
        #expect(state.messages.count == 2, "the first piece waits for the rest")
        text(String(long.dropFirst(50)), severity: 2, id: 77, chunk: 1, after: 40.1)
        #expect(state.messages.count == 3 && state.messages[2].text == long)

        // A piece went missing: what arrived is still shown, marked.
        text(String(repeating: "A", count: 50), id: 78, chunk: 0, after: 50)
        text("tail", id: 78, chunk: 2, after: 50.1)
        #expect(state.messages.last?.text == String(repeating: "A", count: 50) + " ... tail")

        for i in 0..<300 { text("line \(i)", after: 60 + Double(i)) }
        #expect(state.messages.count == 200 && state.messages.last?.text == "line 299")
        #expect(Set(state.messages.map(\.id)).count == 200)
    }

    @Test func intervalAcksAreCounted() {
        var state = TelemetryState()
        state.apply(.commandAck(CommandAck(command: 511, result: 0)), from: Self.frame(77), at: Self.t0)
        state.apply(.commandAck(CommandAck(command: 511, result: 4)), from: Self.frame(77), at: Self.t0)
        state.apply(.commandAck(CommandAck(command: 400, result: 0)), from: Self.frame(77), at: Self.t0)
        #expect(state.intervalAcks.accepted == 1 && state.intervalAcks.refused == 1)
    }

    @Test func modeNames() {
        #expect(CopterMode(number: 0).name == "Stabilize" && CopterMode(number: 2).name == "AltHold" && CopterMode(number: 9).name == "Land")
        #expect(CopterMode(number: 99).name == "Mode 99")
    }
}

@Suite struct LinkQuality {
    static let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    static func frame(_ sequence: UInt8, component: UInt8 = 1) -> MAVLinkFrame {
        MAVLinkFrame(sequence: sequence, systemID: 1, componentID: component, messageID: 30, payload: [])
    }

    @Test func lostPacketsAreCountedBySequenceNumber() {
        var stats = LinkStats()
        for sequence: UInt8 in [10, 11, 12, 14, 15, 19] { stats.noteFrame(Self.frame(sequence), at: Self.t0) }   // 13 and 16-18 missing
        #expect(stats.framesReceived == 6 && stats.framesLost == 4)
        #expect(stats.totalLoss == 0.4)
        #expect(stats.recentLoss(at: Self.t0) == 0.4)
    }

    @Test func sequenceWrapsAt255() {
        var stats = LinkStats()
        for sequence: UInt8 in [254, 255, 0, 1, 3] { stats.noteFrame(Self.frame(sequence), at: Self.t0) }
        #expect(stats.framesLost == 1)
    }

    @Test func eachSenderHasItsOwnNumbering() {
        var stats = LinkStats()
        stats.noteFrame(Self.frame(5), at: Self.t0)
        stats.noteFrame(Self.frame(200, component: 154), at: Self.t0)
        stats.noteFrame(Self.frame(6), at: Self.t0)
        stats.noteFrame(Self.frame(201, component: 154), at: Self.t0)
        #expect(stats.framesLost == 0 && stats.framesReceived == 4)
    }

    @Test func recentNumbersForgetOldLosses() {
        var stats = LinkStats()
        stats.noteFrame(Self.frame(0), at: Self.t0)
        stats.noteFrame(Self.frame(5), at: Self.t0)
        for i in 0..<40 { stats.noteFrame(Self.frame(UInt8(6 + i)), at: Self.t0.addingTimeInterval(11 + Double(i) * 0.1)) }
        #expect(stats.framesLost == 4)
        #expect(stats.recentLoss(at: Self.t0.addingTimeInterval(15)) == 0)
        #expect(stats.recentFramesPerSecond(at: Self.t0.addingTimeInterval(15)) == 4)
        #expect(stats.recentLoss(at: Self.t0.addingTimeInterval(60)) == nil)
    }

    @Test func heartbeatGapsAndSilences() {
        var stats = LinkStats()
        #expect(stats.secondsSinceHeartbeat(at: Self.t0) == nil && stats.recentLongestSilence(at: Self.t0) == nil)
        stats.noteBytes(100, at: Self.t0)
        stats.noteHeartbeat(at: Self.t0)
        stats.noteBytes(100, at: Self.t0.addingTimeInterval(0.25))
        stats.noteBytes(100, at: Self.t0.addingTimeInterval(1.0))
        stats.noteHeartbeat(at: Self.t0.addingTimeInterval(1.0))
        #expect(stats.lastHeartbeatGap == 1.0 && stats.stalls.isEmpty)
        // 2.2 s of nothing, then data again: one stall on record.
        stats.noteBytes(100, at: Self.t0.addingTimeInterval(3.2))
        stats.noteHeartbeat(at: Self.t0.addingTimeInterval(3.2))
        #expect(stats.stalls.count == 1 && abs(stats.stalls[0].seconds - 2.2) < 1e-6)
        #expect(abs((stats.lastHeartbeatGap ?? 0) - 2.2) < 1e-6)
        #expect(abs((stats.recentLongestHeartbeatGap(at: Self.t0.addingTimeInterval(3.3)) ?? 0) - 2.2) < 1e-6)
        #expect(abs((stats.recentLongestSilence(at: Self.t0.addingTimeInterval(3.3)) ?? 0) - 2.2) < 1e-6)
        // A silence that is still running counts as it grows.
        #expect(abs((stats.secondsSinceHeartbeat(at: Self.t0.addingTimeInterval(7.2)) ?? 0) - 4) < 1e-6)
        #expect(abs((stats.recentLongestSilence(at: Self.t0.addingTimeInterval(20)) ?? 0) - 16.8) < 1e-6)
        #expect(stats.bytesReceived == 400 && stats.heartbeatCount == 3)
    }
}

@Suite struct BridgeInfoPage {
    static func response(_ body: String, status: String = "200 OK", extra: String = "") -> Data {
        Data("HTTP/1.1 \(status)\r\nContent-Type: application/json\r\n\(extra)Content-Length: \(body.utf8.count)\r\n\r\n\(body)".utf8)
    }

    static let info = #"{"idf_version":"v5.4","db_build_version":2401,"major_version":2,"minor_version":4,"patch_version":1,"esp_mac":"02:00:00:45:00:01"}"#

    @Test func aDroneBridgeIsRecognised() {
        #expect(BridgeProbe.parse(response: Self.response(Self.info), complete: false)
            == .bridge(BridgeIdentity(buildVersion: "2401", version: "2.4.1", hardwareAddress: "02:00:00:45:00:01")))
    }

    @Test func otherDevicesAreNot() {
        #expect(BridgeProbe.parse(response: Self.response(#"{"device":"printer"}"#), complete: false) == .notABridge)
        #expect(BridgeProbe.parse(response: Self.response(Self.info, status: "404 Not Found"), complete: false) == .notABridge)
        #expect(BridgeProbe.parse(response: Data("SSH-2.0-OpenSSH_9.9\r\n".utf8), complete: true) == .notABridge)
        #expect(BridgeProbe.parse(response: Self.response("<html>router</html>"), complete: true) == .notABridge)
    }

    @Test func anAnswerInPiecesWaitsForTheRest() {
        let whole = Self.response(Self.info)
        for cut in [5, 30, whole.count - 20, whole.count - 1] {
            #expect(BridgeProbe.parse(response: whole.prefix(cut), complete: false) == .incomplete, "cut at \(cut)")
        }
        #expect(BridgeProbe.parse(response: whole.prefix(whole.count - 1), complete: true) == .notABridge)
    }

    @Test func chunkedAndLengthlessAnswers() {
        let body = Self.info
        let half = body.index(body.startIndex, offsetBy: 40)
        let chunked = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n"
            + String(body[..<half].utf8.count, radix: 16) + "\r\n" + body[..<half] + "\r\n"
            + String(body[half...].utf8.count, radix: 16) + "\r\n" + body[half...] + "\r\n0\r\n\r\n"
        #expect(BridgeProbe.parse(response: Data(chunked.utf8), complete: false)
            == .bridge(BridgeIdentity(buildVersion: "2401", version: "2.4.1", hardwareAddress: "02:00:00:45:00:01")))
        let lengthless = "HTTP/1.0 200 OK\r\n\r\n" + body
        #expect(BridgeProbe.parse(response: Data(lengthless.utf8), complete: true)
            == .bridge(BridgeIdentity(buildVersion: "2401", version: "2.4.1", hardwareAddress: "02:00:00:45:00:01")))
    }
}
