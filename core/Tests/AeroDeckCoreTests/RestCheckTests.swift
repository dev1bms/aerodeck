import Foundation
import Testing
@testable import AeroDeckCore

/// The calibration advisor (B29 / D75) fed with the messages the read-only link receives, at their real rates:
/// attitude 20 a second (here 10), raw IMU every 0.5 s, pressure every 2 s.
@Suite struct RestCheckAdvisor {
    struct Still {
        var roll = 0.2, pitch = -0.1
        var yawPerSecond = 0.0
        var gyroBias = [0.02, -0.03, 0.01]
        var g = 1.0
        var baroDriftPerMinute = 0.0
        var baroNoise = 0.03
        var field = 420.0
        var nudgeAt: Double? = nil
        var armed = false
    }

    static let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    static func frame(_ id: UInt32) -> MAVLinkFrame { MAVLinkFrame(sequence: 0, systemID: 1, componentID: 1, messageID: id, payload: []) }

    /// Repeatable noise in -1...1.
    static func wobble(_ i: Int) -> Double { sin(Double(i) * 12.9898) * 0.5 + sin(Double(i) * 4.1414) * 0.5 }

    static func run(_ s: Still, seconds: Double = 21) -> RestCheck {
        var t = TelemetryState(), check = RestCheck()
        let deg = Double.pi / 180
        let healthy: UInt32 = 0x0020_000F   // gyro, accelerometer, compass, barometer, AHRS
        for i in 0...Int(seconds * 10) {
            let time = Double(i) / 10, now = t0.addingTimeInterval(time)
            if i % 10 == 0 {
                t.apply(.heartbeat(Heartbeat(customMode: 0, type: 2, autopilot: 3, baseMode: s.armed ? 0xD1 : 0x51, systemStatus: 3, mavlinkVersion: 3)), from: frame(0), at: now)
                t.apply(.sysStatus(SysStatus(sensorsPresent: healthy, sensorsEnabled: healthy, sensorsHealth: healthy, load: 0, voltageMillivolts: 12_300,
                                             currentCentiamps: -1, batteryRemaining: -1)), from: frame(1), at: now)
            }
            var roll = s.roll + 0.02 * wobble(i), pitch = s.pitch + 0.02 * wobble(i + 7)
            if let n = s.nudgeAt, abs(time - n) < 0.5 { roll += 2.5; pitch -= 1 }
            t.apply(.attitude(Attitude(timeBootMs: UInt32(time * 1000), roll: Float(roll * deg), pitch: Float(pitch * deg), yaw: Float((30 + s.yawPerSecond * time) * deg))), from: frame(30), at: now)
            if i % 5 == 0 {
                let mrad = s.gyroBias.enumerated().map { Int16(($0.element + 0.05 * wobble(i + $0.offset)) * deg * 1000) }
                let a = Int16(s.g * 1000 + 3 * wobble(i + 3))
                t.apply(.rawIMU(RawIMU(timeUsec: UInt64(time * 1e6), acceleration: [4, -6, -a], rotation: mrad,
                                       magneticField: [Int16(s.field * 0.6), Int16(s.field * 0.0), Int16(s.field * 0.8)])), from: frame(27), at: now)
            }
            if i % 20 == 0 {
                let h = s.baroDriftPerMinute * time / 60 + s.baroNoise * wobble(i + 11)
                t.apply(.scaledPressure(ScaledPressure(timeBootMs: UInt32(time * 1000), absolute: Float(1013.0 - h / RestCheck.metresPerHPa), temperature: 3_500)),
                        from: frame(29), at: now)
            }
            check.add(t, at: now)
        }
        return check
    }

    static func finding(_ c: RestCheck, _ id: String, level: Bool = true) -> RestCheck.Finding? { c.findings(levelSurface: level).first { $0.id == id } }

    @Test func aStillHealthyAircraftPassesEverything() {
        let c = Self.run(Still())
        #expect(c.isComplete(at: Self.t0.addingTimeInterval(21)))
        let f = c.findings(levelSurface: true)
        #expect(c.worst(levelSurface: true) == .ok, "\(f.filter { $0.level != .ok })")
        #expect(Set(f.map(\.id)) == ["level", "accel", "gyro", "heading", "baro", "field"])
    }

    @Test func aLevelErrorIsJudgedOnlyOnAFloorCheckedLevel() {
        let c = Self.run(Still(roll: 1.8))
        #expect(Self.finding(c, "level")?.level == .advice && Self.finding(c, "level")?.fix == .level)
        #expect(Self.finding(c, "level", level: false)?.level == .ok)
        #expect(Self.finding(c, "level", level: false)?.title == "Level not judged")
        #expect(Self.finding(Self.run(Still(pitch: -4)), "level")?.fix == .accelerometer)
    }

    @Test func gyroBiasAccelerometerScaleAndHeadingCreepPointToTheirFix() {
        #expect(Self.finding(Self.run(Still(gyroBias: [0.6, 0, 0])), "gyro").map { ($0.level, $0.fix) } ?? (.ok, .none) == (.advice, .restartStill))
        #expect(Self.finding(Self.run(Still(gyroBias: [0, 0, -1.5])), "gyro")?.level == .problem)
        #expect(Self.finding(Self.run(Still(g: 1.05)), "accel").map { ($0.level, $0.fix) } ?? (.ok, .none) == (.advice, .accelerometer))
        #expect(Self.finding(Self.run(Still(yawPerSecond: 0.12)), "heading")?.level == .advice)
        #expect(Self.finding(Self.run(Still(yawPerSecond: 0.02)), "heading")?.level == .ok)
    }

    @Test func aDriftingOrNoisyBarometerIsNamed() {
        let drift = Self.finding(Self.run(Still(baroDriftPerMinute: 1.2, baroNoise: 0.01)), "baro")
        #expect(drift?.fix == .waitWarm, "\(drift?.evidence ?? "")")
        let noisy = Self.finding(Self.run(Still(baroNoise: 0.3)), "baro")
        #expect(noisy?.fix == .baroCover, "\(noisy?.evidence ?? "")")
    }

    @Test func aTouchOrArmingVoidsTheCheck() {
        let moved = Self.run(Still(nudgeAt: 8)).findings(levelSurface: true)
        #expect(moved.map(\.id) == ["moved"] && moved.first?.level == .problem)
        let armed = Self.run(Still(armed: true)).findings(levelSurface: true)
        #expect(armed.map(\.id) == ["armed"])
    }

    @Test func aDisturbedCompassFieldIsNamed() {
        #expect(Self.finding(Self.run(Still(field: 1200)), "field")?.fix == .compass)
    }
}
