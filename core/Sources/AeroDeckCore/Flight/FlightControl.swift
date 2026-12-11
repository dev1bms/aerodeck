import Foundation
import Observation

// TAKING THE CONTROLS AND GIVING THEM BACK: what `main()` of `ground/fly_keys.py` does around `fly()`, for the app.
//
// The order is fixed, and each step must succeed before the next:
//   1. the read-only link is paused (one program talks to the controller at a time);
//   2. the bridge is asked who is connected to it: anybody else (ground/fly_keys.py, a second ground station) = stop here;
//   3. only then the fly permission is turned on; it lives in this object and is never stored;
//   4. the flight link is opened (UDP, TCP after 3 s of nothing), the controller's heartbeat awaited;
//   5. a controller that is already ARMED is left alone;
//   6. the flight loop runs until q (disarmed) or until the app ends (then: STOP first);
//   7. the link is closed, the bridge's list cleaned, the permission turned off, the read-only link started again.

/// Lines and readings of the flight loop, on their way to the screen.
@FlightActor
final class FlightConsole: FlightOutput {
    enum Event: Sendable {
        case step(String)
        case say(String)
        case keys([String])
        case status(String)
        case turn(FlightSnapshot)
        case flying(link: String, endpoint: String?, udp: Bool)
    }

    private let continuation: AsyncStream<Event>.Continuation
    private let file: FlightLogFile

    init(_ continuation: AsyncStream<Event>.Continuation, file: FlightLogFile) {
        self.continuation = continuation
        self.file = file
    }

    func send(_ event: Event) { continuation.yield(event) }
    func say(_ text: String) { continuation.yield(.say(text)) }
    func showKeys(_ lines: [String]) { continuation.yield(.keys(lines)) }
    func status(_ line: String) { continuation.yield(.status(line)) }
    func log(header: String) { file.write(line: header) }
    func log(row: String) { file.write(line: row) }
    func turn(_ snapshot: FlightSnapshot) { continuation.yield(.turn(snapshot)) }
}

@FlightActor
enum FlightRun {
    struct Outcome: Sendable {
        var end: FlightLoop.End?
        var failure: String?
        var endpoint: String?
    }

    static func execute(target: FlightControl.Target, settings: FlightSettings, permit: FlightPermit, keys: FlightKeyQueue, log: OutboundLog,
                        console: FlightConsole) async -> Outcome {
        let drone = FlightDrone(link: target.link, permit: permit, makeTransport: { udp in
            udp ? ChannelTransport(udp: UDPChannel(host: target.host, port: target.udpPort, log: log, localPort: target.localUDPPort))
                : ChannelTransport(channel: TCPChannel(host: target.host, port: target.tcpPort, log: log))
        }, now: FlightClock.uptime, sleep: FlightClock.sleep, extraRates: settings.direct && settings.hold ? TelemetryRates.flightExtra : [])
        drone.onNote = { console.say($0) }
        console.send(.step("waiting for the flight controller's heartbeat"))
        guard await drone.connect() else {
            drone.close()
            return Outcome(failure: "no heartbeat from the flight controller: is the battery on and this Mac on the aircraft's Wi-Fi?", endpoint: drone.localEndpoint)
        }
        let t = FlightClock.uptime()
        while FlightClock.uptime() - t < 1.5 { drone.poll(); await FlightClock.sleep(0.05) }
        if drone.armed {
            let endpoint = drone.localEndpoint
            drone.close()
            return Outcome(failure: "the controller is ARMED: not touching it", endpoint: endpoint)
        }
        console.send(.flying(link: drone.linkName, endpoint: drone.localEndpoint, udp: drone.udp))
        let loop = FlightLoop(vehicle: drone, settings: settings, input: keys, output: console, clock: FlightClock.uptime)
        let end = await loop.run()
        let endpoint = drone.localEndpoint
        drone.close()
        return Outcome(end: end, endpoint: endpoint)
    }
}

@MainActor
@Observable
public final class FlightControl {
    /// Where the aircraft is.
    public struct Target: Sendable, Equatable {
        public var host: String
        public var httpPort: UInt16
        public var udpPort: UInt16
        public var tcpPort: UInt16
        public var link: FlightDrone.LinkChoice
        /// The port the flight link sends from: one entry in the bridge's list, next to 14560 of ground/fly_keys.py.
        public var localUDPPort: UInt16?

        public init(host: String, httpPort: UInt16 = 80, udpPort: UInt16 = 14550, tcpPort: UInt16 = 5760, link: FlightDrone.LinkChoice = .auto,
                    localUDPPort: UInt16? = 14561) {
            self.host = host; self.httpPort = httpPort; self.udpPort = udpPort; self.tcpPort = tcpPort; self.link = link; self.localUDPPort = localUDPPort
        }
    }

    public enum Phase: Sendable, Equatable {
        /// Read-only, as the app always was.
        case off
        /// On the way: the text says which step.
        case taking(String)
        /// The flight loop runs; `snapshot` says whether the motors are armed.
        case flying
        /// The loop has ended; cleaning up.
        case leaving
    }

    public struct Line: Sendable, Equatable, Identifiable {
        public var id: Int
        public var date: Date
        public var text: String
    }

    public private(set) var phase: Phase = .off
    public private(set) var snapshot = FlightSnapshot()
    /// What fly_keys.py prints above its status line: the controller's texts and the program's own remarks.
    public private(set) var lines: [Line] = []
    public private(set) var statusLine = ""
    /// Why the controls were not taken, or how the last run ended.
    public private(set) var lastResult: String?
    /// The other programs on the bridge, by its last answer (empty = this app alone).
    public private(set) var others: [String] = []
    public private(set) var keyLines: [String] = []
    public private(set) var linkName = ""
    /// "address:port" the flight link sends from (UDP): its entry in the bridge's list.
    public private(set) var ownEndpoint: String?
    public private(set) var lastLog: URL?
    /// The options of the next run; used as `clamped()`.
    public var settings = FlightSettings()

    @ObservationIgnored public let keys = FlightKeyQueue()
    @ObservationIgnored public let permit = FlightPermit()
    @ObservationIgnored private let log: OutboundLog
    @ObservationIgnored private let logDirectory: URL
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var nextLine = 1
    @ObservationIgnored private var pause: (@MainActor () async -> Void)?
    @ObservationIgnored private var resume: (@MainActor () -> Void)?
    @ObservationIgnored private var finished: (@MainActor (URL) -> Void)?
    /// nil when the controller has just said (fresh heartbeat) that it is disarmed; otherwise why the bridge's list
    /// must not be cleared. Without it the list is never cleared.
    @ObservationIgnored private var mayClearBridge: (@MainActor () -> String?)?

    /// `logDirectory`: where the CSV logs of the flights go (the columns of fly_keys.py).
    public init(log: OutboundLog, logDirectory: URL) {
        self.log = log
        self.logDirectory = logDirectory
    }

    /// `pause` stops the read-only link and returns when it is closed; `resume` starts it again; `finished` gets
    /// the CSV log of a run.
    public func connect(pause: @escaping @MainActor () async -> Void, resume: @escaping @MainActor () -> Void, finished: @escaping @MainActor (URL) -> Void,
                        mayClearBridge: (@MainActor () -> String?)? = nil) {
        self.pause = pause
        self.resume = resume
        self.finished = finished
        self.mayClearBridge = mayClearBridge
    }

    public var isOff: Bool { phase == .off }
    public var isFlying: Bool { phase == .flying }
    /// The loop runs and the controller says its motors are armed.
    public var isArmed: Bool { phase == .flying && snapshot.armed }

    // MARK: The pilot's actions

    /// The pilot's click on "Take the controls". Nothing else calls this.
    public func take(_ target: Target) {
        guard phase == .off else { return }
        let settings = self.settings.clamped()
        if let refusal = settings.refusal { lastResult = refusal; return }
        lastResult = nil
        lines = []
        statusLine = ""
        snapshot = FlightSnapshot()
        keyLines = FlightKeys.lines(settings)
        phase = .taking("pausing the read-only link")
        task = Task { [weak self] in await self?.run(target, settings) }
    }

    /// A key typed while the window is in front. Ignored unless the flight loop runs.
    public func key(_ characters: String) {
        guard phase == .flying else { return }
        keys.press(characters)
    }

    /// The STOP button: the b key. Motors off at once, the aircraft drops.
    public func stopNow() {
        guard phase == .flying else { return }
        keys.pressStop()
    }

    /// Ctrl-C: motors off (zero throttle and forced disarm), then the controls are given back.
    public func interrupt() {
        guard phase == .flying else { return }
        keys.interrupt()
    }

    /// Gives the controls back: the q key, which only works while disarmed.
    public func leave() { key("q") }

    /// The window is no longer in front: a flying aircraft lands. `reason` for the pilot (iPhone: "screen locked", "call").
    public func windowLostFocus(reason: String? = nil) {
        guard phase == .flying else { return }
        keys.focusLost(reason: reason)
    }

    /// The iPhone's touch sticks, each -1...1 (see `TouchSticks`). Send one at least every 0.1 s while a finger is down
    /// and a centred one when it lifts; older than 0.3 s counts as centred. Ignored unless the flight loop runs.
    public func sticks(roll: Double, pitch: Double, yaw: Double, vertical: Double) {
        guard phase == .flying else { return }
        keys.sticks(TouchSticks(roll: roll, pitch: pitch, yaw: yaw, vertical: vertical, at: FlightClock.uptime()))
    }

    /// The app is ending: STOP (zero throttle and forced disarm, as Ctrl-C in fly_keys.py), then wait for the clean-up.
    public func shutdown() async {
        guard phase != .off else { return }
        keys.interrupt()
        await task?.value
    }

    // MARK: The run

    private func add(_ text: String) {
        lines.append(Line(id: nextLine, date: Date(), text: text))
        nextLine += 1
        if lines.count > 300 { lines.removeFirst(lines.count - 300) }
    }

    private func end(_ result: String?, endpoint: String? = nil, target: Target) async {
        phase = .leaving
        if let endpoint { _ = await BridgeClient.forgetUDPClient(client: endpoint, host: target.host, port: target.httpPort, log: log) }
        permit.turnOff()
        others = []
        lastResult = result
        if let result { add(result) }
        phase = .off
        task = nil
        resume?()
    }

    /// Asks the bridge who is connected and tells the permit. Returns false when the bridge did not answer.
    private func askBridge(_ target: Target) async -> Bool {
        guard case .success(let stats) = await BridgeClient.stats(host: target.host, port: target.httpPort, timeout: 2, log: log) else { return false }
        permit.note(BridgeOccupancy(udpClients: stats.udpClientAddresses, tcpClients: stats.tcpClients, at: Date()))
        others = (try? permit.others()) ?? []
        return true
    }

    /// K23 / D63: other entries on the bridge's list. Entries of programs that have ended are cleared when the
    /// controller has just said it is disarmed; the list is then watched for 3 s and every running program shows up
    /// again. Returns nil when only this app is left, otherwise why the controls are refused.
    private func recoverBridge(_ target: Target) async -> String? {
        guard case .success(let stats) = await BridgeClient.stats(host: target.host, port: target.httpPort, timeout: 2, log: log) else {
            return FlightRefusal.bridgeNotAsked.explanation
        }
        phase = .taking("looking at the other addresses on the bridge's list")
        let entries = await BridgeRecovery.classify(stats.udpClientAddresses, own: [], deviceAddresses: BridgeRecovery.deviceAddresses(),
                                                    portInUse: { await BridgeRecovery.udpPortInUse($0) })
        let running = entries.filter { $0.verdict == .aliveOnThisDevice }
        if !running.isEmpty {
            return "another ground program is running on this device: \(running.map(\.description).joined(separator: ", ")). Close it, then take the controls again"
        }
        if stats.tcpClients > 0 {
            return "\(stats.tcpClients) TCP connection\(stats.tcpClients == 1 ? "" : "s") on the bridge (QGroundControl or another ground program): close it"
        }
        guard let mayClear = mayClearBridge else {
            return "another ground program is on the bridge: \(entries.map(\.description).joined(separator: ", "))"
        }
        add("bridge list: \(entries.map(\.description).joined(separator: ", ")); clearing it and watching for 3 s")
        phase = .taking("clearing the bridge's list and watching it for 3 s")
        switch await BridgeRecovery.clearAndWatch(host: target.host, port: target.httpPort, own: [], watch: 3, mayClear: mayClear, log: log) {
        case .failure(let refusal):
            return refusal.explanation
        case .success(let back) where !back.isEmpty:
            return "another ground program is running: \(back.map { "UDP \($0)" }.joined(separator: ", ")) came back on the bridge's list within 3 s. Close it, then take the controls again"
        case .success:
            add("bridge list cleared: \(entries.count) old address\(entries.count == 1 ? "" : "es") of ended programs removed, nothing came back")
            return nil
        }
    }

    private func run(_ target: Target, _ settings: FlightSettings) async {
        await pause?()
        try? await Task.sleep(for: .milliseconds(300))

        // Who is on the bridge? The read-only link's own entry needs a moment to go; five seconds, then it is "somebody".
        phase = .taking("asking the bridge who is connected to it")
        var refusal: FlightRefusal? = .bridgeNotAsked
        for attempt in 0..<10 {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(500)) }
            guard await askBridge(target) else { refusal = .bridgeNotAsked; continue }
            do { try permit.turnOn(); refusal = nil } catch { refusal = error }
            if refusal == nil { break }
        }
        if case .anotherProgramOnTheBridge = refusal, let why = await recoverBridge(target) {
            await end("controls NOT taken: \(why)", target: target)
            return
        }
        if case .anotherProgramOnTheBridge = refusal {
            // The list was cleared and nothing came back: ask again.
            refusal = .bridgeNotAsked
            if await askBridge(target) { do { try permit.turnOn(); refusal = nil } catch { refusal = error } }
        }
        if let refusal {
            await end("controls NOT taken: \(refusal.explanation)", target: target)
            return
        }

        let file = FlightLogFile(directory: logDirectory, dry: settings.dry)
        let (events, continuation) = AsyncStream<FlightConsole.Event>.makeStream(bufferingPolicy: .unbounded)
        let permit = self.permit, keys = self.keys, log = self.log
        let flight = Task { @FlightActor in
            let outcome = await FlightRun.execute(target: target, settings: settings, permit: permit, keys: keys, log: log,
                                                  console: FlightConsole(continuation, file: file))
            continuation.finish()
            return outcome
        }

        var endpoint: String?
        var watcher: Task<Void, Never>?
        for await event in events {
            switch event {
            case .step(let text): phase = .taking(text)
            case .say(let text): add(text)
            case .keys(let lines): keyLines = lines
            case .status(let line): statusLine = line
            case .turn(let new):
                let disarmedNow = snapshot.armed && !new.armed
                snapshot = new
                if disarmedNow { Task { _ = await self.askBridge(target) } }
            case .flying(let link, let own, _):
                linkName = link; endpoint = own; ownEndpoint = own
                phase = .flying
                // While disarmed the bridge is asked every two seconds who is connected; never while armed (air time).
                watcher = Task { [weak self] in
                    while !Task.isCancelled {
                        guard let self else { return }
                        if !self.snapshot.armed { _ = await self.askBridge(target) }
                        try? await Task.sleep(for: .seconds(2))
                    }
                }
            }
        }
        watcher?.cancel()
        let outcome = await flight.value
        file.close()
        var result: String?
        if let failure = outcome.failure {
            result = "controls NOT taken: \(failure)"
            try? FileManager.default.removeItem(at: file.url)
        } else {
            switch outcome.end {
            case .refused(let text): result = "controls NOT taken: \(text)"; try? FileManager.default.removeItem(at: file.url)
            case .interrupted: result = "stopped: motors off, controls given back"
            default: result = "controls given back"
            }
            if case .refused = outcome.end {} else {
                lastLog = file.url
                finished?(file.url)
            }
        }
        await end(result, endpoint: outcome.endpoint ?? endpoint, target: target)
    }
}
