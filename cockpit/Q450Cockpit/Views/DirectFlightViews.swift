import AeroDeckCore
import SwiftUI

// Direct control (decision B29 / D75) on both screens: what the pilot asks for, what the controller holds, and what
// the health monitor sees. Shared by FlyView (Mac) and TouchFlyView (iPhone).

/// The monitor's warnings: red, one per line. Nothing when all is well.
struct FlightWarnings: View {
    var warnings: [String]

    var body: some View {
        if !warnings.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(warnings, id: \.self) { w in
                    Label { Text(verbatim: w) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                        .font(.callout.weight(.semibold)).foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.red.opacity(0.85), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .combine)
        }
    }
}

/// "Holding" or the movement asked for, in words.
struct DirectRequestRows: View {
    var s: FlightSnapshot

    var body: some View {
        Row(title: "Asked", value: requestText)
        Row(title: "Heading", value: headingText)
    }

    private var requestText: String {
        if s.landing { return "landing (controller LAND)" }
        if s.takingOff { return "taking off at \(Format.number(s.climbRequest, digits: 1)) m/s" }
        var parts: [String] = []
        if abs(s.climbRequest) >= 0.01 { parts.append((s.climbRequest > 0 ? "up " : "down ") + Format.number(abs(s.climbRequest), digits: 2) + " m/s") }
        if abs(s.pitchRequest) >= 0.1 { parts.append((s.pitchRequest < 0 ? "forward " : "back ") + Format.number(abs(s.pitchRequest), digits: 1) + "°") }
        if abs(s.rollRequest) >= 0.1 { parts.append((s.rollRequest > 0 ? "right " : "left ") + Format.number(abs(s.rollRequest), digits: 1) + "°") }
        if abs(s.yawRequest) >= 0.5 { parts.append("turn " + Format.signed(s.yawRequest, digits: 0) + "°/s") }
        return parts.isEmpty ? (s.tookOff ? "nothing: the controller holds" : "on the ground") : parts.joined(separator: " · ")
    }

    private var headingText: String {
        guard let h = s.heading else { return "—" }
        var text = Format.number((h + 360).truncatingRemainder(dividingBy: 360), digits: 0) + "°"
        if let drift = s.headingDrift { text += " · drift " + Format.signed(drift, digits: 0) + "° since the last turn" }
        return text
    }
}

/// The four motor outputs as bars, in the aircraft's layout (front at the top).
struct MotorBars: View {
    /// Outputs 1...4 as the controller reports them (SERVO_OUTPUT_RAW).
    var outputs: [Int]?
    /// D80: the motor number each output drives (SERVOn_FUNCTION); nil = not known, so the bars name outputs, not places.
    var motorOfOutput: [Int]?

    var body: some View {
        if let o = outputs, o.count >= 4 {
            let mean = Double(o.prefix(4).reduce(0, +)) / 4
            if let m = MotorBalance.inMotorOrder(o, motorOfOutput) {
                Grid(horizontalSpacing: 10, verticalSpacing: 6) {
                    GridRow { bar("M3 front-left", m[2], mean); bar("M1 front-right", m[0], mean) }
                    GridRow { bar("M2 rear-left", m[1], mean); bar("M4 rear-right", m[3], mean) }
                }
            } else {
                Grid(horizontalSpacing: 10, verticalSpacing: 6) {
                    GridRow { bar("Output 1", o[0], mean); bar("Output 2", o[1], mean) }
                    GridRow { bar("Output 3", o[2], mean); bar("Output 4", o[3], mean) }
                }
                Text("Motor order not read from the aircraft: bars by output, not by place.").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func bar(_ name: String, _ us: Int, _ mean: Double) -> some View {
        let fraction = max(0, min(1, Double(us - 1000) / 1000))
        let off = mean > 1000 ? 100 * (Double(us) - mean) / (mean - 1000) : 0
        return VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: name).font(.caption2).foregroundStyle(.secondary)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(.secondary.opacity(0.15))
                    RoundedRectangle(cornerRadius: 3).fill(us >= 1950 ? Color.red : abs(off) > 8 ? .orange : .accentColor)
                        .frame(width: g.size.width * fraction)
                }
            }
            .frame(height: 8)
            Text(verbatim: "\(us) µs" + (abs(off) >= 1 ? " (\(Format.signed(off, digits: 0)) %)" : "")).font(.caption2.monospacedDigit())
        }
        .frame(minWidth: 110)
        .accessibilityElement(children: .combine)
    }
}

/// Steady-hover motor balance of a finished flight, in plain words.
struct MotorBalanceCard: View {
    var balance: MotorBalance?

    var body: some View {
        Card(title: "Motor balance (steady hover)", systemImage: "fanblades") {
            if let b = balance {
                MotorBars(outputs: b.means.map { Int($0.rounded()) }, motorOfOutput: b.ordered ? [1, 2, 3, 4] : nil)
                Text(verbatim: !b.ordered ? "\(b.samples) steady samples · motor order unknown: no side or direction sums" : "\(b.samples) steady samples · front−back \(Format.signed(b.percent(b.frontMinusBack), digits: 1)) % · right−left \(Format.signed(b.percent(b.rightMinusLeft), digits: 1)) % · CCW−CW \(Format.signed(b.percent(b.ccwMinusCW), digits: 1)) %")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                if b.findings.isEmpty {
                    Label("Balanced: no motor, side or direction works more than 3 % harder.", systemImage: "checkmark.circle").font(.callout).foregroundStyle(.green)
                } else {
                    ForEach(b.findings, id: \.self) { f in
                        Label { Text(verbatim: f) } icon: { Image(systemName: "scalemass") }.font(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                Text("Not enough steady hover with motor outputs in this flight (2 s or more above 0.3 m, level, not climbing).")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The calibration advisor (B29 / D75): 20 s of the read-only telemetry with the aircraft still, then what each sensor
/// measured and which calibration would fix it. It changes nothing on the controller.
struct RestCheckCard: View {
    var session: AircraftSession
    @State private var check: RestCheck?
    @State private var running = false
    @State private var run = 0
    @State private var levelSurface = false
    @State private var now = Date()

    var body: some View {
        Card(title: "Rest check and calibration advisor", systemImage: "level") {
            Text("Disarmed, propellers off, the aircraft still on the floor; nobody touches it for 20 seconds. The app only listens: it calibrates nothing and changes no setting. It tells you which calibration the numbers call for.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle("The floor under the aircraft is checked with a spirit level", isOn: $levelSurface).font(.callout)
            HStack {
                Button {
                    check = RestCheck(); running = true; run += 1
                } label: {
                    Label(running ? "Listening…" : (check == nil ? "Start the rest check" : "Check again"), systemImage: "stethoscope")
                }
                .buttonStyle(.borderedProminent)
                .disabled(running || !session.isOnline || session.telemetry.isArmed != false)
                if running, let c = check {
                    ProgressView(value: c.progress(at: now)).frame(maxWidth: 220)
                    Text(verbatim: String(format: "%.0f s", max(0, RestCheck.duration * (1 - c.progress(at: now))))).font(.caption.monospacedDigit())
                }
                if !session.isOnline { Text("Needs the read-only link").font(.caption).foregroundStyle(.secondary) }
            }
            if let c = check, !running {
                ForEach(c.findings(levelSurface: levelSurface)) { f in
                    VStack(alignment: .leading, spacing: 2) {
                        Label { Text(verbatim: f.title).fontWeight(.semibold) } icon: {
                            Image(systemName: f.level == .ok ? "checkmark.circle.fill" : f.level == .advice ? "exclamationmark.circle.fill" : "xmark.octagon.fill")
                        }
                        .foregroundStyle(f.level == .ok ? Color.green : f.level == .advice ? .orange : .red)
                        Text(verbatim: f.evidence).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if f.fix != .none {
                            Text(verbatim: "Fix: " + f.fix.rawValue).font(.caption.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                if c.worst(levelSurface: levelSurface) == .problem {
                    Label("Do not fly until the red items are fixed and this check passes.", systemImage: "hand.raised.fill")
                        .font(.callout.weight(.semibold)).foregroundStyle(.red)
                }
            }
        }
        .task(id: run) {
            guard running else { return }
            while !Task.isCancelled, running {
                let t = Date()
                now = t
                check?.add(session.telemetry, at: t)
                if check?.isComplete(at: t) ?? true { running = false; break }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }
}
