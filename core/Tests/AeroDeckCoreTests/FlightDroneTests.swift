import Foundation
import Testing
@testable import AeroDeckCore

/// Plays a "drone" recording to `FlightDrone`: the pretend connection of `tools/make_flight_vectors.py`. Every byte
/// Swift writes must be the byte Python wrote, at the same moment, on the same connection.
final class DroneReplay: @unchecked Sendable {
    let events: [[Any]]
    let steps: [[Any]]
    let link: String
    let clock = ReplayClock()
    var index = 0
    var links = 0
    var failure: String?
    var written: [Data] = []

    init(_ name: String, change: (inout [[Any]]) -> Void = { _ in }) {
        let recording = FlightVectors.load("drone", name)
        var events = recording["events"] as! [[Any]]
        change(&events)
        self.events = events
        steps = recording["steps"] as! [[Any]]
        link = recording["link"] as! String
        clock.now = 1000.0
    }

    func fail(_ text: String) {
        if failure == nil { failure = "event \(index): \(text)" }
    }

    func next(_ kind: String, _ got: String) -> [Any]? {
        guard failure == nil else { return nil }
        guard index < events.count else { fail("the recording is over, Swift went on with \(got)"); return nil }
        let event = events[index]
        guard event[0] as? String == kind else { fail("Python: \(event.prefix(5)), Swift: \(got)"); return nil }
        let t = (event[1] as! NSNumber).doubleValue
        guard abs(t - clock.now) < 1e-6 else { fail("\(got): Python at \(t) s, Swift at \(clock.now) s"); return nil }
        index += 1
        return event
    }

    final class Transport: FlightTransport, @unchecked Sendable {
        let replay: DroneReplay
        let number: Int
        init(_ replay: DroneReplay, udp: Bool) {
            self.replay = replay
            number = replay.links
            replay.links += 1
            if let event = replay.next("link", "a new \(udp ? "UDP" : "TCP") connection"), (event[2] as! NSNumber).boolValue != udp {
                replay.index -= 1; replay.fail("Python opened \((event[2] as! NSNumber).boolValue ? "UDP" : "TCP"), Swift \(udp ? "UDP" : "TCP")")
            }
        }

        func send(_ approved: ApprovedBytes) throws {
            let hex = approved.data.map { String(format: "%02x", $0) }.joined()
            guard let event = replay.next("write", "write \(hex)") else { return }
            guard (event[2] as! NSNumber).intValue == number, event[3] as! String == hex else {
                replay.index -= 1
                replay.fail("write differs\n  Python: link \(event[2]) \(event[3])\n  Swift:  link \(number) \(hex)")
                return
            }
            replay.written.append(approved.data)
            if (event[4] as! NSNumber).boolValue { throw FlightLinkError.broken }
        }

        func drain() -> [UInt8] {
            guard let event = replay.next("read", "a read on link \(number)") else { return [] }
            guard (event[2] as! NSNumber).intValue == number else { replay.index -= 1; replay.fail("Python read link \(event[2]), Swift link \(number)"); return [] }
            return [UInt8](Data(hex: event[3] as! String)!)
        }

        func close() {
            guard let event = replay.next("close", "closing link \(number)") else { return }
            if (event[2] as! NSNumber).intValue != number { replay.index -= 1; replay.fail("Python closed link \(event[2]), Swift link \(number)") }
        }

        var localEndpoint: String? { nil }
    }

    /// Runs the recording's steps on a `FlightDrone`. Returns what the flight frames were.
    @FlightActor func run() async -> OutboundGate.Audit {
        let permit = FlightPermit()
        permit.note(BridgeOccupancy(udpClients: [], tcpClients: 0, at: Date()))
        try! permit.turnOn()
        let clock = self.clock
        let drone = FlightDrone(link: FlightDrone.LinkChoice(rawValue: link)!, permit: permit, makeTransport: { [self] udp in Transport(self, udp: udp) },
                                now: { clock.now }, sleep: { clock.advance($0) })
        for step in steps {
            guard failure == nil else { break }
            // The bridge's word that this app is alone is judged on the real clock (fresh for 6 s), the replay on its
            // own clock. All replays share the flight actor, so one can wait its turn for longer than 6 s and its arm
            // would then be refused, rightly: renew the word before every step, as the app asks the bridge every 5 s.
            // The 6 s rule itself is tested in FlightGateTests.
            permit.note(BridgeOccupancy(udpClients: [], tcpClients: 0, at: Date()))
            let op = step[0] as! String
            func int(_ i: Int) -> Int { (step[i] as! NSNumber).intValue }
            var answer: Any? = nil
            switch op {
            case "spin":
                let t = clock.now
                while clock.now - t < (step[1] as! NSNumber).doubleValue { drone.poll(); clock.advance(0.05) }
            case "connect": answer = await drone.connect()
            case "fc": drone.assumeController(system: 1, component: 1)
            case "cmd":
                if int(1) == 176 { drone.setMode(UInt32(int(3))) } else if int(2) == 1 { drone.arm() } else { drone.disarm() }
            case "override":
                do { try drone.override(roll: int(1), pitch: int(2), throttle: int(3), yaw: int(4)) } catch { answer = "raise" }
            case "param": answer = await drone.param(step[1] as! String)
            case "revive": answer = drone.revive(force: false)
            case "sleep": clock.advance((step[1] as! NSNumber).doubleValue)
            case "poll": drone.poll()
            case "stop": await drone.stop()
            case "release": await drone.release()
            default: fail("unknown step \(op)")
            }
            guard let event = next("did", "the end of step \(op)") else { break }
            let expected = event[3], state = event[4] as! [String: Any]
            func same(_ key: String, _ value: Double?) {
                let want = (state[key] as? NSNumber)?.doubleValue
                if want != value { fail("after \(op): \(key) is \(String(describing: value)), Python has \(String(describing: want))") }
            }
            if let want = expected as? NSNumber {
                let got: Double? = (answer as? Bool).map { $0 ? 1 : 0 } ?? (answer as? Double)
                if got != want.doubleValue { fail("\(op) answered \(String(describing: answer)), Python \(want)") }
            } else if let want = expected as? String {
                if answer as? String != want { fail("\(op): Python \(want), Swift \(String(describing: answer))") }
            } else if op == "param", answer as? Double != nil {
                fail("param answered \(String(describing: answer)), Python nothing")
            }
            same("armed", drone.armed ? 1 : 0); same("mode", drone.mode.map(Double.init)); same("roll", drone.roll); same("pitch", drone.pitch)
            same("volt", drone.volt); same("alt", drone.alt); same("climb", drone.climb); same("vib", drone.vib); same("clip", Double(drone.clip))
            same("out", drone.out.map(Double.init)); same("n_rec", Double(drone.reconnects)); same("udp", drone.udp ? 1 : 0)
            same("acks", Double(drone.acks.count)); same("health", drone.health.map(Double.init))
            if state["texts"] as! [String] != drone.texts { fail("after \(op): texts \(drone.texts), Python \(state["texts"]!)") }
            if (state["rc"] as? [NSNumber])?.map(\.intValue) != drone.rc?.map(Int.init) { fail("after \(op): rc \(String(describing: drone.rc))") }
            if state["link"] as! String != drone.linkName { fail("after \(op): link \(drone.linkName), Python \(state["link"]!)") }
        }
        if failure == nil, index < events.count { fail("Swift is done, Python went on with \(events[index].prefix(4))") }
        var audit = OutboundGate.Audit()
        for frame in written { OutboundGate.audit(flightStream: frame, into: &audit) }
        return audit
    }
}

@Suite struct FlightDroneAgainstPython {
    /// Every recording of `Drone`: same bytes, same moments, same state after every step.
    @Test(arguments: FlightVectors.names("drone"))
    @FlightActor func sameBytesAsFlyKeys(_ name: String) async {
        let replay = DroneReplay(name)
        let audit = await replay.run()
        #expect(replay.failure == nil, "\(name): \(replay.failure ?? "")")
        #expect(audit.violations.isEmpty, "\(name): \(audit.violations)")
    }

    /// The replay itself: one changed bit in one recorded write must be noticed.
    @Test @FlightActor func aDifferentByteIsNoticed() async {
        let name = FlightVectors.names("drone").first!
        var changedAt = -1
        let replay = DroneReplay(name) { events in
            guard let index = events.lastIndex(where: { $0[0] as? String == "write" }) else { return }
            var hex = Array(events[index][3] as! String)
            hex[hex.count - 1] = hex[hex.count - 1] == "0" ? "1" : "0"
            events[index][3] = String(hex)
            changedAt = index
        }
        _ = await replay.run()
        #expect(changedAt >= 0)
        #expect(replay.failure?.contains("event \(changedAt): write differs") == true, "\(replay.failure ?? "not noticed")")
    }

    @FlightActor private func audit(_ name: String) async -> (OutboundGate.FlightAudit, DroneReplay) {
        let replay = DroneReplay(name)
        let audit = await replay.run()
        #expect(replay.failure == nil, "\(name): \(replay.failure ?? "")")
        return (audit.flight, replay)
    }

    @Test @FlightActor func connectAsksForTheSixRatesOnce() async {
        let (flight, replay) = await audit("connect_udp")
        #expect(flight.intervalRequests == 6)
        #expect(flight.arms == 0 && flight.overrides == 0 && flight.modeChanges == 0)
        #expect(replay.links == 1)
        let (lost, _) = await audit("connect_udp_answers_lost")
        #expect(lost.intervalRequests == 18)                     // three tries each when no answer comes back
        let (tcp, fallback) = await audit("connect_falls_back_to_tcp")
        #expect(fallback.links == 2)                             // UDP for 3 s, then TCP
        #expect(tcp.intervalRequests == 6)
    }

    /// Decision D51: an arm command that is still waiting for its answer is never sent again after a stop.
    @Test @FlightActor func aStopIsNeverFollowedByAnOldArm() async {
        for name in ["arm_then_stop_answers_arrive", "arm_then_stop_answers_lost", "arm_then_stop_over_tcp"] {
            let replay = DroneReplay(name)
            _ = await replay.run()
            #expect(replay.failure == nil, "\(name): \(replay.failure ?? "")")
            let kinds = replay.written.compactMap { try? OutboundGate.classify(flightFrame: $0) }
            let firstStop = kinds.firstIndex(of: .forcedDisarm)!
            #expect(kinds[..<firstStop].contains(.arm))
            #expect(!kinds[firstStop...].contains(.arm), "\(name): an arm command after the stop")
            #expect(kinds.filter { $0 == .forcedDisarm }.count >= 6)      // repeated every 50 ms for at least 0.3 s
        }
    }

    @Test @FlightActor func aLandRequestIsRepeatedUntilAnsweredAndNeverUndone() async {
        let (arrive, _) = await audit("arm_then_land_answers_arrive")
        #expect(arrive.modes == [2, 9])
        #expect(arrive.modeChanges == 2 && arrive.arms == 1)
        let (lost, _) = await audit("arm_then_land_answers_lost")
        #expect(lost.modes == [2, 9])                            // mode 2 is never sent again after LAND was asked
        #expect(lost.modeChanges == 4)                           // 2 once, then LAND three times (D50)
        #expect(lost.arms == 3)
    }

    @Test @FlightActor func aSilentConnectionIsReplacedEveryThreeSeconds() async {
        let (_, replay) = await audit("silent_link_new_connection_every_3s")
        #expect(replay.links == 4)                               // silent from 2 s on: new ones at about 4, 7 and 10 s
    }

    @Test @FlightActor func stopGoesOnThroughABrokenConnection() async {
        let (flight, replay) = await audit("stop_on_a_broken_connection")
        #expect(replay.links == 3)                               // a new connection once a second while writes fail
        #expect(flight.forcedDisarms >= 6)
    }

    /// Backlog K20: `fly_keys.py` raises on a SYS_STATUS longer than 31 bytes (the controller sends 43 when an
    /// extension field is not zero). The port reads the fields it needs and goes on.
    @Test @FlightActor func aSysStatusWithExtensionFieldsIsRead() {
        let transport = CountingTransport()
        let clock = ReplayClock(); clock.now = 100
        let drone = FlightDrone(link: .udp, permit: FlightPermit(), makeTransport: { _ in transport }, now: { clock.now }, sleep: { clock.advance($0) })
        var payload = [UInt8](repeating: 0, count: 43)
        payload[8] = 0x2F; payload[9] = 0xFC; payload[10] = 0x20; payload[11] = 0x13       // health
        payload[14] = UInt8(11_860 & 0xFF); payload[15] = UInt8(11_860 >> 8)               // 11.86 V
        payload[42] = 1                                                                    // an extension field that is not zero
        transport.incoming = MAVLinkEncoder.encode(messageID: 1, payload: payload, sequence: 0, systemID: 1, componentID: 1)!
        var short = [UInt8](repeating: 0, count: 31)
        short[14] = UInt8(11_500 & 0xFF); short[15] = UInt8(11_500 >> 8)
        drone.poll()
        #expect(drone.volt == 11.86)
        #expect(drone.health == 0x1320_FC2F)
        transport.incoming = MAVLinkEncoder.encode(messageID: 1, payload: short, sequence: 1, systemID: 1, componentID: 1, trimTrailingZeros: true)!
        drone.poll()
        #expect(drone.volt == 11.5)
    }

    @Test @FlightActor func nothingLeavesWithoutThePermit() async {
        let permit = FlightPermit()
        let transport = CountingTransport()
        let clock = ReplayClock(); clock.now = 100
        let drone = FlightDrone(link: .udp, permit: permit, makeTransport: { _ in transport }, now: { clock.now }, sleep: { clock.advance($0) })
        drone.assumeController(system: 1, component: 1)
        drone.poll(); drone.setMode(2); drone.arm(); drone.disarm()
        try? drone.override(roll: 1500, pitch: 1500, throttle: 1200, yaw: 1500)
        await drone.stop(); await drone.release()
        #expect(transport.sent.isEmpty)
        #expect(drone.refusedByGate > 20)
        #expect(drone.lastRefusal == .flightNotPermitted)
        #expect(drone.armRefusal() == "the fly permission is off")
    }

    @Test @FlightActor func anArmCommandIsHeldBackWhileAnotherProgramIsOnTheBridge() async {
        let permit = FlightPermit()
        permit.note(BridgeOccupancy(udpClients: [], tcpClients: 0, at: Date()))
        try! permit.turnOn()
        let transport = CountingTransport()
        let clock = ReplayClock(); clock.now = 100
        let drone = FlightDrone(link: .udp, permit: permit, makeTransport: { _ in transport }, now: { clock.now }, sleep: { clock.advance($0) })
        drone.assumeController(system: 1, component: 1)
        permit.note(BridgeOccupancy(udpClients: ["192.168.2.2:14560"], tcpClients: 0, at: Date()))
        #expect(drone.armRefusal()?.contains("192.168.2.2:14560 (the port of ground/fly_keys.py)") == true)
        drone.arm()
        clock.advance(0.6); drone.poll(); clock.advance(0.6); drone.poll()        // the repeats are held back too
        #expect(!transport.kinds.contains(.arm))
        #expect(drone.lastRefusal == .armRefused(.anotherProgramOnTheBridge("UDP 192.168.2.2:14560 (the port of ground/fly_keys.py)")))
        // The stop still goes out: a second program on the bridge never blocks it.
        await drone.stop()
        #expect(transport.kinds.contains(.forcedDisarm))
        // The other program is gone: arming works again.
        permit.note(BridgeOccupancy(udpClients: [], tcpClients: 0, at: Date()))
        #expect(drone.armRefusal() == nil)
        drone.arm()
        #expect(transport.kinds.contains(.arm))
    }
}

final class CountingTransport: FlightTransport, @unchecked Sendable {
    var sent: [Data] = []
    var kinds: [OutboundGate.FlightKind] { sent.compactMap { try? OutboundGate.classify(flightFrame: $0) } }
    func send(_ approved: ApprovedBytes) throws { sent.append(approved.data) }
    var incoming: [UInt8] = []
    func drain() -> [UInt8] { defer { incoming = [] }; return incoming }
    func close() {}
    var localEndpoint: String? { nil }
}
