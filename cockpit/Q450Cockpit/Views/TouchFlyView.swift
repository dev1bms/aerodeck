#if os(iOS)
import AeroDeckCore
import SwiftUI
import UIKit

// Stage A4.3 (Belal's brief A4 item 6): flying from the iPhone's touch screen. Height hold or dry run only; two
// spring-back sticks; arm, take off, land, STOP, give back. The sticks are read 12 times a second and passed to the
// flight loop, which uses a reading for 0.3 s at most (decision D68). The app leaving the front (call, lock, another
// app, quitting) lands the aircraft (`AppModel.sceneChanged`).

struct TouchFlyView: View {
    @Bindable var model: AppModel
    var session: AircraftSession
    @Bindable var flight: FlightControl
    @State private var left = CGPoint.zero      // x: turn, y: up (negative = up on the screen)
    @State private var right = CGPoint.zero     // x: sideways, y: forward (negative = forward)

    var body: some View {
        Card(title: "Flying from the iPhone", systemImage: "iphone.gen3") {
            HStack(alignment: .center, spacing: 10) {
                FlightStateLabel(flight: flight)
                Spacer(minLength: 6)
                StopButton(flight: flight, large: true)
            }
            if flight.isOff {
                Picker("Mode", selection: $flight.settings.mode) {
                    Text("Dry run · no propellers").tag(FlightSettings.Mode.dryRun)
                    Text("Fly · height hold").tag(FlightSettings.Mode.heightHold)
                }
                .pickerStyle(.segmented).labelsHidden()
                Text(flight.settings.dry ? "Dry run: NO propellers, throttle limited to 15 %. The sticks do nothing on the ground."
                     : "REAL FLIGHT, propellers on, people at least 3 m away. The controller holds height, level and heading. Take off with the button, then the sticks: left = up/down and turn, right = forward and sideways. Let go and it holds.")
                    .font(.callout.weight(flight.settings.dry ? .regular : .semibold))
                    .foregroundStyle(flight.settings.dry ? Color.secondary : .red)
                    .fixedSize(horizontal: false, vertical: true)
                if let result = flight.lastResult {
                    Label { Text(verbatim: result) } icon: { Image(systemName: result.contains("NOT") ? "xmark.octagon.fill" : "checkmark.circle") }
                        .font(.callout.weight(.medium)).foregroundStyle(result.contains("NOT") ? Color.red : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button { model.takeControls() } label: {
                    Label("Take the controls", systemImage: "hand.raised.fill").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 4)
                        .foregroundStyle(flight.settings.dry ? Brand.onAccent : Color.white)
                }
                .buttonStyle(.borderedProminent)
                .tint(flight.settings.dry ? Color.accentColor : .red)
                .disabled(model.flightTarget == nil || !session.isOnline || session.telemetry.isArmed == true || !model.preflightVerdict.mayTakeControls)
                if !model.preflightVerdict.mayTakeControls {
                    Label("Complete the pre-flight checklist below", systemImage: "checklist")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else if !flight.isFlying {
                HStack { ProgressView().controlSize(.small); Text(verbatim: flight.statusLine) .font(.caption) }
            } else {
                flying
            }
        }
        if flight.isOff {
            ProfileCard(model: model, editable: true)
            PreflightCard(model: model, session: session)
            RestCheckCard(session: session)
            ControllerSafetyCard(model: model, session: session)
        }
    }

    @ViewBuilder private var flying: some View {
        let s = flight.snapshot
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
            GridRow {
                Row(title: "Height", value: s.height.map { Format.signed($0, digits: 2) + " m" } ?? "—")
                if s.direct { Row(title: "Climb", value: Format.signed(s.climb, digits: 2) + " m/s") }
                else { Row(title: "Target", value: Format.number(s.target, digits: 1) + " m") }
            }
            GridRow {
                Row(title: "Battery", value: s.volt.map { Format.number($0, digits: 2) + " V" } ?? "—")
                Row(title: "Mode", value: s.modeName)
            }
        }
        if s.direct { DirectRequestRows(s: s).font(.caption) }
        FlightWarnings(warnings: s.warnings)
        if !s.note.isEmpty { Text(verbatim: touchWords(s.note)).font(.caption.weight(.semibold)).foregroundStyle(.orange) }
        HStack(spacing: 8) {
            key("Arm", "a", "power", enabled: !s.armed)
            key("Take off", "j", "arrow.up.circle", enabled: s.armed && !s.tookOff && !s.landing)
            key("Land", "l", "arrow.down.to.line", enabled: s.armed && !s.landing)
            key("Give back", "q", "hand.wave", enabled: !s.armed)
        }
        HStack {
            TouchStick(value: $left, caption: "up · down · turn", deadBand: CGFloat(StickShaper.vertical.deadBand))
            Spacer(minLength: 12)
            TouchStick(value: $right, caption: "forward · sideways", deadBand: CGFloat(StickShaper.horizontal.deadBand))
        }
        .padding(.top, 4)
        .task(id: flight.isFlying) {
            // 12 readings a second while the loop runs; a centred stick is sent too, so a lifted finger stops at once.
            while !Task.isCancelled, flight.isFlying {
                flight.sticks(roll: Double(right.x), pitch: Double(-right.y), yaw: Double(left.x), vertical: Double(-left.y))
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func key(_ title: LocalizedStringKey, _ key: String, _ symbol: String, enabled: Bool) -> some View {
        Button { flight.key(key) } label: {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.title3)
                Text(title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 6)
        }
        .buttonStyle(.bordered)
        .disabled(!enabled)
    }

    /// The flight loop speaks in fly_keys.py's keys; on the touch screen they are buttons.
    private func touchWords(_ text: String) -> String {
        text.replacingOccurrences(of: "press a again", with: "tap Arm again")
            .replacingOccurrences(of: "press a to arm", with: "tap Arm")
            .replacingOccurrences(of: "with j or w, then w / s", with: "with Take off, then the left stick")
            .replacingOccurrences(of: "j takes off to about", with: "Take off climbs to about")
            .replacingOccurrences(of: "hold w / s to climb / descend, arrows to move, z / x to turn; release = hold", with: "left stick = up/down and turn, right stick = move; let go = hold")
    }
}

/// A stick that springs back to the middle when the finger lifts. `value`: -1...1 on each axis (y down = positive).
struct TouchStick: View {
    @Binding var value: CGPoint
    var caption: LocalizedStringKey
    private let size: CGFloat = 150
    /// The part of the stick that asks for nothing (the StickShaper dead band of its axes), drawn so the thumb knows
    /// where it is; a light tap when the thumb leaves or enters it.
    var deadBand: CGFloat
    @State private var outside = false

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle().fill(.secondary.opacity(0.10))
                Circle().strokeBorder(.secondary.opacity(0.45), lineWidth: 1)
                Path { p in
                    p.move(to: CGPoint(x: size / 2, y: 10)); p.addLine(to: CGPoint(x: size / 2, y: size - 10))
                    p.move(to: CGPoint(x: 10, y: size / 2)); p.addLine(to: CGPoint(x: size - 10, y: size / 2))
                }
                .stroke(.secondary.opacity(0.25), lineWidth: 1)
                Circle().strokeBorder(.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .frame(width: 54 + deadBand * (size - 54), height: 54 + deadBand * (size - 54))
                Circle().fill(Color.accentColor).frame(width: 54, height: 54)
                    .shadow(radius: 2)
                    .offset(x: value.x * (size / 2 - 27), y: value.y * (size / 2 - 27))
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    let r = size / 2 - 27
                    var x = (drag.location.x - size / 2) / r, y = (drag.location.y - size / 2) / r
                    let length = (x * x + y * y).squareRoot()
                    if length > 1 { x /= length; y /= length }
                    value = CGPoint(x: x, y: y)
                    let nowOutside = max(abs(x), abs(y)) > deadBand
                    if nowOutside != outside { outside = nowOutside; UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6) }
                }
                .onEnded { _ in
                    if outside { UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.5) }
                    outside = false
                    withAnimation(.spring(duration: 0.15)) { value = .zero }
                })
            Text(caption).font(.caption2).foregroundStyle(.secondary)
        }
        .accessibilityElement()
        .accessibilityLabel(caption)
        .accessibilityValue(String(format: "%.0f, %.0f percent", value.x * 100, -value.y * 100))
    }
}
#endif
