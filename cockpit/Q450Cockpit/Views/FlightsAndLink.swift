import Charts
import AeroDeckCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: Flights and on-board logs

struct FlightsView: View {
    @Bindable var model: AppModel
    var session: AircraftSession
    @State private var importing = false
    @State private var selected: String?
    @State private var compareWith: String?

    var body: some View {
        let flight = model.flights.first { $0.id == selected } ?? model.flights.first
        Page(title: "Flights & logs") {
            if let recording = model.recorder.current {
                Label("Recording a flight: \(recording.samples.count) samples so far", systemImage: "record.circle")
                    .foregroundStyle(.red).font(.callout.weight(.semibold))
            }
            Card(title: "Flights", systemImage: "airplane.departure") {
                Text("Every flight the app hears is recorded from arming to disarming. Runs of ground/fly_keys.py can be added from its CSV logs (ground/logs).")
                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button { importing = true } label: { Label("Add fly_keys.py logs…", systemImage: "square.and.arrow.down") }
                    if let note = model.importNote { Text(note).font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                }
                if model.flights.isEmpty {
                    Text("No flight yet.").font(.callout).foregroundStyle(.secondary)
                } else {
                    ForEach(model.flights.prefix(30)) { record in
                        FlightRow(record: record, isSelected: record.id == flight?.id)
                            .contentShape(Rectangle())
                            .onTapGesture { selected = record.id }
                    }
                }
            }
            if let flight {
                FlightDetail(record: flight)
                if model.flights.count > 1 {
                    HStack {
                        Picker("Compare with", selection: $compareWith) {
                            Text("No comparison").tag(String?.none)
                            ForEach(model.flights.filter { $0.id != flight.id }.prefix(30)) { other in
                                Text(other.startedAt.formatted(date: .abbreviated, time: .shortened)).tag(Optional(other.id))
                            }
                        }
                        .fixedSize()
                        Spacer()
                    }
                    if let other = model.flights.first(where: { $0.id == compareWith && $0.id != flight.id }) {
                        FlightCompareCard(a: flight, b: other)
                    }
                }
            }
            OnboardLogsCard(model: model, session: session)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .plainText], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { model.importFlyKeysLogs(urls) }
        }
        #if DEBUG
        // Pictures: `-showFlight N -compareFlights M` shows the N-th newest flight next to the M-th newest (0 = newest).
        .task {
            try? await Task.sleep(for: .seconds(4))
            let defaults = UserDefaults.standard
            if let n = defaults.object(forKey: "showFlight") as? Int ?? Int(defaults.string(forKey: "showFlight") ?? ""), model.flights.indices.contains(n) {
                selected = model.flights[n].id
            }
            if let m = defaults.object(forKey: "compareFlights") as? Int ?? Int(defaults.string(forKey: "compareFlights") ?? ""), model.flights.indices.contains(m) {
                compareWith = model.flights[m].id
            }
        }
        #endif
    }
}

struct FlightRow: View {
    var record: FlightRecord
    var isSelected: Bool

    var body: some View {
        let s = record.summary
        HStack(spacing: 10) {
            Image(systemName: record.source == .app ? "dot.radiowaves.left.and.right" : "keyboard")
                .foregroundStyle(.secondary).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(record.startedAt.formatted(date: .abbreviated, time: .shortened)).font(.callout.weight(.semibold))
                Text(verbatim: "\(Format.duration(s.armedSeconds)) armed · \(s.maxHeight.map { Format.number($0, digits: 2) + " m" } ?? "—") · \(record.ending)")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if let gap = s.longestLinkGap { Label(Format.number(gap, digits: 1) + " s", systemImage: "wifi.exclamationmark").font(.caption).foregroundStyle(.orange) }
        }
        .padding(6)
        .background(isSelected ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8))
    }
}

struct FlightDetail: View {
    var record: FlightRecord

    var body: some View {
        let a = record.analytics
        let s = a.summary
        Card(title: "Flight of \(record.startedAt.formatted(date: .abbreviated, time: .shortened))", systemImage: "chart.xyaxis.line") {
            FlightChartsView(record: record, analytics: a)
            CardGrid {
                VStack(alignment: .leading, spacing: 4) {
                    Row(title: "Recorded", value: Format.duration(a.recordSeconds))
                    Row(title: "Armed", value: Format.duration(s.armedSeconds))
                    Row(title: "In the air (> 0.15 m)", value: Format.duration(s.airborneSeconds))
                    Row(title: "Highest", value: s.maxHeight.map { Format.number($0, digits: 2) + " m" } ?? "—")
                    Row(title: "Largest tilt", value: s.maxTilt.map { Format.number($0, digits: 1) + "°" } ?? "—")
                    Row(title: "Modes", value: s.modes.joined(separator: ", "))
                    Row(title: "Ended", value: record.ending)
                    Row(title: "Events", value: "\(a.failsafes) failsafe · \(a.errors) error · \(a.warnings) warning",
                        level: a.failsafes + a.errors > 0 ? .alert : a.warnings > 0 ? .caution : .unknown)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Row(title: "Battery start → lowest → end", value: [s.batteryStart, s.batteryMin, s.batteryEnd].map { $0.map { Format.number($0, digits: 2) } ?? "—" }.joined(separator: " → ") + " V")
                    Row(title: "Charge used", value: a.milliampHoursUsed.map { Format.number($0, digits: 0) + " mAh" } ?? String(localized: "not measured"))
                    Row(title: "Current (mean / highest)", value: a.meanAmps.map { Format.number($0, digits: 1) + " / " + Format.number(a.maxAmps ?? $0, digits: 1) + " A" } ?? "—")
                    Row(title: "Throttle in the air (mean)", value: s.hoverThrottle.map { Format.number($0, digits: 0) + " %" } ?? "—")
                    Row(title: "Worst vibration", value: s.maxVibration.map { Format.number($0, digits: 1) + " m/s²" } ?? "—",
                        level: (s.maxVibration ?? 0) >= 30 ? .caution : .unknown)
                    Row(title: "Clipping events", value: s.clippingEvents.map(String.init) ?? "—", level: (s.clippingEvents ?? 0) > 0 ? .caution : .unknown)
                    Row(title: "Motor outputs in the air (mean, outputs 1–4)", value: s.motorMeans.map { $0.map { "\(Int($0))" }.joined(separator: " · ") } ?? String(localized: "not in this log"))
                    Row(title: "Spread between motors", value: s.motorSpread.map { "\(Int($0)) µs" } ?? "—", level: (s.motorSpread ?? 0) > 80 ? .caution : .unknown)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Row(title: "Link gaps while armed", value: "\(record.linkGaps.count)" + (s.longestLinkGap.map { ", longest " + Format.number($0, digits: 1) + " s" } ?? ""),
                        level: record.linkGaps.isEmpty ? .unknown : .caution)
                    Row(title: "Messages lost (mean / worst)", value: a.meanLoss.map { Format.number($0 * 100, digits: 1) + " / " + Format.number((a.worstLoss ?? $0) * 100, digits: 1) + " %" } ?? "—")
                    Row(title: "Oldest data shown", value: a.worstDataAge.map { Format.number($0, digits: 2) + " s" } ?? "—", level: (a.worstDataAge ?? 0) > 1 ? .caution : .unknown)
                    Row(title: "Weakest Wi-Fi signal", value: a.weakestSignal.map { "\($0) dBm" } ?? "—")
                }
            }
            MotorBalanceCard(balance: s.motorBalance)
            FlightReviewCard(review: a.review)
            FlightTimelineView(events: a.timeline)
            FlightExportButtons(record: record)
        }
    }
}

struct OnboardLogsCard: View {
    var model: AppModel
    var session: AircraftSession

    var body: some View {
        let t = session.telemetry
        Card(title: "Logs on the flight controller's memory card", systemImage: "sdcard") {
            Text("The controller writes a detailed log of every flight (all sensors, every motor output, 400 times a second). Downloading is only possible while the aircraft is disarmed and stops if it is armed; over this link it takes about 4 minutes per megabyte. The files open in ArduPilot tools (Mission Planner, UAV Log Viewer).")
                .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button { session.refreshLogList() } label: { Label(session.listingLogs ? "Asking…" : "Refresh list", systemImage: "arrow.clockwise") }
                    .disabled(!session.mayAsk)
                if let count = t.logCount { Text("\(count) log(s)").foregroundStyle(.secondary) }
                Spacer()
            }
            if let download = session.download {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: download.fraction) {
                        Text(verbatim: "Log \(download.id): \(Format.bytes(download.received)) of \(Format.bytes(download.size)) · \(Format.bytes(Int(download.bytesPerSecond(at: session.clock))))/s")
                            .font(.caption).monospacedDigit()
                    }
                    switch download.state {
                    case .running:
                        Button("Stop download", role: .cancel) { session.cancelDownload() }
                    case .finished:
                        HStack {
                            Label("Saved", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.caption)
                            Text(verbatim: download.file.path).font(.caption2).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                            #if os(macOS)
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([download.file]) }.font(.caption)
                            #endif
                        }
                    case .failed(let why):
                        Label(why, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.caption)
                    }
                }
            }
            ForEach(t.logs.sorted { $0.id > $1.id }) { log in
                HStack {
                    Text(verbatim: "#\(log.id)").font(.callout.monospaced().weight(.semibold)).frame(width: 44, alignment: .leading)
                    Text(verbatim: Format.bytes(log.size)).font(.callout).monospacedDigit()
                    Text(verbatim: log.date.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? String(localized: "no date (no GPS fix)"))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(verbatim: "≈ \(Format.duration(Double(log.size) / 4_000))").font(.caption).foregroundStyle(.secondary)
                    Button("Download") { model.downloadLog(log) }
                        .disabled(!session.mayAsk || session.download?.state == .running)
                }
            }
        }
    }
}

// MARK: Connection

struct ConnectionView: View {
    @Bindable var model: AppModel
    var session: AircraftSession
    var setup: BridgeSetup
    @State private var address = ""
    @State private var showPassword = false

    var body: some View {
        Page(title: "Connection") {
            ConnectionHero(session: session)
            CardGrid {
                Card(title: "Now", systemImage: "point.3.connected.trianglepath.dotted") {
                    Row(title: "State", value: session.isOnline ? String(localized: "online") : session.isRunning ? String(localized: "looking") : String(localized: "paused"))
                    Row(title: "Address", value: session.aircraft?.address ?? "—")
                    Row(title: "Found by", value: session.aircraft.map { Format.route($0.route) } ?? "—")
                    Row(title: "Carried by", value: session.transportInUse.map { $0 == .udp ? "UDP 14550" : "TCP 5760" } ?? "—")
                    Row(title: "Bridge firmware", value: session.aircraft?.identity.version.map { "DroneBridge \($0)" } ?? "—")
                    Row(title: "Wi-Fi signal at the aircraft", value: session.telemetry.radio?.value.rssiDBm.map { "\($0) dBm" } ?? "—")
                    Row(title: "Longest pause (last minute)", value: session.link.recentLongestSilence(at: session.clock).map { Format.number($0, digits: 2) + " s" } ?? "—")
                    if let note = session.searchNote { Text(note).font(.caption).foregroundStyle(.secondary) }
                }
                Card(title: "How to reach the aircraft", systemImage: "arrow.triangle.branch") {
                    Picker("Carried by", selection: $model.transport) {
                        Text("Automatic (UDP, else TCP)").tag(FinderConfig.Transport.automatic)
                        Text("UDP only").tag(FinderConfig.Transport.udp)
                        Text("TCP only").tag(FinderConfig.Transport.tcp)
                    }
                    Text("UDP is the usual way for MAVLink: a lost Wi-Fi packet is simply skipped. Over TCP every loss stops the stream until it is sent again (pauses of 1-2 s).")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Divider()
                    Text("Where").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Button { model.fixedAddress = nil } label: {
                        Label("Search: name, last address, own network", systemImage: model.fixedAddress == nil ? "largecircle.fill.circle" : "circle")
                    }.buttonStyle(.plain)
                    Button { model.fixedAddress = BridgeSetup.directAddress } label: {
                        Label("Only the aircraft's own network (\(BridgeSetup.directAddress))", systemImage: model.fixedAddress == BridgeSetup.directAddress ? "largecircle.fill.circle" : "circle")
                    }.buttonStyle(.plain)
                    HStack {
                        TextField("Fixed address, e.g. 198.51.100.46", text: $address).textFieldStyle(.roundedBorder).autocorrectionDisabled()
                        Button("Use") { model.fixedAddress = address.trimmingCharacters(in: .whitespaces).isEmpty ? nil : address.trimmingCharacters(in: .whitespaces) }
                    }
                    if let fixed = model.fixedAddress, fixed != BridgeSetup.directAddress { Text("Using \(fixed)").font(.caption).foregroundStyle(.secondary) }
                }
            }
            BridgeSetupCard(session: session, setup: setup, showPassword: $showPassword)
            LinkOptionsCard()
        }
        .onAppear { address = model.fixedAddress ?? "" }
    }
}

struct BridgeSetupCard: View {
    var session: AircraftSession
    var setup: BridgeSetup
    @Binding var showPassword: Bool

    var body: some View {
        Card(title: "Bridge on the aircraft (DroneBridge)", systemImage: "wifi.router") {
            if let blocked = setup.blocked {
                Label(blocked, systemImage: "lock").font(.footnote).foregroundStyle(.secondary)
            }
            HStack {
                Button { Task { await setup.read() } } label: { Label("Read its settings", systemImage: "doc.text.magnifyingglass") }
                    .disabled(session.aircraft == nil)
                Button { Task { await setup.clearClients() } } label: { Label("Clear Bridge Clients", systemImage: "person.2.slash") }
                    .disabled(setup.blocked != nil)
                    .help("Takes the addresses of ended ground programs off the bridge's list (motors off only) and shows any program that is still running.")
                Spacer()
            }
            if let stats = session.bridgeStats?.value {
                let others = stats.udpClientAddresses.filter { $0 != session.ownBridgeEntry }
                Row(title: "On the bridge's list", value: others.isEmpty && stats.tcpClients == 0 ? String(localized: "only this app")
                    : (others.map { "UDP \($0)" } + (stats.tcpClients > 0 ? ["\(stats.tcpClients) TCP"] : [])).joined(separator: ", "),
                    level: others.isEmpty && stats.tcpClients == 0 ? .unknown : .caution)
            }
            if let s = setup.settings {
                Row(title: "Mode", value: s.mode?.name ?? "—")
                Row(title: "Network", value: s.networkName.map { $0 == BridgeSetup.directNetworkName ? $0 : Format.hidden($0) } ?? "—")
                Row(title: "Packet size", value: s.packetSize.map { "\($0) bytes" } ?? "—", level: (s.packetSize ?? 0) > 256 ? .caution : .unknown)
                Row(title: "Channel", value: s.channel.map(String.init) ?? "—")
                Row(title: "Serial speed", value: s.baud.map { "\($0) baud" } ?? "—")
                if (s.packetSize ?? 0) > BridgeSetup.recommendedPacketSize {
                    Text("Packets of \(s.packetSize ?? 0) bytes make the telemetry arrive in bursts about 0.2 s apart. Measured on the Q450-P1: with 128 bytes the median gap fell from 0.150 s to 0.035 s at the same data rate.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button { Task { await setup.setPacketSize(BridgeSetup.recommendedPacketSize) } } label: {
                        Label("Use 128-byte packets", systemImage: "square.split.2x2")
                    }
                    .disabled(setup.blocked != nil)
                }
                Divider()
                if s.mode == .client {
                    Text("Direct link: the bridge makes its own Wi-Fi network \"\(BridgeSetup.directNetworkName)\" and this Mac or iPhone joins it. Works anywhere, no router in between. The home network's name and password are kept in this device's Keychain to switch back. While joined, this device has no internet.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button { Task { await setup.useDirectNetwork() } } label: { Label("Switch the bridge to its own network", systemImage: "wifi.circle") }
                        .disabled(setup.blocked != nil)
                } else if s.mode == .accessPoint {
                    Button { Task { await setup.useHomeNetwork() } } label: { Label("Back to the home network", systemImage: "house") }
                        .disabled(setup.blocked != nil || !setup.hasSavedHomeNetwork)
                }
            }
            if let password = setup.directPassword {
                Divider()
                Text("Own network of the aircraft").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Row(title: "Name", value: BridgeSetup.directNetworkName)
                HStack {
                    Row(title: "Password", value: showPassword ? password : "••••••••••••••")
                    Button(showPassword ? "Hide" : "Show") { showPassword.toggle() }.font(.caption)
                }
                Text("Join it in the Wi-Fi menu of this device; the app then finds the aircraft at \(BridgeSetup.directAddress). If the bridge cannot be reached at all: short press on its BOOT button starts its factory network \"DroneBridge for ESP32\".")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            switch setup.step {
            case .idle: EmptyView()
            case .working(let text): HStack { ProgressView().controlSize(.small); Text(text).font(.caption) }
            case .done(let text): Label(text, systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
            case .failed(let text): Label(text, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
            }
        }
    }
}

/// The ways to link the computer and the aircraft, as studied (docs/APP_PLAN.md).
struct LinkOptionsCard: View {
    var body: some View {
        Card(title: "Ways to link", systemImage: "list.bullet.rectangle") {
            option("Home Wi-Fi (now)", "Bridge and computer on the same router. Works at home only; the router is one more hop.", ready: true)
            option("Direct: the aircraft's own network", "The bridge is the access point, the Mac or iPhone joins it. Anywhere, lowest delay. The device loses internet while joined.", ready: true)
            option("Phone hotspot", "The iPhone's Personal Hotspot as the bridge's network; the Mac joins the hotspot too. Keeps internet on the phone.", ready: false)
            option("Long range (ESP-NOW)", "A second ESP32 on the Mac's USB talks to the bridge directly, up to about 1 km; the Mac keeps its Wi-Fi.", ready: false)
            Text("A Mac app cannot create a Wi-Fi network by itself (macOS offers no way to start one from an app).").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func option(_ title: LocalizedStringKey, _ detail: LocalizedStringKey, ready: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: ready ? "checkmark.circle.fill" : "clock").foregroundStyle(ready ? Color.green : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// D81: what the record shows beyond the charts, each line marked read or worked out.
struct FlightReviewCard: View {
    var review: FlightReview

    var body: some View {
        Card(title: "Flight review", systemImage: "waveform.path.ecg") {
            Text("From the app's own record, not the onboard log. Indoors the height is the barometer's. \u{201C}Worked out\u{201D} = a model or a threshold, not a reading.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if review.findings.isEmpty {
                Label("Nothing unusual found.", systemImage: "checkmark.circle").font(.callout).foregroundStyle(.green)
            } else {
                ForEach(review.findings) { f in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: String(format: "%.1f s", f.t)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
                        Image(systemName: Self.symbol(f.kind)).foregroundStyle(Self.tint(f.kind)).frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: f.text).font(.callout).fixedSize(horizontal: false, vertical: true)
                            Text(verbatim: f.kind.rawValue + (f.inferred ? " · worked out" : " · read")).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    static func symbol(_ kind: FlightReview.Finding.Kind) -> String {
        switch kind {
        case .impact: "burst"
        case .saturation: "gauge.with.dots.needle.100percent"
        case .estimate: "barometer"
        case .askedHeight: "arrow.up.to.line"
        case .climbResponse: "arrow.up.circle"
        case .leanResponse: "arrow.left.and.right.circle"
        case .reading: "exclamationmark.triangle"
        }
    }

    static func tint(_ kind: FlightReview.Finding.Kind) -> Color {
        switch kind {
        case .impact, .saturation: .red
        case .estimate, .askedHeight, .reading: .orange
        case .climbResponse, .leanResponse: .accentColor
        }
    }
}
