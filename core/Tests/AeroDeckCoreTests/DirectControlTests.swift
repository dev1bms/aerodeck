import Foundation
import Testing
@testable import AeroDeckCore

/// Direct control (decision B29 / D75): the pilot asks for movement, the controller holds. A small simulated aircraft
/// in ALT_HOLD with the proposed indoor settings (THR_DZ 100, PILOT_SPD_UP 1.0, PILOT_SPD_DN 0.5): the throttle stick is
/// a climb rate, a take-off needs the stick above the dead zone until it is airborne, the yaw stick is a turn rate
/// (PILOT_Y_RATE 202.5, RC4_DZ 20), LAND comes down at 0.5 m/s and disarms on the ground.
@FlightActor
final class DirectBench: FlightVehicle, FlightInputSource, FlightOutput {
    let clock = ReplayClock()
    var script: (Double, DirectBench) -> FlightInput = { _, _ in FlightInput() }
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
    // direct readings
    var yaw: Double? = 10
    var motors: [Int]? = [1400, 1400, 1400, 1400]
    var ekfFlags: UInt16? = 0x0001 | 0x0020
    var pressure: Double? = 1013.25
    var pressureTime = 0.0
    var sensorBits: SensorBits? = SensorBits(present: 0x0F, enabled: 0x0F, healthy: 0x0F)

    /// True height (the estimate `alt` may be made to differ), uncommanded turn rate, estimate error.
    var trueHeight = 0.0
    var yawDrift = 0.0
    var estimateError = 0.0
    /// Response lag as on the real aircraft (flight B32, D78): ALT_HOLD moves its own target height at the asked rate and
    /// the aircraft follows it with a first-order lag `lag` (s); the height reaches the app `reportDelay` s late.
    /// Both 0 = the aircraft is the target and the app sees it at once (every test before K39).
    var lag = 0.0
    var reportDelay = 0.0
    /// The uplink: a stick reaches the controller `commandDelay` s after the app sent it. Barometer noise: the height the
    /// app reads wobbles by up to `noise` m (a fixed pattern, so every run is the same). `drift`: the estimate slides by
    /// this many m/s once airborne (the barometer moved by propeller air, D78 / F2).
    var commandDelay = 0.0
    var noise = 0.0
    var drift = 0.0
    /// Motor output in percent instead of the model's (K42: high output with a low barometer reading in the air).
    var outOverride: Int?
    /// D86: held on the floor whatever is asked (true height and climb 0), or moving at this climb rate (a fall).
    var pinned = false
    var forcedClimb: Double?
    /// K43 (D87): VFR_HUD.alt. With `sendsEstimate` the controller's estimate (true height + `estimateOffset`, above an
    /// arbitrary zero of 0.4 m); without it 0.00, as indoors with DEV_OPTIONS 0.
    var sendsEstimate = false
    var estimateOffset = 0.0
    var hudAlt: Double? = 0
    var hudAltTime = 0.0
    private var sent: [(Double, Int)] = []
    private(set) var targetHeight = 0.0
    private(set) var maxTargetHeight = 0.0, maxTrueHeight = 0.0
    private var history: [(Double, Double)] = []
    var stops = 0
    var turns: [FlightSnapshot] = []
    var rows: [String] = []
    var said: [String] = []
    var modesAsked: [UInt32] = []
    var header = ""
    private var lastPoll = 0.0
    private(set) var throttle = 1000, yawStick = 1500, rollStick = 1500, pitchStick = 1500
    private var landed = true

    func param(_ name: String) async -> Double? {
        ["PILOT_SPD_UP": 1.0, "PILOT_SPD_DN": 0.5, "THR_DZ": 100, "PILOT_Y_RATE": 202.5, "RC4_DZ": 20][name]
    }
    func setMode(_ mode: UInt32) { modesAsked.append(mode); self.mode = mode }
    func arm() { armed = true; landed = true }
    func disarm() { if trueHeight < 0.05 { armed = false } }
    func armRefusal() -> String? { nil }
    func poll() {
        let now = clock.now, dt = now - lastPoll
        lastPoll = now
        if commandDelay > 0 {
            while sent.count > 1 && sent[1].0 <= now - commandDelay { sent.removeFirst() }
            if let first = sent.first, first.0 <= now - commandDelay { throttle = first.1 }
        }
        if armed && !landed { estimateError += drift * dt }
        if armed && (pinned || forcedClimb != nil) {
            if pinned { trueHeight = 0; climb = 0 } else { trueHeight = max(0, trueHeight + forcedClimb! * dt); climb = trueHeight > 0 ? forcedClimb! : 0 }
            if trueHeight <= 0 { landed = true }
        } else if armed {
            if mode == 9 { climb = landed ? 0 : -0.5 }
            else if throttle > 1600 { climb = Double(throttle - 1600) / 400 * 1.0; landed = false }
            else if throttle < 1400 { climb = landed ? 0 : Double(throttle - 1400) / 400 * 0.5 }
            else { climb = 0 }
            if lag > 0 {
                let before = trueHeight
                if landed && climb <= 0 { targetHeight = 0 } else { targetHeight = max(0, targetHeight + climb * dt) }
                // ALT_HOLD steers its estimate (true + estimateError) to its target: a sliding estimate moves the aircraft
                trueHeight += ((targetHeight - estimateError) - trueHeight) * min(1, dt / lag)
                if targetHeight == 0 && trueHeight < 0.02 { trueHeight = 0 }
                climb = dt > 0 ? (trueHeight - before) / dt : 0
            } else {
                trueHeight = max(0, trueHeight + climb * dt)
                targetHeight = trueHeight
            }
            maxTargetHeight = max(maxTargetHeight, targetHeight); maxTrueHeight = max(maxTrueHeight, trueHeight)
            if !landed && trueHeight <= 0 { landed = true }
            if mode == 9 && landed { armed = false }
            if yawStick != 1500 && abs(yawStick - 1500) > 20 { yaw = (yaw ?? 0) + Double(yawStick - 1500 - (yawStick > 1500 ? 20 : -20)) / 480 * 202.5 * dt }
            if !landed { yaw = (yaw ?? 0) + yawDrift * dt }
            if let y = yaw { yaw = (y + 540).truncatingRemainder(dividingBy: 360) - 180 }
        } else { climb = 0 }
        history.append((now, trueHeight))
        while history.count > 1 && history[1].0 <= now - reportDelay { history.removeFirst() }
        let seen = reportDelay > 0 ? history.first!.1 : trueHeight
        alt = seen + estimateError + (noise > 0 && armed ? noise * sin(now * 7.3) * cos(now * 2.1) : 0)
        pressure = 1013.25 * pow(1 - seen / 44330.0, 5.255)
        pressureTime = now
        out = armed ? (outOverride ?? (estimateError < -0.5 ? 70 : 42)) : 0
        hudAlt = sendsEstimate ? 0.4 + trueHeight + estimateOffset : 0; hudAltTime = now
        altTime = now; heartbeatTime = now; receiveTime = now
    }
    func revive(force: Bool) -> Bool { false }
    func override(roll: Int, pitch: Int, throttle: Int, yaw: Int) throws {
        if commandDelay > 0 { sent.append((clock.now, throttle)) } else { self.throttle = throttle }
        self.yawStick = yaw; self.rollStick = roll; self.pitchStick = pitch
    }
    func stop() async { if armed { stops += 1 }; armed = false }
    func release() async {}

    func next(timeout: Double) async -> FlightInput {
        clock.advance(0.05)
        if clock.now > end { return FlightInput(interrupt: true) }
        return script(clock.now, self)
    }

    func say(_ text: String) { said.append(text) }
    func showKeys(_ lines: [String]) {}
    func status(_ line: String) {}
    func log(header: String) { self.header = header }
    func log(row: String) { rows.append(row) }
    func turn(_ snapshot: FlightSnapshot) { turns.append(snapshot) }

    /// Direct control from the screen's settings, armed with a at 0.1 s, j at 0.2 s; `script` after that.
    static func fly(until end: Double, takeOff: Bool = true, setup: (DirectBench) -> Void = { _ in }, ceiling: Double = 1.2,
                    profile: FlightProfile? = nil, estimate: Bool = false, _ script: @escaping (Double, DirectBench) -> FlightInput) async -> DirectBench {
        let bench = DirectBench()
        bench.end = end
        setup(bench)
        bench.script = { t, b in
            if abs(t - 0.1) < 0.026 { return FlightInput(keys: ["a"]) }
            if takeOff && abs(t - 0.2) < 0.026 { return FlightInput(keys: ["j"]) }
            return script(t, b)
        }
        var settings = FlightSettings.forScreen()
        settings.mode = .heightHold
        if let profile { settings = profile.apply(to: settings) }
        settings.ceiling = ceiling
        settings.heightEstimate = estimate
        let clock = bench.clock
        _ = await FlightLoop(vehicle: bench, settings: settings.clamped(), input: bench, output: bench, clock: { clock.now }).run()
        return bench
    }

    func turns(_ range: ClosedRange<Double>) -> [FlightSnapshot] { turns.filter { range.contains($0.time) } }
}

@Suite struct StickShaping {
    @Test func deadBandAndExpo() {
        #expect(StickShaper.curve(0.05, deadBand: 0.06, expo: 0.35) == 0)
        #expect(StickShaper.curve(1, deadBand: 0.06, expo: 0.35) == 1)
        #expect(StickShaper.curve(-1, deadBand: 0.06, expo: 0.35) == -1)
        let half = StickShaper.curve(0.53, deadBand: 0.06, expo: 0.35)
        #expect(half > 0.3 && half < 0.5, "finer than linear near the centre: \(half)")
        #expect(StickShaper.curve(.nan, deadBand: 0.06, expo: 0.35) == 0)
    }

    @Test func growsAtTheRiseRateAndReturnsAtTheReturnRate() {
        var s = StickShaper(deadBand: 0, expo: 0, riseTime: 0.5, returnTime: 0.25)
        var v = 0.0
        for _ in 0..<5 { v = s.step(1, dt: 0.05) }
        #expect(abs(v - 0.5) < 1e-9, "half way after 0.25 s")
        for _ in 0..<5 { v = s.step(1, dt: 0.05) }
        #expect(abs(v - 1) < 1e-9)
        for _ in 0..<5 { v = s.step(0, dt: 0.05) }
        #expect(v == 0, "released: back to the centre in 0.25 s")
    }

    @Test func aReversalPassesThroughTheCentre() {
        var s = StickShaper(deadBand: 0, expo: 0, riseTime: 0.5, returnTime: 0.25)
        for _ in 0..<10 { _ = s.step(1, dt: 0.05) }
        var seen: [Double] = []
        for _ in 0..<20 { seen.append(s.step(-1, dt: 0.05)) }
        #expect(seen.contains(0), "never jumps from one side to the other: \(seen)")
        #expect(zip(seen, seen.dropFirst()).allSatisfy { abs($1 - $0) <= 0.2 + 1e-9 })
        #expect(abs(seen.last! + 1) < 1e-9)
    }

    @Test func aHugeOrBrokenStepIsHarmless() {
        var s = StickShaper.horizontal
        #expect(s.step(1, dt: 10) <= 0.25 / 0.45 + 1e-9, "a long pause counts as 0.25 s at most")
        #expect(s.step(1, dt: .nan).isFinite)
    }
}

@Suite @FlightActor struct DirectControlInTheLoop {
    @Test func theScreenFliesDirectAndOffersNoStabilize() {
        #expect(FlightSettings.forScreen().direct)
        #expect(!FlightSettings().direct, "a bare FlightSettings() is still fly_keys.py")
        #expect(!FlightSettings.Mode.screenModes.contains(.stabilize))
    }

    @Test func takeOffClimbsGentlyThenTheStickIsCentredAndTheHeightHolds() async {
        let b = await DirectBench.fly(until: 12) { _, _ in FlightInput() }
        #expect(b.header == FlightLoop.directLogHeader)
        let climbing = b.turns(0.3...1.2)
        #expect(climbing.contains { $0.takingOff && abs($0.climbRequest - 0.3) < 1e-9 }, "take-off at 0.3 m/s")
        let done = b.turns.first { !$0.takingOff && $0.time > 0.3 }
        #expect(done != nil && (done!.height ?? 0) >= 0.39, "hands over at take-off height - 0.2 m")
        let hold = b.turns(4...11.9)
        #expect(hold.allSatisfy { $0.stickThrottle == 1500 && $0.stickRoll == 1500 && $0.stickPitch == 1500 && $0.stickYaw == 1500 },
                "nothing asked = every stick in the middle: ALT_HOLD holds")
        let heights = hold.compactMap(\.height)
        #expect((heights.max() ?? 9) - (heights.min() ?? 0) < 0.001, "the height stays where the take-off left it")
    }

    @Test func releasingTheSticksCentresThemWithinAThirdOfASecond() async {
        let b = await DirectBench.fly(until: 9) { t, _ in
            (4...6).contains(t) ? FlightInput(sticks: TouchSticks(roll: 1, pitch: -1, yaw: 1, vertical: -0.3, at: t)) : FlightInput()
        }
        let pushed = b.turns(5.5...6)
        #expect(!pushed.isEmpty && pushed.allSatisfy { $0.climbRequest < -0.02 && $0.stickThrottle < 1400 && $0.stickRoll > 1590 && $0.stickYaw > 1500 })
        let released = b.turns(6.6...8.9)
        #expect(!released.isEmpty && released.allSatisfy { $0.stickThrottle == 1500 && $0.stickRoll == 1500 && $0.stickPitch == 1500 && $0.stickYaw == 1500 },
                "the finger lifts at 6.0 s; the touch reading goes stale 0.3 s later; then 0.25 s of return")
    }

    @Test func requestsChangeGraduallyWithoutJumps() async {
        let b = await DirectBench.fly(until: 8) { t, _ in
            if (3...4).contains(t) { return FlightInput(sticks: TouchSticks(roll: 1, vertical: 1, at: t)) }
            if (4.01...5).contains(t) { return FlightInput(sticks: TouchSticks(roll: -1, vertical: -1, at: t)) }
            return FlightInput()
        }
        let seq = b.turns(2.5...6.5)
        for (x, y) in zip(seq, seq.dropFirst()) {
            #expect(abs(y.rollRequest - x.rollRequest) <= 6.0 * 0.06 / 0.25 + 1e-6, "lean step \(x.rollRequest) -> \(y.rollRequest) at \(y.time)")
            #expect(abs(y.climbRequest - x.climbRequest) <= 0.4 * 0.06 / 0.25 + 1e-6, "climb step \(x.climbRequest) -> \(y.climbRequest) at \(y.time)")
        }
    }

    @Test func arrowKeysLeanGraduallyWhileHeld() async {
        let b = await DirectBench.fly(until: 7) { t, _ in
            (3...4).contains(t) ? FlightInput(keys: [FlightKeys.arrowRight]) : FlightInput()
        }
        let ramp = b.turns(3...3.5).map(\.rollRequest)
        #expect(ramp.first! < 1 && ramp.last! > 5.9, "from the centre to 6 deg in about 0.45 s: \(ramp)")
        #expect(b.turns(4.7...6.9).allSatisfy { $0.stickRoll == 1500 }, "released: level")
    }

    @Test func theCeilingStopsTheClimb() async {
        let b = await DirectBench.fly(until: 12) { t, _ in
            (3...10).contains(t) ? FlightInput(sticks: TouchSticks(vertical: 1, at: t)) : FlightInput()
        }
        let top = b.turns.compactMap(\.height).max() ?? 0
        #expect(top <= 1.2 && top > 0.85, "stops below the 1.2 m ceiling: \(top)")
        #expect(b.turns.contains { $0.note.hasPrefix("at the ceiling") })
    }

    // K39 (flight B32, D78): on the real aircraft the height lagged the controller's target by up to 0.3 m and reached
    // the app later still; a climb stopped by the measured height let the target reach 1.61 m with a 1.2 m ceiling.
    // The bench below lags as measured there (0.75 s, plus 0.5 s to the app).

    @Test func aLaggingAircraftNeverGetsATargetOverTheCeiling() async {
        let b = await DirectBench.fly(until: 16, setup: { $0.lag = 0.75; $0.reportDelay = 0.5 }) { t, _ in
            (3...12).contains(t) ? FlightInput(sticks: TouchSticks(vertical: 1, at: t)) : FlightInput()
        }
        #expect(b.maxTargetHeight <= 1.2, "the controller's target stays under the 1.2 m ceiling: \(b.maxTargetHeight)")
        #expect(b.maxTrueHeight <= 1.2, "and so does the aircraft: \(b.maxTrueHeight)")
        #expect(b.maxTrueHeight > 0.8, "the climb is not cut far too early: \(b.maxTrueHeight)")
        #expect(b.turns.contains { $0.note.hasPrefix("at the ceiling") })
    }

    @Test func theB32ClimbWithKeysStopsUnderTheCeiling() async {
        // As flown: take-off to 0.6 m, w held for about 2.8 s, then released.
        let b = await DirectBench.fly(until: 16, setup: { $0.lag = 0.75; $0.reportDelay = 0.5 }) { t, _ in
            (5.0...7.8).contains(t) ? FlightInput(keys: ["w"]) : FlightInput()
        }
        #expect(b.maxTargetHeight <= 1.2 && b.maxTrueHeight <= 1.2, "target \(b.maxTargetHeight), aircraft \(b.maxTrueHeight)")
    }

    @Test func uplinkDelayAndBarometerNoiseDoNotLetItThrough() async {
        let b = await DirectBench.fly(until: 16, setup: { $0.lag = 0.75; $0.reportDelay = 0.5; $0.commandDelay = 0.3; $0.noise = 0.1 }) { t, _ in
            (3...12).contains(t) ? FlightInput(sticks: TouchSticks(vertical: 1, at: t)) : FlightInput()
        }
        #expect(b.maxTargetHeight <= 1.2 && b.maxTrueHeight <= 1.2, "target \(b.maxTargetHeight), aircraft \(b.maxTrueHeight)")
        let notes = Set(b.turns.map(\.note))
        #expect(!notes.contains { $0.contains("STOP") || $0.contains("landing") }, "no stop and no landing from the noise: \(notes)")
        #expect((b.turns.last?.height ?? 0) > 0.8, "still flying when the run ends (the end of the run cuts the motors)")
    }

    @Test func aDriftingEstimateIsALimitNotAGuarantee() async {
        // The estimate slides 0.05 m/s down once airborne (it reads lower than true): the app cannot see it, no sensor can
        // here. The target still never passes the ceiling, so the aircraft ends over it by the drift alone, no more.
        let b = await DirectBench.fly(until: 16, setup: { $0.lag = 0.75; $0.reportDelay = 0.5; $0.drift = -0.05 }) { t, _ in
            (3...12).contains(t) ? FlightInput(sticks: TouchSticks(vertical: 1, at: t)) : FlightInput()
        }
        #expect(b.maxTargetHeight <= 1.2, "target \(b.maxTargetHeight)")
        #expect(b.maxTrueHeight <= 1.2 + 0.05 * 16 + 0.01, "over by the drift only: \(b.maxTrueHeight)")
    }

    @Test func aTakeOffStoppedByALowCeilingHandsOver() async {
        // A low limit (maximum altitude 1.2 m indoors = ceiling 0.7 m) with a 0.6 m take-off: the ceiling ends the
        // climb before the take-off height is seen; the take-off must hand over, or the sticks would stay dead.
        let bench = await DirectBench.fly(until: 12, setup: { $0.lag = 0.75; $0.reportDelay = 0.5 }, ceiling: 0.7) { t, _ in
            (7...9).contains(t) ? FlightInput(sticks: TouchSticks(vertical: -0.5, at: t)) : FlightInput()
        }
        #expect(bench.maxTargetHeight <= 0.7, "target \(bench.maxTargetHeight)")
        #expect(bench.turns(6...12).contains { !$0.takingOff }, "the take-off ended")
        #expect(bench.turns(7.5...9).contains { $0.climbRequest < -0.02 }, "and the stick works again")
    }

    @Test func descendingNearTheFloorLandsWithLAND() async {
        let b = await DirectBench.fly(until: 14) { t, _ in
            (3...13).contains(t) ? FlightInput(sticks: TouchSticks(vertical: -1, at: t)) : FlightInput()
        }
        #expect(b.turns.contains { $0.note == "low: landing" })
        #expect(b.modesAsked.last == 9 && !b.armed, "LAND touches down and disarms")
        #expect(b.stops == 0, "no motor cut")
    }

    @Test func nothingMovesOnTheGroundAndTheVerticalStickTakesOff() async {
        let b = await DirectBench.fly(until: 4, takeOff: false) { t, _ in
            if t < 1 { return FlightInput(sticks: TouchSticks(roll: 1, yaw: 1, at: t)) }
            if (1...1.3).contains(t) { return FlightInput(sticks: TouchSticks(vertical: 1, at: t)) }
            return FlightInput()
        }
        #expect(b.turns(0...1).allSatisfy { $0.stickRoll == 1500 && $0.stickYaw == 1500 && $0.stickThrottle == 1000 })
        #expect(b.turns.contains { $0.takingOff }, "a full vertical stick on the ground is the take-off")
    }

    @Test func aTurnWithoutAYawCommandIsReportedNotCorrected() async {
        let b = await DirectBench.fly(until: 14, setup: { $0.yawDrift = 8 }) { _, _ in FlightInput() }
        let warned = b.turns(10...14).filter { $0.warnings.contains { $0.hasPrefix("turning by itself") } }
        #expect(!warned.isEmpty, "8 deg/s for 5 s = 40 deg")
        #expect(b.turns(4...14).allSatisfy { $0.stickYaw == 1500 }, "the app does not steer against it")
        #expect(b.said.contains { $0.hasPrefix("WARNING: turning by itself") })
        #expect((b.turns.last?.headingDrift ?? 0) > 40)
    }

    @Test func aTurnAskedForIsNotAWarning() async {
        let b = await DirectBench.fly(until: 10) { t, _ in
            (3...8).contains(t) ? FlightInput(sticks: TouchSticks(yaw: 1, at: t)) : FlightInput()
        }
        #expect(b.turns.allSatisfy { $0.warnings.isEmpty })
        #expect(abs(b.turns(7...8).last?.yawRequest ?? 0) > 29)
    }

    // K42 (D83): once seen in the air, a low barometer reading with the motors over 50 % is not "no lift".
    @Test func aLowBarometerInTheAirDoesNotCutTheMotors() async {
        let b = await DirectBench.fly(until: 12) { t, b in
            if (5...7).contains(t) { b.estimateError = -0.45; b.outOverride = 55 } else if t > 7 { b.estimateError = 0; b.outOverride = nil }
            return FlightInput()
        }
        #expect(b.turns(5.5...7).contains { ($0.height ?? 1) < 0.3 }, "the reading went low")
        #expect(!b.turns(0...11.9).contains { $0.note.contains("STOP") || $0.note.contains("landing") }, "\(Set(b.turns.map(\.note).filter { $0.contains("STOP") || $0.contains("landing") }))")
        #expect(b.turns(11...11.9).allSatisfy { $0.armed }, "still flying")
    }

    @Test func aTakeOffThatNeverLiftsIsStillCut() async {
        let b = await DirectBench.fly(until: 8, setup: { $0.outOverride = 55 }) { t, b in
            b.trueHeight = 0                                   // pinned to the floor
            return FlightInput()
        }
        #expect(b.turns.contains { $0.note.hasPrefix("STOP: no lift") }, "\(b.turns.last?.note ?? "")")
    }

    // D86: what K42 must not change, and the two cases where K42 alone left the motors running on the floor.
    @Test func aLowTakeOffAtNormalPowerIsNotCut() async {
        let b = await DirectBench.fly(until: 9) { _, b in
            b.trueHeight = min(b.trueHeight, 0.2)            // too heavy: it hovers at 0.2 m at 42 %
            return FlightInput()
        }
        #expect(!b.turns.contains { $0.note.contains("STOP") }, "\(Set(b.turns.map(\.note)))")
        #expect(!b.turns(8...9).isEmpty && b.turns(8...9).allSatisfy { $0.armed })
    }

    @Test func aLowTakeOffAtHighPowerIsStillCut() async {
        let b = await DirectBench.fly(until: 9, setup: { $0.outOverride = 55 }) { _, b in
            b.trueHeight = min(b.trueHeight, 0.2)
            return FlightInput()
        }
        #expect(b.turns.contains { $0.note.hasPrefix("STOP: no lift") }, "\(b.turns.last?.note ?? "")")
    }

    @Test func aHighBarometerOnTheFloorIsNotALift() async {
        // F4: standing, propellers turning, the barometer read +0.52 m. Here +0.6 m for 2 s at 40 %, then the reading is
        // right and the output passes 50 % with the aircraft still held on the floor.
        let b = await DirectBench.fly(until: 9) { t, b in
            b.pinned = t > 0.15
            if t < 2.5 { b.estimateError = t > 0.3 ? 0.6 : 0; b.outOverride = 40 } else { b.estimateError = 0; b.outOverride = 55 }
            return FlightInput()
        }
        #expect(b.turns(0.5...2.4).contains { ($0.height ?? 0) >= 0.3 }, "the reading was high")
        let stop = b.turns.first { $0.note.hasPrefix("STOP: no lift") }
        #expect(stop != nil && stop!.time < 3.5, "\(stop.map { "\($0.time)" } ?? b.turns.last?.note ?? "")")
    }

    @Test func aHitAndAFallToTheFloorCutsTheMotors() async {
        // A propeller hits something at about 0.6 m, the aircraft falls at 3 m/s and lies upright on the floor while the
        // controller asks 55 % (over the no-lift limit, under the 60 % landing one).
        var tFloor: Double?
        let b = await DirectBench.fly(until: 10) { t, b in
            if t >= 5 && tFloor == nil {
                if b.forcedClimb == nil { b.vib = 45; b.clip = 3; b.forcedClimb = -3 }
                if b.trueHeight <= 0 { tFloor = t; b.forcedClimb = nil; b.pinned = true; b.outOverride = 55 }
            }
            if let f = tFloor, t > f + 0.3 { b.vib = 6 }
            return FlightInput()
        }
        #expect(!b.turns(4...5).isEmpty && b.turns(4...5).allSatisfy { ($0.height ?? 0) > 0.4 && $0.armed }, "in the air before the hit")
        #expect(!b.turns(0...5).contains { $0.note.contains("STOP") })
        let stop = b.turns.first { $0.note.hasPrefix("STOP: no lift") }
        #expect(stop != nil && tFloor != nil && stop!.time - tFloor! < 1.0, "\(stop.map { "\($0.time)" } ?? "no STOP") after the floor at \(tFloor ?? -1)")
    }

    @Test func aHitInTheAirThatDoesNotBringItDownIsNotCut() async {
        let b = await DirectBench.fly(until: 10) { t, b in
            if (5...5.3).contains(t) { b.vib = 45; b.clip = 3; b.outOverride = 55 } else if t > 5.3 { b.vib = 6; b.outOverride = nil }
            return FlightInput()
        }
        #expect(!b.turns.contains { $0.note.contains("STOP") }, "\(Set(b.turns.map(\.note)))")
        #expect(!b.turns(9...10).isEmpty && b.turns(9...10).allSatisfy { $0.armed })
    }

    // K43 (D87): the controller's own height estimate is shown and logged when it sends it, and only then.
    @Test func theControllerEstimateIsShownOnlyWhenSent() async {
        let on = await DirectBench.fly(until: 6, setup: { $0.sendsEstimate = true; $0.estimateOffset = 0.05 }, estimate: true) { _, _ in FlightInput() }
        let air = on.turns(4...6)
        #expect(!air.isEmpty && air.allSatisfy { $0.estimateOn && $0.estimate != nil && abs($0.estimate! - ($0.height ?? -9) - 0.05) < 0.06 },
                "\(air.last.map { "\($0.estimate ?? -9) vs \($0.height ?? -9)" } ?? "")")
        #expect(on.header.contains(",est_m,") && on.rows.suffix(5).allSatisfy { $0.split(separator: ",", omittingEmptySubsequences: false)[23] != "" })
        let off = await DirectBench.fly(until: 6) { _, _ in FlightInput() }
        #expect(off.turns.allSatisfy { !$0.estimateOn && $0.estimate == nil })
        #expect(off.rows.suffix(5).allSatisfy { $0.split(separator: ",", omittingEmptySubsequences: false)[23] == "" }, "no made-up value")
        #expect(!off.turns.contains { $0.note.contains("STOP") } && !on.turns.contains { $0.note.contains("STOP") }, "shown only: no rule acts on it")
    }

    // S1 (D84): indoors a lean of at most 4 degrees that builds up over 0.7 s; outdoors 6 degrees over 0.45 s.
    @Test func indoorsTheLeanIsGentlerAndSlower() async {
        let held: (Double, DirectBench) -> FlightInput = { t, _ in (3...4).contains(t) ? FlightInput(keys: [FlightKeys.arrowRight]) : FlightInput() }
        let indoor = await DirectBench.fly(until: 6, profile: .indoor, held)
        let outdoor = await DirectBench.fly(until: 6, profile: .outdoor, held)
        let inMax = indoor.turns(3...4.2).map(\.rollRequest).max() ?? 0, outMax = outdoor.turns(3...4.2).map(\.rollRequest).max() ?? 0
        #expect(abs(inMax - 4) < 0.01 && abs(outMax - 6) < 0.01, "\(inMax) / \(outMax)")
        func reached(_ b: DirectBench, _ deg: Double) -> Double { b.turns(3...4).first { $0.rollRequest >= deg - 0.01 }?.time ?? 99 }
        let tIn = reached(indoor, 4) - 3, tOut = reached(outdoor, 6) - 3
        #expect((0.62...0.85).contains(tIn) && (0.38...0.6).contains(tOut), "full lean after \(tIn) s indoors, \(tOut) s outdoors")
        #expect(indoor.turns(4.7...5.9).allSatisfy { $0.stickRoll == 1500 }, "released: level")
    }

    @Test func aBrokenHeightEstimateOnTheFloorStopsTheMotors() async {
        // 10:41: after an impact the estimate ran 4 m under the floor and LAND asked for full power, the aircraft lying on
        // the floor (pinned: it does not move, so LAND never finishes).
        let b = await DirectBench.fly(until: 12) { t, b in
            if abs(t - 5) < 0.026 { b.estimateError = -3; b.pinned = true; return FlightInput(keys: ["l"]) }
            return FlightInput()
        }
        #expect(b.stops == 1 && b.turns.contains { $0.note.hasPrefix("STOP: height estimate") }, "\(b.turns.last?.note ?? "")")
        // D89: the rule's 0.7 s are 0.7 s of motors at 70 % with no climb or descent (in the air that power would climb).
        let stop = b.turns.first { $0.note.hasPrefix("STOP: height estimate") }?.time ?? 0
        #expect(stop > 5.6 && stop < 6.0, "\(stop)")
    }

    @Test func aBrokenHeightEstimateWhileStillComingDownIsNotCut() async {
        // D89: the same estimate 3 m under the floor while the aircraft is still coming down in LAND: the barometer and the
        // estimate are one sensor indoors (D82) and the aircraft is moving, so it is no proof of the floor. Before D89 the
        // motors were cut here in the air; now LAND finishes and the controller disarms.
        let b = await DirectBench.fly(until: 12) { t, b in
            if abs(t - 5) < 0.026 { b.estimateError = -3; return FlightInput(keys: ["l"]) }
            return FlightInput()
        }
        #expect(b.stops == 0, "\(b.turns.map(\.note).filter { $0.contains("STOP") })")
        #expect(b.modesAsked.last == 9 && !b.armed)
    }

    @Test func aFailingBarometerLands() async {
        let b = await DirectBench.fly(until: 12) { t, b in
            if abs(t - 5) < 0.026 { b.sensorBits = SensorBits(present: 0x0F, enabled: 0x0F, healthy: 0x07) }
            return FlightInput()
        }
        #expect(b.turns.contains { $0.note == "barometer not healthy: landing" })
        #expect(b.modesAsked.last == 9)
    }

    @Test func theDirectLogCarriesMotorsAndReadsBack() async throws {
        let b = await DirectBench.fly(until: 6) { _, _ in FlightInput() }
        let text = ([b.header] + b.rows).joined(separator: "\n")
        let record = try FlyKeysLog.read(text, fileName: "2026-12-10_230000.csv")
        #expect(record.samples.contains { $0.motors == [1400, 1400, 1400, 1400] })
        #expect(record.samples.last?.note != nil)
    }

    /// The controller holds the height, so once airborne the record carries no app target to draw (B29 SITL finding:
    /// a 0.6 m "target" line sat under a flight at 1.2 m). During the take-off the take-off height is shown.
    @Test func noTargetHeightIsRecordedOnceAirborne() async throws {
        let b = await DirectBench.fly(until: 8) { _, _ in FlightInput() }
        let record = try FlyKeysLog.read(([b.header] + b.rows).joined(separator: "\n"), fileName: "2026-12-10_230100.csv")
        let done = try #require(record.samples.firstIndex { $0.note?.hasPrefix("take-off done") == true })
        #expect(record.samples[..<done].contains { $0.target != nil })
        #expect(record.samples[done...].allSatisfy { $0.target == nil })
    }
}

@Suite struct MotorBalanceAnalysis {
    /// Means of RCOU.C1-C4 from docs/audit/2026-12-10/dataflash/hover.py on onboard logs 5 and 6 (both payload flights).
    /// D80: those are OUTPUTS; with SERVO1-4_FUNCTION 35/34/36/33 (in both logs' PARM) they drive M3, M2, M4, M1. Read in
    /// motor order they show the CCW motors working harder, not the rear ones (the earlier K31 reading).
    @Test func theOnboardLogsReadInMotorOrder() {
        let map = [3, 2, 4, 1]
        let log5 = MotorBalance(means: MotorBalance.inMotorOrder([1728.0, 1774, 1724, 1750], map)!, samples: 66)
        #expect(log5.means == [1750, 1774, 1728, 1724])
        #expect(abs(log5.ccwMinusCW - 36) < 0.5 && abs(log5.frontMinusBack - -10) < 0.5 && abs(log5.rightMinusLeft - -14) < 0.5)
        #expect(log5.findings.first?.hasPrefix("The motors turning counter-clockwise (M1, M2) work slightly harder (4.8 %)") == true, "\(log5.findings)")
        let log6 = MotorBalance(means: MotorBalance.inMotorOrder([1649.0, 1755, 1655, 1739], map)!, samples: 29)
        #expect(log6.findings.first?.hasPrefix("The motors turning counter-clockwise (M1, M2) work clearly harder (13.6 %)") == true, "\(log6.findings)")
        #expect(!log6.findings.contains { $0.contains("rear motors") })
    }

    @Test func oneCornerIsNamed() {
        let m = MotorBalance(means: [1400, 1460, 1400, 1400], samples: 40)
        #expect(m.findings.contains { $0.hasPrefix("M2 rear-left works hardest") }, "\(m.findings)")
    }

    /// D80: the app records outputs; on this aircraft outputs 1...4 drive M3, M2, M4, M1 (SERVO1-4_FUNCTION 35/34/36/33).
    /// Flight B32's hover outputs (about S1 1500, S2 1580, S3 1505, S4 1570) are a yaw imbalance (CCW motors M1, M2 higher),
    /// as the onboard log says, not "rear motors work harder" as output order read as motor order said.
    @Test func outputsArePutInMotorOrderBeforeAnyClaim() {
        let hover = (0..<40).map { FlightSample(t: Double($0) / 10, armed: true, volts: 12, height: 1, climb: 0, roll: 0, pitch: 0, throttle: 30,
                                                motors: [1500, 1580, 1505, 1570], vibration: 5, clipping: 0, mode: "ALT_HOLD", note: nil, target: nil) }
        let b = MotorBalance.analyse(hover, motorOfOutput: [3, 2, 4, 1])!
        #expect(b.ordered && b.means == [1570, 1580, 1500, 1505], "M1...M4")
        #expect(abs(b.ccwMinusCW - 72.5) < 0.1 && abs(b.frontMinusBack) < 10 && abs(b.rightMinusLeft) < 10)
        #expect(b.findings.first?.hasPrefix("The motors turning counter-clockwise (M1, M2) work") == true, "\(b.findings)")
        #expect(!b.findings.contains { $0.contains("rear") })
        // No map: by output, no side or direction.
        let unknown = MotorBalance.analyse(hover, motorOfOutput: nil)!
        #expect(!unknown.ordered && unknown.findings.allSatisfy { $0.hasPrefix("Output ") })
        #expect(MotorBalance.inMotorOrder([10, 20, 30, 40], [3, 2, 4, 1]) == [40, 20, 10, 30])
        #expect(MotorBalance.inMotorOrder([10, 20, 30, 40], [1, 1, 2, 3]) == nil, "not one motor per output")
    }

    @Test func balancedSaysNothingAndTooFewSamplesGiveNoAnalysis() {
        #expect(MotorBalance(means: [1400, 1402, 1399, 1401], samples: 40).findings.isEmpty)
        let few = (0..<10).map { FlightSample(t: Double($0) / 10, armed: true, volts: 12, height: 1, climb: 0, roll: 0, pitch: 0, throttle: 30,
                                               motors: [1400, 1400, 1400, 1400], vibration: 5, clipping: 0, mode: "ALT_HOLD", note: nil, target: nil) }
        #expect(MotorBalance.analyse(few, motorOfOutput: [1, 2, 3, 4]) == nil)
    }
}

@Suite struct DirectControlGate {
    @Test func theFlightMayAskForTheExtraReadingsAndNothingElse() throws {
        let permit = FlightPermit()
        permit.note(BridgeOccupancy(udpClients: [], tcpClients: 0, at: Date()))
        try permit.turnOn()
        for rate in TelemetryRates.flightExtra {
            let ok = try OutboundGate.approve(flight: .setMessageInterval(messageID: rate.messageID, intervalMicroseconds: rate.intervalMicroseconds,
                                                                           targetSystem: 1, targetComponent: 1), sequence: 0, permit: permit)
            #expect(try OutboundGate.classify(flightFrame: ok.data) == .intervalRequest)
        }
        #expect(throws: OutboundRejection.self) {
            _ = try OutboundGate.approve(flight: .setMessageInterval(messageID: MAVLinkDialect.rawIMU, intervalMicroseconds: 10_000,
                                                                     targetSystem: 1, targetComponent: 1), sequence: 0, permit: permit)
        }
    }
}
