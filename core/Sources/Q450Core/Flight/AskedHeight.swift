import Foundation

/// K39 (flight B32, D78/D79): the height ALT_HOLD is heading for, as the app knows it without a sensor: the sum of the
/// climb rates the app asked for since take-off. ALT_HOLD moves its own target height at the asked rate; the measured
/// height follows it late (0.3 m behind in B32's climb, more by the time it reached the app), so a climb stopped by the
/// measured height let the controller's target reach 1.61 m under a 1.2 m ceiling. The ceiling now stops a climb when
/// the higher of the asked and the measured height nears it.
/// Open loop on purpose: a sliding barometer cannot move it. It is reset on the ground, and handed back to the
/// measurement after 3 s with nothing asked and no measured climb (the controller has reached its target by then).
public struct AskedHeight: Sendable, Equatable {
    /// Metres above the take-off point; nil on the ground.
    public private(set) var value: Double?
    private var tSteady = 0.0

    public init() {}

    /// The highest height the aircraft may be heading for.
    public func top(measured: Double) -> Double { max(measured, value ?? measured) }

    /// A climb at `v` m/s must stop now: 0.6 s more of it, and 5 cm, would reach the ceiling.
    public func stopsClimb(_ v: Double, measured: Double, ceiling: Double) -> Bool {
        v > 0 && top(measured: measured) >= ceiling - 0.6 * v - 0.05
    }

    /// After each turn: add what was asked (`v`, m/s, after every limit) over `dt` seconds.
    public mutating func advance(_ v: Double, dt: Double, measured: Double?, measuredClimb: Double, now: Double) {
        if value == nil { value = measured ?? 0; tSteady = now }
        value! += v * dt
        if v != 0 || abs(measuredClimb) > 0.1 { tSteady = now }
        else if now - tSteady > 3, let measured { value = measured; tSteady = now }
    }

    public mutating func reset() { value = nil }
}
