import Foundation
import AeroDeckCore
import AeroDeckFake

// aerodeck fake [--scenario bench|hover|flaky|flight] [--mav-port 15760] [--http-port 18080] [--udp-port 14550]
//                [--host 127.0.0.1] [--drop-every N] [--capture FILE] [--seconds S]
//     A fake Q450-P1 on this computer (loopback only) for the app's demo mode: MAVLink over TCP and UDP and the
//     bridge's web server. --capture writes every byte the app sent to the MAVLink ports into FILE when the tool
//     stops (Ctrl-C or --seconds).
//
// aerodeck watch (--mav-port N --http-port N [--udp-port N] | --real [--host ADDRESS])
//                 [--transport automatic|udp|tcp] [--seconds S] [--log-dir DIR] [--quiet]
//                 [--params] [--logs] [--download ID FILE] [--report]
//     The app's own session (finder, link, telemetry, questions) without a window: one status line per second,
//     then everything it read (--report). Against the fake (ports), or the real aircraft (--real: the usual search,
//     or the fixed --host). --params reads every parameter, --logs lists the logs on the controller's card,
//     --download fetches one. It refuses the real aircraft while ground/fly_keys.py runs.
//
// aerodeck doctor (--mav-port N --http-port N [--udp-port N] | --real [--host ADDRESS]) [--transport automatic|udp|tcp]
//                  [--profile indoor|outdoor] [--rest [--level-surface]] [--all-params] [--seconds S] [--out DIR] [--json]
//     AeroDeck Doctor (phase E2): one read-only report "is this aircraft and this link ready?", judged with the app's own
//     pre-flight rules plus the checks of Doctor.swift; optionally the 20 s rest check. Prints the report (or its JSON),
//     writes doctor-<time>.md and .json into DIR, and ends with the audit of everything it sent. Exit code 1 on a
//     critical item or on anything sent outside reading. Addresses, network names and hardware addresses are left out.
//
// aerodeck relay [--upstream 5760] [--mav-port 15761] [--http-port 18081] [--udp-port 14551]
//     A stand-in for the DroneBridge in front of ArduPilot SITL on this computer (tools/sitl_run.sh): the app in
//     demo mode then flies the simulated aircraft. `kill -USR1` cuts or restores the link.
//
// aerodeck sitl --out DIR [--only NAME,...] [--gps on|off]
//     Stage A3.3: flies the app's own flight code (session, fly permission, flight loop) against SITL through that
//     stand-in, scenario by scenario, and checks what the simulated aircraft really did. Exit code 1 on a failed check.
//
// aerodeck analyze --out DIR [--product NAME] [--aircraft NAME] FILE...      (also under its old name, flight-report)
//     AeroDeck Analytics (phase E2): every log kind by its content: onboard DataFlash .bin (armed stretches, modes and errors,
//     heights, battery, vibration, motor outputs by SERVOn_FUNCTION, steady-hover balance, compass against throttle),
//     the app's flight records (JSON) and fly_keys.py CSV logs. NAME.md and NAME.json per file (and NAME.csv for ground
//     logs); compare.md for the last two ground logs. Exit code 1 if a file could not be read.
//
// aerodeck verify-log FILE [FILE...]
//     Checks the app's outbound logs against the whitelist. Exit code 1 if anything else was sent.
//
// aerodeck verify-capture FILE [FILE...]
//     The same check for raw captures written by `fake --capture`.

let arguments = Array(CommandLine.arguments.dropFirst())

func value(_ name: String, after offset: Int = 1) -> String? {
    guard let index = arguments.firstIndex(of: name), index + offset < arguments.count else { return nil }
    return arguments[index + offset]
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

func report(_ name: String, _ audit: OutboundGate.Audit) -> Bool {
    print("\(audit.isClean ? "CLEAN" : "VIOLATION")  \(name): \(audit.summary)")
    for violation in audit.violations { print("    " + violation) }
    return audit.isClean
}

/// The command line of Belal's keyboard flight program if it runs (then nothing else may talk to the aircraft),
/// "unknown" if that cannot be checked, nil if it does not run. A Python process with fly_keys.py in its arguments.
func flyKeysProcess() -> String? {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
    process.arguments = ["-lf", "[Pp]ython.*fly_keys\\.py"]
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return "unknown (pgrep did not run)" }
    process.waitUntilExit()
    let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    return process.terminationStatus == 0 ? String(text.prefix(160)).trimmingCharacters(in: .whitespacesAndNewlines) : nil
}

func show(_ value: Double?, _ format: String) -> String { value.map { String(format: format, $0) } ?? "-" }

/// Everything the session read, as text.
@MainActor
func readings(_ session: AircraftSession, at now: Date) -> [String] {
    let t = session.telemetry
    var lines: [String] = []
    func age(_ date: Date) -> String { String(format: "%.1f s ago", now.timeIntervalSince(date)) }
    lines.append("link: \(session.aircraft.map { "\($0.address) by \($0.route.rawValue)" } ?? "none")  transport \(session.transportInUse?.rawValue ?? "-")"
        + "  frames \(session.link.framesReceived), lost \(session.link.framesLost), bad checksums \(session.link.checksumFailures)"
        + "  heartbeat gap \(show(session.link.lastHeartbeatGap, "%.2f s"))  rates \(session.rateRequests)")
    if let v = t.version {
        lines.append("controller: ArduCopter \(v.versionText) \(v.releaseType)  git \(v.gitHash)  board \(v.boardVersion >> 16)  vendor/product \(String(format: "%04x/%04x", v.vendorID, v.productID))")
    }
    if let h = t.heartbeat { lines.append("state: \(h.value.isArmed ? "ARMED" : "disarmed")  mode \(t.mode?.name ?? "-")  (\(age(h.at)))") }
    if let u = t.controllerUptime { lines.append(String(format: "uptime: %.1f s", Double(u.value) / 1000)) }
    if let d = t.controllerDate { lines.append("controller clock: \(d.value.formatted(.iso8601))") }
    if let b = t.battery { lines.append("battery: \(show(b.value, "%.2f V"))  remaining \(t.batteryRemaining.map { "\($0) %" } ?? "-")  current \(show(t.current?.value, "%.1f A"))") }
    if let b = t.batteryDetail { lines.append("battery detail: cells \(b.value.cellVolts.map { String(format: "%.2f", $0) })  used \(show(b.value.consumedMilliampHours, "%.0f mAh"))") }
    if let p = t.power { lines.append("power: board \(show(p.value.boardVolts, "%.2f V"))  servo rail \(show(p.value.servoVolts, "%.2f V"))  flags \(String(p.value.flags, radix: 2))") }
    if let a = t.attitude { lines.append("attitude: roll \(show(a.value.roll, "%+.1f"))  pitch \(show(a.value.pitch, "%+.1f"))  yaw \(show(a.value.yaw, "%+.1f")) deg") }
    lines.append("height \(show(t.height?.value, "%+.2f m"))  climb \(show(t.climb?.value, "%+.2f m/s"))  heading \(t.heading.map { "\($0.value)" } ?? "-")  ground speed \(show(t.groundSpeed?.value, "%.1f m/s"))  throttle \(t.throttle.map { "\($0.value) %" } ?? "-")")
    if let m = t.motors {
        let map = t.motorOfOutput
        let parts = m.value.microseconds.prefix(8).enumerated().compactMap { index, us -> String? in
            guard us > 0 else { return nil }
            let motor = map?[index].map { "M\($0)" } ?? "?"
            return "out\(index + 1)(\(motor)) \(us) us \(show(m.value.fraction(output: index).map { $0 * 100 }, "%.0f %%"))"
        }
        lines.append("motor outputs: " + parts.joined(separator: "  "))
    }
    if let e = t.speedControllers { lines.append("ESC telemetry: rpm \(e.value.rpm)  volts \(e.value.volts)  amps \(e.value.amperes)  temp \(e.value.temperature)") }
    if let v = t.vibration { lines.append("vibration: x \(show(v.value.x, "%.1f"))  y \(show(v.value.y, "%.1f"))  z \(show(v.value.z, "%.1f")) m/s2  clipping \(v.value.clipping)") }
    if let p = t.position { lines.append("GPS: \(p.value.fixName)  satellites \(p.value.satellites.map(String.init) ?? "-")  hdop \(show(p.value.hdop, "%.1f"))") }
    if let e = t.estimator { lines.append("EKF: velocity \(show(e.value.velocity, "%.2f"))  position h \(show(e.value.horizontalPosition, "%.2f")) v \(show(e.value.verticalPosition, "%.2f"))  compass \(show(e.value.compass, "%.2f"))  flags 0x\(String(e.value.flags, radix: 16))") }
    if let s = t.sensors { lines.append("sensors: \(s.value.items.filter(\.enabled).map { "\($0.name)\($0.healthy ? "" : " FAIL")" }.joined(separator: ", "))") }
    if let r = t.rc { lines.append("RC input: \(r.value.channels.prefix(8))  rssi \(r.value.rssi.map(String.init) ?? "-")") }
    if let r = t.radio { lines.append("bridge Wi-Fi: \(r.value.rssiDBm.map { "\($0) dBm" } ?? "unknown")  receive errors \(r.value.receiveErrors)") }
    lines.append("processor: load \(show(t.load.map { $0.value * 100 }, "%.0f %%"))  temperature \(show(t.processorTemperature?.value, "%.1f C"))  core \(show(t.processorVolts?.value, "%.2f V"))  free memory \(t.freeMemory.map { "\($0.value) B" } ?? "-")  I2C errors \(t.i2cErrors.map { "\($0.value)" } ?? "-")")
    lines.append("barometer: \(show(t.pressure?.value, "%.1f hPa"))  \(show(t.barometerTemperature?.value, "%.1f C"))")
    if let i = t.inertial { lines.append("IMU: accel \(i.value.acceleration.map { Int($0) })  gyro \(i.value.rotation.map { Int($0) })  mag \(i.value.magneticField.map { Int($0) })") }
    if let s = session.bridgeStats {
        lines.append("bridge: serial \(s.value.serialBytes) B, \(s.value.decodedMessages) msgs  clients TCP \(s.value.tcpClients) UDP \(s.value.udpClients)  address \(s.value.address ?? "-")  Wi-Fi \(s.value.rssiDBm.map { "\($0) dBm" } ?? "-")")
    }
    if !t.parameters.isEmpty {
        lines.append("parameters: \(t.parameters.count) of \(t.parameterCount.map(String.init) ?? "?")")
        for name in AircraftSession.neededParameters { if let value = t.parameters[name] { lines.append("    \(name) = \(value)") } }
    }
    if let count = t.logCount {
        lines.append("logs on the card: \(count)")
        for log in t.logs { lines.append("    #\(log.id)  \(log.size) B  \(log.date.map { $0.formatted(.iso8601) } ?? "no date")") }
    }
    if let d = session.download {
        lines.append("download #\(d.id): \(d.received) of \(d.size) B  \(d.state)  \(String(format: "%.0f B/s", d.bytesPerSecond(at: now)))  -> \(d.file.path)")
    }
    return lines
}

switch arguments.first {
case "fake":
    var options = FakeAircraft.Options()
    if let name = value("--scenario") {
        guard let scenario = FakeAircraft.Scenario(rawValue: name) else { fail("unknown scenario \(name): bench, hover, flaky or flight") }
        options.scenario = scenario
    }
    options.host = value("--host") ?? "127.0.0.1"
    options.mavlinkPort = UInt16(value("--mav-port") ?? "") ?? 15760
    options.httpPort = UInt16(value("--http-port") ?? "") ?? 18080
    options.udpPort = UInt16(value("--udp-port") ?? "") ?? 14550
    options.dropEvery = Int(value("--drop-every") ?? "") ?? (options.scenario == .flaky ? 23 : 0)
    let fake = FakeAircraft(options: options)
    let capture = value("--capture")

    @Sendable func finish() -> Never {
        let received = fake.receivedMAVLinkBytes
        var audit = OutboundGate.Audit()
        OutboundGate.audit(mavlinkStream: received, into: &audit)
        for request in fake.receivedHTTPRequests { OutboundGate.audit(httpRequest: request, into: &audit) }
        if let capture {
            try? received.write(to: URL(fileURLWithPath: capture))
            print("wrote \(received.count) byte(s) received on the MAVLink ports to \(capture)")
        }
        _ = report("received by the fake aircraft", audit)
        exit(audit.isClean ? 0 : 1)
    }

    signal(SIGINT, SIG_IGN)
    signal(SIGTERM, SIG_IGN)
    let sources = [SIGINT, SIGTERM].map { number in
        let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
        source.setEventHandler { finish() }
        source.resume()
        return source
    }
    _ = sources
    Task {
        do {
            let ports = try await fake.start()
            print("fake Q450-P1 (\(options.scenario.rawValue)) on \(options.host): MAVLink TCP \(ports.mavlink), UDP \(ports.udp == 0 ? "off" : "\(ports.udp)"), bridge pages http \(ports.http). Ctrl-C stops.")
            fflush(stdout)
        } catch {
            fail("could not start: \(error)")
        }
    }
    if let seconds = Double(value("--seconds") ?? "") {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { finish() }
    }
    RunLoop.main.run()

case "watch":
    var config: FinderConfig
    if arguments.contains("--real") {
        if let running = flyKeysProcess() { fail("ground/fly_keys.py is running (\(running)): the aircraft is being flown. Nothing was sent.") }
        config = .aircraft
        config.manualAddress = value("--host")
    } else {
        guard let mavPort = UInt16(value("--mav-port") ?? ""), let httpPort = UInt16(value("--http-port") ?? "") else {
            fail("watch needs --real, or --mav-port and --http-port (the ports of `aerodeck fake`)")
        }
        config = .demo(host: value("--host") ?? "127.0.0.1", mavlinkPort: mavPort, httpPort: httpPort)
        config.udpPort = UInt16(value("--udp-port") ?? "") ?? 14550
    }
    if let name = value("--transport") {
        guard let transport = FinderConfig.Transport(rawValue: name) else { fail("unknown transport \(name): automatic, udp or tcp") }
        config.transport = transport
    }
    let finalConfig = config
    let seconds = Double(value("--seconds") ?? "") ?? 10
    let directory = value("--log-dir").map { URL(fileURLWithPath: $0, isDirectory: true) }
    let quiet = arguments.contains("--quiet")   // journal lines only
    let wantParams = arguments.contains("--params")
    let wantLogs = arguments.contains("--logs")
    let wantReport = arguments.contains("--report")
    let download: (id: Int, file: URL)? = Int(value("--download") ?? "").flatMap { id in value("--download", after: 2).map { (id, URL(fileURLWithPath: $0)) } }
    Task { @MainActor in
        let log = OutboundLog(directory: directory)
        let session = AircraftSession(config: finalConfig, store: MemoryAddressStore(), log: log)
        session.onJournal { entry in
            let time = entry.date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
            switch entry.kind {
            case .found(let aircraft, let searchSeconds):
                print("journal \(time) found \(aircraft.address) by \(aircraft.route.rawValue) after \(String(format: "%.1f", searchSeconds)) s of looking")
            case .controllerHeard(let uptime):
                print("journal \(time) controller heard, running for \(uptime.map { String(format: "%.1f", $0) } ?? "?") s")
            case .lost(let reason):
                print("journal \(time) lost: \(reason)")
            case .note(let text):
                print("journal \(time) \(text)")
            }
            fflush(stdout)
        }
        session.start()
        let end = Date().addingTimeInterval(seconds)
        var askedParams = false, askedDownload = false
        while Date() < end {
            try? await Task.sleep(for: .seconds(1))
            if session.isOnline, session.rateRequests == .confirmed {
                if wantParams, !askedParams { askedParams = true; session.readAllParameters() }
                if let download, !askedDownload, let entry = session.telemetry.logs.first(where: { $0.id == download.id }) {
                    askedDownload = true
                    session.downloadLog(id: entry.id, size: entry.size, to: download.file)
                }
            }
            _ = wantLogs    // the session lists the logs by itself on every connection
            if quiet { continue }
            let t = session.telemetry
            let now = Date()
            print("\(session.isOnline ? "online " : "looking")  \(session.transportInUse?.rawValue ?? "-")  armed \(t.isArmed.map { $0 ? "YES" : "no" } ?? "-")  mode \(t.mode?.name ?? "-")"
                + "  batt \(show(t.battery?.value, "%.2f V"))  height \(show(t.height?.value, "%+.2f m"))"
                + "  roll \(show(t.attitude?.value.roll, "%+.1f"))  pitch \(show(t.attitude?.value.pitch, "%+.1f"))  vib \(show(t.vibration?.value.worst, "%.1f"))"
                + "  motors \(t.motors.map { "\($0.value.microseconds.prefix(4))" } ?? "-")  wifi \(t.radio?.value.rssiDBm.map { "\($0)" } ?? "-")"
                + "  hb gap \(show(session.link.lastHeartbeatGap, "%.2f s"))  lost \(session.link.framesLost)/\(session.link.framesReceived + session.link.framesLost)"
                + "  \(String(format: "%.0f", session.link.recentFramesPerSecond(at: now))) msg/s  rates \(session.rateRequests)  params \(t.parameters.count)"
                + "  logs \(t.logCount.map(String.init) ?? "-")\(session.download.map { "  dl \($0.received)/\($0.size)" } ?? "")  sent \(log.byteCount) B")
            fflush(stdout)
            if let d = session.download, d.state != .running, download != nil, !wantReport { break }
        }
        let finalReadings = readings(session, at: Date())
        session.stop()
        if wantReport { for line in finalReadings { print(line) } }
        for message in session.telemetry.messages { print("controller: [\(message.severity)] \(message.text)\(message.count > 1 ? " x\(message.count)" : "")") }
        let audit = OutboundLog.audit(log.entries)
        if let url = log.fileURL { print("outbound log: \(url.path)") }
        exit(report("sent by this session", audit) ? 0 : 1)
    }
    RunLoop.main.run()

case "doctor":
    var config: FinderConfig
    var options = DoctorRun.Options()
    if arguments.contains("--real") {
        if let running = flyKeysProcess() { fail("fly_keys.py is running (\(running)): the aircraft is being flown. Nothing was sent.") }
        config = .aircraft
        config.manualAddress = value("--host")
        options.target = "aircraft"
    } else {
        guard let mavPort = UInt16(value("--mav-port") ?? ""), let httpPort = UInt16(value("--http-port") ?? "") else {
            fail("doctor needs --real, or --mav-port and --http-port (the ports of `aerodeck fake` or `aerodeck relay`)")
        }
        config = .demo(host: value("--host") ?? "127.0.0.1", mavlinkPort: mavPort, httpPort: httpPort)
        config.udpPort = UInt16(value("--udp-port") ?? "") ?? 14550
        options.target = "test aircraft on this computer"
    }
    if let name = value("--transport") {
        guard let transport = FinderConfig.Transport(rawValue: name) else { fail("unknown transport \(name): automatic, udp or tcp") }
        config.transport = transport
    }
    if let name = value("--profile") {
        guard let place = FlightPlace(rawValue: name) else { fail("unknown profile \(name): indoor or outdoor") }
        options.profile = .standard(place)
    }
    options.rest = arguments.contains("--rest")
    options.levelSurface = arguments.contains("--level-surface")
    options.allParameters = arguments.contains("--all-params")
    if let seconds = Double(value("--seconds") ?? "") { options.timeout = max(seconds, options.settle + 5) }
    let finalConfig = config, finalOptions = options
    let out = value("--out").map { URL(fileURLWithPath: $0, isDirectory: true) }
    let asJSON = arguments.contains("--json")
    Task { @MainActor in
        let session = AircraftSession(config: finalConfig, store: MemoryAddressStore(), log: OutboundLog(directory: nil))
        let report = await DoctorRun.run(session, options: finalOptions) { line in
            FileHandle.standardError.write(Data(("doctor: " + line + "\n").utf8))
        }
        if asJSON, let data = try? report.json() { print(String(decoding: data, as: UTF8.self)) } else { print(report.text, terminator: "") }
        if let out {
            try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            let stamp = report.generated.formatted(Date.VerbatimFormatStyle(format: "\(year: .defaultDigits)\(month: .twoDigits)\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)", timeZone: TimeZone(identifier: "UTC")!, calendar: Calendar(identifier: .gregorian)))
            let base = out.appendingPathComponent("doctor-\(stamp)")
            do {
                try report.markdown.write(to: base.appendingPathExtension("md"), atomically: true, encoding: .utf8)
                try report.json().write(to: base.appendingPathExtension("json"))
                FileHandle.standardError.write(Data("doctor: wrote \(base.lastPathComponent).md and .json in \(out.path)\n".utf8))
            } catch {
                FileHandle.standardError.write(Data("doctor: could not write the report: \(error)\n".utf8))
            }
        }
        exit(report.exitCode)
    }
    RunLoop.main.run()

case "sitl", "relay":
    // Loopback only: the flight controller program is ArduPilot SITL on this computer, never the aircraft.
    let upstream = UInt16(value("--upstream") ?? "") ?? 5760
    let ports = (mav: UInt16(value("--mav-port") ?? "") ?? 15761, http: UInt16(value("--http-port") ?? "") ?? 18081, udp: UInt16(value("--udp-port") ?? "") ?? 14551)
    if arguments.first == "relay" {
        runRelay(upstream: upstream, ports: ports)
    } else {
        guard let out = value("--out") else { fail("sitl needs --out DIR for the evidence") }
        let only = Set((value("--only") ?? "").split(separator: ",").map(String.init))
        runSITL(upstream: upstream, out: URL(fileURLWithPath: out, isDirectory: true), only: only, gps: value("--gps") != "off", ports: ports)
    }

case "verify-log":
    let files = arguments.dropFirst()
    guard !files.isEmpty else { fail("verify-log needs at least one file") }
    var clean = true
    for file in files {
        do {
            clean = report(file, try OutboundLog.audit(fileAt: URL(fileURLWithPath: file))) && clean
        } catch {
            print("UNREADABLE  \(file): \(error)")
            clean = false
        }
    }
    exit(clean ? 0 : 1)

case "verify-capture":
    let files = arguments.dropFirst()
    guard !files.isEmpty else { fail("verify-capture needs at least one file") }
    var clean = true
    for file in files {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: file)) else {
            print("UNREADABLE  \(file)")
            clean = false
            continue
        }
        var audit = OutboundGate.Audit()
        OutboundGate.audit(mavlinkStream: data, into: &audit)
        clean = report(file, audit) && clean
    }
    exit(clean ? 0 : 1)

case "analyze", "flight-report":
    // AeroDeck Analytics (phase E2): one command for every log kind, recognised by its content: the controller's onboard
    // DataFlash logs (.bin), the app's saved flight records (JSON) and fly_keys.py CSV logs. `flight-report` (stage A4.4)
    // is the same command under its old name.
    guard let out = value("--out") else { fail("\(arguments[0]) needs --out DIR") }
    let product = value("--product") ?? "AeroDeck", aircraft = value("--aircraft") ?? "Q450-P1"
    var skip: Set<Int> = []
    for name in ["--out", "--product", "--aircraft"] { if let i = arguments.firstIndex(of: name) { skip.formUnion([i, i + 1]) } }
    let files = arguments.enumerated().filter { $0.offset > 0 && !skip.contains($0.offset) && !$0.element.hasPrefix("--") }.map(\.element)
    guard !files.isEmpty else { fail("\(arguments[0]) needs at least one file") }
    let folder = URL(fileURLWithPath: out, isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    var records: [FlightRecord] = []
    var used: Set<String> = []
    var unreadable = 0
    for file in files {
        let url = URL(fileURLWithPath: file)
        // Output names: the file's own name; a second file with the same name gets -2, -3...
        var base = url.deletingPathExtension().lastPathComponent, k = 2
        while used.contains(base) { base = url.deletingPathExtension().lastPathComponent + "-\(k)"; k += 1 }
        used.insert(base)
        do {
            let data = try Data(contentsOf: url)
            if DataFlashLog.looksLikeDataFlash(data) {
                let report = DataFlashAnalysis.analyze(DataFlashLog(data: data), file: url.lastPathComponent)
                try report.markdown.write(to: folder.appendingPathComponent(base + ".md"), atomically: true, encoding: .utf8)
                try encoder.encode(report).write(to: folder.appendingPathComponent(base + ".json"))
                print(report.text, terminator: "")
                continue
            }
            let isJSON = data.first(where: { ![9, 10, 13, 32].contains($0) }) == UInt8(ascii: "{")
            let record = isJSON
                ? try JSONDecoder().decode(FlightRecord.self, from: data)
                : try FlyKeysLog.read(String(decoding: data, as: UTF8.self), fileName: url.lastPathComponent)
            records.append(record)
            try FlightReport.markdown(record, product: product, aircraft: aircraft).write(to: folder.appendingPathComponent(base + ".md"), atomically: true, encoding: .utf8)
            try FlightReport.csv(record).write(to: folder.appendingPathComponent(base + ".csv"), atomically: true, encoding: .utf8)
            let a = record.analytics, s = a.summary
            let summary: [String: Any] = [
                "file": url.lastPathComponent, "kind": record.source == .flyKeys ? "fly_keys.py CSV log" : "AeroDeck flight record",
                "recordSeconds": a.recordSeconds, "armedSeconds": s.armedSeconds, "airborneSeconds": s.airborneSeconds,
                "highestHeight": s.maxHeight.map { $0 as Any } ?? NSNull(), "batteryStart": s.batteryStart.map { $0 as Any } ?? NSNull(), "events": a.timeline.count,
                "failsafes": a.failsafes, "errors": a.errors, "warnings": a.warnings, "linkGaps": a.linkGapCount,
            ]
            try JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent(base + ".json"))
            print(String(format: "%@  %@  %.1f s, armed %.1f s, airborne %.1f s, highest %@ m, battery %@ V, %d events (%d failsafe, %d error, %d warning), %d link gap(s), charts: %@",
                         url.lastPathComponent, record.source == .flyKeys ? "fly_keys CSV" : "flight record", a.recordSeconds, s.armedSeconds, s.airborneSeconds,
                         s.maxHeight.map { String(format: "%.2f", $0) } ?? "-",
                         s.batteryStart.map { String(format: "%.2f", $0) } ?? "-", a.timeline.count, a.failsafes, a.errors, a.warnings, a.linkGapCount,
                         FlightAnalytics.chartOrder.map(\.key).filter { a.series[$0] != nil }.joined(separator: " ")))
        } catch {
            print("UNREADABLE  \(file): \(error)")
            unreadable += 1
        }
    }
    if records.count >= 2 {
        let a = records[records.count - 2], b = records[records.count - 1]
        var lines = ["# \(product): \(a.id) and \(b.id)", "", "| | \(a.id) | \(b.id) | difference |", "|---|---:|---:|---:|"]
        func n(_ v: Double?) -> String { v.map { String(format: "%.2f", $0) } ?? "-" }
        for row in FlightComparison(a, b).rows { lines.append("| \(row.name)\(row.unit.isEmpty ? "" : " (\(row.unit))") | \(n(row.a)) | \(n(row.b)) | \(n(row.difference)) |") }
        try? (lines.joined(separator: "\n") + "\n").write(to: folder.appendingPathComponent("compare.md"), atomically: true, encoding: .utf8)
        print("compare.md: \(a.id) and \(b.id)")
    }
    print("wrote \(files.count - unreadable) report(s) to \(folder.path)")
    exit(unreadable == 0 ? 0 : 1)

default:
    fail("""
    usage: aerodeck fake [--scenario bench|hover|flaky|flight] [--mav-port N] [--http-port N] [--udp-port N] [--capture FILE] [--seconds S]
           aerodeck watch (--mav-port N --http-port N [--udp-port N] | --real [--host ADDRESS]) [--transport automatic|udp|tcp]
                           [--seconds S] [--log-dir DIR] [--quiet] [--params] [--logs] [--download ID FILE] [--report]
           aerodeck doctor (--mav-port N --http-port N [--udp-port N] | --real [--host ADDRESS]) [--transport automatic|udp|tcp]
                           [--profile indoor|outdoor] [--rest [--level-surface]] [--all-params] [--seconds S] [--out DIR] [--json]
           aerodeck relay [--upstream 5760] [--mav-port N] [--http-port N] [--udp-port N]
           aerodeck sitl --out DIR [--upstream 5760] [--only flight,stop,linkcut,focus,maxtime,stabilize,dry,groundcut,intruder,quit,tcp,indoor,fence,outdoor,ceiling,estimate,fall,smooth] [--gps on|off]
           aerodeck analyze --out DIR [--product NAME] [--aircraft NAME] FILE...   (onboard .bin, saved record JSON or fly_keys CSV; the last two
                                                                                    ground logs are compared; flight-report is the same command)
           aerodeck verify-log FILE...
           aerodeck verify-capture FILE...
    """)
}
