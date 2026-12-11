import AeroDeckCore
import SwiftUI

// Stage A4.1 (Belal's brief A4 items 2, 3, 7): where the flight happens, the controller's own safety settings and
// the pre-flight checklist. Every rule is in AeroDeckCore (FlightProfile, ControllerSafety, Preflight); these views show
// them and pass the pilot's choices on.

extension FlightPlace {
    var title: LocalizedStringKey { self == .indoor ? "Indoor" : "Outdoor" }
    var symbol: String { self == .indoor ? "house" : "tree" }
}

extension Preflight.Level {
    var look: Level {
        switch self {
        case .ok: .good
        case .warning: .caution
        case .critical: .alert
        }
    }
}

/// Where the next flight happens and its limits (decision D64).
struct ProfileCard: View {
    @Bindable var model: AppModel
    var editable: Bool

    var body: some View {
        let p = model.profile
        Card(title: "Place and limits", systemImage: p.place.symbol) {
            Picker("Place", selection: $model.profile.place) {
                ForEach(FlightPlace.allCases, id: \.self) { place in Label(place.title, systemImage: place.symbol).tag(place) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .onChange(of: model.profile.place) { old, place in
                // A new place starts from its own defaults.
                if place != old { model.profile = .standard(place) }
            }
            stepper("Maximum altitude", $model.profile.maxAltitude, p.altitudeRange, p.place == .indoor ? 0.1 : 1, p.place == .indoor ? "%.1f m" : "%.0f m")
            stepper("Take-off height (j)", $model.profile.takeOffHeight, 0.3...max(0.3, p.ceiling), 0.1, "%.1f m")
            if p.place == .outdoor {
                Picker("When the link is lost", selection: $model.profile.linkLoss) {
                    Text("Land where it is").tag(LinkLossAction.land)
                    Text("Return to launch (needs GPS)").tag(LinkLossAction.returnToLaunch)
                }
                if p.linkLoss == .returnToLaunch {
                    stepper("Return height", $model.profile.returnHeight, 3...max(3, p.maxAltitude - p.ceilingMargin), 1, "%.0f m")
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Label { Text(verbatim: String(format: "App ceiling %.1f m: AeroDeck stops asking to climb when the height it asked for reaches it. Only while the app runs.", p.ceiling)) }
                    icon: { Image(systemName: "arrow.up.to.line") }
                Label { Text(verbatim: String(format: "Controller fence %.1f m: the controller limits the climb from %.1f m (fence minus %.1f m) and lands above %.1f m, even without the app. Indoors it goes by the raw barometer, which propeller wash moves by tenths of a metre (by 1 m at lift-off in flight B32).", p.maxAltitude, p.ceiling, p.ceilingMargin, p.maxAltitude)) }
                    icon: { Image(systemName: "shield.lefthalf.filled") }
                Label { Text(verbatim: p.place == .indoor || p.linkLoss == .land
                             ? "Link lost: the controller lands where it is, about 1 s after the last command."
                             : String(format: "Link lost: the controller returns to the take-off point at %.0f m and lands there (lands where it is without a GPS position).", p.returnHeight)) }
                    icon: { Image(systemName: "wifi.slash") }
                if p.place == .indoor {
                    Label("Indoors the barometer is the only height sensor: propeller wash moves it by tenths of a metre. Leave at least 1 m between the limit and the ceiling.", systemImage: "barometer")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption).fixedSize(horizontal: false, vertical: true)
        }
        .disabled(!editable)
    }

    private func stepper(_ title: LocalizedStringKey, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double, _ format: String) -> some View {
        Stepper(value: value, in: range, step: step) {
            HStack {
                Text(title).foregroundStyle(.secondary)
                Spacer(minLength: 6)
                Text(verbatim: String(format: format, value.wrappedValue)).monospacedDigit().fontWeight(.medium)
            }
        }
        .font(.callout)
    }
}

/// The controller's own failsafe and fence, read from it and compared with the place; written only when the pilot
/// confirms, while the controller reports disarmed (decision D65).
struct ControllerSafetyCard: View {
    var model: AppModel
    var session: AircraftSession
    @State private var confirming = false

    var body: some View {
        let safety = model.safetySettings
        let parameters = session.telemetry.parameters
        let differences = safety.differences(parameters)
        let allRead = safety.allRead(parameters)
        let writing = session.safetyWrite?.state == .writing
        Card(title: "Controller safety settings", systemImage: "shield.lefthalf.filled") {
            if !allRead {
                Label("Not all read from the controller yet.", systemImage: "hourglass").font(.callout).foregroundStyle(.secondary)
            } else if differences.isEmpty {
                Label { Text("The controller is set for \(model.profile.place == .indoor ? "Indoor" : "Outdoor"): it lands (or returns) by itself when the link is lost, and the fence is on.") }
                    icon: { Image(systemName: "checkmark.shield.fill") }
                    .font(.callout.weight(.medium)).foregroundStyle(.green).fixedSize(horizontal: false, vertical: true)
            } else {
                Label("\(differences.count) setting(s) differ from \(model.profile.place == .indoor ? "Indoor" : "Outdoor").", systemImage: "exclamationmark.shield.fill")
                    .font(.callout.weight(.medium)).foregroundStyle(.orange)
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 4) {
                GridRow {
                    Text("Setting"); Text("Now").gridColumnAlignment(.trailing); Text("Wanted").gridColumnAlignment(.trailing); Text("Meaning")
                }
                .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(safety.settings) { setting in
                    let now = parameters[setting.name].map { Preflight.fmtValue(Double($0)) } ?? "—"
                    let same = setting.matches(parameters[setting.name].map(Double.init))
                    GridRow {
                        Label { Text(verbatim: setting.name).font(.caption.monospaced()).lineLimit(1).minimumScaleFactor(0.7) } icon: {
                            Image(systemName: same ? "checkmark.circle.fill" : "circle.dashed").foregroundStyle(same ? Color.green : .orange)
                        }
                        Text(verbatim: now).font(.caption.monospacedDigit()).foregroundStyle(same ? Color.primary : .orange)
                        Text(verbatim: Preflight.fmtValue(setting.wanted)).font(.caption.monospacedDigit().weight(.semibold))
                        Text(verbatim: setting.meaning).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            HStack {
                Button { confirming = true } label: { Label("Apply safety settings…", systemImage: "square.and.arrow.down.on.square") }
                    .disabled(differences.isEmpty || !allRead || writing || !session.mayAsk || !model.flight.isOff)
                Spacer()
            }
            Text("Written only after you confirm, only these names, only while the controller reports its motors off; every value is read back. Nothing else on the controller is ever written.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let write = session.safetyWrite {
                SafetyWriteLine(write: write)
            }
        }
        .confirmationDialog("Write these settings to the flight controller?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Write \(differences.count) setting(s) and read them back") { model.applySafetySettings() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(verbatim: differences.map { "\($0.name): \(parameters[$0.name].map { Preflight.fmtValue(Double($0)) } ?? "?") → \(Preflight.fmtValue($0.wanted))" }.joined(separator: "\n")
                 + "\n\nThe motors must be off. The old values are kept in the app's journal.")
        }
    }
}

private struct SafetyWriteLine: View {
    var write: SafetyWrite

    var body: some View {
        switch write.state {
        case .writing:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Writing and reading back: \(write.confirmed.count) of \(write.wanted.count)").font(.caption)
            }
        case .done:
            VStack(alignment: .leading, spacing: 2) {
                Label("Written and read back: \(write.wanted.count) of \(write.wanted.count).", systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(.green)
                if !write.before.isEmpty {
                    Text(verbatim: "Before: " + write.before.keys.sorted().map { "\($0) \(Preflight.fmtValue(write.before[$0] ?? 0))" }.joined(separator: ", "))
                        .font(.caption2.monospaced()).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
        case .failed(let why):
            Label { Text(verbatim: why) } icon: { Image(systemName: "xmark.octagon.fill") }
                .font(.caption.weight(.semibold)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The pre-flight checklist (decision D66): automatic items, manual checks, the pilot's declaration, the verdict.
struct PreflightCard: View {
    @Bindable var model: AppModel
    var session: AircraftSession

    var body: some View {
        let items = model.preflightItems
        let verdict = Preflight.verdict(items: items, manual: model.manualChecks, ticked: model.ticked, declarationAccepted: model.declarationAccepted)
        Card(title: "Pre-flight checklist", systemImage: "checklist") {
            VerdictLine(verdict: verdict)
            let groups = Preflight.Group.allCases.filter { group in items.contains { $0.group == group } }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 14, alignment: .top)], alignment: .leading, spacing: 10) {
                ForEach(groups, id: \.self) { group in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: group.rawValue).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(items.filter { $0.group == group }) { item in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Image(systemName: item.level.look.symbol).foregroundStyle(item.level.look.color).font(.caption)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(verbatim: item.title).font(.callout.weight(item.level == .ok ? .regular : .semibold))
                                    Text(verbatim: item.detail).font(.caption).foregroundStyle(item.level == .ok ? Color.secondary : item.level.look.color)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Divider()
            Text("Checked by you").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(model.manualChecks) { check in
                Toggle(isOn: Binding(get: { model.ticked.contains(check.id) }, set: { on in
                    if on { model.ticked.insert(check.id) } else { model.ticked.remove(check.id) }
                })) {
                    Text(verbatim: check.text).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                #if os(macOS)
                .toggleStyle(.checkbox)
                #endif
            }
            Divider()
            Text(verbatim: Preflight.declaration).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .padding(8).background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            Toggle(isOn: $model.declarationAccepted) { Text("I accept the pilot declaration").font(.callout.weight(.semibold)) }
            #if os(macOS)
                .toggleStyle(.checkbox)
            #endif
        }
    }
}

struct VerdictLine: View {
    var verdict: Preflight.Verdict

    var body: some View {
        if verdict.mayTakeControls {
            Label("Ready: the controls may be taken.", systemImage: "checkmark.seal.fill").font(.callout.weight(.semibold)).foregroundStyle(.green)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Label("Not ready: \(verdict.blocking.count) thing(s) block the controls.", systemImage: "xmark.octagon.fill")
                    .font(.callout.weight(.semibold)).foregroundStyle(.red)
                ForEach(verdict.blocking, id: \.self) { line in
                    Text(verbatim: "• " + line).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
