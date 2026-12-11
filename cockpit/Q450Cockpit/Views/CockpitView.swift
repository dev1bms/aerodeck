import AeroDeckCore
import SwiftUI

/// The whole screen: who is on the line, the armed state, the instruments, the controller's messages.
struct CockpitView: View {
    @Environment(\.look) private var look
    @Environment(\.dynamicTypeSize) private var typeSize
    @Bindable var model: AppModel
    var session: AircraftSession

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(session.config.isDemo ? "AeroDeck (demo)" : "AeroDeck")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .principal) { BrandLockup(markHeight: 22, showsTagline: false) }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { model.showAbout = true } label: { Image(systemName: "info.circle") }
                            .accessibilityLabel("About AeroDeck")
                    }
                }
                #endif
        }
    }

    private var content: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width >= 760
            ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 12) {
                    StatusHeader(session: session, linkEnabled: $model.linkEnabled)
                    ArmedBanner(session: session)
                    if wide {
                        HStack(alignment: .top, spacing: 12) {
                            AttitudeCard(session: session)
                                .frame(width: min(360, geometry.size.width * 0.36))
                            VStack(spacing: 12) {
                                HStack(alignment: .top, spacing: 12) {
                                    BatteryCard(session: session)
                                    HeightCard(session: session)
                                }
                                HStack(alignment: .top, spacing: 12) {
                                    VibrationCard(session: session)
                                    LinkCard(session: session)
                                }
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    } else {
                        pair { BatteryCard(session: session) } _: { HeightCard(session: session) }
                        AttitudeCard(session: session)
                        pair { VibrationCard(session: session) } _: { LinkCard(session: session) }
                    }
                    MessagesCard(session: session)
                    Footer(model: model, session: session)
                        .id("bottom")
                }
                .padding(.horizontal, wide ? 20 : 14)
                .padding(.vertical, 12)
                .frame(maxWidth: 1180)
                .frame(maxWidth: .infinity)
            }
            .background(look.background.ignoresSafeArea())
            .modifier(SolidTopEdge())
            .task {
                // Development aid for screenshots: `-startAt bottom` shows the lower part of the screen.
                guard UserDefaults.standard.string(forKey: "startAt") == "bottom" else { return }
                try? await Task.sleep(for: .seconds(4))
                proxy.scrollTo("bottom", anchor: .bottom)
            }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 520)
        #endif
    }

    /// Two cards side by side; one under the other when the text is set very large.
    @ViewBuilder
    private func pair<A: View, B: View>(@ViewBuilder _ first: () -> A, @ViewBuilder _ second: () -> B) -> some View {
        if typeSize >= .accessibility1 {
            first()
            second()
        } else {
            HStack(alignment: .top, spacing: 12) {
                first()
                second()
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Keeps the title readable: content that scrolls under the bar is cut off instead of shining through it.
private struct SolidTopEdge: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            content.scrollEdgeEffectStyle(.hard, for: .top)
        } else {
            content
        }
    }
}

// MARK: Who is on the line

struct StatusHeader: View {
    @Environment(\.look) private var look
    var session: AircraftSession
    @Binding var linkEnabled: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(verbatim: "Q450-P1")
                            .font(.title2.weight(.bold))
                        if session.config.isDemo {
                            Text("DEMO · fake aircraft")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(.orange.opacity(0.2), in: Capsule())
                                .foregroundStyle(.orange)
                        }
                    }
                    statusLine
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 3) {
                    Text("Link")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Toggle("Link", isOn: $linkEnabled)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .accessibilityLabel("Link to the aircraft")
                        .help("Off: the app does not look for the aircraft and holds no connection")
                }
            }
            if let detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if session.localNetworkDenied {
                Label("Local Network access is switched off for this app. Turn it on in Settings › Privacy & Security › Local Network.",
                      systemImage: "wifi.exclamationmark")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardChrome(look)
    }

    @ViewBuilder private var statusLine: some View {
        switch session.phase {
        case .paused:
            Label("Link paused", systemImage: "pause.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
        case .searching(let since):
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Looking for the aircraft · \(Int(max(0, session.clock.timeIntervalSince(since)))) s")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
            }
            .foregroundStyle(.secondary)
        case .connecting:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Bridge found · waiting for the flight controller")
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(.orange)
        case .online:
            Label("Online", systemImage: "dot.radiowaves.left.and.right")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.green)
        }
    }

    private var detail: String? {
        switch session.phase {
        case .paused:
            return String(localized: "The app is not looking and holds no connection. Switch the link on to find the aircraft.")
        case .searching:
            var parts = [String(localized: "Is the battery plugged in? The bridge needs about 20 s to join the Wi-Fi.")]
            if let note = session.searchNote { parts.append(String(localized: "Last try: \(note).")) }
            if let seen = session.lastSeen {
                parts.append(String(localized: "Last heard \(Format.seconds(session.clock.timeIntervalSince(seen))) s ago; the readings below are old."))
            }
            return parts.joined(separator: " ")
        case .connecting(let aircraft), .online(let aircraft):
            var parts = [aircraft.address, Format.route(aircraft.route)]
            if let transport = session.transportInUse { parts.append(transport.rawValue) }
            if let version = aircraft.identity.version { parts.append(String(localized: "bridge \(version)")) }
            return parts.joined(separator: " · ")
        }
    }
}

// MARK: Armed state, mode, pre-arm

struct ArmedBanner: View {
    @Environment(\.look) private var look
    var session: AircraftSession

    var body: some View {
        let telemetry = session.telemetry
        let fresh = telemetry.heartbeat?.isFresh(at: session.clock) ?? false
        let armed = telemetry.isArmed
        // One row when it fits; with long words or large text the armed state gets a row of its own.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 12) {
                pill(armed)
                mode(telemetry)
                Spacer(minLength: 6)
                preArm(telemetry)
            }
            VStack(alignment: .leading, spacing: 10) {
                pill(armed)
                HStack(alignment: .top, spacing: 12) {
                    mode(telemetry)
                    Spacer(minLength: 6)
                    preArm(telemetry)
                }
            }
        }
        .opacity(fresh || armed == nil ? 1 : 0.5)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardChrome(look)
        .overlay {
            if armed == true {
                RoundedRectangle(cornerRadius: look.corner, style: .continuous).strokeBorder(.red, lineWidth: 2)
            }
        }
    }

    @ViewBuilder private func pill(_ armed: Bool?) -> some View {
        Group {
            switch armed {
            case true?:
                Label("ARMED", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(.red, in: Capsule())
            case false?:
                Label("DISARMED", systemImage: "lock.fill")
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(.secondary.opacity(0.18), in: Capsule())
            case nil:
                Label("NO DATA", systemImage: "questionmark.circle")
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(.secondary.opacity(0.12), in: Capsule())
            }
        }
        .font(.headline.weight(.bold))
        .lineLimit(1)
        .fixedSize()
        .accessibilityLabel(armed == true ? "Armed: motors are live" : armed == false ? "Disarmed" : "Armed state unknown")
    }

    @ViewBuilder private func mode(_ telemetry: TelemetryState) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Flight mode")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(verbatim: telemetry.mode?.name ?? "—")
                .font(.headline)
        }
        .lineLimit(1)
    }

    @ViewBuilder private func preArm(_ telemetry: TelemetryState) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text("Pre-arm checks")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            switch telemetry.preArmChecksPass?.value {
            case true?:
                Label("Pass", systemImage: Level.good.symbol).foregroundStyle(.green)
            case false?:
                Label("Not ready", systemImage: Level.caution.symbol).foregroundStyle(.orange)
            case nil:
                Text(verbatim: "—").foregroundStyle(.secondary)
            }
        }
        .font(.headline)
        .lineLimit(1)
    }
}

// MARK: Instruments

struct BatteryCard: View {
    var session: AircraftSession

    /// 3S pack. The controller lands by itself at 10.5 V (low) and 10.0 V (critical): `docs/PROJECT_STATE.md`.
    static func level(_ volts: Double) -> Level {
        volts < 10.5 ? .alert : volts < 10.9 ? .caution : .good
    }

    var body: some View {
        let reading = session.telemetry.battery
        let old = reading.map { !$0.isFresh(at: session.clock) } ?? false
        Card(title: "Battery", systemImage: "battery.75percent", age: reading?.age(at: session.clock), isOld: old) {
            if let volts = reading?.value {
                let level = Self.level(volts)
                BigNumber(text: Format.number(volts, digits: 2), unit: "V", color: level == .good ? .primary : level.color)
                LevelBar(fraction: (volts - 9.9) / (12.6 - 9.9), color: level.color)
                    .accessibilityHidden(true)
                Label(level == .alert ? "Low: the controller lands at 10.5 V" : level == .caution ? "Getting low: land soon" : "\(Format.number(volts / 3, digits: 2)) V per cell",
                      systemImage: level.symbol)
                    .font(.footnote)
                    .foregroundStyle(level == .good ? Color.secondary : level.color)
            } else {
                BigNumber(text: "—", unit: "V", color: .secondary)
                Text("No battery reading yet").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct HeightCard: View {
    var session: AircraftSession

    var body: some View {
        let telemetry = session.telemetry
        let old = telemetry.height.map { !$0.isFresh(at: session.clock) } ?? false
        Card(title: "Height above start", systemImage: "arrow.up.and.down", age: telemetry.height?.age(at: session.clock), isOld: old) {
            if let height = telemetry.height?.value {
                BigNumber(text: Format.signed(height, digits: 2), unit: "m")
            } else {
                BigNumber(text: "—", unit: "m", color: .secondary)
            }
            if let climb = telemetry.climb?.value {
                Label("\(Format.signed(climb, digits: 2)) m/s", systemImage: climb > 0.05 ? "arrow.up" : climb < -0.05 ? "arrow.down" : "minus")
                    .font(.callout.weight(.medium))
                    .monospacedDigit()
                    .accessibilityLabel("climb rate \(Format.signed(climb, digits: 2)) metres per second")
            }
            if let throttle = telemetry.throttle?.value {
                Text("Motor output \(throttle) %")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct AttitudeCard: View {
    var session: AircraftSession

    var body: some View {
        let reading = session.telemetry.attitude
        let old = reading.map { !$0.isFresh(at: session.clock) } ?? false
        Card(title: "Attitude", systemImage: "gyroscope", age: reading?.age(at: session.clock), isOld: old) {
            HStack(alignment: .center, spacing: 16) {
                HorizonView(roll: reading?.value.roll ?? 0, pitch: reading?.value.pitch ?? 0, hasData: reading != nil)
                    .frame(maxWidth: 220, maxHeight: 220)
                VStack(alignment: .leading, spacing: 10) {
                    angle("Roll", reading?.value.roll, positive: "right", negative: "left")
                    angle("Pitch", reading?.value.pitch, positive: "nose up", negative: "nose down")
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func angle(_ title: LocalizedStringKey, _ value: Double?, positive: LocalizedStringKey, negative: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            Text(verbatim: value.map { Format.signed($0, digits: 1) + "°" } ?? "—")
                .font(.title2.weight(.semibold))
                .monospacedDigit()
            if let value, abs(value) >= 0.5 {
                Text(value > 0 ? positive : negative).font(.caption).foregroundStyle(.secondary)
            } else {
                Text("level").font(.caption).foregroundStyle(.secondary).opacity(value == nil ? 0 : 1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Artificial horizon: the world turns against the roll and moves with the pitch; the aircraft mark stays put.
struct HorizonView: View {
    var roll: Double
    var pitch: Double
    var hasData: Bool

    var body: some View {
        GeometryReader { geometry in
            let size = min(geometry.size.width, geometry.size.height)
            let perDegree = size / 70
            ZStack {
                VStack(spacing: 0) {
                    Rectangle().fill(Color(red: 0.33, green: 0.60, blue: 0.86))
                    Rectangle().fill(Color(red: 0.52, green: 0.39, blue: 0.27))
                }
                .frame(width: size * 3, height: size * 3)
                .overlay(Rectangle().fill(.white).frame(height: 2))
                .overlay {
                    ForEach([-20, -10, 10, 20], id: \.self) { mark in
                        Rectangle().fill(.white.opacity(0.85))
                            .frame(width: size * (mark % 20 == 0 ? 0.26 : 0.16), height: 1.5)
                            .offset(y: -Double(mark) * perDegree)
                    }
                }
                .offset(y: pitch * perDegree)
                .rotationEffect(.degrees(-roll))
                .saturation(hasData ? 1 : 0)
                .opacity(hasData ? 1 : 0.35)

                // The aircraft: two wings and a centre dot.
                HStack(spacing: size * 0.12) {
                    Capsule().frame(width: size * 0.22, height: 4)
                    Circle().frame(width: 8, height: 8)
                    Capsule().frame(width: size * 0.22, height: 4)
                }
                .foregroundStyle(.yellow)
                .shadow(color: .black.opacity(0.5), radius: 1)
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(.secondary.opacity(0.5), lineWidth: 1.5))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("Artificial horizon")
        .accessibilityValue(hasData ? "roll \(Format.signed(roll, digits: 0)) degrees, pitch \(Format.signed(pitch, digits: 0)) degrees" : "no data")
    }
}

struct VibrationCard: View {
    var session: AircraftSession

    /// ArduPilot: under 30 m/s² is normal, over 60 is a problem (`fly_keys.py --hold` lands at 60).
    static func level(_ value: Double) -> Level {
        value >= 60 ? .alert : value >= 30 ? .caution : .good
    }

    var body: some View {
        let reading = session.telemetry.vibration
        let old = reading.map { !$0.isFresh(at: session.clock) } ?? false
        Card(title: "Vibration", systemImage: "waveform.path", age: reading?.age(at: session.clock), isOld: old) {
            if let vibration = reading?.value {
                let level = Self.level(vibration.worst)
                BigNumber(text: Format.number(vibration.worst, digits: 1), unit: "m/s²", color: level == .good ? .primary : level.color)
                VStack(spacing: 4) {
                    axis("X", vibration.x)
                    axis("Y", vibration.y)
                    axis("Z", vibration.z)
                }
                Label(vibration.clipping == 0 ? "No clipping" : "Clipping: \(vibration.clipping)", systemImage: vibration.clipping == 0 ? level.symbol : Level.caution.symbol)
                    .font(.footnote)
                    .foregroundStyle(vibration.clipping == 0 && level == .good ? Color.secondary : (vibration.clipping == 0 ? level.color : .orange))
            } else {
                BigNumber(text: "—", unit: "m/s²", color: .secondary)
                Text("No vibration reading yet").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func axis(_ name: String, _ value: Double) -> some View {
        HStack(spacing: 6) {
            Text(verbatim: name).font(.caption2.weight(.semibold)).foregroundStyle(.secondary).frame(width: 12)
            LevelBar(fraction: value / 60, color: Self.level(value).color)
            Text(verbatim: Format.number(value, digits: 1)).font(.caption2).monospacedDigit().foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
        }
        .accessibilityHidden(true)
    }
}

struct LinkCard: View {
    var session: AircraftSession

    var body: some View {
        let link = session.link
        let now = session.clock
        let sinceHeartbeat = link.secondsSinceHeartbeat(at: now)
        Card(title: "Link", systemImage: "antenna.radiowaves.left.and.right") {
            if let sinceHeartbeat, session.isRunning {
                let late = sinceHeartbeat > 1.5
                let level: Level = sinceHeartbeat > 3 ? .alert : late ? .caution : .good
                BigNumber(text: Format.number(late ? sinceHeartbeat : (link.lastHeartbeatGap ?? sinceHeartbeat), digits: 1), unit: "s",
                          color: level == .good ? .primary : level.color)
                Label(late ? "Heartbeat is late" : "Between heartbeats", systemImage: level.symbol)
                    .font(.footnote)
                    .foregroundStyle(level == .good ? Color.secondary : level.color)
                VStack(alignment: .leading, spacing: 3) {
                    row("Lost packets", lossText(link, now), level: lossLevel(link, now))
                    row("Messages", "\(Format.number(link.recentFramesPerSecond(at: now), digits: 0)) /s")
                    row("Longest pause", link.recentLongestSilence(at: now).map { "\(Format.number($0, digits: 2)) s" } ?? "—",
                        level: (link.recentLongestSilence(at: now) ?? 0) >= LinkStats.stallThreshold ? .caution : .unknown)
                    row("Stalls over 1.5 s", "\(link.stalls.count)", level: link.stalls.isEmpty ? .unknown : .caution)
                }
            } else {
                BigNumber(text: "—", unit: "s", color: .secondary)
                Text("No heartbeat from the flight controller").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func lossText(_ link: LinkStats, _ now: Date) -> String {
        guard let loss = link.recentLoss(at: now) else { return "—" }
        return "\(Format.number(loss * 100, digits: 1)) % (\(link.framesLost))"
    }

    private func lossLevel(_ link: LinkStats, _ now: Date) -> Level {
        guard let loss = link.recentLoss(at: now) else { return .unknown }
        return loss > 0.05 ? .alert : loss > 0.005 ? .caution : .unknown
    }

    private func row(_ title: LocalizedStringKey, _ value: String, level: Level = .unknown) -> some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(verbatim: value).monospacedDigit().foregroundStyle(level == .unknown ? Color.primary : level.color)
        }
        .font(.caption)
    }
}

// MARK: Messages of the controller

struct MessagesCard: View {
    var session: AircraftSession

    var body: some View {
        let messages = Array(session.telemetry.messages.suffix(40).reversed())
        Card(title: "Messages from the flight controller", systemImage: "text.bubble") {
            if messages.isEmpty {
                Text("No messages yet. Reasons for a refused arming (\"PreArm: …\") appear here.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(messages) { message in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: symbol(message))
                                .foregroundStyle(color(message))
                                .frame(width: 16)
                                .accessibilityLabel(message.severity <= 3 ? "error" : message.severity == 4 ? "warning" : "information")
                            Text(verbatim: message.text)
                                .font(.callout.weight(message.isPreArm ? .semibold : .regular))
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            if message.count > 1 {
                                Text(verbatim: "×\(message.count)").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 6)
                            Text(verbatim: Format.time(message.lastAt)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func symbol(_ message: StatusMessage) -> String {
        message.isPreArm ? "hand.raised.fill" : message.severity <= 3 ? Level.alert.symbol : message.severity == 4 ? Level.caution.symbol : "info.circle"
    }

    private func color(_ message: StatusMessage) -> Color {
        message.severity <= 3 && !message.isPreArm ? .red : message.severity <= 4 || message.isPreArm ? .orange : .secondary
    }
}

// MARK: What this app does and does not do

struct Footer: View {
    var model: AppModel
    var session: AircraftSession

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Questions only: this app cannot arm, change the flight mode, move the aircraft or write a flight-controller parameter.", systemImage: "eye")
                .font(.footnote.weight(.medium))
            Text(sendingText)
                .font(.caption)
                .foregroundStyle(.secondary)
            ForEach(session.journal.suffix(4).reversed()) { entry in
                Text(verbatim: "\(Format.time(entry.date))  \(describe(entry))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text(verbatim: "\(Brand.name) \(Brand.version) · \(Brand.tagline)")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .padding(.top, 4)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var sendingText: String {
        let bytes = session.outboundByteCount
        if session.telemetry.isArmed == true {
            return String(localized: "Armed: the app sends nothing to the flight controller, it only listens. Sent so far: \(bytes) bytes.")
        }
        switch session.rateRequests {
        case .confirmed:
            return String(localized: "Sent so far: \(bytes) bytes (its heartbeat, the telemetry-rate requests accepted by the controller, and read-only questions).")
        case .sent:
            return String(localized: "Sent so far: \(bytes) bytes (its own heartbeat and the telemetry-rate requests, waiting for the controller's answer).")
        case .notSent, .heldWhileArmed:
            return String(localized: "Sent so far: \(bytes) bytes.")
        }
    }

    private func describe(_ entry: JournalEntry) -> String {
        switch entry.kind {
        case .found(let aircraft, let seconds):
            String(localized: "found at \(aircraft.address) after \(Format.seconds(seconds)) s of looking")
        case .controllerHeard(let uptime):
            uptime.map { String(localized: "flight controller heard; it had been running for \(Format.seconds($0)) s") } ?? String(localized: "flight controller heard")
        case .lost(let reason):
            String(localized: "lost: \(reason)")
        case .note(let text):
            text
        }
    }
}
