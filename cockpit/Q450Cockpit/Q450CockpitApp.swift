import AeroDeckCore
import SwiftUI
import UserNotifications

/// AeroDeck, Intelligent Flight Control (decision D70): a drone ground control station. Today it is set up for one
/// aircraft, the Q450-P1 (finder, connection choices, every reading, flights, on-board logs, bridge setup, flying
/// from the Fly screen). The Swift names keep "Q450Cockpit" and the bundle identifier stays dev.q450p1.cockpit, so
/// that the saved flights, settings and the bridge password in the Keychain stay where they are.
@main
struct Q450CockpitApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase
    #if os(macOS)
    @NSApplicationDelegateAdaptor(FlightAppDelegate.self) private var appDelegate
    #endif

    var body: some Scene {
        WindowGroup(Brand.name) {
            RootView(model: model, session: model.session)
                .environment(\.look, model.look)
                .preferredColorScheme(model.look.forcedScheme ?? model.requestedScheme)
                .tint(model.look.accent)
                .onChange(of: scenePhase, initial: true) { _, phase in model.sceneChanged(to: phase) }
                #if os(macOS)
                .onAppear {
                    appDelegate.flight = model.flight
                    appDelegate.closeDown = { [model] afterFlight in await model.closeDown(afterFlight: afterFlight) }
                    #if DEBUG
                    DemoPilot.startIfAsked(model: model, snapshots: model.snapshotFolder)
                    #endif
                }
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 1000, height: 760)
        .commands { BrandCommands(model: model) }
        #endif

        #if os(macOS)
        Window("About AeroDeck", id: "about") {
            AboutView()
                .preferredColorScheme(model.requestedScheme)
                .tint(model.look.accent)
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .defaultPosition(.center)
        #endif
    }
}

#if os(macOS)
/// The app menu's About item opens AeroDeck's own About window; Help offers the welcome again.
struct BrandCommands: Commands {
    var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About AeroDeck") { openWindow(id: "about") }
        }
        CommandGroup(replacing: .help) {
            Button("Welcome to AeroDeck") { model.showWelcome = true }
        }
    }
}
#endif

/// Builds the session from the launch settings and keeps it running while the app is in front.
@MainActor
@Observable
final class AppModel {
    let session: AircraftSession
    let look: Look = .aeroDeck
    /// The welcome sheet: shown once at the first start of a version-less install (`-welcome show|skip` overrides;
    /// runs against the fake aircraft skip it), and again from Help.
    var showWelcome: Bool
    /// iPhone and iPad: the About sheet (the Mac has its own window).
    var showAbout = false
    /// `-colorScheme light|dark`: for pictures. Normally nil, the app follows the system.
    let requestedScheme: ColorScheme?
    /// The link switch: off = the app does not look for the aircraft and holds no connection.
    var linkEnabled: Bool {
        didSet {
            UserDefaults.standard.set(linkEnabled, forKey: "linkEnabled")
            applyLinkState()
        }
    }

    let recorder: FlightRecorder
    let flightStore: FlightStore
    let bridgeSetup: BridgeSetup
    /// Stage A3: flying from the app. Read-only until the pilot takes the controls on the Fly screen.
    let flight: FlightControl
    /// CSV logs of the flights flown from the app, in the columns of ground/fly_keys.py.
    let flightLogFolder: URL
    let snapshotFolder: URL
    /// Stage A4: where the next flight happens (kept between runs): its limits set the height hold's ceiling and
    /// take-off height and the controller safety settings offered (decision D64).
    var profile: FlightProfile {
        didSet {
            if let data = try? JSONEncoder().encode(profile.clamped()) { UserDefaults.standard.set(data, forKey: "flightProfile") }
            if oldValue != profile { applyProfile(); resetChecklist() }
        }
    }
    /// The pilot's ticks of the manual checks and the declaration (decision D66); cleared for every new take-over.
    var ticked: Set<String> = []
    var declarationAccepted = false

    /// Recorded and imported flights, newest first.
    private(set) var flights: [FlightRecord] = []
    /// Where downloaded on-board logs are kept.
    let logFolder: URL
    var importNote: String?

    /// How the app reaches the aircraft (kept between runs).
    var transport: FinderConfig.Transport {
        didSet {
            UserDefaults.standard.set(transport.rawValue, forKey: "transport")
            session.reconfigure { $0.transport = transport }
        }
    }
    /// A fixed address instead of the search ("192.168.2.1" = the aircraft's own network); nil = search.
    var fixedAddress: String? {
        didSet {
            UserDefaults.standard.set(fixedAddress, forKey: "fixedAddress")
            session.reconfigure { $0.manualAddress = fixedAddress }
        }
    }

    @ObservationIgnored private let notifier: SystemNotifier
    @ObservationIgnored private let journal: JournalFile
    @ObservationIgnored private var inFront = false

    init() {
        let defaults = UserDefaults.standard
        // Demo: `-demoMAVLinkPort 15760 -demoHTTPPort 18080 [-demoHost 127.0.0.1]` points the app at
        // `aerodeck fake`. Without these arguments it looks for the real aircraft.
        var config = FinderConfig.aircraft
        let demoPort = defaults.integer(forKey: "demoMAVLinkPort")
        if demoPort > 0, demoPort <= 65_535 {
            config = .demo(host: defaults.string(forKey: "demoHost") ?? "127.0.0.1", mavlinkPort: UInt16(demoPort),
                           httpPort: UInt16(clamping: defaults.integer(forKey: "demoHTTPPort")))
        }
        let welcome = defaults.string(forKey: "welcome")
        showWelcome = welcome == "show" || (welcome != "skip" && !config.isDemo && defaults.string(forKey: "welcomeSeen") == nil)
        #if DEBUG
        showAbout = defaults.bool(forKey: "showAbout")   // pictures of the iPhone's About sheet
        #endif
        requestedScheme = switch defaults.string(forKey: "colorScheme") {
        case "dark": .dark
        case "light": .light
        default: nil
        }
        // On by default. A switch left off stays off at the next start (it was switched off on purpose, for
        // example before flying with the keyboard program); `-linkEnabled YES|NO` overrides it for one run.
        linkEnabled = defaults.object(forKey: "linkEnabled") == nil ? true : defaults.bool(forKey: "linkEnabled")
        profile = defaults.data(forKey: "flightProfile").flatMap { try? JSONDecoder().decode(FlightProfile.self, from: $0) }?.clamped() ?? .indoor

        let support = (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("Q450Cockpit", isDirectory: true)
        let log = OutboundLog(directory: support.appendingPathComponent(config.isDemo ? "outbound-demo" : "outbound", isDirectory: true))
        let journal = JournalFile(url: support.appendingPathComponent(config.isDemo ? "appearances-demo.csv" : "appearances.csv"))
        // `-notifications off`: no permission question and no banner (screenshots, automated runs).
        let notifier = SystemNotifier(isDemo: config.isDemo, enabled: defaults.string(forKey: "notifications") != "off")
        snapshotFolder = support.appendingPathComponent("snapshots", isDirectory: true)
        #if os(macOS)
        WindowSnapshot.scheduleIfAsked(directory: snapshotFolder)
        #endif
        self.journal = journal
        self.notifier = notifier
        let transportChoice = FinderConfig.Transport(rawValue: defaults.string(forKey: "transport") ?? "") ?? .automatic
        transport = transportChoice
        let fixed = defaults.string(forKey: "fixedAddress")
        fixedAddress = config.isDemo ? nil : fixed
        config.transport = transportChoice
        if !config.isDemo { config.manualAddress = fixed }
        if config.isDemo { config.udpPort = UInt16(clamping: defaults.integer(forKey: "demoUDPPort") == 0 ? 14550 : defaults.integer(forKey: "demoUDPPort")) }
        let store = FlightStore(directory: support.appendingPathComponent(config.isDemo ? "flights-demo" : "flights", isDirectory: true))
        flightStore = store
        logFolder = support.appendingPathComponent(config.isDemo ? "onboard-logs-demo" : "onboard-logs", isDirectory: true)
        flightLogFolder = support.appendingPathComponent(config.isDemo ? "fly-logs-demo" : "fly-logs", isDirectory: true)
        flight = FlightControl(log: log, logDirectory: flightLogFolder)
        var finished: ((FlightRecord) -> Void)?
        recorder = FlightRecorder { record in finished?(record) }
        // The demo keeps its own "last address" so that it never overwrites the real aircraft's.
        session = AircraftSession(config: config, store: DefaultsAddressStore(key: config.isDemo ? "demoLastAddress" : "lastAircraftAddress"),
                                  notifier: notifier, log: log)
        session.onJournal { entry in journal.append(entry) }
        bridgeSetup = BridgeSetup(session: session, keychainService: config.isDemo ? "Q450Cockpit.bridge-demo" : "Q450Cockpit.bridge")
        let recorder = self.recorder
        session.onTick { telemetry, link, now in recorder.feed(telemetry, link: link, at: now) }
        flights = store.all()
        finished = { [weak self] record in
            try? store.save(record)
            self?.flights = store.all()
        }
        // A dry run unless the pilot says otherwise on the Fly screen; never remembered between runs.
        flight.settings = profile.apply(to: .forScreen())
        applyDemoLiftMax()
        // No screen offers Stabilize (B29, study stage 3; the iPhone never did, APP_PLAN 9.4).
        if !FlightSettings.Mode.screenModes.contains(flight.settings.mode) { flight.settings.mode = .dryRun }
        flight.connect(pause: { [weak self] in
            self?.session.stop()
            self?.recorder.stop()
        }, resume: { [weak self] in
            self?.applyLinkState()
            self?.resetChecklist()
        }, finished: { [weak self] url in
            self?.keepFlightLog(url)
        }, mayClearBridge: { [weak self] in
            // No optional chaining with a default here: it would flatten "allowed" (nil) into the same nil as "gone".
            guard let self else { return "the app is closing" }
            return self.mayClearBridge()
        })
    }

    // MARK: Stage A4: place, checklist, safety settings

    private func applyProfile() {
        guard flight.isOff else { return }
        flight.settings = profile.apply(to: flight.settings)
        applyDemoLiftMax()
    }

    /// Debug builds in demo mode only: `-demoLiftMax 65` raises the "no lift" limit for ArduPilot SITL, which lifts off
    /// at about 50 % motor command where the real Q450 lifts at 27-28 % (the iPhone screen has no setting for it).
    private func applyDemoLiftMax() {
        #if DEBUG
        let value = UserDefaults.standard.double(forKey: "demoLiftMax")
        if session.config.isDemo, value > 0 { flight.settings.liftMax = value }
        #endif
    }

    func resetChecklist() {
        ticked = []
        declarationAccepted = false
    }

    /// Other programs on the bridge by its last answer to the read-only link (this app's own entry left out).
    var othersOnBridge: [String]? {
        guard let stats = session.bridgeStats?.value else { return nil }
        return stats.udpClientAddresses.filter { $0 != session.ownBridgeEntry }.map { "UDP \($0)" }
            + (stats.tcpClients > 0 ? ["\(stats.tcpClients) TCP"] : [])
    }

    var isTouchScreen: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    /// The automatic checks, now.
    var preflightItems: [Preflight.Item] {
        Preflight.evaluate(Preflight.Input(now: session.clock, telemetry: session.telemetry, link: session.link, settings: flight.settings.clamped(),
                                           profile: profile, othersOnBridge: othersOnBridge, touchScreen: isTouchScreen))
    }

    var manualChecks: [Preflight.ManualCheck] { Preflight.manualChecks(profile.place, dry: flight.settings.dry) }

    var preflightVerdict: Preflight.Verdict {
        Preflight.verdict(items: preflightItems, manual: manualChecks, ticked: ticked, declarationAccepted: declarationAccepted)
    }

    /// "Take the controls": only with the checklist passed (decision D66). Nothing else calls `flight.take`.
    func takeControls() {
        guard preflightVerdict.mayTakeControls, let target = flightTarget else { return }
        flight.settings.heightEstimate = HeightLimits.controllerSendsEstimate(session.telemetry.parameters) ?? false
        flight.take(target)
    }

    var safetySettings: ControllerSafety { ControllerSafety(for: profile) }

    /// The pilot confirmed the list on the screen: the permit opens for exactly these values for 60 s, and the session
    /// writes them while the controller reports disarmed, then reads each one back (decision D65).
    func applySafetySettings() {
        guard flight.isOff, session.mayAsk else { return }
        let values = Dictionary(uniqueKeysWithValues: safetySettings.settings.map { ($0.name, $0.wanted) })
        let permit = SafetyWritePermit()
        permit.open(values)
        session.applySafetySettings(values, permit: permit)
    }

    /// K23 / D63: the bridge's list may be cleared at "Take the controls" only when the read-only link heard the
    /// controller say "disarmed" at most 10 s before (the link is paused for the take-over itself, so by the time the
    /// list is looked at, that heartbeat is a few seconds old) and nothing has said "armed" since (decision D69).
    private func mayClearBridge() -> String? {
        guard let heartbeat = session.telemetry.heartbeat else { return "the controller has not been heard" }
        if heartbeat.value.isArmed { return "the controller said ARMED" }
        let age = Date().timeIntervalSince(heartbeat.at)
        if age > 10 { return String(format: "the controller was last heard %.0f s ago", age) }
        return nil
    }

    /// The pilot has closed the welcome: not shown again at the next start.
    func welcomeDone() {
        showWelcome = false
        UserDefaults.standard.set(Brand.version, forKey: "welcomeSeen")
    }

    /// Where the Fly screen would take the controls: the aircraft the read-only link has found.
    var flightTarget: FlightControl.Target? {
        guard let aircraft = session.aircraft else { return nil }
        let config = session.config
        return FlightControl.Target(host: aircraft.address, httpPort: config.httpPort, udpPort: config.udpPort, tcpPort: config.mavlinkPort,
                                    link: config.transport == .tcp ? .tcp : config.transport == .udp ? .udp : .auto)
    }

    /// A flight flown from the app joins the Flights screen, read from its CSV log like a fly_keys.py log.
    private func keepFlightLog(_ url: URL) {
        guard let text = try? String(contentsOf: url, encoding: .utf8), var record = try? FlyKeysLog.read(text, fileName: url.lastPathComponent),
              record.samples.contains(where: \.armed) else { return }
        // D80: flown just now from this app, so the connected aircraft's motor order is the one of the flight.
        record.motorOfOutput = session.telemetry.motorOrder
        try? flightStore.save(record)
        flights = flightStore.all()
    }

    /// Reads CSV logs of ground/fly_keys.py chosen by the pilot and keeps them with the flights.
    func importFlyKeysLogs(_ urls: [URL]) {
        var read = 0, refused = 0
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let text = try? String(contentsOf: url, encoding: .utf8),
                  var record = try? FlyKeysLog.read(text, fileName: url.lastPathComponent) else { refused += 1; continue }
            // D80: logs with motor outputs (direct control, from 2026-12-10) were all flown on the present motor order;
            // with no aircraft connected the order stays unknown and the balance is shown by output.
            if record.samples.contains(where: { $0.motors != nil }) { record.motorOfOutput = session.telemetry.motorOrder }
            // A run of the program without arming is not a flight.
            guard record.samples.contains(where: \.armed) else { refused += 1; continue }
            try? flightStore.save(record)
            read += 1
        }
        flights = flightStore.all()
        importNote = String(localized: "\(read) flight(s) imported, \(refused) file(s) without a flight or not a fly_keys.py log.")
    }

    func downloadLog(_ log: OnboardLog) {
        session.downloadLog(id: log.id, size: log.size, to: logFolder.appendingPathComponent(String(format: "log-%03d.bin", log.id)))
    }

    var outboundLogPath: String? { session.log.fileURL?.path }
    var journalPath: String { journal.url.path }

    func sceneChanged(to phase: ScenePhase) {
        #if os(macOS)
        // The Mac app keeps listening in the background: that is when the "online" notification is useful.
        inFront = true
        #else
        // iOS suspends the app in the background and its sockets die: stop cleanly, look again on return.
        inFront = phase != .background
        // Brief A4 item 6: the app leaves the front (a call, the lock button, another app, the app switcher, quitting)
        // = the aircraft lands at once; the sticks stop with the screen.
        if phase != .active, !flight.isOff {
            flight.windowLostFocus(reason: phase == .background ? "app in the background" : "app not in front (call, lock, another app)")
        }
        UIApplication.shared.isIdleTimerDisabled = !flight.isOff
        #endif
        applyLinkState()
    }

    /// The app is quitting: the read-only link is closed here, so that its entry comes off the bridge's UDP list
    /// (the bridge keeps a closed port on its list until it restarts, and the Fly screen of the next run would
    /// take it for another ground program).
    func closeDown(afterFlight: Bool) async {
        // After a flight the read-only link has just been opened again and may not say yet how it is connected.
        let wait = session.transportInUse == .udp || afterFlight
        if afterFlight { try? await Task.sleep(for: .milliseconds(700)) }
        session.stop()
        if wait { try? await Task.sleep(for: .milliseconds(1800)) }
    }

    private func applyLinkState() {
        // While the Fly screen holds the controls, the read-only link stays closed: one program talks at a time.
        guard flight.isOff else { return }
        if linkEnabled, inFront {
            notifier.prepare()
            session.start()
        } else {
            session.stop()
            recorder.stop()
        }
    }
}

/// "Aircraft online" as a system notification.
@MainActor
final class SystemNotifier: NSObject, AircraftNotifier, UNUserNotificationCenterDelegate {
    private let isDemo: Bool
    private let enabled: Bool
    private var prepared = false

    init(isDemo: Bool, enabled: Bool = true) {
        self.isDemo = isDemo
        self.enabled = enabled
    }

    func prepare() {
        guard enabled, !prepared else { return }
        prepared = true
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func aircraftOnline(_ aircraft: FoundAircraft) {
        guard enabled else { return }
        let content = UNMutableNotificationContent()
        content.title = isDemo ? String(localized: "Q450-P1 online (demo)") : String(localized: "Q450-P1 online")
        content.body = String(localized: "Found at \(aircraft.address). Open the cockpit to see battery, height and messages.")
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "aircraft-online", content: content, trigger: nil))
    }

    func aircraftOffline(lastSeen: Date?) {
        guard enabled else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["aircraft-online"])
    }

    /// Show the banner even while the app is in front.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

/// One line per event in a CSV file: when the aircraft was found, how, how long the search took and how long
/// the controller had been running. This is the measurement behind "found within 30 s of power-up".
final class JournalFile: @unchecked Sendable {
    let url: URL
    private let lock = NSLock()

    init(url: URL) {
        self.url = url
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? Data("time,event,route,address,search_seconds,controller_uptime_seconds,reason\n".utf8).write(to: url)
        }
    }

    func append(_ entry: JournalEntry) {
        let time = entry.date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        let line: String
        switch entry.kind {
        case .found(let aircraft, let seconds):
            line = "\(time),found,\(aircraft.route.rawValue),\(aircraft.address),\(String(format: "%.1f", seconds)),,"
        case .controllerHeard(let uptime):
            line = "\(time),controller,,,,\(uptime.map { String(format: "%.1f", $0) } ?? ""),"
        case .lost(let reason):
            line = "\(time),lost,,,,,\(reason.replacingOccurrences(of: ",", with: ";"))"
        case .note(let text):
            line = "\(time),note,,,,,\(text.replacingOccurrences(of: ",", with: ";"))"
        }
        lock.lock(); defer { lock.unlock() }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data((line + "\n").utf8))
    }
}
