import Foundation
import Testing
@testable import AeroDeckCore

/// Stage A3.1: flying is a second, separate permission in the outbound gate. Off by default; refused while another
/// ground program is on the bridge; and even when on, only what `ground/fly_keys.py` sends can be built.
@Suite struct FlightGate {
    /// Every case of `FlightMessage`, addressed to the controller. The `switch` compiles only while the list is whole.
    static let everything: [FlightMessage] = {
        let all: [FlightMessage] = [
            .heartbeat,
            .setMessageInterval(messageID: MAVLinkDialect.attitude, intervalMicroseconds: 50_000, targetSystem: 1, targetComponent: 1),
            .paramRequestRead(name: "PILOT_SPD_UP", targetSystem: 1, targetComponent: 1),
            .setMode(0, targetSystem: 1, targetComponent: 1), .setMode(2, targetSystem: 1, targetComponent: 1), .setMode(9, targetSystem: 1, targetComponent: 1),
            .arm(targetSystem: 1, targetComponent: 1),
            .disarm(forced: false, targetSystem: 1, targetComponent: 1), .disarm(forced: true, targetSystem: 1, targetComponent: 1),
            .override(roll: 1500, pitch: 1500, throttle: 1000, yaw: 1500, targetSystem: 1, targetComponent: 1),
            .release(targetSystem: 1, targetComponent: 1),
        ]
        for message in all {
            switch message {
            case .heartbeat, .setMessageInterval, .paramRequestRead, .setMode, .arm, .disarm, .override, .release: break
            }
        }
        return all
    }()

    static func clear(_ now: Date = Date()) -> FlightPermit {
        let permit = FlightPermit()
        permit.note(BridgeOccupancy(udpClients: [], tcpClients: 0, at: now))
        try! permit.turnOn(at: now)
        return permit
    }

    static func rejection(_ body: () throws -> Void) -> OutboundRejection? {
        do { try body(); return nil } catch let error as OutboundRejection { return error } catch { Issue.record("\(error)"); return nil }
    }

    @Test func thePermitIsOffUntilThePilotTurnsItOn() {
        let permit = FlightPermit()
        #expect(permit.isOn == false)
        for message in Self.everything {
            #expect(Self.rejection { _ = try OutboundGate.approve(flight: message, sequence: 0, permit: permit) } == .flightNotPermitted, "\(message)")
        }
    }

    @Test func turningItOnNeedsTheBridgesWordThatNobodyElseIsConnected() {
        let now = Date()
        func turnOn(_ prepare: (FlightPermit) -> Void) -> FlightRefusal? {
            let permit = FlightPermit()
            prepare(permit)
            do { try permit.turnOn(at: now); return nil } catch { #expect(permit.isOn == false); return error }
        }
        #expect(turnOn { _ in } == .bridgeNotAsked)
        #expect(turnOn { $0.note(BridgeOccupancy(udpClients: [], tcpClients: 0, at: now.addingTimeInterval(-6.5))) } == .bridgeNotAsked)
        #expect(turnOn { $0.note(BridgeOccupancy(udpClients: [], tcpClients: 0, at: now.addingTimeInterval(30))) } == .bridgeNotAsked)
        #expect(turnOn { $0.note(BridgeOccupancy(udpClients: [], tcpClients: 0, at: now.addingTimeInterval(-5))) } == nil)
        #expect(turnOn { $0.note(BridgeOccupancy(udpClients: ["192.168.2.2:14560"], tcpClients: 0, at: now)) }
            == .anotherProgramOnTheBridge("UDP 192.168.2.2:14560 (the port of ground/fly_keys.py)"))
        #expect(turnOn { $0.note(BridgeOccupancy(udpClients: ["192.168.2.3:14550"], tcpClients: 0, at: now)) } == .anotherProgramOnTheBridge("UDP 192.168.2.3:14550"))
        #expect(turnOn { $0.note(BridgeOccupancy(udpClients: [], tcpClients: 1, at: now)) } == .anotherProgramOnTheBridge("1 TCP connection"))
        #expect(turnOn { $0.note(BridgeOccupancy(udpClients: ["192.168.2.3:5000"], tcpClients: 2, at: now)) }
            == .anotherProgramOnTheBridge("UDP 192.168.2.3:5000, 2 TCP connections"))
    }

    @Test func withThePermitEveryFlightMessageIsBuilt() throws {
        let permit = Self.clear()
        let kinds = try Self.everything.map { try OutboundGate.classify(flightFrame: OutboundGate.approve(flight: $0, sequence: 7, permit: permit).data) }
        #expect(kinds == [.heartbeat, .intervalRequest, .parameterRequest, .modeChange(0), .modeChange(2), .modeChange(9), .arm, .disarm, .forcedDisarm, .override, .release])
        let arm = try OutboundGate.approve(flight: .arm(targetSystem: 1, targetComponent: 1), sequence: 7, permit: permit)
        #expect(arm.kind == .flight)
        #expect(arm.data[4] == 7 && arm.data[5] == 255 && arm.data[6] == 190)       // the station fly_keys.py flies as
        permit.turnOff()
        #expect(Self.rejection { _ = try OutboundGate.approve(flight: .arm(targetSystem: 1, targetComponent: 1), sequence: 8, permit: permit) } == .flightNotPermitted)
    }

    @Test func armIsRefusedWithAnotherProgramOnTheBridge() throws {
        let now = Date()
        let permit = Self.clear(now)
        let arm = FlightMessage.arm(targetSystem: 1, targetComponent: 1)
        _ = try OutboundGate.approve(flight: arm, sequence: 0, permit: permit, at: now)

        // fly_keys.py appears on the bridge's list.
        permit.note(BridgeOccupancy(udpClients: ["192.168.2.2:14560"], tcpClients: 0, at: now))
        #expect(Self.rejection { _ = try OutboundGate.approve(flight: arm, sequence: 0, permit: permit, at: now) }
            == .armRefused(.anotherProgramOnTheBridge("UDP 192.168.2.2:14560 (the port of ground/fly_keys.py)")))
        // A second ground station over TCP.
        permit.note(BridgeOccupancy(udpClients: [], tcpClients: 1, at: now))
        #expect(Self.rejection { _ = try OutboundGate.approve(flight: arm, sequence: 0, permit: permit, at: now) } == .armRefused(.anotherProgramOnTheBridge("1 TCP connection")))
        // The bridge's answer is too old to count.
        permit.note(BridgeOccupancy(udpClients: [], tcpClients: 0, at: now))
        #expect(Self.rejection { _ = try OutboundGate.approve(flight: arm, sequence: 0, permit: permit, at: now.addingTimeInterval(6.5)) } == .armRefused(.bridgeNotAsked))
        _ = try OutboundGate.approve(flight: arm, sequence: 0, permit: permit, at: now.addingTimeInterval(5.5))

        // Everything that stops or lands is never held back by it.
        permit.note(BridgeOccupancy(udpClients: ["192.168.2.2:14560"], tcpClients: 3, at: now.addingTimeInterval(-60)))
        for message in Self.everything where message != arm {
            _ = try OutboundGate.approve(flight: message, sequence: 0, permit: permit, at: now)
        }
    }

    @Test func theAppsOwnFlightLinkIsNotAnotherProgram() throws {
        let now = Date()
        let permit = Self.clear(now)
        permit.noteOwnLink(udpEndpoint: "192.168.2.2:14561", tcp: false)
        permit.note(BridgeOccupancy(udpClients: ["192.168.2.2:14561"], tcpClients: 0, at: now))
        #expect(try permit.others(at: now) == [])
        try permit.checkMayArm(at: now)
        permit.note(BridgeOccupancy(udpClients: ["192.168.2.2:14561", "192.168.2.2:14560"], tcpClients: 0, at: now))
        #expect(try permit.others(at: now) == ["UDP 192.168.2.2:14560 (the port of ground/fly_keys.py)"])
        // Over TCP the app's own connection is one of the bridge's TCP clients.
        permit.noteOwnLink(udpEndpoint: nil, tcp: true)
        permit.note(BridgeOccupancy(udpClients: ["192.168.2.2:14561"], tcpClients: 1, at: now))
        try permit.checkMayArm(at: now)
        permit.note(BridgeOccupancy(udpClients: [], tcpClients: 2, at: now))
        #expect(throws: FlightRefusal.anotherProgramOnTheBridge("1 TCP connection")) { try permit.checkMayArm(at: now) }
        // Turned off: the next time starts from nothing.
        permit.turnOff()
        permit.note(BridgeOccupancy(udpClients: ["192.168.2.2:14561"], tcpClients: 0, at: now))
        #expect(throws: FlightRefusal.anotherProgramOnTheBridge("UDP 192.168.2.2:14561")) { try permit.turnOn(at: now) }
    }

    @Test func onlyWhatFlyKeysSendsCanBeBuilt() {
        let permit = Self.clear()
        func refused(_ message: FlightMessage) -> OutboundRejection? {
            Self.rejection { _ = try OutboundGate.approve(flight: message, sequence: 0, permit: permit) }
        }
        // Flight modes: Stabilize, AltHold and Land. Not Acro, Auto, Guided, Loiter, RTL, Flip ...
        for mode in [1, 3, 4, 5, 6, 7, 11, 13, 14, 15, 16, 17, 18, 19, 20, 21, 255] as [UInt32] {
            #expect(refused(.setMode(mode, targetSystem: 1, targetComponent: 1)) == .modeNotAllowed, "mode \(mode)")
        }
        // Sticks: roll and pitch within 12 + 3 degrees, throttle and yaw within 1000 ... 2000.
        func sticks(_ roll: UInt16, _ pitch: UInt16, _ throttle: UInt16, _ yaw: UInt16) -> OutboundRejection? {
            refused(.override(roll: roll, pitch: pitch, throttle: throttle, yaw: yaw, targetSystem: 1, targetComponent: 1))
        }
        #expect(sticks(1240, 1760, 1000, 2000) == nil)
        #expect(sticks(1239, 1500, 1000, 1500) == .overrideNotAllowed)
        #expect(sticks(1500, 1761, 1000, 1500) == .overrideNotAllowed)
        #expect(sticks(1500, 1500, 999, 1500) == .overrideNotAllowed)
        #expect(sticks(1500, 1500, 2001, 1500) == .overrideNotAllowed)
        #expect(sticks(1500, 1500, 1000, 2001) == .overrideNotAllowed)
        #expect(sticks(1500, 1500, 0, 1500) == .overrideNotAllowed)          // 0 on one channel alone would release it
        #expect(sticks(65535, 1500, 1000, 1500) == .overrideNotAllowed)
        // Parameters: the five fly() reads. Telemetry rates: the six fly_keys.py asks for, plus the three of direct control
        // (B29 / D75: motors 200 ms, estimator 500 ms, barometer 200 ms) at exactly those intervals.
        #expect(refused(.paramRequestRead(name: "ARMING_CHECK", targetSystem: 1, targetComponent: 1)) == .flightParameterNotAllowed)
        #expect(refused(.paramRequestRead(name: "PILOT_SPD_UPX", targetSystem: 1, targetComponent: 1)) == .flightParameterNotAllowed)
        for name in OutboundGate.flightParameters { #expect(refused(.paramRequestRead(name: name, targetSystem: 1, targetComponent: 1)) == nil) }
        #expect(refused(.setMessageInterval(messageID: MAVLinkDialect.attitude, intervalMicroseconds: 1_000, targetSystem: 1, targetComponent: 1)) == .intervalRequestNotAllowed)
        #expect(refused(.setMessageInterval(messageID: MAVLinkDialect.servoOutputRaw, intervalMicroseconds: 20_000, targetSystem: 1, targetComponent: 1)) == .intervalRequestNotAllowed)
        #expect(refused(.setMessageInterval(messageID: MAVLinkDialect.rawIMU, intervalMicroseconds: 500_000, targetSystem: 1, targetComponent: 1)) == .intervalRequestNotAllowed)
        for rate in TelemetryRates.shared {
            #expect(refused(.setMessageInterval(messageID: rate.messageID, intervalMicroseconds: rate.intervalMicroseconds, targetSystem: 1, targetComponent: 1)) == nil)
        }
    }

    /// Frames that `FlightMessage` cannot even express, written by hand as station 255: the check refuses their bytes.
    @Test func handMadeFramesAreRefused() {
        func frame(_ messageID: UInt32, _ payload: [UInt8], extra: UInt8? = nil, system: UInt8 = 255, component: UInt8 = 190) -> Data {
            Data(MAVLinkEncoder.encode(messageID: messageID, payload: payload, sequence: 0, systemID: system, componentID: component, crcExtra: extra)!)
        }
        func command(_ number: UInt16, _ parameters: [Float], confirmation: UInt8 = 0) -> Data {
            var payload = OutboundGate.commandLongPayload(command: number, parameters: parameters + [Float](repeating: 0, count: 7 - parameters.count), targetSystem: 1, targetComponent: 1)
            payload[32] = confirmation
            return frame(MAVLinkDialect.commandLong, payload)
        }
        func refused(_ bytes: Data) -> OutboundRejection? { Self.rejection { _ = try OutboundGate.classify(flightFrame: bytes) } }

        #expect(refused(command(400, [1, 21196])) == .armCommandNotAllowed)       // forced ARM (skips the pre-arm checks)
        #expect(refused(command(400, [1, 2989])) == .armCommandNotAllowed)
        #expect(refused(command(400, [0, 1])) == .armCommandNotAllowed)
        #expect(refused(command(400, [1, 0, 0, 0, 0, 0, 1])) == .armCommandNotAllowed)
        #expect(refused(command(400, [1], confirmation: 1)) == .flightCommandNotAllowed(400))
        #expect(refused(command(176, [1, 2, 1])) == .modeNotAllowed)
        #expect(refused(command(176, [0, 2])) == .modeNotAllowed)
        #expect(refused(command(176, [1, 2.5])) == .modeNotAllowed)
        for number in [209, 246, 241, 42424, 185, 22, 21, 20, 183, 184, 245, 42006, 512, 519, 401, 2600] as [UInt16] {
            // motor test, reboot, calibration, bootloader flash, flight termination, take-off, land, RTL, servo, storage ...
            #expect(refused(command(number, [1])) == .flightCommandNotAllowed(number), "command \(number)")
        }
        // PARAM_SET, MISSION_ITEM_INT, SET_MODE, MANUAL_CONTROL, COMMAND_INT, SET_POSITION_TARGET, LOG_ERASE, FILE_TRANSFER ...
        for (id, extra) in [(23, 168), (73, 38), (11, 89), (69, 243), (75, 158), (84, 143), (121, 237), (110, 84), (82, 49), (39, 254), (66, 148)] as [(UInt32, UInt8)] {
            #expect(refused(frame(id, [UInt8](repeating: 0, count: 20), extra: extra)) == .flightMessageNotAllowed(id), "message \(id)")
        }
        // An override that touches channels 5 to 8 (flight mode switch, motor interlock on other aircraft).
        var channels: [UInt8] = []
        for value in [1500, 1500, 1000, 1500, 2000, 65535, 65535, 65535] as [UInt16] { channels += [UInt8(value & 0xFF), UInt8(value >> 8)] }
        #expect(refused(frame(MAVLinkDialect.rcChannelsOverride, channels + [1, 1])) == .overrideNotAllowed)
        // The long form of the message, with channels 9 to 18.
        #expect(refused(frame(MAVLinkDialect.rcChannelsOverride, channels + [1, 1] + [UInt8](repeating: 0xDC, count: 20))) == .overrideNotAllowed)
        // Two frames in one write, a cut frame, a signed frame.
        let good = [UInt8](command(400, [0, 21196]))
        #expect(refused(Data(good)) == nil)
        #expect(refused(Data(good + good)) == .notOneWholeFrame)
        #expect(refused(Data(good.dropLast())) == .notOneWholeFrame)
        var signed = good; signed[2] = 1
        #expect(refused(Data(signed)) == .flagsNotZero)
        var flipped = good; flipped[10] ^= 1
        #expect(refused(Data(flipped)) == .badChecksum)
    }

    /// The two permissions do not open each other's door: the read-only check refuses every flight frame, the flight
    /// check refuses every frame of the read-only station.
    @Test func theReadOnlyPathIsAsStrictAsBefore() throws {
        let permit = Self.clear()
        for message in Self.everything {
            let bytes = try OutboundGate.approve(flight: message, sequence: 0, permit: permit).data
            #expect(Self.rejection { _ = try OutboundGate.inspect(mavlinkFrame: bytes) } != nil, "\(message) passed the read-only check")
            var audit = OutboundGate.Audit()
            OutboundGate.audit(mavlinkStream: bytes, into: &audit)
            #expect(audit.violations.count == 1)
        }
        let questions: [OutboundMessage] = [.heartbeat, .paramRequestList(targetSystem: 1, targetComponent: 1),
                                            .setMessageInterval(messageID: MAVLinkDialect.attitude, intervalMicroseconds: 50_000, targetSystem: 1, targetComponent: 1),
                                            .paramRequestRead(name: "PILOT_SPD_UP", targetSystem: 1, targetComponent: 1)]
        for question in questions {
            let bytes = try OutboundGate.approve(question, sequence: 0).data
            #expect(bytes[5] == 254)
            #expect(Self.rejection { _ = try OutboundGate.classify(flightFrame: bytes) } != nil, "\(question) passed the flight check")
        }
    }

    @Test func theLogMarksFlightFramesAndTheAuditCountsThem() throws {
        let log = OutboundLog(directory: nil)
        log.record(try OutboundGate.approve(.heartbeat, sequence: 0), destination: "192.168.2.1:14550/udp")
        log.record(try OutboundGate.approveBridgeInfoRequest(host: "192.168.2.1"), destination: "192.168.2.1:80")
        var audit = OutboundLog.audit(log.entries)
        #expect(audit.isClean && audit.isReadOnly)

        let permit = Self.clear()
        var sequence: UInt8 = 0
        for message in Self.everything {
            log.record(try OutboundGate.approve(flight: message, sequence: sequence, permit: permit), destination: "192.168.2.1:14550/udp")
            sequence &+= 1
        }
        #expect(log.entries.suffix(11).allSatisfy { $0.kind == .flight })
        audit = OutboundLog.audit(log.entries)
        #expect(audit.isClean)
        #expect(audit.isReadOnly == false)
        #expect(audit.flight.total == 11)
        #expect(audit.flight.arms == 1 && audit.flight.disarms == 1 && audit.flight.forcedDisarms == 1 && audit.flight.overrides == 1 && audit.flight.releases == 1)
        #expect(audit.flight.modes == [0, 2, 9] && audit.flight.modeChanges == 3)
        #expect(audit.heartbeats == 1 && audit.flight.heartbeats == 1)
        #expect(audit.summary.contains("UNDER THE FLY PERMISSION: 1 override(s), 1 arm, 1 disarm, 1 forced disarm (STOP)"))

        // A flight frame written down as an ordinary one, or the other way round, is a violation.
        let arm = try OutboundGate.approve(flight: .arm(targetSystem: 1, targetComponent: 1), sequence: 0, permit: permit).data
        let wrong = [OutboundLog.Entry(date: Date(), kind: .mavlink, destination: "x", data: arm)]
        #expect(OutboundLog.audit(wrong).violations.count == 1)
        let question = try OutboundGate.approve(.heartbeat, sequence: 0).data
        #expect(OutboundLog.audit([OutboundLog.Entry(date: Date(), kind: .flight, destination: "x", data: question)]).violations.count == 1)
    }
}
