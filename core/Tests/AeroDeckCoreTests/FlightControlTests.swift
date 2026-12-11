import Foundation
import Testing
@testable import AeroDeckCore
import AeroDeckFake

/// What a key of the Mac means while the app holds the controls.
/// The Fly screen's choice of mode and its defaults (decision D61, after the first app flight hit the ceiling with
/// Stabilize and j = 50 %).
@Suite struct FlightScreenDefaults {
    @Test func theScreenStartsWithADryRunAndAGentleJump() {
        let a = FlightSettings.forScreen()
        #expect(a.mode == .dryRun && a.dry && !a.hold)
        #expect(a.jump == 30 && a.jump < FlightSettings.measuredHover + 8)
        #expect(a.throttleLimit == 15)
        #expect(a.refusal == nil)
        // The program's own defaults are untouched: the recordings of fly_keys.py are replayed with them.
        #expect(FlightSettings().jump == 50 && !FlightSettings().hold && !FlightSettings().dry)
    }

    @Test func oneChoiceOfThreeNeverGivesARefusedCombination() {
        var a = FlightSettings.forScreen()
        for mode in FlightSettings.Mode.allCases + FlightSettings.Mode.allCases.reversed() {
            a.mode = mode
            #expect(a.mode == mode)
            #expect(a.clamped().refusal == nil, "\(mode)")
            #expect(!(a.dry && a.hold))
        }
        a.mode = .heightHold
        #expect(a.hold && !a.dry && a.throttleLimit == 60)
        a.payload = true
        a.mode = .stabilize
        #expect(!a.payload && !a.hold && !a.dry)
    }

    @Test func aJumpFarAboveTheHoverThrottleIsCalledOut() {
        var a = FlightSettings.forScreen()
        a.mode = .stabilize
        #expect(!a.jumpClimbsFast)                      // 30 %
        a.jump = 50
        #expect(a.jumpClimbsFast)                       // the setting of the crash
        a.maxThrottle = 30
        #expect(!a.jumpClimbsFast)                      // the throttle limit holds it down
        a.maxThrottle = 60; a.mode = .heightHold
        #expect(!a.jumpClimbsFast)                      // j is a height there
        // The key list says what j does in each mode.
        a.mode = .stabilize; a.jump = 30
        #expect(FlightKeys.rows(a).contains { $0.key == "j" && $0.english == "jump: throttle to 30 %" })
        a.mode = .heightHold
        #expect(FlightKeys.rows(a).contains { $0.key == "j" && $0.english == "take off to about 0.6 m" }, "the screen flies direct (B29)")
        a.direct = false
        #expect(FlightKeys.rows(a).contains { $0.key == "j" && $0.english == "take off to 0.6 m" }, "fly_keys.py's text")
    }
}

@Suite struct FlightKeyMapping {
    @Test func lettersGoToTheLoopAsTyped() {
        #expect(FlightKeyMap.action(keyCode: 0, characters: "a", command: false, control: false) == .key("a"))
        #expect(FlightKeyMap.action(keyCode: 0, characters: "A", command: false, control: false) == .key("A"))
        #expect(FlightKeyMap.action(keyCode: 0, characters: "ش", command: false, control: false) == .key("ش"))
        // The b key of the Arabic layout types lam and alef in one press.
        #expect(FlightKeyMap.action(keyCode: 11, characters: "لا", command: false, control: false) == .key("لا"))
        #expect(FlightKeyMap.action(keyCode: 11, characters: "\u{FEFB}", command: false, control: false) == .key("\u{FEFB}"))
    }

    @Test func arrowsBecomeWhatATerminalSends() {
        #expect(FlightKeyMap.action(keyCode: 126, characters: "\u{F700}", command: false, control: false) == .key(FlightKeys.arrowUp))
        #expect(FlightKeyMap.action(keyCode: 125, characters: "\u{F701}", command: false, control: false) == .key(FlightKeys.arrowDown))
        #expect(FlightKeyMap.action(keyCode: 123, characters: "\u{F702}", command: false, control: false) == .key(FlightKeys.arrowLeft))
        #expect(FlightKeyMap.action(keyCode: 124, characters: "\u{F703}", command: false, control: false) == .key(FlightKeys.arrowRight))
    }

    @Test func controlCStopsAndCommandKeysStayWithTheSystem() {
        #expect(FlightKeyMap.action(keyCode: 8, characters: "\u{03}", command: false, control: true) == .interrupt)
        #expect(FlightKeyMap.action(keyCode: 0, characters: "\u{01}", command: false, control: true) == .ignore)
        #expect(FlightKeyMap.action(keyCode: 12, characters: "q", command: true, control: false) == .pass)
        #expect(FlightKeyMap.action(keyCode: 126, characters: "\u{F700}", command: true, control: false) == .pass)
    }

    /// Space, Return, Tab, Escape, Delete and the function keys press no button and move no focus while flying.
    @Test func keysThatWouldPressAButtonAreSwallowed() {
        for (code, text) in [(49, " "), (36, "\r"), (48, "\t"), (53, "\u{1B}"), (51, "\u{7F}"), (122, "\u{F704}"), (116, "\u{F72C}")] as [(UInt16, String)] {
            #expect(FlightKeyMap.action(keyCode: code, characters: text, command: false, control: false) == .ignore, "key code \(code)")
        }
        #expect(FlightKeyMap.action(keyCode: 0, characters: nil, command: false, control: false) == .ignore)
        #expect(FlightKeyMap.action(keyCode: 0, characters: "", command: false, control: false) == .ignore)
    }

    /// Every key of the loop's tables arrives unchanged, and the loop knows it.
    @Test func everyFlightKeyPassesThrough() {
        for table in [FlightKeys.arm, FlightKeys.up, FlightKeys.down, FlightKeys.land, FlightKeys.quit, FlightKeys.jump, FlightKeys.yawLeft, FlightKeys.yawRight,
                      FlightKeys.help, FlightKeys.stop] {
            for scalar in table.unicodeScalars {
                #expect(FlightKeyMap.action(keyCode: 0, characters: String(scalar), command: false, control: false) == .key(String(scalar)))
            }
        }
    }
}

/// Taking the controls and giving them back, over real sockets against the fake aircraft on this computer.
@Suite(.serialized) @MainActor struct FlightControlOverSockets {
    final class Calls: @unchecked Sendable { var paused = 0; var resumed = 0; var logs: [URL] = [] }

    struct Rig {
        var fake: FakeAircraft
        var ports: FakeAircraft.Ports
        var flight: FlightControl
        var log: OutboundLog
        var calls: Calls
        var target: FlightControl.Target
    }

    func rig(_ change: (inout FakeAircraft.Options) -> Void = { _ in }, mayClear: (@MainActor () -> String?)? = nil) async throws -> Rig {
        var options = FakeAircraft.Options()
        options.scenario = .bench
        change(&options)
        let fake = FakeAircraft(options: options)
        let ports = try await fake.start()
        let log = OutboundLog(directory: nil)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("q450-fly-\(UUID().uuidString)", isDirectory: true)
        let flight = FlightControl(log: log, logDirectory: directory)
        let calls = Calls()
        flight.connect(pause: { calls.paused += 1 }, resume: { calls.resumed += 1 }, finished: { calls.logs.append($0) }, mayClearBridge: mayClear)
        // Any free port to send from: the fixed one (14561) is the app's.
        let target = FlightControl.Target(host: "127.0.0.1", httpPort: ports.http, udpPort: ports.udp, tcpPort: ports.mavlink, link: .auto, localUDPPort: nil)
        return Rig(fake: fake, ports: ports, flight: flight, log: log, calls: calls, target: target)
    }

    func wait(_ seconds: Double, until condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    /// Frames the fake received from the flight station (255), by kind.
    func flightFrames(_ fake: FakeAircraft) -> (all: Int, overrides: Int, commands: [Int]) {
        let frames = fake.receivedFrames.filter { $0.systemID == OutboundGate.flightSystemID }
        let commands = frames.filter { $0.messageID == MAVLinkDialect.commandLong }.map { frame -> Int in
            let p = frame.payload + [UInt8](repeating: 0, count: 33)
            return Int(p[28]) | Int(p[29]) << 8
        }
        return (frames.count, frames.filter { $0.messageID == MAVLinkDialect.rcChannelsOverride }.count, commands)
    }

    func udpHello(to port: UInt16) -> Int32 {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let hello: [UInt8] = [0x55]
        _ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(fd, hello, 1, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        return fd
    }

    @Test func aloneOnTheBridgeTheControlsAreTakenAndGivenBack() async throws {
        let r = try await rig()
        defer { r.fake.stop() }
        #expect(r.flight.isOff && !r.flight.permit.isOn)
        r.flight.settings.dry = true
        r.flight.take(r.target)
        #expect(await wait(20) { r.flight.isFlying }, "\(r.flight.phase) \(r.flight.lastResult ?? "")")
        #expect(r.flight.permit.isOn)
        #expect(r.calls.paused == 1 && r.calls.resumed == 0)
        #expect(r.flight.linkName == "UDP 14550")
        #expect(await wait(3) { !r.flight.statusLine.isEmpty && r.flight.snapshot.volt != nil })
        #expect(!r.flight.keyLines.isEmpty)
        // So far: questions, neutral sticks and the flight mode (fly() asks for it at its start). No arm.
        var sent = flightFrames(r.fake)
        #expect(sent.all > 0 && sent.overrides > 0)
        #expect(!sent.commands.contains(400))
        // The a key: the loop asks for the mode and arms (the bench fake does not know the command and says so).
        r.flight.key("a")
        #expect(await wait(5) { flightFrames(r.fake).commands.contains(400) })
        #expect(await wait(8) { !r.flight.snapshot.note.contains("arming...") })
        // STOP is always possible.
        r.flight.stopNow()
        try? await Task.sleep(for: .milliseconds(400))
        // q: only while disarmed, which it is.
        r.flight.leave()
        #expect(await wait(10) { r.flight.isOff })
        #expect(!r.flight.permit.isOn)
        #expect(r.calls.resumed == 1)
        #expect(r.flight.lastResult == "controls given back")
        #expect(await wait(5) { r.fake.udpClientCount == 0 }, "the app's entry is off the bridge's list again")
        sent = flightFrames(r.fake)
        let audit = OutboundLog.audit(r.log.entries)
        #expect(audit.isClean, "\(audit.violations)")
        #expect(audit.flight.total == sent.all, "every frame the fake received is in the log, as a flight frame")
        #expect(audit.heartbeats == 0, "nothing was sent as the read-only station")
        // The keys do nothing once the controls are back.
        let before = flightFrames(r.fake).all
        r.flight.key("a"); r.flight.stopNow(); r.flight.windowLostFocus()
        try? await Task.sleep(for: .milliseconds(500))
        #expect(flightFrames(r.fake).all == before)
    }

    /// K23 (decision D63): the entry of a program that has ended on this device is cleared, and the controls are taken.
    @Test func theOldEntryOfAnEndedProgramIsClearedAndTheControlsAreTaken() async throws {
        let r = try await rig(mayClear: { nil })
        defer { r.fake.stop() }
        let ended = udpHello(to: r.ports.udp)
        #expect(await wait(2) { r.fake.udpClientCount == 1 })
        close(ended)                                       // the program ends without clearing the list
        r.flight.settings.dry = true
        r.flight.take(r.target)
        #expect(await wait(25) { r.flight.isFlying }, "\(r.flight.phase) \(r.flight.lastResult ?? "")")
        #expect(r.flight.lines.contains { $0.text.contains("bridge list cleared: 1 old address of ended programs removed") }, "\(r.flight.lines.map(\.text))")
        #expect(OutboundLog.audit(r.log.entries).udpClears >= 1)
        r.flight.leave()
        #expect(await wait(10) { r.flight.isOff })
    }

    /// An entry of another device is tested by clearing the list: nothing comes back, so the controls are taken.
    @Test func anEntryOfAnotherDeviceThatDoesNotComeBackIsCleared() async throws {
        let r = try await rig(mayClear: { nil })
        defer { r.fake.stop() }
        _ = await BridgeClient.addUDPClient(ip: "192.0.2.10", port: 5000, host: "127.0.0.1", port: r.ports.http, log: r.log)
        #expect(await wait(2) { r.fake.udpClientList == ["192.0.2.10:5000"] })
        r.flight.settings.dry = true
        r.flight.take(r.target)
        #expect(await wait(25) { r.flight.isFlying }, "\(r.flight.phase) \(r.flight.lastResult ?? "")")
        #expect(!r.fake.udpClientList.contains("192.0.2.10:5000"))
        r.flight.leave()
        #expect(await wait(10) { r.flight.isOff })
    }

    /// The list is never cleared while the app's own reading says the aircraft may be armed or is not heard.
    @Test func theListIsNotClearedWhenTheAppSaysNo() async throws {
        let r = try await rig(mayClear: { "the controller's heartbeat is not fresh" })
        defer { r.fake.stop() }
        _ = await BridgeClient.addUDPClient(ip: "192.0.2.10", port: 5000, host: "127.0.0.1", port: r.ports.http, log: r.log)
        #expect(await wait(2) { r.fake.udpClientCount == 1 })
        r.flight.take(r.target)
        #expect(await wait(20) { r.flight.isOff && r.flight.lastResult != nil })
        #expect(r.flight.lastResult?.contains("the controller's heartbeat is not fresh") == true, "\(r.flight.lastResult ?? "")")
        #expect(r.fake.udpClientList == ["192.0.2.10:5000"], "left alone")
        #expect(OutboundLog.audit(r.log.entries).udpClears == 0)
        #expect(flightFrames(r.fake).all == 0)
    }

    @Test func withAnotherProgramOnTheBridgeTheControlsAreNotTaken() async throws {
        let r = try await rig()
        defer { r.fake.stop() }
        let stranger = udpHello(to: r.ports.udp)
        defer { close(stranger) }
        #expect(await wait(2) { r.fake.udpClientCount == 1 })
        r.flight.take(r.target)
        #expect(await wait(15) { r.flight.isOff && r.flight.lastResult != nil })
        // Stage A4 (D63): the program is on this device and still holds its port, so it is running: named, not cleared.
        #expect(r.flight.lastResult?.contains("controls NOT taken: another ground program is running on this device: UDP 127.0.0.1:") == true, "\(r.flight.lastResult ?? "")")
        #expect(r.flight.lastResult?.contains("Close it, then take the controls again") == true)
        #expect(!r.flight.permit.isOn)
        #expect(flightFrames(r.fake).all == 0, "not one frame as the flight station")
        #expect(r.calls.paused == 1 && r.calls.resumed == 1, "the read-only link goes on")
        #expect(r.fake.udpClientCount == 1, "the other program's entry is left alone")
        #expect(OutboundLog.audit(r.log.entries).isReadOnly)
    }

    @Test func aSecondGroundStationOverTCPCountsToo() async throws {
        let r = try await rig()
        defer { r.fake.stop() }
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = r.ports.mavlink.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let connected = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        #expect(connected == 0)
        #expect(await wait(2) { r.fake.clientCount == 1 })
        r.flight.take(r.target)
        #expect(await wait(15) { r.flight.isOff && r.flight.lastResult != nil })
        #expect(r.flight.lastResult?.contains("1 TCP connection") == true, "\(r.flight.lastResult ?? "")")
        #expect(flightFrames(r.fake).all == 0)
        #expect(!r.flight.permit.isOn)
    }

    @Test func anArmedControllerIsLeftAlone() async throws {
        let r = try await rig { $0.scenario = .hover; $0.armed = true }
        defer { r.fake.stop() }
        r.flight.take(r.target)
        #expect(await wait(20) { r.flight.isOff && r.flight.lastResult != nil })
        #expect(r.flight.lastResult == "controls NOT taken: the controller is ARMED: not touching it", "\(r.flight.lastResult ?? "")")
        var sent = flightFrames(r.fake)
        #expect(sent.overrides == 0, "no stick command reached an armed controller")
        #expect(Set(sent.commands).isSubset(of: [511]), "only the telemetry rate requests of fly_keys.py's connect: \(sent.commands)")
        #expect(!r.flight.permit.isOn && r.calls.resumed == 1)
        #expect(r.calls.logs.isEmpty)
    }

    /// The flight link sends from one fixed port, so that a new connection attempt is the same entry in the bridge's
    /// list and not one more (ground/fly_keys.py does the same with 14560).
    @Test func theFlightLinkKeepsOneEntryOnTheBridgeThroughNewAttempts() async throws {
        let r = try await rig()
        defer { r.fake.stop() }
        // Not 14561: a running copy of the app may be using that one on this Mac.
        var target = r.target
        target.localUDPPort = 14563
        r.flight.settings.dry = true
        r.flight.take(target)
        #expect(await wait(20) { r.flight.isFlying }, "\(r.flight.lastResult ?? "")")
        #expect(r.fake.udpClientList == ["127.0.0.1:14563"], "\(r.fake.udpClientList)")
        // The link goes silent: the loop opens new connections (every 3 s).
        r.fake.setSilent(true)
        try? await Task.sleep(for: .seconds(7))
        r.fake.setSilent(false)
        #expect(await wait(6) { r.flight.snapshot.note.isEmpty || !r.flight.snapshot.note.contains("link") })
        #expect(r.fake.udpClientList == ["127.0.0.1:14563"], "\(r.fake.udpClientList)")
        #expect(r.flight.others.isEmpty)
        r.flight.leave()
        #expect(await wait(10) { r.flight.isOff })
        #expect(await wait(5) { r.fake.udpClientCount == 0 })
    }

    /// The same with the read-only link's own UDP flow before and after it, and new connections one right after the
    /// other: always the one fixed port. (Without care the system hands out a random port in exactly this case.)
    @Test func theFixedPortHoldsAfterAnotherFlowAndThroughQuickReconnects() async throws {
        let r = try await rig()
        defer { r.fake.stop() }
        func open(_ localPort: UInt16?) async -> (UDPChannel, Task<Void, Never>, String?) {
            let channel = UDPChannel(host: "127.0.0.1", port: r.ports.udp, log: r.log, localPort: localPort)
            let task = Task { for await _ in channel.events() {} }
            _ = await wait(3) { channel.localEndpoint() != nil }
            channel.send(try! OutboundGate.approve(.heartbeat, sequence: 0))
            try? await Task.sleep(for: .milliseconds(80))
            return (channel, task, channel.localEndpoint().map { "\($0.address):\($0.port)" })
        }
        let (plain, plainTask, plainEndpoint) = await open(nil)
        #expect(plainEndpoint != nil && plainEndpoint != "127.0.0.1:14562")
        plain.close(); plainTask.cancel()
        for round in 0..<4 {
            let (channel, task, endpoint) = await open(14562)
            #expect(endpoint == "127.0.0.1:14562", "round \(round): \(endpoint ?? "not ready")")
            channel.close(); task.cancel()          // and the next one at once
        }
        let (second, secondTask, _) = await open(nil)   // the read-only link comes back
        let (again, againTask, endpoint) = await open(14562)
        #expect(endpoint == "127.0.0.1:14562")
        #expect(r.fake.udpClientList.filter { $0.hasSuffix(":14562") }.count == 1)
        second.close(); secondTask.cancel(); again.close(); againTask.cancel()
    }

    @Test func settingsThatFlyKeysRefusesAreRefusedBeforeAnything() async throws {
        let r = try await rig()
        defer { r.fake.stop() }
        r.flight.settings.payload = true            // only with height hold
        r.flight.settings.hold = false
        r.flight.take(r.target)
        #expect(r.flight.isOff)
        #expect(r.flight.lastResult != nil)
        #expect(r.calls.paused == 0)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(flightFrames(r.fake).all == 0)
    }
}
