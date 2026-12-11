import Foundation
import Testing
@testable import AeroDeckCore

/// Stage A4.5 (brief item 6): the iPhone's touch sticks in the flight loop, and the landing when the app leaves the front.
/// A small simulated aircraft in height hold: the throttle stick is read as a climb rate (THR_DZ 100, PILOT_SPD_UP 2.5,
/// PILOT_SPD_DN 1.5), LAND comes down at 0.5 m/s and disarms on the ground.
@FlightActor
final class TouchBench: FlightVehicle, FlightInputSource, FlightOutput {
    let clock = ReplayClock()
    /// What the screen does at a moment of the loop's clock.
    var script: (Double, TouchBench) -> FlightInput = { _, _ in FlightInput() }
    var end = 10.0

    var armed = false
    var mode: UInt32?
    var roll = 0.0, pitch = 0.0
    var volt: Double? = 12.3
    var alt: Double? = 0
    var altTime = 0.0
    var climb = 0.0
    var vib: Double? = 5
    var clip = 0
    var out: Int? = 0
    var heartbeatTime = 0.0, receiveTime = 0.0
    var texts: [String] = []
    var reconnects = 0
    var linkName = "bench"
    var sticksRead: [Int]? { nil }

    var turns: [FlightSnapshot] = []
    var rows: [String] = []
    var modesAsked: [UInt32] = []
    private var lastPoll = 0.0
    private var throttle = 1000

    func param(_ name: String) async -> Double? {
        ["PILOT_SPD_UP": 2.5, "PILOT_SPD_DN": 1.5, "THR_DZ": 100][name]
    }
    func setMode(_ mode: UInt32) { modesAsked.append(mode); self.mode = mode }
    func arm() { armed = true }
    func disarm() { if (alt ?? 0) < 0.05 { armed = false } }
    func armRefusal() -> String? { nil }
    func poll() {
        let now = clock.now, dt = now - lastPoll
        lastPoll = now
        if armed {
            if mode == 9 { climb = -0.5 }
            else if throttle > 1600 { climb = Double(throttle - 1600) / 400 * 2.5 }
            else if throttle < 1400 { climb = Double(throttle - 1400) / 400 * 1.5 }
            else { climb = 0 }
            alt = max(0, (alt ?? 0) + climb * dt)
            if mode == 9, (alt ?? 0) <= 0 { armed = false }
        } else { climb = 0 }
        out = armed ? 42 : 0
        altTime = now; heartbeatTime = now; receiveTime = now
    }
    func revive(force: Bool) -> Bool { false }
    func override(roll: Int, pitch: Int, throttle: Int, yaw: Int) throws { self.throttle = throttle }
    func stop() async { armed = false }
    func release() async {}

    func next(timeout: Double) async -> FlightInput {
        clock.advance(0.05)
        if clock.now > end { return FlightInput(interrupt: true) }
        return script(clock.now, self)
    }

    func say(_ text: String) {}
    func showKeys(_ lines: [String]) {}
    func status(_ line: String) {}
    func log(header: String) {}
    func log(row: String) { rows.append(row) }
    func turn(_ snapshot: FlightSnapshot) { turns.append(snapshot) }

    /// Height hold, armed with a at 0.1 s, j (0.6 m) at 0.2 s; `script` after that.
    static func fly(until end: Double, _ script: @escaping (Double, TouchBench) -> FlightInput) async -> TouchBench {
        let bench = TouchBench()
        bench.end = end
        bench.script = { t, b in
            if abs(t - 0.1) < 0.026 { return FlightInput(keys: ["a"]) }
            if abs(t - 0.2) < 0.026 { return FlightInput(keys: ["j"]) }
            return script(t, b)
        }
        var settings = FlightSettings()
        settings.hold = true
        settings.ceiling = 1.2
        let clock = bench.clock
        _ = await FlightLoop(vehicle: bench, settings: settings, input: bench, output: bench, clock: { clock.now }).run()
        return bench
    }

    func turns(_ range: ClosedRange<Double>) -> [FlightSnapshot] { turns.filter { range.contains($0.time) } }
}

@Suite @FlightActor struct TouchSticksInTheLoop {
    @Test func freshSticksTiltInProportionOnceAirborne() async {
        let b = await TouchBench.fly(until: 6) { t, _ in
            (3...4).contains(t) ? FlightInput(sticks: TouchSticks(roll: 0.5, pitch: 1, yaw: -1, at: t)) : FlightInput()
        }
        let during = b.turns(3.1...3.9)
        #expect(!during.isEmpty && during.allSatisfy { $0.stickRoll == 1568 }, "half right stick = 3 deg = 1500 + 20 + 3 / 30 * 480")
        #expect(during.allSatisfy { $0.stickPitch == 1384 }, "stick up = nose down, the full 6 deg of the arrow key")
        #expect(during.allSatisfy { $0.stickYaw < 1500 }, "full left = turn left at 30 deg/s")
        #expect(b.turns(4.4...5.5).allSatisfy { $0.stickRoll == 1500 && $0.stickPitch == 1500 && $0.stickYaw == 1500 }, "centred once the readings stop")
        #expect(b.rows.contains { $0.contains(",0.50,-1,") }, "the log keeps the analog value: \(b.rows.dropFirst(65).first ?? "")")
    }

    @Test func aStaleReadingCountsAsCentred() async {
        // One reading at 3.0 s and nothing after: a frozen screen.
        let b = await TouchBench.fly(until: 5) { t, _ in
            abs(t - 3) < 0.026 ? FlightInput(sticks: TouchSticks(roll: 1, at: t)) : FlightInput()
        }
        let tilted = b.turns(2.9...4).filter { $0.stickRoll != 1500 }
        #expect(!tilted.isEmpty && tilted.allSatisfy { $0.time < 3.3 }, "tilted only while the reading is younger than 0.3 s: \(tilted.map(\.time))")
    }

    @Test func nothingOnTheGround() async {
        // Sticks pushed from the start: before arming, while arming, before the take-off key.
        let bench = TouchBench()
        bench.end = 1.5
        bench.script = { t, _ in
            FlightInput(keys: abs(t - 0.1) < 0.026 ? ["a"] : [], sticks: TouchSticks(roll: 1, pitch: 1, yaw: 1, vertical: 1, at: t))
        }
        var settings = FlightSettings()
        settings.hold = true
        let clock = bench.clock
        _ = await FlightLoop(vehicle: bench, settings: settings, input: bench, output: bench, clock: { clock.now }).run()
        #expect(bench.turns.allSatisfy { $0.stickRoll == 1500 && $0.stickPitch == 1500 && $0.stickYaw == 1500 && $0.stickThrottle == 1000 },
                "a yaw stick on the ground is the arm / disarm gesture; no take-off from the vertical stick")
        #expect(bench.turns.allSatisfy { $0.target == 0 })
    }

    @Test func theVerticalStickMovesTheTargetBetweenThirtyCentimetresAndTheCeiling() async {
        let b = await TouchBench.fly(until: 12) { t, _ in
            if (3...3.99).contains(t) { return FlightInput(sticks: TouchSticks(vertical: 1, at: t)) }
            if (4...4.1).contains(t) { return FlightInput(sticks: TouchSticks(at: t)) }        // the finger lifts
            if (5...8).contains(t) { return FlightInput(sticks: TouchSticks(vertical: 1, at: t)) }
            if (9...11.5).contains(t) { return FlightInput(sticks: TouchSticks(vertical: -1, at: t)) }
            return FlightInput()
        }
        let after1s = b.turns(4.2...4.3).first?.target ?? 0
        #expect(abs(after1s - 1.0) < 0.06, "0.6 m + 1 s at 0.4 m/s: \(after1s)")
        #expect(b.turns(7.9...8.2).allSatisfy { abs($0.target - 1.2) < 1e-9 }, "never over the ceiling")
        #expect(b.turns(11.4...11.9).allSatisfy { abs($0.target - 0.3) < 1e-9 && !$0.landing }, "down to 0.3 m; landing is the l key")
        #expect((b.turns(7.5...8.5).compactMap(\.height).max() ?? 0) < 1.3)
    }

    @Test func leavingTheFrontLands() async {
        let b = await TouchBench.fly(until: 9) { t, _ in
            abs(t - 3) < 0.026 ? FlightInput(focusLost: true, focusLostReason: "screen locked") : FlightInput()
        }
        #expect(b.rows.contains { $0.hasSuffix(",screen locked: landing") })
        #expect(b.modesAsked.last == 9 && !b.armed, "LAND, down, disarmed")
    }
}

@Suite struct TouchStickReadings {
    @Test func axesAreClampedAndNotFiniteIsCentred() {
        let s = TouchSticks(roll: 3, pitch: -2, yaw: .nan, vertical: .infinity, at: 1)
        #expect(s.roll == 1 && s.pitch == -1 && s.yaw == 0 && s.vertical == 0)
        #expect(s.isFresh(at: 1.29) && !s.isFresh(at: 1.31) && !s.isFresh(at: 0.9))
    }

    @Test func aReadingDoesNotHurryTheLoopButAKeyDoes() async {
        let queue = FlightKeyQueue()
        queue.sticks(TouchSticks(roll: 0.2, at: 0))
        queue.sticks(TouchSticks(roll: 0.4, at: 0.01))
        var start = Date()
        let first = await queue.next(timeout: 0.1)
        #expect(Date().timeIntervalSince(start) > 0.08, "waited for the turn")
        #expect(first.sticks?.roll == 0.4 && first.keys.isEmpty, "the newest reading")
        start = Date()
        Task { try? await Task.sleep(nanoseconds: 10_000_000); queue.press("w") }
        let second = await queue.next(timeout: 1)
        #expect(Date().timeIntervalSince(start) < 0.5 && second.keys == ["w"])
    }
}
