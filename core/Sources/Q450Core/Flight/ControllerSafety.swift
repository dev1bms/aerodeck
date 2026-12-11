import Foundation

/// The controller's own protections for a profile (decision D65): what it does when the app's commands stop, and the
/// altitude fence. They live in the flight controller, so they work when the app has stopped or the link is gone.
///
/// Read in the ArduCopter 4.7.3 source (~/ardupilot at tag Copter-4.7.3; details in docs/APP_PLAN.md section 9):
/// - Link loss: with no receiver, the radio failsafe fires about 1 s after the last RC override while armed
///   (RC_FS_TIMEOUT; radio.cpp:109-132) and does what FS_THR_ENABLE says: 1 = RTL, 3 = LAND. RTL without home or
///   position turns into LAND (events.cpp:389-399). The ground-station failsafe follows after FS_GCS_TIMEOUT (5 s):
///   FS_GCS_ENABLE 1 = RTL, 5 = LAND; with FS_OPTIONS bit 4 (default) it does nothing in Stabilize / AltHold.
/// - Altitude: FENCE_TYPE 1 (maximum altitude only) arms without GPS (AC_Fence.cpp:508-517). In AltHold the
///   controller stops the climb at FENCE_ALT_MAX - FENCE_MARGIN (AC_Avoid.cpp:434-451, AVOID_ENABLE bit 0); above
///   FENCE_ALT_MAX it switches to RTL or LAND (fence.cpp:72-80). Stabilize has no such stop: only the mode change
///   after the breach, with the aircraft's momentum and the barometer's error indoors. So the fence is a real
///   ceiling in height hold and only a backup in Stabilize. RTL's return height is capped at
///   FENCE_ALT_MAX - FENCE_MARGIN (mode_rtl.cpp:560-576).
public struct ControllerSafety: Equatable, Sendable {
    public struct Setting: Equatable, Sendable, Identifiable {
        public var name: String
        public var wanted: Double
        /// Allowed difference when comparing with what the controller holds (float parameters).
        public var tolerance: Double
        /// What the value means, for the screen.
        public var meaning: String
        public var id: String { name }

        public init(_ name: String, _ wanted: Double, tolerance: Double = 0.001, _ meaning: String) {
            self.name = name
            self.wanted = wanted
            self.tolerance = tolerance
            self.meaning = meaning
        }

        public func matches(_ value: Double?) -> Bool {
            guard let value else { return false }
            return abs(value - wanted) <= tolerance
        }
    }

    public var settings: [Setting]

    /// The only parameters the app may ever write (the outbound gate refuses every other name).
    public static let writable: Set<String> = ["FS_GCS_ENABLE", "FS_THR_ENABLE", "FENCE_ENABLE", "FENCE_TYPE", "FENCE_ALT_MAX",
                                               "FENCE_MARGIN", "FENCE_ACTION", "FENCE_AUTOENABLE", "RTL_ALT_M"]

    public init(for profile: FlightProfile) {
        let p = profile.clamped()
        let rtl = p.place == .outdoor && p.linkLoss == .returnToLaunch
        var list: [Setting] = [
            Setting("FS_GCS_ENABLE", rtl ? 1 : 5, rtl ? "link lost: return to launch (LAND without a position)" : "link lost: land where it is"),
            Setting("FS_THR_ENABLE", rtl ? 1 : 3, rtl ? "commands stop: return to launch (LAND without a position)" : "commands stop: land where it is"),
            Setting("FENCE_ENABLE", 1, "altitude fence on"),
            Setting("FENCE_TYPE", 1, "fence = maximum altitude only (no GPS needed)"),
            Setting("FENCE_AUTOENABLE", 0, "fence always on (auto-enable would need a GPS position to arm)"),
            Setting("FENCE_ALT_MAX", p.maxAltitude, tolerance: 0.05, String(format: "fence at %.1f m above the take-off point", p.maxAltitude)),
            Setting("FENCE_MARGIN", p.ceilingMargin, tolerance: 0.05,
                    String(format: "the controller limits the climb from %.1f m (fence minus %.1f m)", p.ceiling, p.ceilingMargin)),
            Setting("FENCE_ACTION", rtl ? 1 : 2, rtl ? "fence crossed: return to launch or land" : "fence crossed: land"),
        ]
        if rtl {
            list.append(Setting("RTL_ALT_M", p.returnHeight, tolerance: 0.05, String(format: "return height %.0f m (under the fence)", p.returnHeight)))
        }
        settings = list
    }

    /// The settings whose value on the controller differs (or is not known yet).
    public func differences(_ parameters: [String: Float]) -> [Setting] {
        settings.filter { !$0.matches(parameters[$0.name].map(Double.init)) }
    }

    /// True when every parameter of the list has been read from the controller.
    public func allRead(_ parameters: [String: Float]) -> Bool {
        settings.allSatisfy { parameters[$0.name] != nil }
    }
}
