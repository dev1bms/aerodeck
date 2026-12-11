import Foundation

/// The options of `ground/fly_keys.py` (its argparse list), with the same names, defaults and limits.
public struct FlightSettings: Sendable, Equatable {
    /// `--dry`: NO PROPELLERS, throttle limited to 15 %.
    public var dry = false
    /// `--max`: throttle limit in percent (never above 75).
    public var maxThrottle = 60.0
    /// `--min-volt`: arming is refused under this voltage (10.8 V in a dry run).
    public var minVolt = 11.5
    /// `--tilt`: tilt of the arrow keys in degrees (1 to 12).
    public var tilt = 6.0
    /// `--tap`: seconds of tilt for one tap of an arrow key (0.15 to 0.6).
    public var tap = 0.3
    /// `--max-tilt`: the motors are cut over this tilt.
    public var maxTilt = 35.0
    /// `--yaw-rate`: turn rate of the z / x keys in degrees per second (5 to 90).
    public var yawRate = 30.0
    /// `--max-time`: lands by itself after this many seconds armed (0 = off).
    public var maxTime = 60.0
    /// `--hold`: height hold in the controller's ALT_HOLD mode, with a ceiling.
    public var hold = false
    /// `--ceil`: ceiling in metres (0.5 to 2).
    public var ceiling = 1.2
    /// Highest ceiling allowed: 2 m as in fly_keys.py; outdoors the profile raises it (decision D64).
    public var ceilingLimit = 2.0
    /// `--jump-height`: target height of the j key in metres.
    public var jumpHeight = 0.6
    /// `--climb`: fastest climb asked for, m/s (0.1 to 0.6).
    public var climb = 0.4
    /// `--touch-vib`: vibration level taken as touchdown while landing.
    public var touchVib = 20.0
    /// `--lift-max`: motor command in percent at which a take-off that has not lifted is cut.
    public var liftMax = 50.0
    /// `--gain`: climb rate asked per metre of height error (0.3 to 2).
    public var gain = 0.7
    /// `--jump`: throttle the j key ramps to, in percent (never above `maxThrottle`).
    public var jump = 50.0
    /// `--trim-roll`, `--trim-pitch`: constant lean in degrees (-3 to 3).
    public var trimRoll = 0.0
    public var trimPitch = 0.0
    /// `--payload`: payload test, no automatic stop on motor power (decision B18). Only with `hold`.
    public var payload = false

    // Direct control (decision B29 / D75): with `hold`, the sticks and keys ask for a climb rate, a lean and a turn
    // rate; a released stick is the stick middle and ALT_HOLD holds height, level and heading. The ground-side height
    // loop of fly_keys.py (`gain`, `w`/`s` = +-0.1 m) is not used. Off by default so a bare `FlightSettings()` stays
    // fly_keys.py (the replay tests); every screen turns it on (`forScreen()`).
    public var direct = false
    /// K43 (D87): the controller sends its own height estimate in VFR_HUD.alt (DEV_OPTIONS value 2, read from the
    /// controller before the controls are taken). Direct control then shows and logs it next to the barometer.
    public var heightEstimate = false
    /// Fastest descent asked for in direct control, m/s (0.1 to 0.4). The climb limit is `climb`.
    public var descent = 0.3
    /// Climb rate of the take-off segment, m/s (0.15 to 0.4).
    public var takeoffClimb = 0.3
    /// The take-off segment hands over to the hold this much below the take-off height (the climb carries on that
    /// far; SITL 2026-12-10: about 0.2 m at the take-off burst).
    public var takeoffLead = 0.2
    /// Seconds from the stick middle to a full lean in direct control (0.2 to 1.5); `StickShaper.horizontal` by default.
    /// The indoor profile makes it slower (S1, D84).
    public var leanRise = StickShaper.horizontal.riseTime

    public init() {}

    /// The limits `fly_keys.main()` puts on its options, in the same order.
    public func clamped() -> FlightSettings {
        var a = self
        a.maxThrottle = min(a.maxThrottle, 75.0)
        a.tilt = max(1.0, min(a.tilt, 12.0))
        a.tap = max(0.15, min(0.6, a.tap))
        a.yawRate = max(5.0, min(90.0, a.yawRate))
        a.ceilingLimit = max(2.0, min(118.0, a.ceilingLimit))
        a.ceiling = max(0.5, min(a.ceilingLimit, a.ceiling))
        a.climb = max(0.1, min(0.6, a.climb))
        a.gain = max(0.3, min(2.0, a.gain))
        a.trimRoll = max(-3.0, min(3.0, a.trimRoll))
        a.trimPitch = max(-3.0, min(3.0, a.trimPitch))
        a.descent = max(0.1, min(0.4, a.descent))
        a.takeoffClimb = max(0.15, min(0.4, a.takeoffClimb))
        a.takeoffLead = max(0.0, min(0.4, a.takeoffLead))
        a.leanRise = max(0.2, min(1.5, a.leanRise))
        return a
    }

    /// Why `fly()` would not start with these options (its two `sys.exit` lines), or nil.
    public var refusal: String? {
        if payload && !hold { return "--payload goes with --hold (in Stabilize nothing stops on motor power: the throttle limit is --max)" }
        if hold && dry { return "--hold cannot be used with --dry: without propellers the controller would run the motors up" }
        return nil
    }

    // MARK: The three ways to start on the Fly screen (decision D61, after the crash of D60)

    /// `--dry` and `--hold` exclude each other, so the screen offers one choice of three instead of two switches.
    public enum Mode: String, Sendable, CaseIterable {
        case dryRun, heightHold, stabilize

        /// What a screen offers (B29, study stage 3): no Stabilize. The core keeps it for the SITL test and the
        /// fly_keys.py replay only.
        public static let screenModes: [Mode] = [.dryRun, .heightHold]
    }

    public var mode: Mode {
        get { dry ? .dryRun : hold ? .heightHold : .stabilize }
        set {
            dry = newValue == .dryRun
            hold = newValue == .heightHold
            if !hold { payload = false }
        }
    }

    /// Throttle at which the Q450-P1 hovers without a load: 26-28 % measured on 2026-12-09 and 2026-12-10.
    public static let measuredHover = 27.0
    /// The j key of Stabilize on the screen: just above the hover throttle. The 50 % of `fly_keys.py --jump` is
    /// nearly twice the hover throttle and took the aircraft into the ceiling on 2026-12-10.
    public static let screenJump = 30.0

    /// What the Fly screen starts with at every launch: a dry run, and a gentle j for Stabilize.
    public static func forScreen() -> FlightSettings {
        var a = FlightSettings()
        a.mode = .dryRun
        a.jump = screenJump
        a.direct = true
        return a
    }

    /// True when the j key of Stabilize would climb fast: more than 8 points above the hover throttle.
    public var jumpClimbsFast: Bool { mode == .stabilize && min(jump, throttleLimit) > Self.measuredHover + 8 }

    /// `max_thr` of `fly()`.
    public var throttleLimit: Double { dry ? 15.0 : maxThrottle }
    /// `min_volt` of `fly()`.
    public var armingVoltage: Double { dry ? 10.8 : minVolt }
}

/// The key tables of `ground/fly_keys.py`: Latin and Arabic layout, same physical key.
public enum FlightKeys {
    public static let arm = "aAش"
    public static let up = "wWص"
    public static let down = "sSس"
    public static let land = "lLم"
    public static let quit = "qQض"
    public static let jump = "jJت"
    public static let yawLeft = "zZ\u{0626}"
    public static let yawRight = "xX\u{0621}"
    public static let help = "hH?\u{0627}"
    /// The b key; on the Arabic layout it types lam + alef (handled where keys are read).
    public static let stop = "bB\u{FEFB}"
    static let lam: Unicode.Scalar = "\u{0644}"
    static let alef: Unicode.Scalar = "\u{0627}"

    /// What a terminal sends for the four arrow keys: the loop reads arrows in this form, as `fly_keys.py` does.
    public static let arrowUp = "\u{1B}[A"
    public static let arrowDown = "\u{1B}[B"
    public static let arrowRight = "\u{1B}[C"
    public static let arrowLeft = "\u{1B}[D"

    static func has(_ table: String, _ key: Unicode.Scalar) -> Bool { table.unicodeScalars.contains(key) }

    /// The key list for a run: keys, English, Arabic, with the numbers of this run (`key_lines` of fly_keys).
    public static func rows(_ a: FlightSettings) -> [(key: String, english: String, arabic: String)] {
        let maxThr = a.throttleLimit, tmax = a.hold ? a.ceiling : 0.0
        var rows: [(String, String, String)] = [("a", "arm (motors turn slowly)", "تشغيل المحركات")]
        if a.hold && a.direct {
            let jh = min(tmax, a.jumpHeight)
            rows += [("j", "take off to about \(fmt("%.1f", jh)) m", "إقلاع إلى نحو \(fmt("%.1f", jh)) م"),
                     ("w / s", "hold to climb / descend (\(fmt("%.1f", a.climb)) / \(fmt("%.1f", a.descent)) m/s); release = hold height",
                      "اضغط باستمرار للصعود / النزول؛ اترك = تثبيت الارتفاع")]
        } else if a.hold {
            let jh = min(tmax, a.jumpHeight)
            rows += [("j", "take off to \(fmt("%.1f", jh)) m", "إقلاع إلى \(fmt("%.1f", jh)) م"),
                     ("w / s", "up / down 0.1 m (max \(fmt("%.1f", tmax)) m)", "أعلى / أسفل 10 سم، الحد \(fmt("%.1f", tmax)) م")]
        } else {
            let jt = min(maxThr, a.jump)
            rows += [("j", "jump: throttle to \(fmt("%.0f", jt)) %", "قفزة: الدفع إلى \(fmt("%.0f", jt)) بالمئة"),
                     ("w / s", "throttle +1 % / -2 % (max \(fmt("%.0f", maxThr)) %)", "زيادة / تقليل الدفع")]
        }
        rows += [a.hold && a.direct ? ("arrows", "hold to move (up to \(fmt("%.0f", a.tilt)) deg); release = level", "اضغط باستمرار للحركة؛ اترك = توازن")
                                    : ("arrows", "forward / back / left / right", "أمام / خلف / يسار / يمين"),
                 ("z / x", "turn left / right", "دوران يسار / يمين"),
                 ("l", "land", "هبوط"),
                 ("b", "STOP NOW: motors off, it DROPS", "إيقاف فوري: الطائرة تسقط"),
                 ("q", "quit (only when disarmed)", "خروج والمحركات مطفأة"),
                 ("h", "show this list again", "إظهار القائمة")]
        return rows.map { (key: $0.0, english: $0.1, arabic: $0.2) }
    }

    /// The same list as text lines, as `fly_keys.py` prints it.
    public static func lines(_ a: FlightSettings) -> [String] {
        var lines = ["---- KEYS " + String(repeating: "-", count: 34) + " Ctrl-C also stops the motors"]
        lines += rows(a).map { "  " + $0.key.padding(toLength: max(7, $0.key.count), withPad: " ", startingAt: 0) + " "
            + $0.english.padding(toLength: max(36, $0.english.count), withPad: " ", startingAt: 0) + "  " + $0.arabic }
        if a.payload { lines[0] = "---- KEYS ---- PAYLOAD TEST: power stops OFF, only l / b / Ctrl-C stop it" }
        return lines
    }
}

/// `printf`-style formatting with the C locale: the same digits Python's `%` operator writes.
func fmt(_ format: String, _ arguments: CVarArg...) -> String {
    String(format: format, locale: Locale(identifier: "en_US_POSIX"), arguments: arguments)
}
