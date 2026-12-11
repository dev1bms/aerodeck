import Foundation

/// The two height limits, kept apart (K39, brief docs/BRIEF_AERODECK_REAL_FLIGHT.md item 1). They are different
/// protections and the screens show them as two values:
/// - **App ceiling** (`FlightSettings.ceiling`, from the profile): AeroDeck stops asking to climb when the higher of the
///   height it asked for and the measured height reaches it (D79). It acts first, and only while the app runs.
/// - **Controller fence** (`FENCE_ALT_MAX`, `FENCE_MARGIN` as read from the controller): in height hold the controller
///   limits the climb as the height nears `FENCE_ALT_MAX - FENCE_MARGIN` (AC_Avoid), and lands above `FENCE_ALT_MAX`.
///   It works without the app. With FENCE_ALT_MAX_TP 1 (above home) and no GPS indoors, that height is the RAW
///   barometer (ArduPilot 4.7.3: AC_Fence::get_alt_in_frame_m -> AP_AHRS::get_relative_position_D_home, which falls
///   back to the barometer without an EKF origin), not the EKF estimate height hold flies by. In B32 the raw barometer
///   swung by 1 m at lift-off, and the estimate passed the 1.2 m stop by 0.34 m (D78, R1).
/// Both are limits, not a guarantee.
public struct HeightLimits: Equatable, Sendable {
    /// K43 (D87): does the controller put its own height estimate in VFR_HUD.alt? DEV_OPTIONS value 2
    /// (DevOptionVFR_HUDRelativeAlt, ArduCopter/defines.h). Nil when DEV_OPTIONS was not read.
    public static func controllerSendsEstimate(_ parameters: [String: Float]) -> Bool? {
        parameters["DEV_OPTIONS"].map { Int($0) & 2 != 0 }
    }

    /// Where AeroDeck stops asking to climb, metres above the take-off point.
    public var appCeiling: Double
    /// `FENCE_ALT_MAX - FENCE_MARGIN` as read from the controller; nil when not read, or the altitude fence is off.
    public var controllerStop: Double?
    /// `FENCE_ALT_MAX` as read: above it the controller runs `FENCE_ACTION` (land, indoors). Nil as above.
    public var controllerFence: Double?

    public init(appCeiling: Double, parameters: [String: Float]) {
        self.appCeiling = appCeiling
        let on = parameters["FENCE_ENABLE"].map { $0 >= 1 } ?? false
        let altMax = (parameters["FENCE_TYPE"].map { Int($0) & 1 == 1 } ?? false)
        if on, altMax, let top = parameters["FENCE_ALT_MAX"], let margin = parameters["FENCE_MARGIN"] {
            controllerFence = Double(top)
            controllerStop = Double(top) - Double(margin)
        } else {
            controllerFence = nil
            controllerStop = nil
        }
    }

    /// The app would ask to climb past the point where the controller already limits the climb: harmless (the controller
    /// stops it) but the app's ceiling then means nothing; shown, so the pilot sees which limit acts.
    public var appAboveController: Bool {
        guard let controllerStop else { return false }
        return appCeiling > controllerStop + 0.05
    }

    /// One line for the app ceiling.
    public var appLine: String {
        String(format: "App ceiling %.1f m: AeroDeck stops asking to climb when the height it asked for reaches it (only while the app runs)", appCeiling)
    }

    /// One line for the controller fence, from the values read from the controller.
    public var controllerLine: String {
        guard let controllerStop, let controllerFence else { return "Controller fence: not read from the controller yet, or the altitude fence is off" }
        return String(format: "Controller fence %.1f m: the controller limits the climb from %.1f m and lands above %.1f m, by the raw barometer indoors, even without the app", controllerFence, controllerStop, controllerFence)
    }

    /// Short form for the Fly screen.
    public var short: String {
        guard let controllerFence else { return String(format: "app ceiling %.1f m · controller fence not read", appCeiling) }
        return String(format: "app ceiling %.1f m · controller fence %.1f m", appCeiling, controllerFence)
    }
}
