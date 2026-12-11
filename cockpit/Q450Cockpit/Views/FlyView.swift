import AeroDeckCore
import SwiftUI

// Stage A3.2: flying with the keys of ground/fly_keys.py; stage A4: place and limits, the pre-flight checklist, the
// controller's safety settings, and the iPhone's touch screen (TouchFlyView). The screen only shows and passes keys
// and sticks on; every decision is in AeroDeckCore/Flight.

struct FlyView: View {
    @Bindable var model: AppModel
    var session: AircraftSession
    var flight: FlightControl

    var body: some View {
        Page(title: "Fly") {
            #if os(macOS)
            ControlsCard(model: model, session: session, flight: flight)
            if flight.isOff {
                HStack(alignment: .top, spacing: 12) {
                    ProfileCard(model: model, editable: true)
                    FlightOptionsCard(model: model, flight: flight)
                }
                PreflightCard(model: model, session: session)
                RestCheckCard(session: session)
                ControllerSafetyCard(model: model, session: session)
            } else {
                FlightReadings(flight: flight, motorOrder: session.telemetry.motorOrder)
            }
            HStack(alignment: .top, spacing: 12) {
                KeysCard(flight: flight)
                FlightLinesCard(flight: flight)
            }
            #else
            TouchFlyView(model: model, session: session, flight: flight)
            #endif
        }
    }
}

extension FlightSnapshot {
    var modeName: String {
        switch mode {
        case 0?: "Stabilize"
        case 2?: "AltHold"
        case 9?: "Land"
        case let other?: "mode \(other)"
        case nil: "-"
        }
    }
}

/// What the app is to the aircraft right now, in one line with one colour.
struct FlightStateLabel: View {
    var flight: FlightControl

    var body: some View {
        let (text, symbol, color): (String, String, Color) = switch flight.phase {
        case .off: ("Read-only", "eye", .secondary)
        case .taking(let step): ("Taking the controls: \(step)", "hourglass", .orange)
        case .leaving: ("Giving the controls back", "hourglass", .orange)
        case .flying:
            if flight.snapshot.armed {
                (flight.snapshot.landing ? "ARMED · landing" : "ARMED · \(flight.snapshot.modeName)", "exclamationmark.triangle.fill", .red)
            } else {
                ("Controls held · motors off", "keyboard.fill", .orange)
            }
        }
        Label { Text(verbatim: text) } icon: { Image(systemName: symbol) }
            .font(.headline)
            .foregroundStyle(color)
    }
}

/// STOP: the b key as a button. Motors off at once, the aircraft drops.
struct StopButton: View {
    var flight: FlightControl
    var large = false

    var body: some View {
        Button { flight.stopNow() } label: {
            VStack(spacing: 1) {
                Text(verbatim: "STOP").font(.system(size: large ? 26 : 17, weight: .heavy, design: .rounded))
                #if os(iOS)
                Text("motors off now").font(.caption2.weight(.semibold)).opacity(0.9)
                #else
                Text(large ? "motors off now · b key" : "b key").font(.caption2.weight(.semibold)).opacity(0.9)
                #endif
            }
            .foregroundStyle(.white)
            .padding(.horizontal, large ? 30 : 18)
            .padding(.vertical, large ? 12 : 5)
            .background(Color.red, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.35), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!flight.isFlying)
        .opacity(flight.isFlying ? 1 : 0.4)
        .help("Motors off at once (zero throttle and forced disarm). The aircraft drops.")
        .accessibilityLabel("STOP: motors off now")
    }
}

#if os(macOS)
import AppKit

/// On every screen while the app holds the controls: the state and STOP.
struct FlightBar: View {
    var flight: FlightControl
    var onFlyScreen: Bool
    var showFly: () -> Void

    var body: some View {
        if !flight.isOff {
            HStack(spacing: 14) {
                FlightStateLabel(flight: flight)
                if flight.isFlying {
                    Text(verbatim: flight.statusLine).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                }
                Spacer(minLength: 8)
                if !onFlyScreen { Button("Fly screen", action: showFly) }
                StopButton(flight: flight)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .background(flight.isArmed ? Color.red.opacity(0.16) : Color.orange.opacity(0.14))
            .background(.bar)
            .overlay(alignment: .bottom) { Rectangle().fill(flight.isArmed ? Color.red : Color.orange).frame(height: 2) }
        }
    }
}

private struct ControlsCard: View {
    @Bindable var model: AppModel
    var session: AircraftSession
    var flight: FlightControl

    private var online: Bool { session.isOnline }
    private var armedNow: Bool { session.telemetry.isArmed == true }

    var body: some View {
        Card(title: "Controls", systemImage: "keyboard") {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    FlightStateLabel(flight: flight)
                    switch flight.phase {
                    case .off:
                        Text("The app only reads until you take the controls. Then this window flies the aircraft with the keys of fly_keys.py, as long as it stays in front; when it is no longer in front, a flying aircraft lands.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        check(online, "Aircraft found and answering", "Aircraft not found: switch it on and join its Wi-Fi (Connection screen)")
                        check(online && !armedNow, "Motors off", armedNow ? "The controller is ARMED: something else is flying it" : "State of the motors unknown")
                        Label("The bridge is asked who else is connected (fly_keys.py, another ground station): with anybody else, the controls are not taken.",
                              systemImage: "person.2.slash")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if session.config.isDemo {
                            Label("Demo: a simulated aircraft on this Mac, not the Q450-P1.", systemImage: "testtube.2").font(.caption.weight(.semibold)).foregroundStyle(.blue)
                        }
                        if let result = flight.lastResult {
                            Label { Text(verbatim: result) } icon: { Image(systemName: result.contains("NOT") ? "xmark.octagon.fill" : "checkmark.circle") }
                                .font(.callout.weight(.medium))
                                .foregroundStyle(result.contains("NOT") ? Color.red : .secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    case .taking, .leaving:
                        ProgressView().controlSize(.small)
                    case .flying:
                        Text(verbatim: flight.statusLine.isEmpty ? " " : flight.statusLine)
                            .font(.callout.monospaced()).lineLimit(2).textSelection(.enabled)
                        if !flight.others.isEmpty {
                            Label { Text(verbatim: "Also on the bridge: \(flight.others.joined(separator: ", ")). Arming is refused.") } icon: { Image(systemName: "person.2.fill") }
                                .font(.callout.weight(.medium)).foregroundStyle(.red)
                        }
                        Text(verbatim: "Link: \(flight.linkName)" + (flight.settings.dry ? " · DRY RUN, throttle limited to 15 %" : ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 10) {
                    StopButton(flight: flight, large: true)
                    if flight.isOff {
                        Button {
                            model.takeControls()
                        } label: {
                            Label("Take the controls", systemImage: "keyboard.badge.ellipsis").font(.headline).padding(.horizontal, 6).padding(.vertical, 3)
                                .foregroundStyle(flight.settings.dry ? Brand.onAccent : Color.white)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(flight.settings.dry ? Color.accentColor : .red)
                        .disabled(model.flightTarget == nil || !online || armedNow || !model.preflightVerdict.mayTakeControls)
                        if !model.preflightVerdict.mayTakeControls {
                            Text("Complete the pre-flight checklist below").font(.caption).foregroundStyle(.secondary)
                        }
                        Text(verbatim: { switch flight.settings.mode {
                            case .dryRun: "Dry run: no propellers, 15 %"
                            case .heightHold: "REAL FLIGHT · height hold · " + HeightLimits(appCeiling: flight.settings.ceiling, parameters: session.telemetry.parameters).short
                            case .stabilize: String(format: "REAL FLIGHT · Stabilize, NO height limit, j = %.0f %%", min(flight.settings.jump, flight.settings.throttleLimit))
                        } }())
                            .font(.caption.weight(.semibold)).foregroundStyle(flight.settings.dry ? Color.secondary : Color.red)
                    } else {
                        Button("Give the controls back (q)") { flight.leave() }
                            .disabled(!flight.isFlying || flight.isArmed)
                            .help("Only with the motors off.")
                    }
                }
            }
        }
    }

    private func check(_ ok: Bool, _ yes: LocalizedStringKey, _ no: LocalizedStringKey) -> some View {
        Label(ok ? yes : no, systemImage: ok ? "checkmark.circle.fill" : "xmark.circle")
            .font(.callout)
            .foregroundStyle(ok ? Color.green : .orange)
    }
}

/// The options of fly_keys.py that change between flights. Not remembered between runs of the app.
private struct FlightOptionsCard: View {
    var model: AppModel
    @Bindable var flight: FlightControl

    var body: some View {
        Card(title: "This flight", systemImage: "slider.horizontal.3") {
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                GridRow {
                    Picker("Mode", selection: $flight.settings.mode) {
                        Text("Dry run · no propellers").tag(FlightSettings.Mode.dryRun)
                        Text("Fly · height hold").tag(FlightSettings.Mode.heightHold)
                    }
                    .pickerStyle(.segmented).labelsHidden().gridCellColumns(2)
                }
                GridRow {
                    Group {
                        switch flight.settings.mode {
                        case .dryRun:
                            Label("Dry run: NO propellers, throttle limited to 15 %. It cannot lift.", systemImage: "wrench.adjustable")
                                .foregroundStyle(.secondary)
                        case .heightHold:
                            Label { Text(verbatim: String(format: "REAL FLIGHT, propellers on, people at least 3 m away. The controller holds height, level and heading; the keys only ask for movement. j takes off to about %.1f m; hold w / s to climb or descend, the arrows to move, z / x to turn; let go and it holds. The app stops climbs at %.1f m: a soft limit, not a guarantee.",
                                                          min(flight.settings.jumpHeight, flight.settings.ceiling), flight.settings.ceiling)) }
                                icon: { Image(systemName: "exclamationmark.triangle.fill") }
                                .font(.callout.weight(.semibold)).foregroundStyle(.red)
                        case .stabilize:
                            Label { Text(verbatim: String(format: "REAL FLIGHT WITH NO HEIGHT LIMIT. j ramps the throttle to %.0f %% in one second and leaves it there; this aircraft hovers at 26-28 %%, so above that it keeps climbing until you press s, l or b. Under a ceiling use height hold.",
                                                          min(flight.settings.jump, flight.settings.throttleLimit))) }
                                icon: { Image(systemName: "exclamationmark.triangle.fill") }
                                .font(.callout.weight(.semibold)).foregroundStyle(.red)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true).gridCellColumns(2)
                }
                if flight.settings.jumpClimbsFast {
                    GridRow {
                        Label { Text(verbatim: String(format: "j at %.0f %% is far above the hover throttle: it will shoot up. %.0f %% lifts gently.",
                                                      min(flight.settings.jump, flight.settings.throttleLimit), FlightSettings.screenJump)) }
                            icon: { Image(systemName: "arrow.up.to.line.compact") }
                            .font(.callout.weight(.bold)).foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Color.red, in: RoundedRectangle(cornerRadius: 6)).gridCellColumns(2)
                    }
                }
                if flight.settings.mode == .heightHold {
                    GridRow {
                        let limits = HeightLimits(appCeiling: flight.settings.ceiling, parameters: model.session.telemetry.parameters)
                        VStack(alignment: .leading, spacing: 3) {
                            Label { Text(verbatim: limits.appLine + ".") } icon: { Image(systemName: "arrow.up.to.line") }
                            Label { Text(verbatim: limits.controllerLine + ".") } icon: { Image(systemName: "shield.lefthalf.filled") }
                            Text(verbatim: String(format: "Take-off %.1f m. Both come from Place and limits (%@); both read the barometer: limits, not a guarantee.",
                                                  flight.settings.jumpHeight, model.profile.place == .indoor ? "Indoor" : "Outdoor"))
                        }
                        .font(.caption).foregroundStyle(.secondary).gridCellColumns(2)
                    }
                } else if flight.settings.mode == .stabilize {
                    GridRow {
                        number("Throttle limit", $flight.settings.maxThrottle, 20...75, 5, "%.0f %%")
                        number("Jump throttle (j)", $flight.settings.jump, 20...75, 2, "%.0f %%")
                    }
                }
                GridRow {
                    number("Arrow tilt", $flight.settings.tilt, 1...12, 1, "%.0f°")
                    number("Lands by itself after", $flight.settings.maxTime, 0...300, 10, "%.0f s")
                }
                GridRow {
                    number("No arming under", $flight.settings.minVolt, 10.8...12.6, 0.1, "%.1f V")
                    number("Turn rate (z / x)", $flight.settings.yawRate, 5...90, 5, "%.0f°/s")
                }
            }
            .font(.callout)
            if let refusal = flight.settings.clamped().refusal {
                Label { Text(verbatim: refusal) } icon: { Image(systemName: "xmark.octagon.fill") }.font(.callout).foregroundStyle(.red)
            }
        }
    }

    private func number(_ title: LocalizedStringKey, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double, _ format: String) -> some View {
        Stepper(value: value, in: range, step: step) {
            HStack {
                Text(title).foregroundStyle(.secondary)
                Spacer(minLength: 6)
                Text(verbatim: String(format: format, value.wrappedValue)).monospacedDigit().fontWeight(.medium)
            }
        }
        .frame(minWidth: 250)
    }
}

private struct FlightReadings: View {
    @Environment(\.look) private var look
    var flight: FlightControl
    /// D80: the motor each output drives, read from the aircraft; nil = bars by output.
    var motorOrder: [Int]?

    var body: some View {
        let s = flight.snapshot
        CardGrid {
            Card(title: "Height", systemImage: "arrow.up.and.down") {
                BigNumber(text: s.height.map { Format.signed($0, digits: 2) } ?? "-", unit: "m")
                if s.direct {
                    DirectRequestRows(s: s)
                    Row(title: "Barometer alone", value: s.baroHeight.map { Format.signed($0, digits: 2) + " m" } ?? "-")
                    // K43 (D87): the controller's own estimate, only when it sends it; never a made-up value.
                    Row(title: "Controller estimate", value: s.estimateOn ? (s.estimate.map { Format.signed($0, digits: 2) + " m" } ?? "-") : "not sent (DEV_OPTIONS)")
                } else {
                    Row(title: s.hold ? "Target" : "Throttle asked", value: s.hold ? "\(Format.number(s.target, digits: 2)) m" : "\(Format.number(s.throttle, digits: 0)) %")
                }
                Row(title: "Climb", value: "\(Format.signed(s.climb, digits: 2)) m/s")
            }
            if !s.warnings.isEmpty {
                Card(title: "Health monitor", systemImage: "waveform.path.ecg") { FlightWarnings(warnings: s.warnings) }
            }
            if s.motors != nil {
                Card(title: "Motors", systemImage: "fanblades") { MotorBars(outputs: s.motors, motorOfOutput: motorOrder) }
            }
            Card(title: "Battery and motors", systemImage: "bolt.fill") {
                BigNumber(text: s.volt.map { Format.number($0, digits: 2) } ?? "-", unit: "V",
                          color: (s.volt ?? 99) < 10.8 ? .red : (s.volt ?? 99) < 11.3 ? .orange : .primary)
                Row(title: "Motor command", value: s.motorOutput.map { "\($0) %" } ?? "-")
                Row(title: "Vibration", value: s.vibration.map { Format.number($0, digits: 1) } ?? "-")
            }
            Card(title: "Sticks: sent and as the controller reads them", systemImage: "dot.circle.and.hand.point.up.left.fill") {
                HStack(spacing: 18) {
                    StickBox(x: s.stickYaw, y: s.stickThrottle, readX: s.sticksRead?[safe: 3], readY: s.sticksRead?[safe: 2], centredY: false, caption: "throttle · turn")
                    StickBox(x: s.stickRoll, y: s.stickPitch, readX: s.sticksRead?[safe: 0], readY: s.sticksRead?[safe: 1], centredY: true, caption: "forward · sideways")
                    VStack(alignment: .leading, spacing: 4) {
                        Row(title: "Tilt", value: "\(Format.signed(s.roll, digits: 0))° / \(Format.signed(s.pitch, digits: 0))°")
                        Row(title: "Flight time", value: Format.duration(s.time))
                        Row(title: "Mode", value: s.modeName)
                        if !s.note.isEmpty { Text(verbatim: s.note).font(.caption.weight(.semibold)).foregroundStyle(.orange) }
                    }
                }
            }
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// One stick: the filled dot is what the app sends, the ring is what the controller says it reads.
private struct StickBox: View {
    var x: Int
    var y: Int
    var readX: Int?
    var readY: Int?
    var centredY: Bool
    var caption: LocalizedStringKey

    var body: some View {
        VStack(spacing: 4) {
            Canvas { context, size in
                func point(_ x: Int, _ y: Int) -> CGPoint {
                    let fx = (Double(x) - 1000) / 1000
                    // Throttle: up = more. Pitch: a lower value is "forward", drawn upwards.
                    let fy = centredY ? (Double(y) - 1000) / 1000 : 1 - (Double(y) - 1000) / 1000
                    return CGPoint(x: 6 + fx * (size.width - 12), y: 6 + fy * (size.height - 12))
                }
                let frame = CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)
                context.stroke(Path(roundedRect: frame, cornerRadius: 8), with: .color(.secondary.opacity(0.5)), lineWidth: 1)
                var cross = Path()
                cross.move(to: CGPoint(x: size.width / 2, y: 4)); cross.addLine(to: CGPoint(x: size.width / 2, y: size.height - 4))
                cross.move(to: CGPoint(x: 4, y: size.height / 2)); cross.addLine(to: CGPoint(x: size.width - 4, y: size.height / 2))
                context.stroke(cross, with: .color(.secondary.opacity(0.25)), lineWidth: 1)
                if let readX, let readY, readX > 0, readY > 0 {
                    let p = point(readX, readY)
                    context.stroke(Path(ellipseIn: CGRect(x: p.x - 8, y: p.y - 8, width: 16, height: 16)), with: .color(.green), lineWidth: 2)
                }
                let p = point(x, y)
                context.fill(Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)), with: .color(.primary))
            }
            .frame(width: 96, height: 96)
            Text(caption).font(.caption2).foregroundStyle(.secondary)
        }
        .accessibilityElement()
        .accessibilityLabel(caption)
        .accessibilityValue("sent \(x), \(y)")
    }
}

private struct KeysCard: View {
    var flight: FlightControl

    var body: some View {
        Card(title: "Keys (Latin and Arabic keyboard)", systemImage: "character.cursor.ibeam") {
            let rows = FlightKeys.rows(flight.settings.clamped())
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 5) {
                ForEach(rows, id: \.key) { row in
                    GridRow {
                        Text(verbatim: row.key).font(.callout.monospaced().weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 5))
                        Text(verbatim: row.english).foregroundStyle(row.key == "b" ? Color.red : .primary).fontWeight(row.key == "b" ? .semibold : .regular)
                        Text(verbatim: row.arabic).foregroundStyle(.secondary)
                    }
                }
            }
            .font(.callout)
            Text("Ctrl-C also stops the motors. The keys work on every screen of this window while the app holds the controls.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct FlightLinesCard: View {
    var flight: FlightControl

    var body: some View {
        Card(title: "Messages of this flight", systemImage: "text.alignleft") {
            if flight.lines.isEmpty {
                Text("Nothing yet.").font(.callout).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(flight.lines.suffix(14).reversed()) { line in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(verbatim: Format.time(line.date)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            Text(verbatim: line.text).font(.callout).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            if let log = flight.lastLog {
                Text(verbatim: "Log: \(log.lastPathComponent)").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
    }
}

// MARK: Keys, focus and the end of the app

/// Takes the key presses of the app's window while the app holds the controls, and tells the flight when the
/// window is no longer in front. Holds the Mac awake and the app out of App Nap for that time.
struct FlightKeyCatcher: NSViewRepresentable {
    var flight: FlightControl

    func makeCoordinator() -> Coordinator { Coordinator(flight: flight) }
    func makeNSView(context: Context) -> NSView { NSView(frame: .zero) }
    func updateNSView(_ view: NSView, context: Context) {}

    @MainActor
    final class Coordinator {
        private let flight: FlightControl
        private var monitor: Any?
        private var observers: [NSObjectProtocol] = []
        private var activity: NSObjectProtocol?
        private var watch: Task<Void, Never>?

        init(flight: FlightControl) {
            self.flight = flight
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                let code = event.keyCode, characters = event.characters
                let command = event.modifierFlags.contains(.command), control = event.modifierFlags.contains(.control)
                let swallowed = MainActor.assumeIsolated { self?.handle(keyCode: code, characters: characters, command: command, control: control) ?? false }
                return swallowed ? nil : event
            }
            let center = NotificationCenter.default
            for name in [NSApplication.didResignActiveNotification, NSWindow.didResignKeyNotification, NSWindow.didMiniaturizeNotification,
                         NSApplication.didHideNotification] {
                observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.flight.windowLostFocus() }
                })
            }
            // No App Nap, no idle sleep while the app holds the controls.
            watch = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self else { return }
                    let needed = !self.flight.isOff
                    if needed, self.activity == nil {
                        self.activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical, .idleDisplaySleepDisabled],
                                                                              reason: "holding the aircraft's controls")
                    } else if !needed, let activity = self.activity {
                        ProcessInfo.processInfo.endActivity(activity)
                        self.activity = nil
                    }
                    try? await Task.sleep(for: .milliseconds(300))
                }
            }
        }

        /// True: the key was the flight's and goes no further.
        private func handle(keyCode: UInt16, characters: String?, command: Bool, control: Bool) -> Bool {
            guard flight.isFlying else { return false }
            switch FlightKeyMap.action(keyCode: keyCode, characters: characters, command: command, control: control) {
            case .key(let characters): flight.key(characters); return true
            case .interrupt: flight.interrupt(); return true
            case .ignore: return true
            case .pass: return false
            }
        }
    }
}

/// Quitting the app while it holds the controls: motors off first (as Ctrl-C in fly_keys.py), then the app ends.
@MainActor
final class FlightAppDelegate: NSObject, NSApplicationDelegate {
    var flight: FlightControl?
    /// Closes the read-only link and waits until its entry is off the bridge's list.
    var closeDown: (@MainActor (_ afterFlight: Bool) async -> Void)?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard flight != nil || closeDown != nil else { return .terminateNow }
        Task { @MainActor in
            let flying = flight.map { !$0.isOff } ?? false
            if flying { await flight?.shutdown() }
            await closeDown?(flying)
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
#endif
