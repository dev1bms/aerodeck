import Foundation

// DIRECT CONTROL (decision B29 / D75): the pilot asks for movement, the controller holds height, level and heading.
//
// The app turns a stick (touch or key) into a request that changes gradually: a dead band around the centre, an expo
// curve (fine control near the centre), then a limit on how fast the request may grow or shrink. Releasing a stick
// brings the request back to the centre within `returnTime`, and a centred request is exactly the stick middle that
// ArduPilot's ALT_HOLD reads as "hold". ArduPilot smooths the attitude itself (`ATC_INPUT_TC`); this only takes the
// steps out of key taps and finger jumps. Measured in SITL (docs/AERODECK_DIRECT_CONTROL.md).

/// One axis of a stick: -1...1 in, -1...1 out.
public struct StickShaper: Sendable, Equatable {
    /// Part of the stick around the centre that asks for nothing (0...0.5).
    public var deadBand: Double
    /// 0 = straight line, 1 = cubic: how much finer the response is near the centre.
    public var expo: Double
    /// Seconds from the centre to full stick (growing requests).
    public var riseTime: Double
    /// Seconds from full stick back to the centre (shrinking requests, releases).
    public var returnTime: Double
    /// The request now, -1...1.
    public private(set) var value = 0.0

    public init(deadBand: Double, expo: Double, riseTime: Double, returnTime: Double) {
        self.deadBand = max(0, min(0.5, deadBand))
        self.expo = max(0, min(1, expo))
        self.riseTime = max(0.01, riseTime)
        self.returnTime = max(0.01, returnTime)
    }

    /// Roll and pitch: lean in proportion to the stick, fine near the centre.
    public static let horizontal = StickShaper(deadBand: 0.06, expo: 0.35, riseTime: 0.45, returnTime: 0.25)
    /// Yaw: a wider dead band, so a thumb resting on the stick does not turn the aircraft.
    public static let yaw = StickShaper(deadBand: 0.12, expo: 0.4, riseTime: 0.5, returnTime: 0.25)
    /// Climb and descent rate.
    public static let vertical = StickShaper(deadBand: 0.12, expo: 0.25, riseTime: 0.5, returnTime: 0.25)

    /// The dead band and the expo curve, without the time limit.
    public static func curve(_ x: Double, deadBand: Double, expo: Double) -> Double {
        guard x.isFinite else { return 0 }
        let a = min(1.0, abs(x))
        guard a > deadBand else { return 0 }
        let u = (a - deadBand) / (1 - deadBand)
        return copysign((1 - expo) * u + expo * u * u * u, x)
    }

    /// One turn: `input` the stick now (-1...1), `dt` seconds since the last turn. Returns the request.
    public mutating func step(_ input: Double, dt: Double) -> Double {
        let target = Self.curve(input, deadBand: deadBand, expo: expo)
        let dt = dt.isFinite ? max(0, min(0.25, dt)) : 0
        if value != 0 && (target == 0 || (target > 0) != (value > 0)) {
            // released or reversed: back towards the centre at the return rate, never past it in the same turn
            let stepSize = dt / returnTime
            value = value > 0 ? max(0, value - stepSize) : min(0, value + stepSize)
        } else if abs(target) < abs(value) {
            let stepSize = dt / returnTime
            value = value > 0 ? max(target, value - stepSize) : min(target, value + stepSize)
        } else {
            let stepSize = dt / riseTime
            value = target > value ? min(target, value + stepSize) : max(target, value - stepSize)
        }
        if abs(value) < 1e-9 { value = 0 }
        return value
    }

    /// The same shaper with another rise time (the indoor lean, S1 / D84).
    public func withRise(_ seconds: Double) -> StickShaper {
        StickShaper(deadBand: deadBand, expo: expo, riseTime: seconds, returnTime: returnTime)
    }

    /// Back to the centre at once (disarmed, landing started by a stop).
    public mutating func reset() { value = 0 }
}
