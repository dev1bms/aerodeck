import Foundation

// The readings beyond the first cockpit: position fix, motor outputs, radio, power, estimator, versions,
// parameters and the list of on-board logs. Offsets are the wire order of the MAVLink definitions (fields
// sorted by size, extensions behind); `tools/make_vectors.py` builds the same payloads with Python's `struct`.

public struct GPSRaw: Sendable, Equatable {
    public var timeUsec: UInt64
    /// 0 no receiver, 1 no fix, 2 2D, 3 3D, 4 DGPS, 5 RTK float, 6 RTK fixed.
    public var fixType: UInt8
    public var latitude: Int32
    public var longitude: Int32
    public var altitudeMillimeters: Int32
    /// Horizontal and vertical dilution of precision x 100; 65535 = unknown.
    public var eph: UInt16
    public var epv: UInt16
    /// Ground speed, cm/s; 65535 = unknown.
    public var velocity: UInt16
    public var courseOverGround: UInt16
    /// 255 = unknown.
    public var satellites: UInt8
}

public struct ServoOutputRaw: Sendable, Equatable {
    public var timeUsec: UInt32
    public var port: UInt8
    /// Pulse width of outputs 1...16 in microseconds; 0 = output not in use.
    public var outputs: [UInt16]
}

public struct RCChannels: Sendable, Equatable {
    public var timeBootMs: UInt32
    public var count: UInt8
    /// Channels 1...18 in microseconds; 65535 = unused.
    public var channels: [UInt16]
    /// 0...254, 255 = unknown.
    public var rssi: UInt8
}

/// Sent by the bridge itself (component 68), once a second: how well it hears the Wi-Fi.
public struct RadioStatus: Sendable, Equatable {
    public var rxErrors: UInt16
    public var fixed: UInt16
    public var rssi: UInt8
    public var remoteRSSI: UInt8
    public var txBuffer: UInt8
    public var noise: UInt8
    public var remoteNoise: UInt8
}

public struct PowerStatus: Sendable, Equatable {
    /// 5 V rail of the controller, millivolts.
    public var vccMillivolts: UInt16
    /// Servo rail, millivolts (0 when not measured).
    public var servoMillivolts: UInt16
    public var flags: UInt16
}

public struct BatteryStatus: Sendable, Equatable {
    public var id: UInt8
    /// mAh taken from the pack since power-up; -1 = not measured.
    public var consumedMilliampHours: Int32
    /// Hectojoules; -1 = not measured.
    public var energyConsumed: Int32
    /// Centi-degrees; 32767 = not measured.
    public var temperature: Int16
    /// Cell voltages in millivolts; 65535 = cell not present. ArduPilot puts the pack voltage in cell 1 (and
    /// spreads it over more cells above 65.5 V) when it has no per-cell measurement.
    public var cellMillivolts: [UInt16]
    /// Centiamperes; -1 = not measured.
    public var currentCentiamps: Int16
    public var remainingPercent: Int8
}

public struct AutopilotVersion: Sendable, Equatable {
    public var capabilities: UInt64
    public var flightVersion: UInt32
    public var middlewareVersion: UInt32
    public var osVersion: UInt32
    public var boardVersion: UInt32
    public var vendorID: UInt16
    public var productID: UInt16
    public var flightCustomVersion: [UInt8]
    public var osCustomVersion: [UInt8]
    public var uid: UInt64

    /// "4.7.3": major, minor and patch are the three high bytes of `flight_sw_version`.
    public var versionText: String { "\(flightVersion >> 24).\((flightVersion >> 16) & 0xFF).\((flightVersion >> 8) & 0xFF)" }
    /// FIRMWARE_VERSION_TYPE: 0 dev, 64 alpha, 128 beta, 192 release candidate, 255 official.
    public var releaseType: String {
        switch flightVersion & 0xFF {
        case 255: "stable"
        case 192: "release candidate"
        case 128: "beta"
        case 64: "alpha"
        default: "dev"
        }
    }
    /// The firmware's git hash as text ("d9c5097c").
    public var gitHash: String { String(decoding: flightCustomVersion.prefix { $0 != 0 }, as: UTF8.self) }
}

public struct MemInfo: Sendable, Equatable {
    /// Free memory of the controller in bytes.
    public var freeBytes: UInt32
}

public struct HWStatus: Sendable, Equatable {
    public var vccMillivolts: UInt16
    public var i2cErrors: UInt8
}

public struct MCUStatus: Sendable, Equatable {
    /// Centi-degrees Celsius.
    public var temperature: Int16
    public var millivolts: UInt16
    public var minMillivolts: UInt16
    public var maxMillivolts: UInt16
}

public struct EKFStatus: Sendable, Equatable {
    public var flags: UInt16
    public var velocityVariance: Float
    public var horizontalPositionVariance: Float
    public var verticalPositionVariance: Float
    public var compassVariance: Float
    public var terrainVariance: Float
}

/// Only sent when the speed controllers report back (bidirectional DShot or a telemetry wire). Plain PWM
/// controllers, as fitted on 2026-12-10, never send it.
public struct ESCTelemetry: Sendable, Equatable {
    public var temperature: [UInt8]
    public var centivolts: [UInt16]
    public var centiamps: [UInt16]
    public var totalMilliampHours: [UInt16]
    public var rpm: [UInt16]
    public var count: [UInt16]
}

public struct ScaledPressure: Sendable, Equatable {
    public var timeBootMs: UInt32
    /// Hectopascal.
    public var absolute: Float
    /// Centi-degrees Celsius.
    public var temperature: Int16
}

public struct RawIMU: Sendable, Equatable {
    public var timeUsec: UInt64
    /// Acceleration in milli-g, rotation in mrad/s, magnetic field in milligauss (ArduPilot's units).
    public var acceleration: [Int16]
    public var rotation: [Int16]
    public var magneticField: [Int16]
}

public struct SystemTime: Sendable, Equatable {
    /// Microseconds since 1970 by the controller's clock; 0 until it has the time from a GPS fix.
    public var unixUsec: UInt64
    public var bootMs: UInt32
}

public struct ParamValue: Sendable, Equatable {
    public var name: String
    public var value: Float
    public var type: UInt8
    public var count: UInt16
    public var index: UInt16
}

public struct LogEntry: Sendable, Equatable {
    public var id: UInt16
    public var count: UInt16
    public var lastID: UInt16
    /// Seconds since 1970; 0 when the controller had no clock.
    public var timeUTC: UInt32
    public var size: UInt32
}

public struct LogData: Sendable, Equatable {
    public var id: UInt16
    public var offset: UInt32
    public var bytes: [UInt8]
}

extension MAVMessage {
    static func decodeMore(_ frame: MAVLinkFrame) -> MAVMessage? {
        let p = frame.payload
        switch frame.messageID {
        case MAVLinkDialect.gpsRawInt:
            let r = PayloadReader(p, fullLength: 30)
            return .gpsRaw(GPSRaw(timeUsec: r.u64(0), fixType: r.u8(28), latitude: r.i32(8), longitude: r.i32(12),
                                  altitudeMillimeters: r.i32(16), eph: r.u16(20), epv: r.u16(22), velocity: r.u16(24),
                                  courseOverGround: r.u16(26), satellites: r.u8(29)))
        case MAVLinkDialect.servoOutputRaw:
            let r = PayloadReader(p, fullLength: 37)
            return .servoOutputRaw(ServoOutputRaw(timeUsec: r.u32(0), port: r.u8(20), outputs: r.u16s(4, count: 8) + r.u16s(21, count: 8)))
        case MAVLinkDialect.rcChannels:
            let r = PayloadReader(p, fullLength: 42)
            return .rcChannels(RCChannels(timeBootMs: r.u32(0), count: r.u8(40), channels: r.u16s(4, count: 18), rssi: r.u8(41)))
        case MAVLinkDialect.radioStatus:
            let r = PayloadReader(p, fullLength: 9)
            return .radioStatus(RadioStatus(rxErrors: r.u16(0), fixed: r.u16(2), rssi: r.u8(4), remoteRSSI: r.u8(5),
                                            txBuffer: r.u8(6), noise: r.u8(7), remoteNoise: r.u8(8)))
        case MAVLinkDialect.powerStatus:
            let r = PayloadReader(p, fullLength: 6)
            return .powerStatus(PowerStatus(vccMillivolts: r.u16(0), servoMillivolts: r.u16(2), flags: r.u16(4)))
        case MAVLinkDialect.batteryStatus:
            let r = PayloadReader(p, fullLength: 36)
            return .batteryStatus(BatteryStatus(id: r.u8(32), consumedMilliampHours: r.i32(0), energyConsumed: r.i32(4),
                                                temperature: r.i16(8), cellMillivolts: r.u16s(10, count: 10),
                                                currentCentiamps: r.i16(30), remainingPercent: r.i8(35)))
        case MAVLinkDialect.autopilotVersion:
            let r = PayloadReader(p, fullLength: 60)
            return .autopilotVersion(AutopilotVersion(capabilities: r.u64(0), flightVersion: r.u32(16), middlewareVersion: r.u32(20),
                                                      osVersion: r.u32(24), boardVersion: r.u32(28), vendorID: r.u16(32),
                                                      productID: r.u16(34), flightCustomVersion: r.u8s(36, count: 8),
                                                      osCustomVersion: r.u8s(52, count: 8), uid: r.u64(8)))
        case MAVLinkDialect.memInfo:
            let r = PayloadReader(p, fullLength: 8)
            let wide = r.u32(4)
            return .memInfo(MemInfo(freeBytes: wide != 0 ? wide : UInt32(r.u16(2))))
        case MAVLinkDialect.hwStatus:
            let r = PayloadReader(p, fullLength: 3)
            return .hwStatus(HWStatus(vccMillivolts: r.u16(0), i2cErrors: r.u8(2)))
        case MAVLinkDialect.mcuStatus:
            let r = PayloadReader(p, fullLength: 9)
            return .mcuStatus(MCUStatus(temperature: r.i16(0), millivolts: r.u16(2), minMillivolts: r.u16(4), maxMillivolts: r.u16(6)))
        case MAVLinkDialect.ekfStatusReport:
            let r = PayloadReader(p, fullLength: 22)
            return .ekfStatus(EKFStatus(flags: r.u16(20), velocityVariance: r.f32(0), horizontalPositionVariance: r.f32(4),
                                        verticalPositionVariance: r.f32(8), compassVariance: r.f32(12), terrainVariance: r.f32(16)))
        case MAVLinkDialect.escTelemetry1to4:
            let r = PayloadReader(p, fullLength: 44)
            return .escTelemetry(ESCTelemetry(temperature: r.u8s(40, count: 4), centivolts: r.u16s(0, count: 4), centiamps: r.u16s(8, count: 4),
                                              totalMilliampHours: r.u16s(16, count: 4), rpm: r.u16s(24, count: 4), count: r.u16s(32, count: 4)))
        case MAVLinkDialect.scaledPressure:
            let r = PayloadReader(p, fullLength: 14)
            return .scaledPressure(ScaledPressure(timeBootMs: r.u32(0), absolute: r.f32(4), temperature: r.i16(12)))
        case MAVLinkDialect.rawIMU:
            let r = PayloadReader(p, fullLength: 26)
            let v = r.u16s(8, count: 9).map { Int16(bitPattern: $0) }
            return .rawIMU(RawIMU(timeUsec: r.u64(0), acceleration: Array(v[0..<3]), rotation: Array(v[3..<6]), magneticField: Array(v[6..<9])))
        case MAVLinkDialect.systemTime:
            let r = PayloadReader(p, fullLength: 12)
            return .systemTime(SystemTime(unixUsec: r.u64(0), bootMs: r.u32(8)))
        case MAVLinkDialect.paramValue:
            let r = PayloadReader(p, fullLength: 25)
            return .paramValue(ParamValue(name: r.text(8, length: 16), value: r.f32(0), type: r.u8(24), count: r.u16(4), index: r.u16(6)))
        case MAVLinkDialect.logEntry:
            let r = PayloadReader(p, fullLength: 14)
            return .logEntry(LogEntry(id: r.u16(8), count: r.u16(10), lastID: r.u16(12), timeUTC: r.u32(0), size: r.u32(4)))
        case MAVLinkDialect.logData:
            let r = PayloadReader(p, fullLength: 97)
            let count = min(Int(r.u8(6)), 90)
            return .logData(LogData(id: r.u16(4), offset: r.u32(0), bytes: r.u8s(7, count: count)))
        default:
            return nil
        }
    }
}
