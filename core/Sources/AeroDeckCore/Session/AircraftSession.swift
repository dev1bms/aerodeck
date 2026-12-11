import Foundation
import Observation

/// Tells the pilot that the aircraft came or went (a system notification in the app).
@MainActor
public protocol AircraftNotifier: AnyObject {
    func aircraftOnline(_ aircraft: FoundAircraft)
    func aircraftOffline(lastSeen: Date?)
}

/// One line of the session's history: when the aircraft was found, how, and when it went.
public struct JournalEntry: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable {
        /// Found and confirmed as the bridge after looking for `searchSeconds`.
        case found(FoundAircraft, searchSeconds: TimeInterval)
        /// First heartbeat of the flight controller on this connection. `uptimeSeconds`: how long the controller
        /// had been running at that moment, by its own clock: the time since power-up.
        case controllerHeard(uptimeSeconds: Double?)
        case lost(reason: String)
        /// Something the pilot should know that is not a loss ("UDP brought no data, using TCP").
        case note(String)
    }

    public var id: Int
    public var date: Date
    public var kind: Kind
}

/// The controller's safety settings being written on the pilot's confirmation (stage A4, decision D65).
public struct SafetyWrite: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        case writing
        /// Every value was read back from the controller as written.
        case done
        case failed(String)
    }
    public var wanted: [String: Double]
    /// The controller's values of these names before the write, as last read (to put them back).
    public var before: [String: Double] = [:]
    /// Names the controller answered with the written value.
    public var confirmed: Set<String> = []
    public var state: State = .writing
    public var startedAt: Date
    public var endedAt: Date?
}

/// A log being copied from the controller's memory card.
public struct LogDownload: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        case running
        case finished
        case failed(String)
    }

    public var id: Int
    public var size: Int
    public var received = 0
    public var startedAt: Date
    public var endedAt: Date?
    public var state: State = .running
    public var file: URL

    public var fraction: Double { size == 0 ? 0 : Double(received) / Double(size) }
    public func bytesPerSecond(at now: Date) -> Double {
        let seconds = (endedAt ?? now).timeIntervalSince(startedAt)
        return seconds > 0.5 ? Double(received) / seconds : 0
    }
}

/// Finder + link + telemetry for one aircraft. It listens, and it asks questions (rates, version, parameters,
/// logs: the list is in `OutboundGate`). It asks the flight controller nothing while that reports armed, or
/// before it has reported disarmed.
@MainActor
@Observable
public final class AircraftSession {
    public enum Phase: Sendable, Equatable {
        /// The pilot switched the link off, or the app is in the background.
        case paused
        case searching(since: Date)
        /// The bridge is confirmed; waiting for the flight controller's heartbeat.
        case connecting(FoundAircraft)
        case online(FoundAircraft)
    }

    public enum RateRequests: Sendable, Equatable {
        case notSent
        /// The controller is armed: the app sends nothing at all while something is flying it.
        case heldWhileArmed
        case sent(times: Int)
        case confirmed
    }

    public enum TransportInUse: String, Sendable { case udp = "UDP", tcp = "TCP" }

    public enum ParameterRead: Sendable, Equatable {
        case idle
        case reading
        case done
    }

    /// Parameters read by name on every connection: what the screens need to explain the readings.
    public static let neededParameters = [
        "SERVO1_FUNCTION", "SERVO2_FUNCTION", "SERVO3_FUNCTION", "SERVO4_FUNCTION", "MOT_PWM_MIN", "MOT_PWM_MAX",
        "MOT_SPIN_ARM", "MOT_SPIN_MIN", "MOT_THST_HOVER", "BATT_LOW_VOLT", "BATT_CRT_VOLT", "BATT_CAPACITY",
        "FRAME_CLASS", "FRAME_TYPE", "LOG_BACKEND_TYPE", "SERIAL1_BAUD", "RC_OVERRIDE_TIME", "FS_GCS_ENABLE",
        // The safety settings of the pre-flight checklist (decision D65).
        "FS_THR_ENABLE", "FENCE_ENABLE", "FENCE_TYPE", "FENCE_AUTOENABLE", "FENCE_ALT_MAX", "FENCE_MARGIN", "FENCE_ACTION", "RTL_ALT_M",
        // K43 (D87): value 2 = the controller sends its own height estimate in VFR_HUD.alt.
        "DEV_OPTIONS",
    ]

    public private(set) var config: FinderConfig
    public let log: OutboundLog

    public private(set) var phase: Phase = .paused
    public private(set) var telemetry = TelemetryState()
    public private(set) var link = LinkStats()
    public private(set) var journal: [JournalEntry] = []
    /// The clock the screen uses for ages ("3 s ago"); moves four times a second while the session runs.
    public private(set) var clock = Date()
    public private(set) var lastSeen: Date?
    /// Why the search has not succeeded yet, in plain words.
    public private(set) var searchNote: String?
    public private(set) var localNetworkDenied = false
    public private(set) var rateRequests: RateRequests = .notSent
    public private(set) var outboundByteCount = 0
    public private(set) var transportInUse: TransportInUse?
    public private(set) var bridgeStats: Timed<BridgeStats>?
    public private(set) var parameterRead: ParameterRead = .idle
    /// True while the list of on-board logs is being asked for.
    public private(set) var listingLogs = false
    public private(set) var download: LogDownload?
    /// The last write of the safety settings on this run, and how it went.
    public private(set) var safetyWrite: SafetyWrite?
    /// "address:port" of the read-only link on the bridge's UDP list (this app), while it is registered there.
    public private(set) var ownBridgeEntry: String?

    @ObservationIgnored private let store: LastAddressStore
    @ObservationIgnored private let notifier: AircraftNotifier?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var nextJournalID = 1
    @ObservationIgnored private var journalSink: ((JournalEntry) -> Void)?
    @ObservationIgnored private var tickSink: ((TelemetryState, LinkStats, Date) -> Void)?
    @ObservationIgnored private var wantAllParameters = false
    @ObservationIgnored private var wantLogList = false
    @ObservationIgnored private var wantDownload: (id: Int, size: Int, file: URL)?
    @ObservationIgnored private var wantCancelDownload = false
    @ObservationIgnored private var wantSafetyWrite: (values: [String: Double], permit: SafetyWritePermit)?
    @ObservationIgnored private var safetyPermit: SafetyWritePermit?

    public init(config: FinderConfig = .aircraft, store: LastAddressStore, notifier: AircraftNotifier? = nil, log: OutboundLog) {
        self.config = config
        self.store = store
        self.notifier = notifier
        self.log = log
    }

    /// Called for every journal entry (the app appends them to a file).
    public func onJournal(_ sink: @escaping (JournalEntry) -> Void) { journalSink = sink }
    /// Called four times a second while a connection is open (the flight recorder listens here).
    public func onTick(_ sink: @escaping (TelemetryState, LinkStats, Date) -> Void) { tickSink = sink }

    public var isRunning: Bool { task != nil }

    public var aircraft: FoundAircraft? {
        switch phase {
        case .connecting(let found), .online(let found): found
        default: nil
        }
    }

    public var isOnline: Bool {
        if case .online = phase { return true }
        return false
    }

    /// True when questions may be sent: online, a fresh heartbeat, and it says disarmed.
    public var mayAsk: Bool {
        guard isOnline, let heartbeat = telemetry.heartbeat, heartbeat.isFresh(at: clock) else { return false }
        return !heartbeat.value.isArmed
    }

    public func start() {
        guard task == nil else { return }
        task = Task { [weak self] in await self?.run() }
    }

    public func stop() {
        task?.cancel()
        task = nil
        phase = .paused
        transportInUse = nil
    }

    /// Changes how the aircraft is reached (transport, fixed address). A running session starts again with it.
    public func reconfigure(_ change: (inout FinderConfig) -> Void) {
        var new = config
        change(&new)
        guard new != config else { return }
        config = new
        if task != nil {
            stop()
            start()
        }
    }

    // MARK: Questions the pilot asks from the screen (sent only while disarmed)

    public func readAllParameters() { wantAllParameters = true }
    public func refreshLogList() { wantLogList = true }
    public func downloadLog(id: Int, size: Int, to file: URL) { wantDownload = (id, size, file) }
    public func cancelDownload() { wantCancelDownload = true }
    /// Writes the controller's safety settings the pilot confirmed (decision D65). `permit` must have been opened by
    /// the pilot's confirmation for exactly these values; it is closed when the writing ends, whatever the result.
    /// Sent only while a fresh heartbeat says disarmed; each value is read back; the write stops if the aircraft arms.
    public func applySafetySettings(_ values: [String: Double], permit: SafetyWritePermit) {
        guard mayAsk else {
            permit.close()
            safetyWrite = SafetyWrite(wanted: values, state: .failed("not written: the controller is not heard, or it may be armed"), startedAt: Date(), endedAt: Date())
            return
        }
        wantSafetyWrite = (values, permit)
        var before: [String: Double] = [:]
        for name in values.keys { if let v = telemetry.parameters[name] { before[name] = Double(v) } }
        safetyWrite = SafetyWrite(wanted: values, before: before, startedAt: Date())
    }

    // MARK: The loop: look, connect, listen, lose, look again

    private func run() async {
        var udpFailures = 0
        while !Task.isCancelled {
            let config = self.config
            let finder = AircraftFinder(config: config, log: log)
            let searchStarted = Date()
            phase = .searching(since: searchStarted)
            var found: FoundAircraft?
            while found == nil, !Task.isCancelled {
                switch await finder.searchOnce(lastAddress: store.load()) {
                case .found(let aircraft):
                    found = aircraft
                case .notFound(let reason, let denied):
                    searchNote = reason
                    localNetworkDenied = denied
                    clock = Date()
                    try? await Task.sleep(for: .seconds(config.retryInterval))
                }
            }
            guard let found, !Task.isCancelled else { break }
            searchNote = nil
            localNetworkDenied = false
            if found.route != .direct, found.route != .manual { store.save(found.address) }
            note(.found(found, searchSeconds: found.foundAt.timeIntervalSince(searchStarted)))
            notifier?.aircraftOnline(found)
            phase = .connecting(found)

            let useUDP = config.transport == .udp || (config.transport == .automatic && udpFailures < 2)
            let result = await listen(to: found, config: config, udp: useUDP)
            guard !Task.isCancelled else { break }
            transportInUse = nil
            if useUDP {
                udpFailures = result.heard ? 0 : udpFailures + 1
                if !result.heard, config.transport == .automatic, udpFailures == 2 {
                    note(.note("UDP brought no data twice: using TCP"))
                }
            }
            note(.lost(reason: result.reason))
            notifier?.aircraftOffline(lastSeen: lastSeen)
        }
    }

    private enum Input: Sendable {
        case channel(TCPChannel.Event)
        case tick
        case registered(Bool, String)
        case stats(BridgeStats?)
    }

    /// Holds the MAVLink connection until it is lost; returns why, and whether any data arrived.
    private func listen(to found: FoundAircraft, config: FinderConfig, udp: Bool) async -> (reason: String, heard: Bool) {
        let udpChannel = udp ? UDPChannel(host: found.address, port: config.udpPort, log: log) : nil
        let channel: any ByteChannel = udpChannel ?? TCPChannel(host: found.address, port: config.mavlinkPort, log: log)
        let (inputs, continuation) = AsyncStream<Input>.makeStream(bufferingPolicy: .unbounded)
        let reader = Task {
            for await event in channel.events() { continuation.yield(.channel(event)) }
            continuation.finish()
        }
        let ticker = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                continuation.yield(.tick)
            }
        }
        var helpers: [Task<Void, Never>] = []
        var registeredAddress: String?
        defer {
            ownBridgeEntry = nil
            if let client = registeredAddress {
                // Off the bridge's UDP list again (it would keep sending to a closed port until it restarts).
                let log = self.log, host = found.address, port = config.httpPort
                Task.detached { _ = await BridgeClient.forgetUDPClient(client: client, host: host, port: port, log: log) }
            }
            reader.cancel()
            ticker.cancel()
            helpers.forEach { $0.cancel() }
            continuation.finish()
            channel.close()
            finishDownload(failed: "the link was lost")
            safetyPermit?.close()
            safetyPermit = nil
            if var current = safetyWrite, current.state == .writing {
                current.state = .failed("the link was lost before every value was read back")
                current.endedAt = Date()
                safetyWrite = current
            }
            listingLogs = false
        }

        var parser = MAVLinkParser()
        var sequence: UInt8 = 0
        var ready = false
        var heardController = false
        var heardAnything = false
        var uptimeNoted = false
        let opened = Date()
        var lastHeartbeatSent = Date.distantPast
        var lastRateRequest = Date.distantPast
        var lastStats = Date.distantPast
        var statsRunning = false
        var versionAsked = 0
        var lastVersionAsk = Date.distantPast
        var parameterQueue = Self.neededParameters
        var parameterTries: [String: Int] = [:]
        var listAsked = 0
        var listAskedAt = Date.distantPast
        var allParametersAskedAt: Date?
        var lastParameterCount = 0
        var downloadFile: FileHandle?
        var downloadExpected = 0
        var windowEnd = 0
        var lastDownloadData = Date.distantPast
        var safetySentAt: [String: Date] = [:]
        var safetyHeld: [String: Float] = [:]
        var safetyTries: [String: Int] = [:]
        link = LinkStats()
        rateRequests = .notSent
        transportInUse = udp ? .udp : .tcp
        parameterRead = .idle
        let acksBefore = telemetry.intervalAcks.total

        func send(_ message: OutboundMessage) {
            guard let approved = try? OutboundGate.approve(message, sequence: sequence) else { return }
            sequence &+= 1
            channel.send(approved)
            outboundByteCount = log.byteCount
        }

        func requestRates(_ controller: ControllerID) {
            for rate in TelemetryRates.requested {
                send(.setMessageInterval(messageID: rate.messageID, intervalMicroseconds: rate.intervalMicroseconds,
                                         targetSystem: controller.system, targetComponent: controller.component))
            }
        }

        func requestLogData(_ controller: ControllerID) {
            guard let download, download.state == .running else { return }
            let remaining = download.size - downloadExpected
            guard remaining > 0 else { return }
            // A window at a time: a lost packet costs at most this much to ask for again.
            let count = min(remaining, 90 * 64)
            send(.logRequestData(id: UInt16(download.id), offset: UInt32(downloadExpected), count: UInt32(count),
                                 targetSystem: controller.system, targetComponent: controller.component))
            windowEnd = downloadExpected + count
            lastDownloadData = Date()
        }

        func endSafetyWrite(_ state: SafetyWrite.State, at now: Date) {
            safetyPermit?.close()
            safetyPermit = nil
            guard var current = safetyWrite, current.state == .writing else { return }
            current.state = state
            current.endedAt = now
            safetyWrite = current
            switch state {
            case .done:
                let names = current.wanted.keys.sorted()
                note(.note("safety settings written and read back: " + names.map { "\($0)=\(Preflight.fmtValue(current.wanted[$0] ?? 0))" }.joined(separator: ", ")
                           + "; before: " + names.map { "\($0)=\(current.before[$0].map(Preflight.fmtValue) ?? "?")" }.joined(separator: ", ")))
            case .failed(let why): note(.note("safety settings NOT completed: \(why)"))
            case .writing: break
            }
        }

        for await input in inputs {
            if Task.isCancelled { return ("stopped", heardAnything) }
            let now = Date()
            switch input {
            case .channel(.ready):
                ready = true
                if let udpChannel {
                    // Tell the bridge where to send. Its web server is asked, not the flight controller: this
                    // works the same while the aircraft is armed.
                    guard let local = udpChannel.localEndpoint() else { return ("this device has no address on the aircraft's network", false) }
                    registeredAddress = "\(local.address):\(local.port)"
                    ownBridgeEntry = registeredAddress
                    let log = self.log
                    helpers.append(Task {
                        let result = await BridgeClient.addUDPClient(ip: local.address, port: local.port, host: found.address, port: config.httpPort, log: log)
                        switch result {
                        case .success: continuation.yield(.registered(true, ""))
                        case .failure(let error): continuation.yield(.registered(false, "\(error)"))
                        }
                    })
                }
            case .registered(let ok, let why):
                outboundByteCount = log.byteCount
                if !ok { return ("the bridge did not accept the UDP address (\(why))", false) }
            case .stats(let stats):
                statsRunning = false
                outboundByteCount = log.byteCount
                if let stats { bridgeStats = Timed(stats, at: now) }
            case .channel(.waiting(let reason, let denied, _)):
                searchNote = reason
                localNetworkDenied = denied
            case .channel(.data(let data)):
                heardAnything = true
                link.noteBytes(data.count, at: now)
                lastSeen = now
                for frame in parser.feed(data) {
                    link.noteFrame(frame, at: now)
                    guard let message = MAVMessage(frame: frame) else { continue }
                    if case .paramValue(let p) = message, frame.componentID == 1, var current = safetyWrite, current.state == .writing,
                       let wanted = current.wanted[p.name], let sent = safetySentAt[p.name], now >= sent {
                        // The controller answers a PARAM_SET with the value it now holds. Another value may be the
                        // answer to an earlier read still on its way: the value is sent again, three times at most.
                        if abs(Double(p.value) - wanted) <= max(0.001, abs(wanted) * 1e-5) {
                            current.confirmed.insert(p.name)
                            safetyWrite = current
                            if current.confirmed.count == current.wanted.count { endSafetyWrite(.done, at: now) }
                        } else {
                            safetyHeld[p.name] = p.value
                        }
                    }
                    if case .logData(let piece) = message, frame.componentID == 1 {
                        guard var current = download, current.state == .running, Int(piece.id) == current.id, let handle = downloadFile else { continue }
                        // Only the piece that continues the file is kept; anything else is asked for again.
                        guard Int(piece.offset) == downloadExpected, !piece.bytes.isEmpty else { continue }
                        try? handle.write(contentsOf: Data(piece.bytes))
                        downloadExpected += piece.bytes.count
                        current.received = downloadExpected
                        lastDownloadData = now
                        download = current
                        if downloadExpected < current.size, piece.bytes.count == 90, downloadExpected >= windowEnd,
                           let controller = telemetry.controller, telemetry.isArmed == false {
                            requestLogData(controller)      // the window is complete: the next one at once
                        }
                        if downloadExpected >= current.size || piece.bytes.count < 90 {
                            try? handle.close()
                            downloadFile = nil
                            current.state = .finished
                            current.endedAt = now
                            download = current
                            if let controller = telemetry.controller {
                                send(.logRequestEnd(targetSystem: controller.system, targetComponent: controller.component))
                            }
                        }
                        continue
                    }
                    telemetry.apply(message, from: frame, at: now)
                    if case .logEntry = message { listingLogs = false }
                    if case .heartbeat = message, telemetry.heartbeat?.at == now {
                        link.noteHeartbeat(at: now)
                        if !heardController {
                            heardController = true
                            phase = .online(found)
                        }
                    }
                    if heardController, !uptimeNoted, let uptime = telemetry.controllerUptime, uptime.at == now {
                        uptimeNoted = true
                        note(.controllerHeard(uptimeSeconds: Double(uptime.value) / 1000))
                    }
                }
                link.checksumFailures = parser.counters.checksumFailures
            case .channel(.closed(let reason)):
                return (reason, heardAnything)
            case .tick:
                clock = now
                tickSink?(telemetry, link, now)
                guard ready else {
                    if now.timeIntervalSince(opened) > config.silenceLimit { return ("the MAVLink port did not answer", heardAnything) }
                    continue
                }
                if udp, !heardAnything, now.timeIntervalSince(opened) > 4 { return ("no telemetry arrived by UDP", false) }
                if now.timeIntervalSince(link.lastByteAt ?? opened) > config.silenceLimit {
                    return ("no data for \(Int(config.silenceLimit)) s", heardAnything)
                }
                // Silent until the controller itself says "disarmed", and silent again the moment it says "armed"
                // or stops talking: while something may be flying the aircraft, this app only listens.
                guard heardController, let controller = telemetry.controller, let heartbeat = telemetry.heartbeat,
                      heartbeat.isFresh(at: now) else { continue }
                guard !heartbeat.value.isArmed else {
                    if rateRequests == .notSent { rateRequests = .heldWhileArmed }
                    if wantSafetyWrite != nil || safetyWrite?.state == .writing {
                        wantSafetyWrite?.permit.close()
                        wantSafetyWrite = nil
                        endSafetyWrite(.failed("stopped: the aircraft was armed"), at: now)
                    }
                    if download?.state == .running {
                        try? downloadFile?.close()
                        downloadFile = nil
                        finishDownload(failed: "stopped: the aircraft was armed")
                    }
                    continue
                }
                if now.timeIntervalSince(lastHeartbeatSent) >= 1 {
                    send(.heartbeat)
                    lastHeartbeatSent = now
                }

                // 1. The telemetry rates.
                if telemetry.intervalAcks.total - acksBefore >= TelemetryRates.requested.count, rateRequests != .notSent, rateRequests != .heldWhileArmed {
                    rateRequests = .confirmed
                }
                switch rateRequests {
                case .confirmed:
                    break
                case .notSent, .heldWhileArmed:
                    requestRates(controller)
                    rateRequests = .sent(times: 1)
                    lastRateRequest = now
                    continue
                case .sent(let times):
                    if times < 3, now.timeIntervalSince(lastRateRequest) > 2 {
                        requestRates(controller)
                        rateRequests = .sent(times: times + 1)
                        lastRateRequest = now
                    }
                    if times < 3, now.timeIntervalSince(lastRateRequest) < 1 { continue }
                }

                // 2. A log download in progress owns the link's spare capacity: nothing else is asked meanwhile.
                if wantCancelDownload {
                    wantCancelDownload = false
                    if download?.state == .running {
                        try? downloadFile?.close()
                        downloadFile = nil
                        send(.logRequestEnd(targetSystem: controller.system, targetComponent: controller.component))
                        finishDownload(failed: "cancelled")
                    }
                }
                if let wanted = wantDownload, download?.state != .running {
                    wantDownload = nil
                    try? FileManager.default.createDirectory(at: wanted.file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    FileManager.default.createFile(atPath: wanted.file.path, contents: nil)
                    if let handle = try? FileHandle(forWritingTo: wanted.file) {
                        downloadFile = handle
                        downloadExpected = 0
                        download = LogDownload(id: wanted.id, size: wanted.size, startedAt: now, file: wanted.file)
                        requestLogData(controller)
                    } else {
                        download = LogDownload(id: wanted.id, size: wanted.size, startedAt: now, endedAt: now, state: .failed("the file could not be created"), file: wanted.file)
                    }
                }
                if download?.state == .running {
                    // A full window arrived, or the stream stopped: ask from where the file ends.
                    if now.timeIntervalSince(lastDownloadData) > 0.75 { requestLogData(controller) }
                    continue
                }

                // 3. Who are you.
                if telemetry.version == nil, versionAsked < 3, now.timeIntervalSince(lastVersionAsk) > 2 {
                    send(.requestMessage(messageID: MAVLinkDialect.autopilotVersion, targetSystem: controller.system, targetComponent: controller.component))
                    versionAsked += 1
                    lastVersionAsk = now
                    continue
                }

                // 3b. The safety settings the pilot confirmed (decision D65): one PARAM_SET per tick, each read back,
                // three tries each. Reaching this line means a fresh heartbeat says disarmed.
                if let wanted = wantSafetyWrite {
                    wantSafetyWrite = nil
                    safetyPermit?.close()
                    safetyPermit = wanted.permit
                    safetySentAt = [:]
                    safetyTries = [:]
                    safetyHeld = [:]
                    if safetyWrite?.state != .writing {
                        var before: [String: Double] = [:]
                        for name in wanted.values.keys { if let v = telemetry.parameters[name] { before[name] = Double(v) } }
                        safetyWrite = SafetyWrite(wanted: wanted.values, before: before, startedAt: now)
                    }
                }
                if let permit = safetyPermit, let current = safetyWrite, current.state == .writing {
                    let pending = current.wanted.keys.sorted().filter { !current.confirmed.contains($0) }
                    if let name = pending.first(where: { now.timeIntervalSince(safetySentAt[$0] ?? .distantPast) > 1.5 }) {
                        guard safetyTries[name, default: 0] < 3 else {
                            endSafetyWrite(.failed(safetyHeld[name].map { "the controller holds \(name) = \(Preflight.fmtValue(Double($0))), not \(Preflight.fmtValue(current.wanted[name] ?? 0))" }
                                                   ?? "the controller did not confirm \(name)"), at: now)
                            continue
                        }
                        do {
                            let approved = try OutboundGate.approve(safety: name, value: current.wanted[name] ?? 0, targetSystem: controller.system,
                                                                    targetComponent: controller.component, sequence: sequence, permit: permit,
                                                                    controllerDisarmed: true, at: now)
                            sequence &+= 1
                            channel.send(approved)
                            outboundByteCount = log.byteCount
                            safetySentAt[name] = now
                            safetyTries[name, default: 0] += 1
                        } catch {
                            endSafetyWrite(.failed("the confirmation expired or did not cover \(name); nothing more was written"), at: now)
                        }
                        continue
                    }
                }

                // 4. The parameters the screens need, one question per tick; three tries each.
                if wantAllParameters {
                    wantAllParameters = false
                    send(.paramRequestList(targetSystem: controller.system, targetComponent: controller.component))
                    allParametersAskedAt = now
                    lastParameterCount = telemetry.parameters.count
                    parameterRead = .reading
                    continue
                }
                if let asked = allParametersAskedAt {
                    // The whole list is streaming: wait until it is complete or has stopped growing for 3 s.
                    if telemetry.parameters.count != lastParameterCount {
                        lastParameterCount = telemetry.parameters.count
                        allParametersAskedAt = now
                    }
                    if let total = telemetry.parameterCount, telemetry.parameters.count >= total {
                        allParametersAskedAt = nil
                        parameterRead = .done
                    } else if now.timeIntervalSince(asked) > 3 {
                        allParametersAskedAt = nil
                        parameterRead = .done
                    }
                    continue
                }
                parameterQueue.removeAll { telemetry.parameters[$0] != nil }
                if let name = parameterQueue.first {
                    parameterQueue.removeFirst()
                    let tries = parameterTries[name, default: 0] + 1
                    parameterTries[name] = tries
                    if tries < 3 { parameterQueue.append(name) }
                    send(.paramRequestRead(name: name, targetSystem: controller.system, targetComponent: controller.component))
                    continue
                }

                // 5. The list of on-board logs: once per connection, and when the pilot asks.
                if wantLogList || (listAsked == 0 && now.timeIntervalSince(opened) > 3) || (listingLogs && listAsked < 3 && now.timeIntervalSince(listAskedAt) > 3) {
                    if wantLogList { listAsked = 0; telemetry.forgetLogs() }
                    wantLogList = false
                    listingLogs = true
                    listAsked += 1
                    listAskedAt = now
                    send(.logRequestList(targetSystem: controller.system, targetComponent: controller.component))
                    continue
                }
                if listingLogs, listAsked >= 3, now.timeIntervalSince(listAskedAt) > 3 { listingLogs = false }

                // 6. The bridge's own counters, every five seconds.
                if !statsRunning, now.timeIntervalSince(lastStats) > 5 {
                    statsRunning = true
                    lastStats = now
                    let log = self.log
                    helpers.append(Task {
                        let result = await BridgeClient.stats(host: found.address, port: config.httpPort, log: log)
                        continuation.yield(.stats(try? result.get()))
                    })
                    helpers.removeAll { $0.isCancelled }
                }
            }
        }
        return ("stopped", heardAnything)
    }

    private func finishDownload(failed reason: String) {
        guard var current = download, current.state == .running else { return }
        current.state = .failed(reason)
        current.endedAt = Date()
        download = current
    }

    private func note(_ kind: JournalEntry.Kind) {
        let entry = JournalEntry(id: nextJournalID, date: Date(), kind: kind)
        nextJournalID += 1
        journal.append(entry)
        if journal.count > 200 { journal.removeFirst(journal.count - 200) }
        journalSink?(entry)
    }
}
