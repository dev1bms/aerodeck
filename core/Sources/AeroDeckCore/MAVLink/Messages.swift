import Foundation

/// Reads little-endian fields out of a payload that may have lost its trailing zero bytes.
struct PayloadReader {
    private let bytes: [UInt8]

    init(_ payload: [UInt8], fullLength: Int) {
        bytes = payload.count >= fullLength ? payload : payload + [UInt8](repeating: 0, count: fullLength - payload.count)
    }

    func u8(_ offset: Int) -> UInt8 { bytes[offset] }
    func i8(_ offset: Int) -> Int8 { Int8(bitPattern: bytes[offset]) }
    func u16(_ offset: Int) -> UInt16 { UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8 }
    func i16(_ offset: Int) -> Int16 { Int16(bitPattern: u16(offset)) }
    func u32(_ offset: Int) -> UInt32 {
        UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
    }
    func i32(_ offset: Int) -> Int32 { Int32(bitPattern: u32(offset)) }
    func u64(_ offset: Int) -> UInt64 { UInt64(u32(offset)) | UInt64(u32(offset + 4)) << 32 }
    func f32(_ offset: Int) -> Float { Float(bitPattern: u32(offset)) }
    func u16s(_ offset: Int, count: Int) -> [UInt16] { (0..<count).map { u16(offset + 2 * $0) } }
    func u8s(_ offset: Int, count: Int) -> [UInt8] { Array(bytes[offset..<(offset + count)]) }
    func text(_ offset: Int, length: Int) -> String {
        let field = bytes[offset..<(offset + length)]
        return String(decoding: field.prefix { $0 != 0 }, as: UTF8.self)
    }
}

public struct Heartbeat: Sendable, Equatable {
    public var customMode: UInt32
    public var type: UInt8
    public var autopilot: UInt8
    public var baseMode: UInt8
    public var systemStatus: UInt8
    public var mavlinkVersion: UInt8

    /// MAV_MODE_FLAG_SAFETY_ARMED.
    public var isArmed: Bool { baseMode & 0x80 != 0 }
}

public struct SysStatus: Sendable, Equatable {
    /// MAV_SYS_STATUS_PREARM_CHECK: set in `sensorsHealth` when the controller's pre-arm checks pass.
    public static let preArmCheckBit: UInt32 = 0x1000_0000

    public var sensorsPresent: UInt32
    public var sensorsEnabled: UInt32
    public var sensorsHealth: UInt32
    public var load: UInt16
    public var voltageMillivolts: UInt16
    public var currentCentiamps: Int16
    public var batteryRemaining: Int8

    /// Processor load of the controller, 0...1.
    public var loadFraction: Double { Double(load) / 1000 }
    /// Battery current in amperes, nil when the controller does not measure it (-1).
    public var current: Double? { currentCentiamps < 0 ? nil : Double(currentCentiamps) / 100 }
    /// Battery voltage in volts, nil when the controller does not measure it (0xFFFF).
    public var voltage: Double? { voltageMillivolts == UInt16.max ? nil : Double(voltageMillivolts) / 1000 }
    public var preArmChecksPass: Bool { sensorsHealth & Self.preArmCheckBit != 0 }
}

public struct Attitude: Sendable, Equatable {
    public var timeBootMs: UInt32
    public var roll: Float
    public var pitch: Float
    public var yaw: Float

    public var rollDegrees: Double { Double(roll) * 180 / .pi }
    public var pitchDegrees: Double { Double(pitch) * 180 / .pi }
    public var yawDegrees: Double { Double(yaw) * 180 / .pi }
}

public struct GlobalPositionInt: Sendable, Equatable {
    public var timeBootMs: UInt32
    public var latitude: Int32
    public var longitude: Int32
    public var altitudeMillimeters: Int32
    public var relativeAltitudeMillimeters: Int32
    public var vx: Int16
    public var vy: Int16
    public var vz: Int16
    public var heading: UInt16

    /// Height above the point where the controller started, in metres.
    public var relativeAltitude: Double { Double(relativeAltitudeMillimeters) / 1000 }
}

public struct VFRHUD: Sendable, Equatable {
    public var airspeed: Float
    public var groundspeed: Float
    public var altitude: Float
    public var climb: Float
    public var heading: Int16
    public var throttle: UInt16
}

public struct CommandAck: Sendable, Equatable {
    public var command: UInt16
    public var result: UInt8
}

public struct Vibration: Sendable, Equatable {
    public var timeUsec: UInt64
    public var x: Float
    public var y: Float
    public var z: Float
    public var clipping0: UInt32
    public var clipping1: UInt32
    public var clipping2: UInt32

    public var worstAxis: Double { Double(max(x, y, z)) }
    public var clippingTotal: UInt64 { UInt64(clipping0) + UInt64(clipping1) + UInt64(clipping2) }
}

public struct StatusText: Sendable, Equatable {
    public var severity: UInt8
    public var text: String
    /// Not 0 when a long text is sent in several pieces with the same id.
    public var id: UInt16
    public var chunkSequence: UInt8
}

/// The messages of the cockpit, decoded. Field offsets are those of the MAVLink definitions; the fields that
/// `ground/fly_keys.py` reads are compared with it in the tests.
public enum MAVMessage: Sendable, Equatable {
    case heartbeat(Heartbeat)
    case sysStatus(SysStatus)
    case attitude(Attitude)
    case globalPositionInt(GlobalPositionInt)
    case vfrHUD(VFRHUD)
    case commandAck(CommandAck)
    case vibration(Vibration)
    case statusText(StatusText)
    case gpsRaw(GPSRaw)
    case servoOutputRaw(ServoOutputRaw)
    case rcChannels(RCChannels)
    case radioStatus(RadioStatus)
    case powerStatus(PowerStatus)
    case batteryStatus(BatteryStatus)
    case autopilotVersion(AutopilotVersion)
    case memInfo(MemInfo)
    case hwStatus(HWStatus)
    case mcuStatus(MCUStatus)
    case ekfStatus(EKFStatus)
    case escTelemetry(ESCTelemetry)
    case scaledPressure(ScaledPressure)
    case rawIMU(RawIMU)
    case systemTime(SystemTime)
    case paramValue(ParamValue)
    case logEntry(LogEntry)
    case logData(LogData)

    public init?(frame: MAVLinkFrame) {
        guard frame.checksumVerified else { return nil }
        switch frame.messageID {
        case MAVLinkDialect.heartbeat:
            let r = PayloadReader(frame.payload, fullLength: 9)
            self = .heartbeat(Heartbeat(customMode: r.u32(0), type: r.u8(4), autopilot: r.u8(5), baseMode: r.u8(6),
                                        systemStatus: r.u8(7), mavlinkVersion: r.u8(8)))
        case MAVLinkDialect.sysStatus:
            let r = PayloadReader(frame.payload, fullLength: 31)
            self = .sysStatus(SysStatus(sensorsPresent: r.u32(0), sensorsEnabled: r.u32(4), sensorsHealth: r.u32(8), load: r.u16(12),
                                        voltageMillivolts: r.u16(14), currentCentiamps: r.i16(16), batteryRemaining: r.i8(30)))
        case MAVLinkDialect.attitude:
            let r = PayloadReader(frame.payload, fullLength: 28)
            self = .attitude(Attitude(timeBootMs: r.u32(0), roll: r.f32(4), pitch: r.f32(8), yaw: r.f32(12)))
        case MAVLinkDialect.globalPositionInt:
            let r = PayloadReader(frame.payload, fullLength: 28)
            self = .globalPositionInt(GlobalPositionInt(timeBootMs: r.u32(0), latitude: r.i32(4), longitude: r.i32(8),
                                                        altitudeMillimeters: r.i32(12), relativeAltitudeMillimeters: r.i32(16),
                                                        vx: r.i16(20), vy: r.i16(22), vz: r.i16(24), heading: r.u16(26)))
        case MAVLinkDialect.vfrHUD:
            let r = PayloadReader(frame.payload, fullLength: 20)
            self = .vfrHUD(VFRHUD(airspeed: r.f32(0), groundspeed: r.f32(4), altitude: r.f32(8), climb: r.f32(12),
                                  heading: r.i16(16), throttle: r.u16(18)))
        case MAVLinkDialect.commandAck:
            let r = PayloadReader(frame.payload, fullLength: 3)
            self = .commandAck(CommandAck(command: r.u16(0), result: r.u8(2)))
        case MAVLinkDialect.vibration:
            let r = PayloadReader(frame.payload, fullLength: 32)
            self = .vibration(Vibration(timeUsec: r.u64(0), x: r.f32(8), y: r.f32(12), z: r.f32(16),
                                        clipping0: r.u32(20), clipping1: r.u32(24), clipping2: r.u32(28)))
        case MAVLinkDialect.statusText:
            let r = PayloadReader(frame.payload, fullLength: 54)
            self = .statusText(StatusText(severity: r.u8(0), text: r.text(1, length: 50), id: r.u16(51), chunkSequence: r.u8(53)))
        default:
            guard let more = MAVMessage.decodeMore(frame) else { return nil }
            self = more
        }
    }
}

/// ArduCopter flight mode numbers (`custom_mode` of its heartbeat).
public struct CopterMode: Sendable, Equatable {
    public let number: UInt32

    public init(number: UInt32) { self.number = number }

    public var name: String {
        switch number {
        case 0: "Stabilize"
        case 1: "Acro"
        case 2: "AltHold"
        case 3: "Auto"
        case 4: "Guided"
        case 5: "Loiter"
        case 6: "RTL"
        case 7: "Circle"
        case 9: "Land"
        case 11: "Drift"
        case 13: "Sport"
        case 14: "Flip"
        case 15: "AutoTune"
        case 16: "PosHold"
        case 17: "Brake"
        case 18: "Throw"
        case 19: "Avoid ADS-B"
        case 20: "Guided NoGPS"
        case 21: "Smart RTL"
        case 22: "FlowHold"
        case 23: "Follow"
        case 24: "ZigZag"
        case 25: "SystemID"
        case 26: "Autorotate"
        case 27: "Auto RTL"
        case 28: "Turtle"
        default: "Mode \(number)"
        }
    }
}
