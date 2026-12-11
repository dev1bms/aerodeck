import Foundation
import Testing
@testable import AeroDeckCore

// THE FLIGHT CODE AGAINST fly_keys.py.
//
// `tools/make_flight_vectors.py` runs the real `fly()` and the real `Drone` of ground/fly_keys.py and writes down, in
// order, everything they do. The tests below run the Swift code on the same inputs and stop at the first thing that
// differs: a call into the aircraft, a byte on the link, a line on the screen, a row of the log.

enum FlightVectors {
    static let directory = Bundle.module.url(forResource: "Vectors", withExtension: nil)!.appendingPathComponent("flight")

    static func names(_ kind: String) -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return files.filter { $0.hasPrefix(kind + "_") && $0.hasSuffix(".json.z") }.map { String($0.dropFirst(kind.count + 1).dropLast(7)) }.sorted()
    }

    static func load(_ kind: String, _ name: String) -> [String: Any] {
        let packed = try! Data(contentsOf: directory.appendingPathComponent("\(kind)_\(name).json.z"))
        let data = try! (packed as NSData).decompressed(using: .zlib) as Data
        return try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    }

    static func settings(_ a: [String: Any]) -> FlightSettings {
        func d(_ key: String) -> Double { (a[key] as! NSNumber).doubleValue }
        func b(_ key: String) -> Bool { (a[key] as? NSNumber)?.boolValue ?? false }
        var s = FlightSettings()
        s.dry = b("dry"); s.maxThrottle = d("max"); s.minVolt = d("min_volt"); s.tilt = d("tilt"); s.tap = d("tap"); s.maxTilt = d("max_tilt")
        s.yawRate = d("yaw_rate"); s.maxTime = d("max_time"); s.hold = b("hold"); s.ceiling = d("ceil"); s.jumpHeight = d("jump_height")
        s.climb = d("climb"); s.touchVib = d("touch_vib"); s.liftMax = d("lift_max"); s.gain = d("gain"); s.jump = d("jump")
        s.trimRoll = d("trim_roll"); s.trimPitch = d("trim_pitch"); s.payload = b("payload")
        return s
    }
}

private func optionalDouble(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }

/// The virtual time of a replay: it moves only when the recording says so.
final class ReplayClock: @unchecked Sendable {
    private let lock = NSLock()
    private var t = 0.0
    var now: Double {
        get { lock.withLock { t } }
        set { lock.withLock { t = newValue } }
    }
    func advance(_ seconds: Double) { lock.withLock { t += seconds } }
}

/// Plays a "loop" recording to `FlightLoop`: it is the aircraft, the keyboard and the screen at once.
@FlightActor
final class LoopReplay: FlightVehicle, FlightInputSource, FlightOutput {
    let events: [[Any]]
    var index = 0
    let clock = ReplayClock()
    var failure: String?

    var armed = false
    var mode: UInt32?
    var roll = 0.0, pitch = 0.0
    var volt: Double?
    var alt: Double?
    var altTime = 0.0
    var climb = 0.0
    var vib: Double?
    var clip = 0
    var out: Int?
    var heartbeatTime = 0.0, receiveTime = 0.0
    var texts: [String] = []
    var reconnects = 0
    var linkName = "?"
    var sticksRead: [Int]? { nil }

    // What the Swift loop did, for the checks written out in the tests.
    var stops = 0
    var stopsWhileArmed = 0
    var modesAsked: [UInt32] = []
    var arms = 0
    var rows: [String] = []
    var overrides: [(roll: Int, pitch: Int, throttle: Int, yaw: Int, armed: Bool)] = []
    var said: [String] = []
    var refusal: String?

    init(_ recording: [String: Any]) {
        events = recording["events"] as! [[Any]]
        let start = events[0]
        clock.now = (start[1] as! NSNumber).doubleValue
        linkName = start[3] as! String
        index = 1
        apply(start[2] as! [String: Any])
    }

    private func apply(_ delta: [String: Any]) {
        for (key, value) in delta {
            switch key {
            case "armed": armed = (value as! NSNumber).boolValue
            case "mode": mode = (value as? NSNumber).map { UInt32($0.intValue) }
            case "roll": roll = optionalDouble(value) ?? 0
            case "pitch": pitch = optionalDouble(value) ?? 0
            case "volt": volt = optionalDouble(value)
            case "alt": alt = optionalDouble(value)
            case "alt_t": altTime = optionalDouble(value) ?? 0
            case "climb": climb = optionalDouble(value) ?? 0
            case "vib": vib = optionalDouble(value)
            case "clip": clip = (value as? NSNumber)?.intValue ?? 0
            case "out": out = (value as? NSNumber)?.intValue
            case "hb_t": heartbeatTime = optionalDouble(value) ?? 0
            case "rx_t": receiveTime = optionalDouble(value) ?? 0
            case "n_rec": reconnects = (value as? NSNumber)?.intValue ?? 0
            case "texts": texts = value as! [String]
            default: fail("unknown state field \(key)")
            }
        }
    }

    private func fail(_ text: String) {
        if failure == nil { failure = "event \(index): \(text)" }
    }

    private func next(_ kind: String, _ got: String) -> [Any]? {
        guard failure == nil else { return nil }
        guard index < events.count else { fail("the recording is over, Swift went on with \(got)"); return nil }
        let event = events[index]
        guard event[0] as? String == kind else { fail("Python: \(event.prefix(4)), Swift: \(got)"); return nil }
        index += 1
        return event
    }

    /// A call into the aircraft: must be the next thing Python did, with the same arguments. Returns its answer.
    private func call(_ method: String, _ arguments: [Any]) -> Any? {
        let got = "\(method)\(arguments)"
        guard let event = next("call", got) else { return nil }
        let expected = "\(event[1] as! String)\(Self.plain(event[2] as! [Any]))"
        guard expected == "\(method)\(Self.plain(arguments))" else { index -= 1; fail("Python called \(expected), Swift called \(got)"); return nil }
        clock.now = (event[4] as! NSNumber).doubleValue
        apply(event[5] as! [String: Any])
        return event[3]
    }

    private static func plain(_ arguments: [Any]) -> String {
        "(" + arguments.map { argument -> String in
            if let text = argument as? String { return text }
            let number = argument as! NSNumber
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
            return number.doubleValue == number.doubleValue.rounded() ? String(Int(number.doubleValue)) : String(number.doubleValue)
        }.joined(separator: ", ") + ")"
    }

    // FlightVehicle
    func param(_ name: String) async -> Double? { optionalDouble(call("param", [name])) }
    func setMode(_ mode: UInt32) { modesAsked.append(mode); _ = call("cmd", [176, 1, Int(mode)]) }
    func arm() { arms += 1; _ = call("cmd", [400, 1]) }
    func disarm() { _ = call("cmd", [400, 0]) }
    func armRefusal() -> String? { refusal }
    func poll() { _ = call("poll", []) }
    func revive(force: Bool) -> Bool { (call("revive", force ? [true] : []) as? NSNumber)?.boolValue ?? false }
    func override(roll: Int, pitch: Int, throttle: Int, yaw: Int) throws {
        overrides.append((roll, pitch, throttle, yaw, armed))
        if call("override", [roll, pitch, throttle, yaw]) as? String == "raise" { throw FlightLinkError.broken }
    }
    func stop() async {
        stops += 1
        if armed { stopsWhileArmed += 1 }
        _ = call("stop", [])
    }
    func release() async { _ = call("release", []) }

    // FlightInputSource
    func next(timeout: Double) async -> FlightInput {
        guard let event = next("select", "a wait for a key") else { return FlightInput(interrupt: true) }
        clock.now = (event[1] as! NSNumber).doubleValue
        let keys = event[2] as! String
        return FlightInput(keys: keys.isEmpty ? [] : [keys], interrupt: (event[3] as! NSNumber).boolValue)
    }

    // FlightOutput
    private func shown(_ kind: String, _ text: String) {
        guard let event = next(kind, "\(kind): \(text)") else { return }
        let expected = event[1] as? String ?? (event[1] as! [String]).joined(separator: "\n")
        if expected != text { index -= 1; fail("\(kind) differs\n  Python: \(expected)\n  Swift:  \(text)") }
    }
    func say(_ text: String) { said.append(text); shown("say", text) }
    func showKeys(_ lines: [String]) { shown("keys", lines.joined(separator: "\n")) }
    func status(_ line: String) { shown("status", line) }
    func log(header: String) { shown("header", header) }
    func log(row: String) { rows.append(row); shown("row", row) }
    func turn(_ snapshot: FlightSnapshot) {}

    /// The notes of the log rows, without repeats.
    var notes: [String] {
        var notes: [String] = []
        for row in rows {
            let note = row.split(separator: ",", maxSplits: 16, omittingEmptySubsequences: false).last.map(String.init) ?? ""
            if notes.last != note { notes.append(note) }
        }
        return notes
    }

    /// Runs the Swift loop over the recording. Returns how it ended; `failure` says where it left the recording.
    static func run(_ name: String, change: (LoopReplay) -> Void = { _ in }) async -> (replay: LoopReplay, end: FlightLoop.End, result: [String: Any]) {
        let recording = FlightVectors.load("loop", name)
        let replay = LoopReplay(recording)
        change(replay)
        let clock = replay.clock
        let loop = FlightLoop(vehicle: replay, settings: FlightVectors.settings(recording["settings"] as! [String: Any]), input: replay, output: replay,
                              clock: { clock.now })
        let end = await loop.run()
        if replay.failure == nil, replay.index < replay.events.count {
            let rest = replay.events[replay.index]
            if case .refused(let text) = end, rest[0] as? String == "exit", rest[1] as? String == text { replay.index += 1 }
            if replay.index < replay.events.count { replay.failure = "Swift ended (\(end)) at event \(replay.index) of \(replay.events.count): Python went on with \(replay.events[replay.index].prefix(3))" }
        }
        return (replay, end, recording["result"] as! [String: Any])
    }
}

@Suite struct FlightLoopAgainstPython {
    /// Every recording of `fly()`: the Swift loop must make the same calls, show the same lines and write the same log.
    @Test(arguments: FlightVectors.names("loop"))
    @FlightActor func sameAsFlyKeys(_ name: String) async {
        let (replay, end, result) = await LoopReplay.run(name)
        #expect(replay.failure == nil, "\(name): \(replay.failure ?? "")")
        #expect(replay.rows.count == (result["turns"] as! NSNumber).intValue)
        #expect(replay.stops == (result["forced_stops"] as! NSNumber).intValue)
        #expect(replay.modesAsked.map(Int.init) == (result["modes_asked"] as! [NSNumber]).map(\.intValue))
        #expect(replay.notes == result["notes"] as! [String])
        switch result["end"] as! String {
        case "quit": #expect(end == .quit)
        case "interrupted": #expect(end == .interrupted)
        default: if case .refused = end {} else { Issue.record("\(name): Python refused to start, Swift ended with \(end)") }
        }
    }

    /// The replay itself: one thing done differently must be noticed, at the place where it happens.
    @Test @FlightActor func aDifferenceIsNoticed() async {
        let (refused, _, _) = await LoopReplay.run("jump_A_ramp_w_w_s_j_then_b") { $0.refusal = "test" }
        #expect(refused.failure?.contains("differs") == true || refused.failure?.contains("Python") == true)
        #expect(refused.arms == 0)
        let recording = FlightVectors.load("loop", "hold_1_w_from_ground_then_land")
        var settings = FlightVectors.settings(recording["settings"] as! [String: Any])
        settings.touchVib = 40                                   // the touchdown cut would come later
        let replay = LoopReplay(recording); let clock = replay.clock
        _ = await FlightLoop(vehicle: replay, settings: settings, input: replay, output: replay, clock: { clock.now }).run()
        #expect(replay.failure != nil)
    }

    @Test func theRecordingsAreAllThere() {
        #expect(FlightVectors.names("loop").count == 52)    // + hold_4 (K42, D83), hold_5 and hold_6 (D86), hold_7 and hold_8 (D89)
        #expect(FlightVectors.names("drone").count == 15)
    }
}

/// The results the simulation scripts of fly_keys.py printed, as checks on what the Swift loop did.
@Suite @FlightActor struct FlightScenarios {
    private func run(_ name: String) async -> LoopReplay {
        let (replay, _, _) = await LoopReplay.run(name)
        #expect(replay.failure == nil, "\(name): \(replay.failure ?? "")")
        return replay
    }

    /// Stops while the aircraft was armed: the ones that cut running motors (the one at the end of every run is not).
    private func cuts(_ replay: LoopReplay) -> Int { replay.stopsWhileArmed }

    @Test func heightHoldTakesOffHoldsAndLands() async {
        let r = await run("hold_1_w_from_ground_then_land")
        #expect(r.modesAsked == [2, 2, 9])                       // ALT_HOLD at the start and with the arm key, LAND with l
        #expect(r.overrides.first { $0.throttle > 1000 }?.throttle == 1664)     // first stick of the take-off: climb 0.4 m/s = 1500 + 100 + 0.4 / 2.5 * 400
        #expect(r.notes.suffix(2) == ["landing", "STOP: touchdown (vibration 33): motors off"])
        #expect(cuts(r) == 1)                                    // the touchdown cut and nothing before it
        #expect(r.armed == false)
    }

    @Test func sKeyUnderThirtyCentimetresLands() async {
        let r = await run("hold_2_j_then_s_four_times")
        #expect(r.notes.contains("landing"))
        #expect(r.modesAsked.last == 9)
    }

    @Test func aTakeOffThatDoesNotLiftIsCut() async {
        let r = await run("hold_3_take_off_that_does_not_lift")
        #expect(r.notes.last == "STOP: no lift at 52 % motor command (normal lift-off is about 40 %): motors off")
        #expect(cuts(r) == 1)
    }

    @Test func arrowsTiltForTheTapAndWhileHeld() async {
        let r = await run("arrows_tap_hold_release")
        let rolls = Set(r.overrides.map(\.roll)), pitches = Set(r.overrides.map(\.pitch))
        #expect(rolls == [1500, 1616, 1384])                     // 6 degrees: 20 + 6 / 30 * 480 = 116 either side
        #expect(pitches == [1500, 1616, 1384])
        // One tap = 0.3 s = 6 or 7 turns of 50 ms; the held key = one long stretch.
        var runs: [Int] = [], current = 0
        for o in r.overrides { if o.roll == 1616 { current += 1 } else if current > 0 { runs.append(current); current = 0 } }
        #expect(runs.count == 3)                                 // the tap; the first press of the held key; its repeats
        #expect(runs[0] == 6 || runs[0] == 7)
        #expect(runs[1] == 6 || runs[1] == 7)                    // the keyboard waits 0.4 s before it repeats: the tilt ends in between
        #expect(runs[2] > 30)                                    // one stretch for the 15 repeats, ending 0.2 s after the last one
    }

    @Test func yawNeverOnTheGround() async {
        let r = await run("yaw_ground_tap_hold_arabic")
        #expect(Set(r.overrides.map(\.yaw)) == [1500, 1591, 1409])      // 30 deg/s of 202.5: 20 + 30 / 202.5 * 480 = 91
        let firstLift = r.overrides.firstIndex { $0.throttle > 1000 }!
        #expect(r.overrides[..<firstLift].allSatisfy { $0.yaw == 1500 })   // x pressed armed on the ground: nothing
    }

    @Test func jumpRampsInAboutASecond() async {
        let r = await run("jump_A_ramp_w_w_s_j_then_b")
        let throttle = r.overrides.map(\.throttle)
        let start = throttle.firstIndex { $0 > 1000 }!, reached = throttle.firstIndex { $0 >= 1500 }!
        #expect((18...22).contains(reached - start))             // 50 % in about one second of 50 ms turns
        #expect(zip(throttle, throttle.dropFirst()).map { $1 - $0 }.max()! <= 25)     // never more than 2.5 % in one step
        #expect(Set(throttle[(reached + 4)...]).isSubset(of: [1500, 1510, 1520, 1000]))   // w, w, s, j again, then b
        #expect(throttle.last == 1000)
        #expect(cuts(r) == 1)
    }

    @Test func dryRunStaysUnderFifteenPercent() async {
        let r = await run("jump_C_dry_run")
        #expect(r.overrides.map(\.throttle).max() == 1150)
        #expect(r.said.first?.hasPrefix("DRY RUN - NO PROPELLERS   throttle limit 15 %") == true)
    }

    @Test func nothingMovesWhileDisarmed() async {
        let r = await run("jump_D_j_while_disarmed")
        #expect(r.overrides.allSatisfy { $0.throttle == 1000 && $0.roll == 1500 && $0.pitch == 1500 && $0.yaw == 1500 })
        #expect(r.arms == 0)
    }

    @Test func arabicLayoutKeysAreTheSameKeys() async {
        let r = await run("jump_E_arabic_layout")
        #expect(r.arms == 1)
        #expect(r.overrides.map(\.throttle).max() == 1510)       // ت = j to 50 %, ص = w +1 %
        #expect(r.notes.last == "STOP key: motors off")          // lam + alef = the b key
    }

    @Test func timeLimitLands() async {
        let r = await run("jump_F_time_limit")
        #expect(r.notes.contains("time limit 3 s: landing"))
        #expect(cuts(r) == 0)                                    // a landing, never a cut
    }

    /// Belal, 2026-12-09 (decision B10): a wrong key cut the motors at 1 m. Only b does that.
    @Test func noKeyButBCutsTheMotors() async {
        let r = await run("jump_G_only_b_stops")
        // d, space, x, shift-down, F1, g, h, Esc, lam alone, alef alone, c, v, n, Return, q: the throttle stays at 50 %.
        let stopIndex = r.rows.firstIndex { $0.hasSuffix("STOP key: motors off") }!
        let before = r.overrides[..<stopIndex]
        let reached = before.firstIndex { $0.throttle == 1500 }!
        #expect(before[reached...].allSatisfy { $0.throttle == 1500 && $0.armed })
        #expect(before[reached...].count > 60)                   // more than 3 s of other keys
        #expect(cuts(r) == 1)                                    // the Arabic-layout b at the end
    }

    /// The same, key by key: every character a keyboard can type in either layout, pressed while flying at 50 %.
    @Test func everyOtherKeyLeavesTheMotorsRunning() async {
        let cutting = Set("bB\u{FEFB}".unicodeScalars)
        var keys: [String] = []
        for value in Array(0x20...0x7E) + Array(0x600...0x6FF) + [0x9, 0xD, 0x1B, 0x7F, 0xFEFB, 0xFEFC, 0xFEF7] {
            let scalar = Unicode.Scalar(UInt32(value))!
            if !cutting.contains(scalar) { keys.append(String(Character(scalar))) }
        }
        keys += [FlightKeys.arrowUp, FlightKeys.arrowDown, FlightKeys.arrowLeft, FlightKeys.arrowRight, "\u{1B}OP", "\u{1B}[1;2B", "\u{1B}[3~"]
        let aircraft = StabilizeModel()
        let script = [(0.3, "a"), (0.5, "j")] + keys.filter { !FlightKeys.has(FlightKeys.land + FlightKeys.down + FlightKeys.quit, $0.unicodeScalars.first!) }.map { (0.1, $0) }
        let end = await aircraft.fly(script + [(0.5, "\u{0644}\u{0627}"), (0.5, "q")])
        #expect(end == .quit)
        #expect(aircraft.cutsWhileArmed.count == 1)              // only the lam + alef of one key press, at the end
        #expect(aircraft.cutsWhileArmed.first! > 0.8 + Double(script.count - 2) * 0.1)
        #expect(aircraft.armedSeconds > Double(script.count - 2) * 0.1)
    }

    @Test func lamThenAlefAsTwoKeyPressesIsNotTheStopKey() async {
        let aircraft = StabilizeModel()
        let end = await aircraft.fly([(0.3, "a"), (0.5, "j"), (1.5, "\u{0644}"), (0.01, "\u{0627}"), (1.0, "b"), (0.5, "q")])
        #expect(end == .quit)
        #expect(aircraft.cutsWhileArmed.count == 1)
        #expect(aircraft.cutsWhileArmed.first! > 3.2)            // the b key, not the two letters before it
    }

    @Test func landKeyRampsDownThenDisarms() async {
        let r = await run("jump_H_land_key_ramps_down")
        #expect(cuts(r) == 0)
        let throttle = r.overrides.map(\.throttle)
        let top = throttle.lastIndex { $0 == 1500 }!
        #expect(Array(throttle[(top + 1)...(top + 4)]) == [1492, 1485, 1477, 1470])      // 15 % a second
    }

    @Test func ctrlCStopsTheMotors() async {
        let (r, end, _) = await LoopReplay.run("jump_I_ctrl_c_while_armed")
        #expect(r.failure == nil)
        #expect(end == .interrupted)
        #expect(cuts(r) == 1)
    }

    @Test func quitIsRefusedWhileArmed() async {
        let r = await run("jump_J_quit_refused_while_armed")
        #expect(r.rows.count == 81)                              // it went on after both q presses, until b and then q
    }

    @Test func payloadTestTurnsOffOnlyThePowerStops() async {
        let a = await run("payload_A_never_lifts")
        #expect(a.notes.contains { $0.hasPrefix("MOTORS 100 %") })
        #expect(!a.notes.contains { $0.contains("no lift") })
        #expect(a.notes.last == "STOP key: motors off")          // nothing stopped it before the b key
        let b = await run("payload_B_never_lifts_without_flag")
        #expect(b.notes.contains { $0.hasPrefix("STOP: no lift at 52 %") })
        let c = await run("payload_C_80_percent_in_the_air")
        #expect(c.notes.contains("MOTORS 80 %: little reserve left - l lands; b stops"))
        #expect(!c.notes.contains { $0.contains("over the limit") })
        let (_, end, _) = await LoopReplay.run("payload_F_without_hold_refused")
        #expect(end == .refused("--payload goes with --hold (in Stabilize nothing stops on motor power: the throttle limit is --max)"))
    }

    /// Decision B19: a lost link lands, it never cuts the motors in the air.
    @Test func lostLinkLandsAndNeverCuts() async {
        let a = await run("link_A_heartbeats_missing_3s")
        #expect(!a.notes.contains { $0.contains("link lost") })    // 3 s without heartbeats, other data arriving: nothing
        let c = await run("link_C_heartbeats_missing_6s")
        #expect(c.notes.contains("link lost (no heartbeat for 5 s): landing; motors NOT cut"))
        let e = await run("link_E_dead_then_bridge_back")
        #expect(e.notes.contains { $0.hasPrefix("link lost: landing; motors NOT cut - new connection attempt") })
        #expect(e.modesAsked.filter { $0 == 9 }.count == 5)      // LAND asked again every second until it got through
        let f = await run("link_F_dead_for_good")
        #expect(f.stops == 1 && f.stopsWhileArmed == 1)          // only the Ctrl-C at the end
        for name in ["link_A_heartbeats_missing_3s", "link_B_nothing_arrives_3s", "link_C_heartbeats_missing_6s", "link_E_dead_then_bridge_back",
                     "link_H_dead_controller_lands_itself"] {
            let r = await run(name)
            // Every cut in these runs is the touchdown cut or the end of the program: none follows a "link lost" note directly.
            for (i, row) in r.rows.enumerated() where row.contains("STOP") && i > 0 {
                let first = r.rows[..<i].lastIndex { !$0.contains("STOP") }.map { r.rows[$0] } ?? ""
                #expect(!first.contains("link lost") || row.contains("touchdown"), "\(name): \(row)")
            }
        }
    }

    @Test func aDeadConnectionIsOpenedAgain() async {
        let i = await run("link_I_dead_on_the_ground_then_flies")
        #expect(i.notes.contains("no data from the drone: new connection attempt 1"))
        #expect(i.notes.contains("ARMED"))
        #expect(i.reconnects == 2)
        let g = await run("link_G_dead_b_pressed_bridge_back")
        #expect(g.notes.last == "STOP key: motors off")
    }

    @Test func tiltCutsAndTheLimitIsLowerOnTheFloor() async {
        // K47: the note gives the angle that tripped the cut and the limit in force (35 in the air, 20 on the floor).
        #expect(await run("stop_tilt_in_the_air").notes.last == "STOP: tilt 36 deg (limit 35)")
        #expect(await run("stop_tilt_near_the_ground").notes.last == "STOP: tilt 21 deg (limit 20)")
        // D89: a knock in the air with a low height reading is no tip-over (before D89: "STOP: tilt 24 deg" at 0.6 m).
        let knock = await run("hold_7_knock_in_the_air_with_a_low_reading")
        #expect(!knock.notes.contains { $0.hasPrefix("STOP: tilt") } && knock.notes.last == "STOP: touchdown (vibration 33): motors off")
        let allowed = await run("tilt_25_in_the_air_is_allowed")
        #expect(!allowed.notes.contains { $0.contains("tilt") })
    }

    @Test func theLandingsOfHeightHold() async {
        #expect(await run("land_battery_under_10V").notes.contains("battery under 10.0 V: landing"))
        #expect(await run("land_time_limit_in_hold").notes.contains("time limit 5 s: landing"))
        #expect(await run("land_controller_lands_by_itself").notes.contains("controller is landing by itself (one of its failsafes)"))
        #expect(await run("land_controller_battery_failsafe").notes.contains("controller is landing by itself: battery under 10.5 V for 10 s"))
        #expect(await run("land_height_data_lost").notes.contains("height data lost: landing"))
        #expect(await run("land_over_the_ceiling").notes.contains("1.7 m; 0.5 m over the ceiling: landing"))
        #expect(await run("push_down_over_the_ceiling").notes.contains("0.2 m over the ceiling: pushing down"))
        #expect(await run("land_vibration_over_60").notes.contains("vibration over 60 for 1 s: landing"))
        // D89: it rose at 0.41 m/s at 80 %: no longer "no lift" (that cut it in the air); the motor limit lands it instead.
        let heavy = await run("payload_D_80_percent_without_flag")
        #expect(heavy.modesAsked == [2, 2, 9] && heavy.notes.contains("motor output 80 % over the limit for 1 s: landing"))
        // D89: a vibration burst 1 s into a landing, still 0.7 m up and coming down: no touchdown cut until the descent stops.
        let burst = await run("hold_8_vibration_burst_while_landing_in_the_air")
        #expect(burst.notes.last == "STOP: touchdown (vibration 33): motors off")
    }

    @Test func armingIsRefusedForTheSameReasons() async {
        let low = await run("arming_refused_low_battery")
        #expect(low.arms == 0 && low.notes.last == "battery 10.50 V is under 10.9 V: charge it")
        let tilted = await run("arming_refused_not_level")
        #expect(tilted.arms == 0 && tilted.notes.last == "not level: not arming")
        let refused = await run("arming_refused_by_the_controller")
        #expect(refused.notes.last == "arming refused (see the controller lines above)")
        #expect(refused.said.contains("controller: PreArm: test refusal"))
    }

    /// Stage A3.1: with another ground program on the bridge the loop does not even send the arm command.
    @Test func armingIsRefusedWhileAnotherProgramIsOnTheBridge() async {
        let aircraft = StabilizeModel()
        aircraft.refusal = "another ground program is on the bridge: UDP 192.168.2.2:14560 (the port of ground/fly_keys.py)"
        let end = await aircraft.fly([(0.3, "a"), (0.5, "j"), (1.0, "q")])
        #expect(end == .quit)
        #expect(aircraft.arms == 0)
        #expect(aircraft.notes.contains("not arming: another ground program is on the bridge: UDP 192.168.2.2:14560 (the port of ground/fly_keys.py)"))
        #expect(aircraft.maxThrottle == 1000)
    }

    @Test func windowNotInFrontLands() async {
        let aircraft = StabilizeModel()
        let end = await aircraft.fly([(0.3, "a"), (0.5, "j"), (2.0, "<focus lost>"), (5.0, "q")])
        #expect(end == .quit)
        #expect(aircraft.notes.contains("window not in front: landing"))
        #expect(aircraft.cutsWhileArmed.isEmpty)                 // a landing, not a cut
        #expect(aircraft.notes.last == "disarmed")
        // On the ground and disarmed, losing the front does nothing.
        let idle = StabilizeModel()
        _ = await idle.fly([(0.3, "<focus lost>"), (0.5, "q")])
        #expect(!idle.notes.contains { $0.contains("window") })
    }
}

/// A Stabilize aircraft for the checks that have no Python recording: arms and disarms on command, like `Jump` of
/// tools/make_flight_vectors.py. Time is a counter here too.
@FlightActor
final class StabilizeModel: FlightVehicle, FlightInputSource, FlightOutput {
    let clock = ReplayClock()
    var armed = false
    var mode: UInt32? = 0
    var roll = 0.0, pitch = 0.0
    var volt: Double? = 11.9
    var alt: Double? = 100
    var altTime = 0.0
    var climb = 0.0
    var vib: Double? = 6
    var clip = 0
    var out: Int? = 0
    var heartbeatTime = 0.0, receiveTime = 0.0
    var texts: [String] = []
    var reconnects = 0
    var linkName = "model"
    var sticksRead: [Int]? { nil }
    var refusal: String?

    var arms = 0
    var cutsWhileArmed: [Double] = []
    var maxThrottle = 0
    var armedSeconds = 0.0
    var rows: [String] = []
    private var queue: [(at: Double, keys: String)] = []
    private var start = 0.0

    init() { clock.now = 500 }

    func fly(_ keys: [(Double, String)], settings: FlightSettings = { var s = FlightSettings(); s.minVolt = 10.9; return s }()) async -> FlightLoop.End {
        start = clock.now
        var t = clock.now
        for (delay, key) in keys { t += delay; queue.append((t, key)) }
        let clock = self.clock
        return await FlightLoop(vehicle: self, settings: settings, input: self, output: self, clock: { clock.now }).run()
    }

    var notes: [String] {
        var notes: [String] = []
        for row in rows {
            let note = row.split(separator: ",", maxSplits: 16, omittingEmptySubsequences: false).last.map(String.init) ?? ""
            if notes.last != note { notes.append(note) }
        }
        return notes
    }

    func param(_ name: String) async -> Double? { nil }
    func setMode(_ mode: UInt32) { self.mode = mode }
    func arm() { arms += 1; armed = true }
    func disarm() { armed = false }
    func armRefusal() -> String? { refusal }
    func poll() { heartbeatTime = clock.now; receiveTime = clock.now; altTime = clock.now }
    func revive(force: Bool) -> Bool { false }
    func override(roll: Int, pitch: Int, throttle: Int, yaw: Int) throws {
        maxThrottle = max(maxThrottle, throttle)
        if armed { armedSeconds += 0.05 }
    }
    func stop() async {
        if armed { cutsWhileArmed.append(clock.now - start) }
        armed = false
    }
    func release() async {}

    func next(timeout: Double) async -> FlightInput {
        guard let first = queue.first else {
            clock.advance(timeout)
            return clock.now - start > 600 ? FlightInput(interrupt: true) : FlightInput()
        }
        if first.at <= clock.now + timeout {
            clock.now = max(clock.now, first.at)
            queue.removeFirst()
            return first.keys == "<focus lost>" ? FlightInput(focusLost: true) : FlightInput(keys: [first.keys])
        }
        clock.advance(timeout)
        return FlightInput()
    }

    func say(_ text: String) {}
    func showKeys(_ lines: [String]) {}
    func status(_ line: String) {}
    func log(header: String) {}
    func log(row: String) { rows.append(row) }
    func turn(_ snapshot: FlightSnapshot) {}
}
