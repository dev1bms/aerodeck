import AeroDeckCore
import SwiftUI

/// The sections of the app: a sidebar on the Mac and on wide iPads, tabs on the iPhone.
enum Screen: String, CaseIterable, Identifiable, Hashable {
    case cockpit, fly, motors, systems, flights, connection, parameters

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .cockpit: "Cockpit"
        case .fly: "Fly"
        case .motors: "Motors"
        case .systems: "Systems"
        case .flights: "Flights & logs"
        case .connection: "Connection"
        case .parameters: "Parameters"
        }
    }

    var symbol: String {
        switch self {
        case .cockpit: "gauge.with.dots.needle.67percent"
        case .fly: "keyboard"
        case .motors: "fan"
        case .systems: "cpu"
        case .flights: "airplane.departure"
        case .connection: "antenna.radiowaves.left.and.right"
        case .parameters: "slider.horizontal.3"
        }
    }
}

struct RootView: View {
    @Bindable var model: AppModel
    var session: AircraftSession
    @State private var screen: Screen? = Screen(rawValue: UserDefaults.standard.string(forKey: "screen") ?? "") ?? .cockpit

    var body: some View {
        #if DEBUG && os(macOS)
        // Development aid for pictures: `-brandPreview welcome|about` shows that screen as the window's content.
        if let preview = UserDefaults.standard.string(forKey: "brandPreview") {
            ZStack {
                Brand.background.ignoresSafeArea()
                if preview == "about" { AboutView().clipShape(RoundedRectangle(cornerRadius: 12)) } else {
                    WelcomeView(openConnection: {}, close: {}).clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
        } else {
            main
        }
        #else
        main
        #endif
    }

    @ViewBuilder private var main: some View {
        #if os(macOS)
        NavigationSplitView {
            List(Screen.allCases, selection: $screen) { item in
                Label(item.title, systemImage: item.symbol).tag(item)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190)
            .safeAreaInset(edge: .top, spacing: 0) { SidebarBrand() }
            .safeAreaInset(edge: .bottom) { LinkBadge(session: session).padding(10) }
        } detail: {
            // While the app holds the controls, STOP is on every screen.
            page(screen ?? .cockpit)
                .foregroundStyle(Brand.textPrimary, Brand.textSecondary, Brand.textMuted)
                .safeAreaInset(edge: .top, spacing: 0) { FlightBar(flight: model.flight, onFlyScreen: screen == .fly) { screen = .fly } }
        }
        .background(FlightKeyCatcher(flight: model.flight))
        .sheet(isPresented: $model.showWelcome, onDismiss: { model.welcomeDone() }) { welcome }
        #else
        TabView(selection: Binding(get: { screen ?? .cockpit }, set: { screen = $0 })) {
            ForEach(Screen.allCases) { item in
                page(item)
                    .foregroundStyle(Brand.textPrimary, Brand.textSecondary, Brand.textMuted)
                    .tabItem { Label(item.title, systemImage: item.symbol) }
                    .tag(item)
            }
        }
        .fullScreenCover(isPresented: $model.showWelcome, onDismiss: { model.welcomeDone() }) { welcome }
        .sheet(isPresented: $model.showAbout) {
            NavigationStack {
                ScrollView { AboutView() }
                    .background(Brand.surface)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { model.showAbout = false } } }
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
        #endif
    }

    private var welcome: some View {
        WelcomeView(openConnection: {
            screen = .connection
            model.welcomeDone()
        }, close: { model.welcomeDone() })
    }

    @ViewBuilder private func page(_ item: Screen) -> some View {
        switch item {
        case .cockpit: CockpitView(model: model, session: session)
        case .fly: FlyView(model: model, session: session, flight: model.flight)
        case .motors: MotorsView(session: session)
        case .systems: SystemsView(session: session)
        case .flights: FlightsView(model: model, session: session)
        case .connection: ConnectionView(model: model, session: session, setup: model.bridgeSetup)
        case .parameters: ParametersView(session: session)
        }
    }
}

/// The AeroDeck mark and wordmark at the top of the Mac's sidebar.
struct SidebarBrand: View {
    var body: some View {
        HStack {
            BrandLockup(markHeight: 30, showsTagline: false)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
        .padding(.bottom, 12)
    }
}

/// Online state at a glance, under the sidebar.
struct LinkBadge: View {
    var session: AircraftSession

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(session.isOnline ? Color.green : session.isRunning ? .orange : .secondary).frame(width: 8, height: 8)
            Text(session.isOnline ? "Online" : session.isRunning ? "Looking" : "Paused").font(.caption.weight(.semibold))
            if let transport = session.transportInUse { Text(verbatim: transport.rawValue).font(.caption2).foregroundStyle(.secondary) }
            if session.telemetry.isArmed == true { Text("ARMED").font(.caption2.weight(.bold)).foregroundStyle(.red) }
            Spacer()
        }
    }
}

/// A scrolling page with a title, the app's background and the usual margins.
struct Page<Content: View>: View {
    @Environment(\.look) private var look
    var title: LocalizedStringKey
    @ViewBuilder var content: Content

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) { content }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: 1180)
                    .frame(maxWidth: .infinity)
            }
            #if DEBUG
            // Pictures of the lower part of a long page: `-scrollToBottom YES`.
            .defaultScrollAnchor(UserDefaults.standard.bool(forKey: "scrollToBottom") ? .bottom : .top)
            #endif
            .background(look.background.ignoresSafeArea())
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
        }
    }
}

/// Cards that flow into as many columns as fit.
struct CardGrid<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) { content }
    }
}

/// "Name ...... value" in a card.
struct Row: View {
    var title: LocalizedStringKey
    var value: String
    var level: Level = .unknown

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(verbatim: value).monospacedDigit().multilineTextAlignment(.trailing)
                .foregroundStyle(level == .unknown || level == .good ? Color.primary : level.color)
        }
        .font(.callout)
    }
}

// MARK: Motors

struct MotorsView: View {
    var session: AircraftSession

    var body: some View {
        let t = session.telemetry
        let outputs = t.motors
        let old = outputs.map { !$0.isFresh(at: session.clock) } ?? false
        // Output index by motor number: SERVOn_FUNCTION 33...36 = motor 1...4. Until the parameters are read,
        // the ArduPilot default (output n drives motor n) is shown and marked as assumed.
        let known = t.motorOfOutput
        let outputOfMotor: [Int: Int] = known.map { Dictionary(uniqueKeysWithValues: $0.map { ($1, $0) }) } ?? [1: 0, 2: 1, 3: 2, 4: 3]
        let low = Double(t.parameters["MOT_PWM_MIN"] ?? 1000), high = Double(t.parameters["MOT_PWM_MAX"] ?? 2000)
        Page(title: "Motors") {
            Card(title: "What each motor is told", systemImage: "fan", age: outputs?.age(at: session.clock), isOld: old) {
                QuadDiagram(outputs: outputs?.value, outputOfMotor: outputOfMotor, low: low, high: high, armed: t.isArmed == true,
                            rpm: t.speedControllers?.value.rpm)
                    .frame(maxWidth: 460, maxHeight: 460)
                    .frame(maxWidth: .infinity)
                if known == nil {
                    Label("Output-to-motor map assumed (ArduPilot default) until the SERVOn_FUNCTION parameters are read.", systemImage: "questionmark.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            CardGrid {
                ForEach(1...4, id: \.self) { motor in
                    MotorCard(motor: motor, output: outputOfMotor[motor], outputs: outputs?.value, low: low, high: high,
                              esc: t.speedControllers?.value, isOld: old, age: outputs?.age(at: session.clock))
                }
            }
            Card(title: "About these numbers", systemImage: "info.circle") {
                Text("The four speed controllers on the Q450-P1 take a pulse width and report nothing back. Shown is the command each one receives from the flight controller (SERVO_OUTPUT_RAW, 5 times a second): \(Int(low)) µs = stopped, \(Int(high)) µs = full. Real speed (RPM), current and temperature per motor need speed controllers with telemetry (for example AM32 or BLHeli_32 with bidirectional DShot); with those, they appear here by themselves.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                Row(title: "Idle when armed (MOT_SPIN_ARM)", value: t.parameters["MOT_SPIN_ARM"].map { Format.number(Double($0) * 100, digits: 0) + " %" } ?? "—")
                Row(title: "Lowest in flight (MOT_SPIN_MIN)", value: t.parameters["MOT_SPIN_MIN"].map { Format.number(Double($0) * 100, digits: 0) + " %" } ?? "—")
                Row(title: "Hover thrust learned (MOT_THST_HOVER)", value: t.parameters["MOT_THST_HOVER"].map { Format.number(Double($0) * 100, digits: 1) + " %" } ?? "—")
                Row(title: "Throttle the controller reports", value: t.throttle.map { "\($0.value) %" } ?? "—")
            }
        }
    }
}

/// The frame seen from above, nose up: motor 3 front left, 1 front right, 2 rear left, 4 rear right (quad X).
struct QuadDiagram: View {
    var outputs: MotorOutputs?
    var outputOfMotor: [Int: Int]
    var low: Double
    var high: Double
    var armed: Bool
    var rpm: [Int]?

    var body: some View {
        GeometryReader { geometry in
            let size = min(geometry.size.width, geometry.size.height)
            let rotor = size * 0.34
            let corner = size / 2 - rotor / 2 - 4
            ZStack {
                Path { path in
                    path.move(to: CGPoint(x: size / 2 - corner, y: size / 2 - corner)); path.addLine(to: CGPoint(x: size / 2 + corner, y: size / 2 + corner))
                    path.move(to: CGPoint(x: size / 2 + corner, y: size / 2 - corner)); path.addLine(to: CGPoint(x: size / 2 - corner, y: size / 2 + corner))
                }
                .stroke(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: size * 0.035, lineCap: .round))
                RoundedRectangle(cornerRadius: 8).fill(.secondary.opacity(0.25)).frame(width: size * 0.2, height: size * 0.26)
                Image(systemName: "arrowtriangle.up.fill").font(.system(size: size * 0.05)).foregroundStyle(.secondary)
                    .offset(y: -size * 0.2).accessibilityLabel("front")
                ForEach([(3, -1.0, -1.0), (1, 1.0, -1.0), (2, -1.0, 1.0), (4, 1.0, 1.0)], id: \.0) { motor, x, y in
                    rotorView(motor: motor, diameter: rotor)
                        .offset(x: x * corner, y: y * corner)
                }
            }
            .frame(width: size, height: size)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func rotorView(motor: Int, diameter: CGFloat) -> some View {
        let index = outputOfMotor[motor]
        let fraction = index.flatMap { outputs?.fraction(output: $0, low: low, high: high) }
        let us = index.flatMap { outputs?.microseconds.indices.contains($0) == true ? outputs?.microseconds[$0] : nil }
        // Motors 1 and 2 turn counter-clockwise, 3 and 4 clockwise (ArduPilot quad X).
        let clockwise = motor >= 3
        return ZStack {
            Circle().fill(.secondary.opacity(0.12))
            Circle().trim(from: 0, to: fraction ?? 0)
                .stroke(armed ? Color.orange : .accentColor, style: StrokeStyle(lineWidth: diameter * 0.08, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(diameter * 0.04)
            VStack(spacing: 1) {
                Text("M\(motor)").font(.system(size: diameter * 0.15, weight: .bold))
                Text(verbatim: us.map { "\($0)" } ?? "—").font(.system(size: diameter * 0.13, weight: .semibold)).monospacedDigit()
                Text(verbatim: fraction.map { Format.number($0 * 100, digits: 0) + " %" } ?? "µs").font(.system(size: diameter * 0.1)).foregroundStyle(.secondary)
                if let rpm, rpm.indices.contains(motor - 1) {
                    Text(verbatim: "\(rpm[motor - 1]) rpm").font(.system(size: diameter * 0.09)).foregroundStyle(.secondary)
                }
                Image(systemName: clockwise ? "arrow.clockwise" : "arrow.counterclockwise").font(.system(size: diameter * 0.09)).foregroundStyle(.secondary)
            }
        }
        .frame(width: diameter, height: diameter)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Motor \(motor), \(clockwise ? "clockwise" : "counter-clockwise")")
        .accessibilityValue(us.map { "\($0) microseconds" } ?? "no data")
    }
}

struct MotorCard: View {
    var motor: Int
    var output: Int?
    var outputs: MotorOutputs?
    var low: Double
    var high: Double
    var esc: SpeedControllers?
    var isOld: Bool
    var age: TimeInterval?

    var body: some View {
        let us = output.flatMap { outputs?.microseconds.indices.contains($0) == true ? outputs?.microseconds[$0] : nil }
        let fraction = output.flatMap { outputs?.fraction(output: $0, low: low, high: high) }
        let position = [1: "front right", 2: "rear left", 3: "front left", 4: "rear right"][motor] ?? ""
        Card(title: "Motor \(motor) · \(position)", systemImage: "fan", age: age, isOld: isOld) {
            BigNumber(text: us.map { "\($0)" } ?? "—", unit: "µs", color: us == nil ? .secondary : .primary)
            LevelBar(fraction: fraction ?? 0, color: .accentColor)
            Row(title: "Output", value: output.map { "\($0 + 1)" } ?? "—")
            Row(title: "Command", value: fraction.map { Format.number($0 * 100, digits: 1) + " %" } ?? "—")
            if let esc, esc.rpm.indices.contains(motor - 1) {
                Row(title: "Speed", value: "\(esc.rpm[motor - 1]) rpm")
                Row(title: "Current", value: Format.number(esc.amperes[motor - 1], digits: 1) + " A")
                Row(title: "Temperature", value: "\(esc.temperature[motor - 1]) °C")
            } else {
                Row(title: "Speed (rpm)", value: String(localized: "not reported"))
            }
        }
    }
}

// MARK: Systems

struct SystemsView: View {
    var session: AircraftSession

    var body: some View {
        let t = session.telemetry
        let now = session.clock
        Page(title: "Systems") {
            CardGrid {
                Card(title: "Flight controller", systemImage: "cpu", age: t.load?.age(at: now)) {
                    Row(title: "Firmware", value: t.version.map { "ArduCopter \($0.versionText) \($0.releaseType)" } ?? "—")
                    Row(title: "Build", value: t.version?.gitHash ?? "—")
                    Row(title: "Board id", value: t.version.map { "\($0.boardVersion >> 16)" } ?? "—")
                    Row(title: "Running for", value: t.controllerUptime.map { Format.duration(Double($0.value) / 1000) } ?? "—")
                    Row(title: "Processor load", value: t.load.map { Format.number($0.value * 100, digits: 0) + " %" } ?? "—",
                        level: (t.load?.value ?? 0) > 0.8 ? .caution : .unknown)
                    Row(title: "Free memory", value: t.freeMemory.map { "\($0.value) B" } ?? "—")
                    Row(title: "Processor temperature", value: t.processorTemperature.map { Format.number($0.value, digits: 1) + " °C" } ?? String(localized: "not reported"))
                    Row(title: "I²C errors", value: t.i2cErrors.map { "\($0.value)" } ?? String(localized: "not reported"))
                    Row(title: "Parameters", value: t.parameterCount.map { "\($0)" } ?? "—")
                }
                Card(title: "Sensors", systemImage: "sensor", age: t.sensors?.age(at: now)) {
                    if let sensors = t.sensors?.value {
                        ForEach(sensors.items.filter(\.enabled)) { item in
                            Label(item.name, systemImage: item.healthy ? "checkmark.circle.fill" : "xmark.octagon.fill")
                                .foregroundStyle(item.healthy ? Color.green : .red)
                                .font(.callout)
                        }
                    } else {
                        Text("No sensor report yet").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Card(title: "Battery & power", systemImage: "bolt", age: t.battery?.age(at: now)) {
                    Row(title: "Battery", value: t.battery.map { Format.number($0.value, digits: 2) + " V" } ?? "—")
                    Row(title: "Per cell (3S)", value: t.battery.map { Format.number($0.value / 3, digits: 2) + " V" } ?? "—")
                    Row(title: "Current", value: t.current.map { Format.number($0.value, digits: 1) + " A" } ?? String(localized: "no current sensor"))
                    Row(title: "Used", value: t.batteryDetail?.value.consumedMilliampHours.map { Format.number($0, digits: 0) + " mAh" } ?? "—")
                    Row(title: "Remaining", value: t.batteryRemaining.map { "\($0) %" } ?? "—")
                    Row(title: "Board 5 V rail", value: t.power.flatMap { $0.value.boardVolts > 0.5 ? Format.number($0.value.boardVolts, digits: 2) + " V" : nil } ?? String(localized: "not measured"))
                    Row(title: "Capacity set", value: t.parameters["BATT_CAPACITY"].map { "\(Int($0)) mAh" } ?? "—")
                    Row(title: "Lands at", value: t.parameters["BATT_LOW_VOLT"].map { Format.number(Double($0), digits: 1) + " V" } ?? "—")
                }
                Card(title: "Position & estimator", systemImage: "location", age: t.position?.age(at: now)) {
                    Row(title: "GPS", value: t.position.map { $0.value.fixName } ?? "—", level: t.position?.value.hasFix == true ? .good : .caution)
                    Row(title: "Satellites", value: t.position?.value.satellites.map(String.init) ?? "—")
                    Row(title: "Precision (HDOP)", value: t.position?.value.hdop.map { Format.number($0, digits: 1) } ?? "—")
                    Row(title: "Heading", value: t.heading.map { "\($0.value)°" } ?? "—")
                    Row(title: "Ground speed", value: t.groundSpeed.map { Format.number($0.value, digits: 1) + " m/s" } ?? "—")
                    if let e = t.estimator?.value {
                        Row(title: "EKF attitude", value: e.attitudeOK ? String(localized: "good") : String(localized: "not ready"), level: e.attitudeOK ? .good : .caution)
                        Row(title: "EKF height", value: e.verticalPositionOK ? String(localized: "good") : String(localized: "not ready"), level: e.verticalPositionOK ? .good : .caution)
                        Row(title: "Worst variance", value: Format.number(e.worst, digits: 2), level: e.worst > 0.8 ? .alert : e.worst > 0.5 ? .caution : .unknown)
                    }
                }
                Card(title: "Barometer & motion sensors", systemImage: "barometer", age: t.pressure?.age(at: now)) {
                    Row(title: "Air pressure", value: t.pressure.map { Format.number($0.value, digits: 1) + " hPa" } ?? "—")
                    Row(title: "Barometer temperature", value: t.barometerTemperature.map { Format.number($0.value, digits: 1) + " °C" } ?? "—")
                    Row(title: "Height above start", value: t.height.map { Format.signed($0.value, digits: 2) + " m" } ?? "—")
                    if let i = t.inertial?.value {
                        Row(title: "Accelerometer (raw)", value: i.acceleration.map { "\(Int($0))" }.joined(separator: " · "))
                        Row(title: "Gyro (raw)", value: i.rotation.map { "\(Int($0))" }.joined(separator: " · "))
                        Row(title: "Compass (raw)", value: i.magneticField.map { "\(Int($0))" }.joined(separator: " · "))
                    }
                    Row(title: "Vibration (worst axis)", value: t.vibration.map { Format.number($0.value.worst, digits: 1) + " m/s²" } ?? "—")
                    Row(title: "Accelerometer clipping", value: t.vibration.map { "\($0.value.clipping)" } ?? "—")
                }
                Card(title: "Radio control input", systemImage: "dot.radiowaves.forward", age: t.rc?.age(at: now)) {
                    if let rc = t.rc?.value, !rc.channels.isEmpty {
                        ForEach(Array(rc.channels.prefix(8).enumerated()), id: \.offset) { index, value in
                            Row(title: "Channel \(index + 1)", value: "\(value) µs")
                        }
                    } else {
                        Text("No RC receiver is connected: the aircraft is flown from the computer (ground/fly_keys.py).")
                            .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Card(title: "Bridge (Wi-Fi on the aircraft)", systemImage: "wifi", age: t.radio?.age(at: now)) {
                    Row(title: "Signal at the aircraft", value: t.radio?.value.rssiDBm.map { "\($0) dBm" } ?? "—",
                        level: (t.radio?.value.rssiDBm ?? 0) < -75 ? .caution : .unknown)
                    if let stats = session.bridgeStats?.value {
                        Row(title: "Read from the controller", value: "\(stats.serialBytes) B · \(stats.decodedMessages) messages")
                        Row(title: "Clients", value: "TCP \(stats.tcpClients) · UDP \(stats.udpClients)")
                    }
                    Row(title: "Packets lost (MAVLink)", value: "\(session.link.framesLost) of \(session.link.framesReceived + session.link.framesLost)")
                }
            }
        }
    }
}

// MARK: Parameters

struct ParametersView: View {
    var session: AircraftSession
    @State private var filter = ""

    var body: some View {
        let t = session.telemetry
        let names = t.parameters.keys.sorted().filter { filter.isEmpty || $0.localizedCaseInsensitiveContains(filter) }
        Page(title: "Parameters") {
            Card(title: "Flight-controller parameters (read only)", systemImage: "slider.horizontal.3") {
                Text("The app reads parameters; it never writes one. Reading all \(t.parameterCount.map(String.init) ?? "") takes a little while over the Wi-Fi link and is only done while the aircraft is disarmed.")
                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button {
                        session.readAllParameters()
                    } label: {
                        Label(session.parameterRead == .reading ? "Reading…" : "Read all parameters", systemImage: "arrow.down.circle")
                    }
                    .disabled(!session.mayAsk || session.parameterRead == .reading)
                    Text(verbatim: "\(t.parameters.count) / \(t.parameterCount.map(String.init) ?? "?")").monospacedDigit().foregroundStyle(.secondary)
                    Spacer()
                }
                TextField("Filter, e.g. BATT or MOT_", text: $filter)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
            }
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(names, id: \.self) { name in
                    HStack {
                        Text(verbatim: name).font(.callout.monospaced())
                        Spacer()
                        Text(verbatim: Format.parameter(t.parameters[name] ?? 0)).font(.callout.monospaced()).textSelection(.enabled)
                    }
                    .padding(.horizontal, 4)
                }
            }
        }
    }
}
