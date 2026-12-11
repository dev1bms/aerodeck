import Foundation
import Testing
@testable import AeroDeckCore

/// Brief item 6 (D81): the real record of flight B32 (the app's record from take-off to the crash,
/// Vectors/flight_b32_app.csv, copied from logs/ground/2026-12-10_flight_mac/2026-12-10_233140.csv) replayed through
/// the ceiling rules and the flight review. Onboard log times are app time + 1598.5 s.
@Suite struct ReplayB32 {
    static func record() throws -> FlightRecord {
        let url = Bundle.module.url(forResource: "flight_b32_app", withExtension: "csv", subdirectory: "Vectors")!
        return try FlyKeysLog.read(String(contentsOf: url, encoding: .utf8), fileName: "2026-12-10_233140.csv")
    }

    /// The flight loop's height: median of the last five readings.
    static func medians(_ s: [FlightSample]) -> [Double?] {
        var recent: [Double] = []
        return s.map { x in
            if let h = x.height { recent.append(h); if recent.count > 5 { recent.removeFirst() } }
            return recent.isEmpty ? nil : recent.sorted()[recent.count / 2]
        }
    }

    /// K39 on real numbers: the old rule (stop by the measured height) never stopped B32's climb; the new one (D79) stops
    /// it at about 15.9 s, when the asked height is about 0.9 m and the barometer still reads under 0.5 m.
    @Test func theCeilingRulesOnTheRealClimb() throws {
        let s = try Self.record().samples.filter(\.armed)
        let hf = Self.medians(s)
        var ask = AskedHeight(), started = false
        var oldStop: Double?, newStop: Double?, askedAtStop = 0.0, measuredAtStop = 0.0
        for (k, x) in s.enumerated() {
            var v = x.climbRequest ?? 0
            if !started && v == 0 { continue }
            started = true
            let h = hf[k] ?? 0
            if oldStop == nil, v > 0, h >= 1.2 - 0.6 * v - 0.05 { oldStop = x.t }
            if newStop == nil, ask.stopsClimb(v, measured: h, ceiling: 1.2) { newStop = x.t; askedAtStop = ask.top(measured: h); measuredAtStop = h }
            if newStop != nil, v > 0 { v = 0 }     // from there on the fixed app asks for no more climb
            ask.advance(v, dt: k > 0 ? min(0.3, x.t - s[k - 1].t) : 0, measured: hf[k], measuredClimb: x.climb ?? 0, now: x.t)
        }
        #expect(oldStop == nil, "the old rule never fired while climbing: \(oldStop ?? -1)")
        #expect(newStop != nil && newStop! > 15.3 && newStop! < 16.5, "the new rule stops at about 15.9 s: \(newStop ?? -1)")
        #expect(askedAtStop > 0.8 && askedAtStop < 1.0 && measuredAtStop < 0.5, "asked \(askedAtStop) m, barometer \(measuredAtStop) m")
        #expect((ask.value ?? 9) < 1.05, "and the asked height settles near 1 m, not 1.6: \(ask.value ?? -1)")
    }

    /// The review finds in the app's own record what the onboard log showed (D78): the climb, the lag, the impact.
    @Test func theReviewFindsWhatTheOnboardLogShowed() throws {
        let review = FlightReview(try Self.record().samples, motorOfOutput: [3, 2, 4, 1])
        let f = review.findings
        // Impact: onboard 1618.36-1618.40 s = app 19.86-19.90 s, plus the telemetry's delay.
        #expect(f.contains { $0.kind == .impact && $0.t > 19.8 && $0.t < 20.2 && $0.text.hasPrefix("Vibration 33") })
        #expect(f.contains { $0.kind == .impact && $0.text.hasPrefix("Ended tipped over") })
        #expect(f.contains { $0.kind == .saturation && $0.t > 19.8 && $0.t < 20.3 && $0.text.hasPrefix("M2 rear-left (output 2) at 1847") })
        // The climb: about 0.36 m/s asked for 2.6 s, up to 0.71 m/s reported, the asked height 0.8 m ahead of the barometer.
        let climb = review.climbResponses.first { $0.start > 14 }
        #expect(climb != nil && abs(climb!.asked - 0.36) < 0.03 && abs((climb!.peakClimb ?? 0) - 0.71) < 0.02 && abs(climb!.askedGain - 0.95) < 0.05)
        let lead = review.askedLead!
        #expect(lead.asked - lead.measured > 0.7 && lead.t > 15 && lead.t < 17, "\(lead)")
        #expect(f.contains { $0.kind == .estimate && $0.text.hasPrefix("From 11.8 to 16.2 s") }, "barometer and climb rate disagree from lift-off through the climb: \(f.filter { $0.kind == .estimate }.map(\.text))")
        #expect(f.contains { $0.kind == .reading && $0.text.hasPrefix("Barometer height jumped 5 times by up to 1.41 m") }, "lift-off")
        #expect(f.contains { $0.kind == .leanResponse && $0.text.hasPrefix("Lean right asked (up to 100 %") && $0.text.contains("roll reached 5.5°") })
        // Without the motor order the outputs are not named as motors.
        #expect(FlightReview(try Self.record().samples).findings.contains { $0.kind == .saturation && $0.text.hasPrefix("Output 2 at 1847") })
    }
}
