import AeroDeckCore
import SwiftUI

// The AeroDeck brand moments (decision D70): the welcome at the first start, About, and the panel at the top of the
// Connection screen. They only show state; none of them changes how the app connects or flies.

// MARK: Welcome

struct WelcomeView: View {
    var openConnection: () -> Void
    var close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            hero
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Welcome to AeroDeck").font(.title2.weight(.bold))
                        Text("A ground control station for ArduPilot multicopters: live readings, flight control with safeguards and a record of every flight.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        feature("gauge.with.dots.needle.67percent", "Live cockpit",
                                "Battery, height, attitude, vibration, link quality and the flight controller's own messages as they happen.")
                        feature("shield.lefthalf.filled", "Safety first",
                                "Until you take the controls on the Fly screen, AeroDeck only listens and asks questions: it cannot arm or move the aircraft.")
                        feature("chart.xyaxis.line", "Flights and logs",
                                "Every flight is recorded with its charts; the controller's own logs download over the same link.")
                    }
                    aircraftRow
                }
                .padding(24)
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            Divider()
            footer
        }
        .background(Brand.surface)
        .foregroundStyle(Brand.textPrimary, Brand.textSecondary, Brand.textMuted)
        #if os(macOS)
        .frame(width: 600, height: 740)
        #endif
    }

    /// Mac: version on the left, both buttons on one line. iPhone: two full-width buttons stacked, the main one on
    /// top, so neither label has to wrap on a narrow screen.
    @ViewBuilder private var footer: some View {
        #if os(macOS)
        HStack(spacing: 12) {
            Text(verbatim: "AeroDeck \(Brand.version)").font(.caption).foregroundStyle(.tertiary)
            Spacer()
            Button("Connection Settings…", action: openConnection)
            Button(action: close) {
                Text("Get Started").foregroundStyle(Brand.onAccent)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        #else
        VStack(spacing: 10) {
            Button(action: close) {
                Text("Get Started").font(.headline).foregroundStyle(Brand.onAccent).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            Button("Connection Settings…", action: openConnection)
                .font(.subheadline.weight(.medium))
            Text(verbatim: "AeroDeck \(Brand.version)").font(.caption2).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.top, 14)
        .padding(.bottom, 8)
        #endif
    }

    private var hero: some View {
        ZStack {
            BrandPanelBackground()
            VStack(spacing: 18) {
                BrandEmblem(size: 150)
                BrandLockup(layout: .stacked, markHeight: 92, showsMark: false, onPanel: true)
            }
            .padding(.vertical, 28)
        }
        .frame(height: 280)
        .environment(\.colorScheme, .dark)
    }

    private func feature(_ symbol: String, _ title: LocalizedStringKey, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Brand.accent)
                .frame(width: 34, height: 34)
                .background(Brand.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var aircraftRow: some View {
        HStack(spacing: 12) {
            BrandMark().frame(height: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text("Current aircraft").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(verbatim: "\(Brand.currentAircraft) · ArduCopter · DroneBridge Wi-Fi").font(.callout.weight(.medium))
            }
            Spacer()
        }
        .padding(12)
        .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Brand.hairline))
    }
}

// MARK: About

struct AboutView: View {
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                BrandPanelBackground()
                VStack(spacing: 16) {
                    BrandEmblem(size: 120)
                    BrandLockup(layout: .stacked, markHeight: 78, showsMark: false, onPanel: true)
                    Text("Version \(Brand.version)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Brand.Panel.muted)
                        .monospacedDigit()
                }
                .padding(.vertical, 26)
            }
            .environment(\.colorScheme, .dark)
            VStack(alignment: .leading, spacing: 9) {
                Row(title: "Product", value: String(localized: "Drone ground control station"))
                Row(title: "Platforms", value: "macOS · iOS")
                Row(title: "Flight controller", value: "ArduPilot (ArduCopter) · MAVLink 2")
                Row(title: "Current aircraft", value: Brand.currentAircraft)
                Divider().padding(.vertical, 2)
                Text("The wordmark is set in IBM Plex Sans (SIL Open Font License 1.1).")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
        }
        .background(Brand.surface)
        .foregroundStyle(Brand.textPrimary, Brand.textSecondary, Brand.textMuted)
        #if os(macOS)
        .frame(width: 380)
        .fixedSize(horizontal: false, vertical: true)
        #endif
    }
}

// MARK: Connection

/// The top of the Connection screen: the aircraft, the state of the link and its live numbers on the brand's dark
/// instrument panel. The radar sweep turns while the app looks for the aircraft.
struct ConnectionHero: View {
    @Environment(\.look) private var look
    var session: AircraftSession

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 24) {
                BrandEmblem(size: 124, sweep: isLooking)
                identity
                Spacer(minLength: 12)
                readouts.frame(width: 250)
            }
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 18) {
                    BrandEmblem(size: 96, sweep: isLooking)
                    identity
                }
                readouts
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { BrandPanelBackground() }
        .clipShape(RoundedRectangle(cornerRadius: look.corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: look.corner, style: .continuous).strokeBorder(Brand.Panel.line))
        .environment(\.colorScheme, .dark)
        .foregroundStyle(Brand.Panel.text, Brand.Panel.secondary, Brand.Panel.muted)
    }

    private var isLooking: Bool {
        switch session.phase {
        case .searching, .connecting: true
        default: false
        }
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("AIRCRAFT").font(.caption2.weight(.bold)).tracking(1.4).foregroundStyle(.tertiary)
            Text(verbatim: Brand.currentAircraft).font(.system(size: 30, weight: .bold)).lineLimit(1)
            status
            if let detail {
                Text(verbatim: detail).font(.footnote).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var status: some View {
        switch session.phase {
        case .paused:
            Label("Link paused", systemImage: "pause.circle.fill").foregroundStyle(.secondary)
                .font(.headline)
        case .searching(let since):
            Label("Looking for the aircraft · \(Int(max(0, session.clock.timeIntervalSince(since)))) s", systemImage: "dot.radiowaves.left.and.right")
                .foregroundStyle(Brand.logoBlue).font(.headline).monospacedDigit()
        case .connecting:
            Label("Bridge found · waiting for the flight controller", systemImage: "antenna.radiowaves.left.and.right")
                .foregroundStyle(.orange).font(.headline)
        case .online:
            Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.headline)
        }
    }

    private var detail: String? {
        guard let aircraft = session.aircraft else { return session.searchNote }
        var parts = [aircraft.address, Format.route(aircraft.route)]
        if let version = aircraft.identity.version { parts.append("DroneBridge \(version)") }
        return parts.joined(separator: " · ")
    }

    private var readouts: some View {
        let now = session.clock
        let heartbeat = session.isRunning ? session.link.secondsSinceHeartbeat(at: now).map { max(0, $0) } : nil
        return VStack(spacing: 0) {
            readout("Heartbeat", heartbeat.map { Format.number($0, digits: 1) + " s" } ?? "—",
                    level: heartbeat.map { $0 > 3 ? .alert : $0 > 1.5 ? .caution : .good } ?? .unknown)
            Divider().overlay(Brand.Panel.line)
            readout("Signal at the aircraft", session.telemetry.radio?.value.rssiDBm.map { "\($0) dBm" } ?? "—")
            Divider().overlay(Brand.Panel.line)
            readout("Carried by", session.transportInUse.map { $0 == .udp ? "UDP 14550" : "TCP 5760" } ?? "—")
            Divider().overlay(Brand.Panel.line)
            readout("Messages", session.isOnline ? "\(Format.number(session.link.recentFramesPerSecond(at: now), digits: 0)) /s" : "—")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Brand.Panel.line))
    }

    private func readout(_ title: LocalizedStringKey, _ value: String, level: Level = .unknown) -> some View {
        HStack {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(verbatim: value).font(.callout.weight(.semibold)).monospacedDigit()
                .foregroundStyle(level == .unknown || level == .good ? Brand.Panel.text : level.color)
        }
        .padding(.vertical, 7)
        .accessibilityElement(children: .combine)
    }
}
