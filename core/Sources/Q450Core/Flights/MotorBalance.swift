import Foundation

// MOTOR BALANCE (decision B29 / D75): which motor, side or turning direction works harder in a steady hover, and
// what that usually means.
//
// D80 (2026-12-11): records hold OUTPUTS 1...4 (SERVO_OUTPUT_RAW). Which motor each output drives is set by
// SERVOn_FUNCTION (33...36 = M1...M4); on this aircraft since 2026-12-07 outputs 1...4 drive M3, M2, M4, M1. Until D80
// this file (and hover.py) read output n as motor n, which turned "CCW motors work harder" into "rear motors work
// harder". The outputs are now put in motor order with the map read from the controller; without a map the analysis
// names outputs and makes no claim about a side or a direction. Same arithmetic as docs/audit/2026-12-10/dataflash/hover.py, so the app and the onboard-log
// analysis give the same numbers.
//
// Motor order of ArduPilot's quad X: M1 front-right (turns CCW), M2 rear-left (CCW), M3 front-left (CW), M4 rear-right
// (CW). In a level hover with no stick input the controller already balances the aircraft, so any lasting difference
// between the outputs is what it takes to hold it level and straight.

public struct MotorBalance: Sendable, Equatable {
    public static let names = ["M1 front-right", "M2 rear-left", "M3 front-left", "M4 rear-right"]

    /// Mean output per motor (M1...M4) when `ordered`, else per output (1...4), PWM microseconds.
    public var means: [Double]
    /// False: the output-to-motor map was not known, so `means` are by output and the side and direction sums mean nothing.
    public var ordered: Bool
    /// Steady samples used, and their time span in seconds.
    public var samples: Int
    /// Right minus left, front minus back, CCW pair minus CW pair: (M1+M4-M2-M3)/2, (M1+M3-M2-M4)/2, (M1+M2-M3-M4)/2.
    public var rightMinusLeft: Double
    public var frontMinusBack: Double
    public var ccwMinusCW: Double
    /// Mean output above 1000 us: what the percentages are of.
    public var base: Double

    public func percent(_ us: Double) -> Double { base > 0 ? 100 * us / base : 0 }

    /// D80: outputs 1...4 put in motor order M1...M4 with the map from SERVOn_FUNCTION; nil when the map is unknown or
    /// is not one motor per output.
    public static func inMotorOrder<T>(_ outputs: [T], _ motorOfOutput: [Int]?) -> [T]? {
        guard outputs.count >= 4, let map = motorOfOutput, map.count >= 4, Set(map.prefix(4)) == Set(1...4) else { return nil }
        var out = Array(outputs.prefix(4))
        for i in 0..<4 { out[map[i] - 1] = outputs[i] }
        return out
    }

    /// Below this a difference is noise or ordinary trim; from `strong` on it costs real control reserve.
    public static let notable = 3.0, strong = 8.0

    public init(means: [Double], samples: Int, ordered: Bool = true) {
        self.means = means
        self.samples = samples
        self.ordered = ordered
        let m = means
        rightMinusLeft = (m[0] + m[3] - m[1] - m[2]) / 2
        frontMinusBack = (m[0] + m[2] - m[1] - m[3]) / 2
        ccwMinusCW = (m[0] + m[1] - m[2] - m[3]) / 2
        base = m.reduce(0, +) / 4 - 1000
    }

    /// Steady hover only: armed, above 0.3 m, roll and pitch under 8 deg, climbing or sinking under 0.2 m/s, all four
    /// outputs known. Nil under 20 samples (2 s at 10 Hz).
    /// `motorOfOutput`: the motor number (1...4) each of outputs 1...4 drives, from SERVOn_FUNCTION; nil = not known.
    public static func analyse(_ samples: [FlightSample], motorOfOutput: [Int]?) -> MotorBalance? {
        let steady = samples.filter { s in
            s.armed && (s.height ?? 0) > 0.3 && abs(s.roll ?? 99) < 8 && abs(s.pitch ?? 99) < 8 && abs(s.climb ?? 0) < 0.2
                && (s.motors?.count ?? 0) >= 4 && s.motors!.prefix(4).allSatisfy { $0 > 1000 && $0 <= 2100 }
        }
        guard steady.count >= 20 else { return nil }
        let outputs = (0..<4).map { i in Double(steady.map { $0.motors![i] }.reduce(0, +)) / Double(steady.count) }
        guard let map = motorOfOutput, map.count >= 4, Set(map.prefix(4)) == Set(1...4) else {
            return MotorBalance(means: outputs, samples: steady.count, ordered: false)
        }
        return MotorBalance(means: inMotorOrder(outputs, map)!, samples: steady.count)
    }

    /// Plain findings, strongest first. Empty = balanced within `notable`.
    public var findings: [String] {
        var out: [(Double, String)] = []
        guard ordered else {
            let mean = means.reduce(0, +) / 4
            let top = means.indices.max { means[$0] < means[$1] }!
            let p = percent(means[top] - mean)
            return p >= Self.notable
                ? ["Output \(top + 1) works hardest (\(fmt("%.1f", p)) % above the mean). Which motor that is depends on SERVO\(top + 1)_FUNCTION, "
                   + "not recorded with this flight: connect to the aircraft and open the flight again to see motors, sides and turning directions."]
                : []
        }
        let fb = percent(frontMinusBack), rl = percent(rightMinusLeft), yw = percent(ccwMinusCW)
        func size(_ p: Double) -> String { abs(p) >= Self.strong ? "clearly" : "slightly" }
        if abs(fb) >= Self.notable {
            out.append((abs(fb), "The \(fb < 0 ? "rear" : "front") motors work \(size(fb)) harder (\(fmt("%.1f", abs(fb))) %): the centre of gravity is "
                        + "\(fb < 0 ? "behind" : "in front of") the middle (move the battery \(fb < 0 ? "forward" : "back")), or the \(fb < 0 ? "rear" : "front") motors or propellers give less thrust."))
        }
        if abs(rl) >= Self.notable {
            out.append((abs(rl), "The \(rl < 0 ? "left" : "right") motors work \(size(rl)) harder (\(fmt("%.1f", abs(rl))) %): the centre of gravity is to the "
                        + "\(rl < 0 ? "left" : "right") (move the battery or the payload \(rl < 0 ? "right" : "left")), or those motors or propellers give less thrust."))
        }
        if abs(yw) >= Self.notable {
            out.append((abs(yw), "The motors turning \(yw > 0 ? "counter-clockwise (M1, M2)" : "clockwise (M3, M4)") work \(size(yw)) harder (\(fmt("%.1f", abs(yw))) %) "
                        + "to keep the heading: ESCs or motors that turn the same signal into different speeds, a motor not standing straight, "
                        + "a twisted arm, or propellers of different pitch or with damage. Not the centre of gravity."))
        }
        // One corner: its excess over the mean is at least twice the next largest.
        let dev = means.map { $0 - (means.reduce(0, +) / 4) }
        let order = dev.indices.sorted { dev[$0] > dev[$1] }
        if dev[order[0]] > 0, percent(dev[order[0]]) >= Self.notable, dev[order[0]] >= 2 * max(0, dev[order[1]]) {
            out.append((percent(dev[order[0]]) + 0.01, "\(Self.names[order[0]]) works hardest (\(fmt("%.1f", percent(dev[order[0]]))) % above the mean): "
                        + "check its propeller (direction, damage, tight) and motor, and the weight on that corner."))
        }
        return out.sorted { $0.0 > $1.0 }.map(\.1)
    }
}
