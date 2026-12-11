import Foundation

/// X25 checksum of MAVLink (CRC-16/MCRF4XX), the same arithmetic as `x25` in `firmware/tools/mav_params.py`.
public enum X25 {
    public static func checksum<S: Sequence>(_ bytes: S, seed: UInt16 = 0xFFFF) -> UInt16 where S.Element == UInt8 {
        var crc = seed
        for byte in bytes {
            var t = byte ^ UInt8(truncatingIfNeeded: crc)
            t ^= t << 4
            crc = (crc >> 8) ^ (UInt16(t) << 8) ^ (UInt16(t) << 3) ^ (UInt16(t) >> 4)
        }
        return crc
    }
}

/// Message numbers and CRC_EXTRA bytes of the messages this app understands.
/// The first nine are the ones `mav_params.py` and `fly_keys.py` use on the real aircraft. For the others the
/// CRC_EXTRA was recomputed from the field list of the MAVLink definition (`tools/make_vectors.py` repeats the
/// computation) and checked against frames of the real aircraft.
public enum MAVLinkDialect {
    public static let heartbeat: UInt32 = 0
    public static let sysStatus: UInt32 = 1
    public static let systemTime: UInt32 = 2
    public static let paramRequestRead: UInt32 = 20
    public static let paramRequestList: UInt32 = 21
    public static let paramValue: UInt32 = 22
    public static let paramSet: UInt32 = 23
    public static let gpsRawInt: UInt32 = 24
    public static let rawIMU: UInt32 = 27
    public static let scaledPressure: UInt32 = 29
    public static let attitude: UInt32 = 30
    public static let globalPositionInt: UInt32 = 33
    public static let servoOutputRaw: UInt32 = 36
    public static let rcChannels: UInt32 = 65
    /// Sent only under the fly permission (`OutboundGate.approve(flight:sequence:permit:)`).
    public static let rcChannelsOverride: UInt32 = 70
    public static let vfrHUD: UInt32 = 74
    public static let commandLong: UInt32 = 76
    public static let commandAck: UInt32 = 77
    public static let radioStatus: UInt32 = 109
    public static let timesync: UInt32 = 111
    public static let logRequestList: UInt32 = 117
    public static let logEntry: UInt32 = 118
    public static let logRequestData: UInt32 = 119
    public static let logData: UInt32 = 120
    public static let logRequestEnd: UInt32 = 122
    public static let powerStatus: UInt32 = 125
    public static let batteryStatus: UInt32 = 147
    public static let autopilotVersion: UInt32 = 148
    public static let memInfo: UInt32 = 152
    public static let hwStatus: UInt32 = 165
    public static let ekfStatusReport: UInt32 = 193
    public static let vibration: UInt32 = 241
    public static let statusText: UInt32 = 253
    public static let escTelemetry1to4: UInt32 = 11030
    public static let mcuStatus: UInt32 = 11039

    public static let crcExtra: [UInt32: UInt8] = [
        heartbeat: 50, sysStatus: 124, attitude: 39, globalPositionInt: 104, vfrHUD: 20,
        commandLong: 152, commandAck: 143, vibration: 90, statusText: 83,
        systemTime: 137, paramRequestRead: 214, paramRequestList: 159, paramValue: 220, paramSet: 168, gpsRawInt: 24, rawIMU: 144,
        scaledPressure: 115, servoOutputRaw: 222, rcChannels: 118, rcChannelsOverride: 124, radioStatus: 185, timesync: 34,
        logRequestList: 128, logEntry: 56, logRequestData: 116, logData: 134, logRequestEnd: 203,
        powerStatus: 203, batteryStatus: 154, autopilotVersion: 178, memInfo: 208, hwStatus: 21,
        ekfStatusReport: 71, escTelemetry1to4: 144, mcuStatus: 142,
    ]
}

/// One MAVLink 2 frame. `payload` is as it travelled: a sender may cut trailing zero bytes.
public struct MAVLinkFrame: Sendable, Equatable {
    public static let magic: UInt8 = 0xFD

    public var sequence: UInt8
    public var systemID: UInt8
    public var componentID: UInt8
    public var messageID: UInt32
    public var payload: [UInt8]
    /// False for a message number without a known CRC_EXTRA: its checksum cannot be checked.
    public var checksumVerified: Bool

    public init(sequence: UInt8, systemID: UInt8, componentID: UInt8, messageID: UInt32, payload: [UInt8], checksumVerified: Bool = true) {
        self.sequence = sequence
        self.systemID = systemID
        self.componentID = componentID
        self.messageID = messageID
        self.payload = payload
        self.checksumVerified = checksumVerified
    }
}

public enum MAVLinkEncoder {
    /// Bytes of one unsigned MAVLink 2 frame. With `trimTrailingZeros` false the payload is sent whole, exactly
    /// as `mav_params.Link.send` does it; true cuts trailing zero bytes as a flight controller does.
    public static func encode(
        messageID: UInt32, payload: [UInt8], sequence: UInt8, systemID: UInt8, componentID: UInt8,
        crcExtra: UInt8? = nil, trimTrailingZeros: Bool = false
    ) -> [UInt8]? {
        guard let extra = crcExtra ?? MAVLinkDialect.crcExtra[messageID], payload.count <= 255, messageID <= 0xFF_FFFF else { return nil }
        var body = payload
        if trimTrailingZeros {
            while body.count > 1, body.last == 0 { body.removeLast() }
        }
        var frame: [UInt8] = [
            MAVLinkFrame.magic, UInt8(body.count), 0, 0, sequence, systemID, componentID,
            UInt8(messageID & 0xFF), UInt8((messageID >> 8) & 0xFF), UInt8((messageID >> 16) & 0xFF),
        ]
        frame.append(contentsOf: body)
        let crc = X25.checksum(frame[1...] + [extra])
        frame.append(UInt8(crc & 0xFF))
        frame.append(UInt8(crc >> 8))
        return frame
    }
}

/// Cuts a byte stream into MAVLink 2 frames. Bytes may arrive in any chunking.
public struct MAVLinkParser: Sendable {
    public struct Counters: Sendable, Equatable {
        public var verifiedFrames = 0
        public var unverifiedFrames = 0
        public var checksumFailures = 0
        public var discardedBytes = 0
    }

    public private(set) var counters = Counters()
    private var buffer: [UInt8] = []
    private let crcExtra: [UInt32: UInt8]

    public init(crcExtra: [UInt32: UInt8] = MAVLinkDialect.crcExtra) {
        self.crcExtra = crcExtra
    }

    /// Bytes held back because the frame they belong to is not complete yet.
    public var pendingByteCount: Int { buffer.count }

    public mutating func feed<S: Sequence>(_ bytes: S) -> [MAVLinkFrame] where S.Element == UInt8 {
        buffer.append(contentsOf: bytes)
        var frames: [MAVLinkFrame] = []
        var i = 0
        let count = buffer.count
        scan: while i < count {
            guard buffer[i] == MAVLinkFrame.magic else {
                i += 1; counters.discardedBytes += 1
                continue
            }
            guard i + 10 <= count else { break }
            let length = Int(buffer[i + 1])
            let incompatible = buffer[i + 2]
            // Bit 0 = signed frame (13 more bytes). Any other incompatibility flag: the frame must not be read.
            guard incompatible & ~0x01 == 0 else {
                i += 1; counters.discardedBytes += 1
                continue
            }
            let total = 12 + length + (incompatible & 0x01 != 0 ? 13 : 0)
            guard i + total <= count else { break }
            let messageID = UInt32(buffer[i + 7]) | UInt32(buffer[i + 8]) << 8 | UInt32(buffer[i + 9]) << 16
            let received = UInt16(buffer[i + 10 + length]) | UInt16(buffer[i + 11 + length]) << 8
            let payload = Array(buffer[(i + 10)..<(i + 10 + length)])
            if let extra = crcExtra[messageID] {
                let crc = X25.checksum([extra], seed: X25.checksum(buffer[(i + 1)..<(i + 10 + length)]))
                if crc == received {
                    frames.append(MAVLinkFrame(sequence: buffer[i + 4], systemID: buffer[i + 5], componentID: buffer[i + 6],
                                               messageID: messageID, payload: payload, checksumVerified: true))
                    counters.verifiedFrames += 1
                    i += total
                } else {
                    counters.checksumFailures += 1; counters.discardedBytes += 1
                    i += 1
                }
            } else {
                // Unknown message: the checksum cannot be checked. It counts as a frame (for the sequence
                // statistics) only when the next frame starts right behind it.
                guard i + total < count else { break scan }
                if buffer[i + total] == MAVLinkFrame.magic {
                    frames.append(MAVLinkFrame(sequence: buffer[i + 4], systemID: buffer[i + 5], componentID: buffer[i + 6],
                                               messageID: messageID, payload: payload, checksumVerified: false))
                    counters.unverifiedFrames += 1
                    i += total
                } else {
                    i += 1; counters.discardedBytes += 1
                }
            }
        }
        buffer.removeFirst(i)
        return frames
    }
}
