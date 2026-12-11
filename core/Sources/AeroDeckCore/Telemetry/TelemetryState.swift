import Foundation

/// A value with the moment it arrived, so the screen can show how old it is.
public struct Timed<Value: Sendable & Equatable>: Sendable, Equatable {
    public var value: Value
    public var at: Date

    public init(_ value: Value, at: Date) {
        self.value = value
        self.at = at
    }

    public func age(at now: Date) -> TimeInterval { now.timeIntervalSince(at) }
    /// False when the value is older than `limit` seconds and must not be shown as current.
    public func isFresh(at now: Date, limit: TimeInterval = TelemetryState.staleAfter) -> Bool { age(at: now) <= limit }
}

public struct AttitudeDegrees: Sendable, Equatable {
    public var roll: Double
    public var pitch: Double
    public var yaw: Double
}

public struct VibrationLevels: Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var z: Double
    public var clipping: UInt64

    public var worst: Double { max(x, y, z) }
}

public struct StatusMessage: Sendable, Equatable, Identifiable {
    public var id: Int
    /// MAV_SEVERITY: 0 emergency ... 3 error, 4 warning, 5 notice, 6 info, 7 debug.
    public var severity: UInt8
    public var text: String
    public var firstAt: Date
    public var lastAt: Date
    /// How many times in a row the controller repeated the same text.
    public var count: Int

    /// A reason the controller gives for refusing to arm.
    public var isPreArm: Bool { text.hasPrefix("PreArm") || text.hasPrefix("Arm:") }
}

public struct ControllerID: Sendable, Equatable {
    public var system: UInt8
    public var component: UInt8
}

public struct AckCount: Sendable, Equatable {
    public var accepted = 0
    public var refused = 0
    public var total: Int { accepted + refused }
}

/// Where the controller thinks it is.
public struct PositionFix: Sendable, Equatable {
    public var fixType: UInt8
    public var satellites: Int?
    public var hdop: Double?
    public var latitude: Double
    public var longitude: Double
    /// Metres above mean sea level.
    public var altitude: Double
    /// m/s over the ground; nil when the receiver does not know.
    public var groundSpeed: Double?

    public var hasFix: Bool { fixType >= 3 }
    public var fixName: String {
        switch fixType {
        case 0: "No receiver"
        case 1: "No fix"
        case 2: "2D fix"
        case 3: "3D fix"
        case 4: "DGPS"
        case 5: "RTK float"
        case 6: "RTK fixed"
        default: "Fix \(fixType)"
        }
    }
}

/// What the controller commands each motor to do. A command, not a measurement: the speed controllers fitted on
/// 2026-12-10 take a pulse width and report nothing back.
public struct MotorOutputs: Sendable, Equatable {
    /// Pulse width per output 1...8 in microseconds; 0 = not in use.
    public var microseconds: [Int]

    /// 0...1 between the pulse widths of "stopped" and "full".
    public func fraction(output index: Int, low: Double = 1000, high: Double = 2000) -> Double? {
        guard microseconds.indices.contains(index), microseconds[index] > 0 else { return nil }
        return min(1, max(0, (Double(microseconds[index]) - low) / (high - low)))
    }
}

public struct RCInput: Sendable, Equatable {
    public var channels: [Int]
    public var rssi: Int?
}

/// The Wi-Fi link as the bridge on the aircraft hears it.
public struct BridgeRadio: Sendable, Equatable {
    public var rssiRaw: UInt8
    public var noiseRaw: UInt8
    public var receiveErrors: Int

    /// DroneBridge with "report RSSI in dBm": the byte is the dBm value as a signed number (215 = -41 dBm). 255 = unknown.
    public var rssiDBm: Int? {
        let signed = Int(Int8(bitPattern: rssiRaw))
        return signed < 0 ? signed : nil
    }
    /// 0...1 from "unusable" (-90 dBm) to "excellent" (-40 dBm).
    public var quality: Double? { rssiDBm.map { min(1, max(0, (Double($0) + 90) / 50)) } }
}

public struct PowerRails: Sendable, Equatable {
    public var boardVolts: Double
    public var servoVolts: Double?
    public var flags: UInt16
}

public struct BatteryDetail: Sendable, Equatable {
    public var consumedMilliampHours: Double?
    public var amperes: Double?
    public var cellVolts: [Double]
    public var remainingPercent: Int?
}

public struct EstimatorStatus: Sendable, Equatable {
    public var flags: UInt16
    public var velocity: Double
    public var horizontalPosition: Double
    public var verticalPosition: Double
    public var compass: Double

    /// The worst of the four ratios: below 0.5 good, above 0.8 the controller starts to distrust the estimate.
    public var worst: Double { max(velocity, horizontalPosition, verticalPosition, compass) }
    public var attitudeOK: Bool { flags & 0x0001 != 0 }
    public var verticalPositionOK: Bool { flags & 0x0020 != 0 }
    public var horizontalPositionOK: Bool { flags & 0x0010 != 0 }
}

public struct SensorHealth: Sendable, Equatable {
    public var present: UInt32
    public var enabled: UInt32
    public var healthy: UInt32

    static let names: [(bit: UInt32, name: String)] = [
        (0x01, "Gyro"), (0x02, "Accelerometer"), (0x04, "Compass"), (0x08, "Barometer"), (0x10, "Airspeed"), (0x20, "GPS"),
        (0x40, "Optical flow"), (0x400, "Rate control"), (0x800, "Attitude control"), (0x1000, "Yaw control"),
        (0x2000, "Height control"), (0x4000, "Position control"), (0x8000, "Motor outputs"), (0x1_0000, "RC receiver"),
        (0x10_0000, "Fence"), (0x20_0000, "AHRS"), (0x40_0000, "Terrain"), (0x100_0000, "Logging"), (0x200_0000, "Battery"),
        (0x400_0000, "Proximity"), (0x1000_0000, "Pre-arm checks"), (0x4000_0000, "Propulsion"),
    ]

    public struct Item: Sendable, Equatable, Identifiable {
        public var name: String
        public var enabled: Bool
        public var healthy: Bool
        public var id: String { name }
    }

    /// Every sensor the controller has, with its state.
    public var items: [Item] {
        Self.names.filter { present & $0.bit != 0 }.map {
            Item(name: $0.name, enabled: enabled & $0.bit != 0, healthy: healthy & $0.bit != 0)
        }
    }

    /// Enabled and not healthy: what the controller complains about.
    public var failing: [String] { items.filter { $0.enabled && !$0.healthy }.map(\.name) }
}

public struct InertialSample: Sendable, Equatable {
    /// In g.
    public var acceleration: [Double]
    /// In degrees per second.
    public var rotation: [Double]
    /// In milligauss.
    public var magneticField: [Double]
}

public struct SpeedControllers: Sendable, Equatable {
    public var rpm: [Int]
    public var volts: [Double]
    public var amperes: [Double]
    public var temperature: [Int]
}

public struct OnboardLog: Sendable, Equatable, Identifiable {
    public var id: Int
    public var size: Int
    /// nil when the controller had no clock (no GPS fix) while it wrote the log.
    public var date: Date?
}

/// What the flight controller and the bridge last reported.
public struct TelemetryState: Sendable, Equatable {
    /// Seconds after which a reading is shown as old.
    public static let staleAfter: TimeInterval = 3
    /// The slow readings (once a second or slower) are old after this.
    public static let slowStaleAfter: TimeInterval = 8
    static let messageLimit = 200

    /// System and component id of the flight controller, known after its first heartbeat.
    public private(set) var controller: ControllerID?
    public private(set) var heartbeat: Timed<Heartbeat>?
    public private(set) var battery: Timed<Double>?
    public private(set) var batteryRemaining: Int?
    public private(set) var preArmChecksPass: Timed<Bool>?
    public private(set) var attitude: Timed<AttitudeDegrees>?
    /// Height above the point where the controller started, metres (GLOBAL_POSITION_INT.relative_alt).
    public private(set) var height: Timed<Double>?
    /// Climb rate, m/s, up positive (VFR_HUD.climb).
    public private(set) var climb: Timed<Double>?
    /// Motor output the controller reports, percent (VFR_HUD.throttle).
    public private(set) var throttle: Timed<Int>?
    public private(set) var vibration: Timed<VibrationLevels>?
    /// Milliseconds since the controller started, from its newest timestamped message.
    public private(set) var controllerUptime: Timed<UInt32>?
    public private(set) var messages: [StatusMessage] = []
    /// Results of the message-interval requests.
    public private(set) var intervalAcks = AckCount()

    // The wider instrument set.
    public private(set) var position: Timed<PositionFix>?
    /// Compass heading in degrees, 0 = north (VFR_HUD.heading).
    public private(set) var heading: Timed<Int>?
    public private(set) var groundSpeed: Timed<Double>?
    public private(set) var motors: Timed<MotorOutputs>?
    public private(set) var rc: Timed<RCInput>?
    public private(set) var radio: Timed<BridgeRadio>?
    public private(set) var power: Timed<PowerRails>?
    public private(set) var batteryDetail: Timed<BatteryDetail>?
    /// Battery current from SYS_STATUS, amperes; nil when the controller has no current sensor.
    public private(set) var current: Timed<Double>?
    public private(set) var estimator: Timed<EstimatorStatus>?
    public private(set) var sensors: Timed<SensorHealth>?
    /// Processor load of the controller, 0...1.
    public private(set) var load: Timed<Double>?
    public private(set) var freeMemory: Timed<Int>?
    public private(set) var i2cErrors: Timed<Int>?
    /// Temperature of the controller's processor, degrees Celsius.
    public private(set) var processorTemperature: Timed<Double>?
    public private(set) var processorVolts: Timed<Double>?
    /// Barometer: pressure in hPa and its temperature in degrees Celsius.
    public private(set) var pressure: Timed<Double>?
    public private(set) var barometerTemperature: Timed<Double>?
    public private(set) var inertial: Timed<InertialSample>?
    public private(set) var speedControllers: Timed<SpeedControllers>?
    /// The controller's clock (set from a GPS fix); nil until it has one.
    public private(set) var controllerDate: Timed<Date>?
    public private(set) var version: AutopilotVersion?
    /// Parameters read so far, by name.
    public private(set) var parameters: [String: Float] = [:]
    /// How many parameters the controller says it has (known after the first PARAM_VALUE).
    public private(set) var parameterCount: Int?
    public private(set) var logs: [OnboardLog] = []
    /// How many logs the controller says it holds; nil until it answered.
    public private(set) var logCount: Int?

    private var nextMessageID = 1
    private var chunks: [UInt16: Chunk] = [:]

    private struct Chunk: Sendable, Equatable {
        var severity: UInt8
        var text: String
        var next: UInt8
    }

    public init() {}

    public var isArmed: Bool? { heartbeat?.value.isArmed }
    public var mode: CopterMode? { heartbeat.map { CopterMode(number: $0.value.customMode) } }

    /// Texts that explain why the controller will not arm, newest first.
    public var preArmMessages: [StatusMessage] { messages.reversed().filter(\.isPreArm) }

    /// Which output drives which motor: motor number 1...4 by output index, from the `SERVOn_FUNCTION`
    /// parameters (33...36 = motor 1...4). nil until those parameters were read.
    public var motorOfOutput: [Int: Int]? {
        var map: [Int: Int] = [:]
        for output in 1...8 {
            guard let function = parameters["SERVO\(output)_FUNCTION"] else { continue }
            let motor = Int(function) - 32
            if (1...8).contains(motor) { map[output - 1] = motor }
        }
        return map.isEmpty ? nil : map
    }

    /// D80: the motor number driven by outputs 1...4, in output order, for a flight record; nil until all four are read.
    public var motorOrder: [Int]? {
        guard let map = motorOfOutput else { return nil }
        let order = (0..<4).compactMap { map[$0] }
        return order.count == 4 ? order : nil
    }

    public mutating func forgetLogs() {
        logs = []
        logCount = nil
    }

    public mutating func apply(_ message: MAVMessage, from frame: MAVLinkFrame, at now: Date) {
        let fromAutopilot = frame.componentID == 1
        switch message {
        case .heartbeat(let h):
            // Component 1 with a real autopilot type: the flight controller. Other heartbeats (the bridge's own,
            // component 68; a ground station echoed by the bridge) are not the aircraft.
            guard fromAutopilot, h.autopilot != 8 else { return }
            controller = ControllerID(system: frame.systemID, component: frame.componentID)
            heartbeat = Timed(h, at: now)
        case .radioStatus(let r):
            // DroneBridge in client mode reports its own Wi-Fi signal in `remrssi`; `rssi` is 255 (unknown) there.
            // Measured on the real bridge: rssi 255, remrssi 215 (= -41 dBm, the same as its web page).
            let useRemote = r.rssi == 255 || Int8(bitPattern: r.rssi) >= 0
            radio = Timed(BridgeRadio(rssiRaw: useRemote ? r.remoteRSSI : r.rssi, noiseRaw: useRemote ? r.remoteNoise : r.noise,
                                      receiveErrors: Int(r.rxErrors)), at: now)
        case .statusText(let s):
            addText(s, at: now)
        default:
            guard fromAutopilot else { return }
            applyFromController(message, at: now)
        }
    }

    private mutating func applyFromController(_ message: MAVMessage, at now: Date) {
        switch message {
        case .sysStatus(let s):
            if let volts = s.voltage { battery = Timed(volts, at: now) }
            batteryRemaining = s.batteryRemaining >= 0 ? Int(s.batteryRemaining) : nil
            preArmChecksPass = Timed(s.preArmChecksPass, at: now)
            sensors = Timed(SensorHealth(present: s.sensorsPresent, enabled: s.sensorsEnabled, healthy: s.sensorsHealth), at: now)
            load = Timed(s.loadFraction, at: now)
            current = s.current.map { Timed($0, at: now) }
        case .attitude(let a):
            attitude = Timed(AttitudeDegrees(roll: a.rollDegrees, pitch: a.pitchDegrees, yaw: a.yawDegrees), at: now)
            controllerUptime = Timed(a.timeBootMs, at: now)
        case .globalPositionInt(let p):
            height = Timed(p.relativeAltitude, at: now)
            controllerUptime = Timed(p.timeBootMs, at: now)
        case .vfrHUD(let v):
            climb = Timed(Double(v.climb), at: now)
            throttle = Timed(Int(v.throttle), at: now)
            heading = Timed(Int(v.heading), at: now)
            groundSpeed = Timed(Double(v.groundspeed), at: now)
        case .vibration(let v):
            vibration = Timed(VibrationLevels(x: Double(v.x), y: Double(v.y), z: Double(v.z), clipping: v.clippingTotal), at: now)
        case .commandAck(let ack):
            guard ack.command == OutboundGate.commandSetMessageInterval else { return }
            if ack.result == 0 { intervalAcks.accepted += 1 } else { intervalAcks.refused += 1 }
        case .gpsRaw(let g):
            position = Timed(PositionFix(fixType: g.fixType, satellites: g.satellites == 255 ? nil : Int(g.satellites),
                                         hdop: g.eph == UInt16.max ? nil : Double(g.eph) / 100,
                                         latitude: Double(g.latitude) / 1e7, longitude: Double(g.longitude) / 1e7,
                                         altitude: Double(g.altitudeMillimeters) / 1000,
                                         groundSpeed: g.velocity == UInt16.max ? nil : Double(g.velocity) / 100), at: now)
        case .servoOutputRaw(let s):
            motors = Timed(MotorOutputs(microseconds: s.outputs.prefix(8).map(Int.init)), at: now)
        case .rcChannels(let c):
            let used = min(Int(c.count), c.channels.count)
            rc = Timed(RCInput(channels: c.channels.prefix(used).map(Int.init), rssi: c.rssi == 255 ? nil : Int(c.rssi)), at: now)
        case .powerStatus(let p):
            power = Timed(PowerRails(boardVolts: Double(p.vccMillivolts) / 1000,
                                     servoVolts: p.servoMillivolts == 0 ? nil : Double(p.servoMillivolts) / 1000, flags: p.flags), at: now)
        case .batteryStatus(let b):
            guard b.id == 0 else { return }
            let cells = b.cellMillivolts.filter { $0 != UInt16.max && $0 != 0 }.map { Double($0) / 1000 }
            batteryDetail = Timed(BatteryDetail(consumedMilliampHours: b.consumedMilliampHours < 0 ? nil : Double(b.consumedMilliampHours),
                                                amperes: b.currentCentiamps < 0 ? nil : Double(b.currentCentiamps) / 100,
                                                cellVolts: cells, remainingPercent: b.remainingPercent < 0 ? nil : Int(b.remainingPercent)), at: now)
        case .autopilotVersion(let v):
            version = v
        case .memInfo(let m):
            freeMemory = Timed(Int(m.freeBytes), at: now)
        case .hwStatus(let h):
            i2cErrors = Timed(Int(h.i2cErrors), at: now)
            if processorVolts == nil, h.vccMillivolts > 0 { processorVolts = Timed(Double(h.vccMillivolts) / 1000, at: now) }
        case .mcuStatus(let m):
            processorTemperature = Timed(Double(m.temperature) / 100, at: now)
            processorVolts = Timed(Double(m.millivolts) / 1000, at: now)
        case .ekfStatus(let e):
            estimator = Timed(EstimatorStatus(flags: e.flags, velocity: Double(e.velocityVariance), horizontalPosition: Double(e.horizontalPositionVariance),
                                              verticalPosition: Double(e.verticalPositionVariance), compass: Double(e.compassVariance)), at: now)
        case .escTelemetry(let e):
            speedControllers = Timed(SpeedControllers(rpm: e.rpm.map(Int.init), volts: e.centivolts.map { Double($0) / 100 },
                                                      amperes: e.centiamps.map { Double($0) / 100 }, temperature: e.temperature.map(Int.init)), at: now)
        case .scaledPressure(let p):
            pressure = Timed(Double(p.absolute), at: now)
            barometerTemperature = Timed(Double(p.temperature) / 100, at: now)
        case .rawIMU(let i):
            inertial = Timed(InertialSample(acceleration: i.acceleration.map { Double($0) / 1000 },
                                            rotation: i.rotation.map { Double($0) / 1000 * 180 / .pi },
                                            magneticField: i.magneticField.map(Double.init)), at: now)
        case .systemTime(let t):
            // Before a GPS fix the controller's clock counts from 1970: not a date.
            controllerDate = t.unixUsec > 1_500_000_000_000_000 ? Timed(Date(timeIntervalSince1970: Double(t.unixUsec) / 1e6), at: now) : nil
        case .paramValue(let p):
            parameters[p.name] = p.value
            parameterCount = Int(p.count)
        case .logEntry(let e):
            logCount = Int(e.count)
            guard e.count > 0, e.size > 0 else { return }
            let log = OnboardLog(id: Int(e.id), size: Int(e.size), date: e.timeUTC > 1_500_000_000 ? Date(timeIntervalSince1970: Double(e.timeUTC)) : nil)
            if let index = logs.firstIndex(where: { $0.id == log.id }) { logs[index] = log } else { logs.append(log) }
            logs.sort { $0.id > $1.id }
        case .heartbeat, .radioStatus, .statusText, .logData:
            break
        }
    }

    private mutating func addText(_ s: StatusText, at now: Date) {
        guard s.id != 0 else {
            append(severity: s.severity, text: s.text, at: now)
            return
        }
        // A long text in pieces: the last piece is the one shorter than 50 characters.
        var pending = chunks[s.id] ?? Chunk(severity: s.severity, text: "", next: 0)
        if s.chunkSequence == 0 { pending = Chunk(severity: s.severity, text: "", next: 0) }
        guard s.chunkSequence == pending.next else {
            chunks[s.id] = nil
            append(severity: s.severity, text: pending.text + " ... " + s.text, at: now)
            return
        }
        pending.text += s.text
        pending.next += 1
        if s.text.utf8.count < 50 || pending.next > 8 {
            chunks[s.id] = nil
            append(severity: pending.severity, text: pending.text, at: now)
        } else {
            chunks[s.id] = pending
            if chunks.count > 8 { chunks.removeAll() }
        }
    }

    private mutating func append(severity: UInt8, text: String, at now: Date) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if let last = messages.indices.last, messages[last].text == text, messages[last].severity == severity {
            messages[last].count += 1
            messages[last].lastAt = now
            return
        }
        messages.append(StatusMessage(id: nextMessageID, severity: severity, text: text, firstAt: now, lastAt: now, count: 1))
        nextMessageID += 1
        if messages.count > Self.messageLimit { messages.removeFirst(messages.count - Self.messageLimit) }
    }
}
