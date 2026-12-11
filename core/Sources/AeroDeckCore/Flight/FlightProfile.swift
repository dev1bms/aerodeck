import Foundation

/// Where the aircraft flies: the limits and the link-loss action differ (Belal's brief A4, decision D64).
public enum FlightPlace: String, Codable, CaseIterable, Sendable {
    case indoor, outdoor
}

/// What the flight controller does by itself when the app's commands stop arriving.
public enum LinkLossAction: String, Codable, CaseIterable, Sendable {
    /// LAND: comes down where it is (no GPS needed).
    case land
    /// RTL: climbs to the return height, flies back to the take-off point and lands there (needs a GPS fix and home).
    case returnToLaunch
}

/// The pilot's limits for one place. `maxAltitude` is the hard limit: the controller's altitude fence (FENCE_ALT_MAX)
/// and, a margin lower, the ceiling the app holds in height hold.
public struct FlightProfile: Codable, Equatable, Sendable {
    public var place: FlightPlace
    /// Metres above the take-off point. Indoors 1 to 3 m, outdoors 3 to 120 m (the EU open-category limit).
    public var maxAltitude: Double
    /// Target height of the take-off (j key / Take off button), metres.
    public var takeOffHeight: Double
    /// Indoors always `.land`.
    public var linkLoss: LinkLossAction
    /// Outdoors with RTL: the height RTL climbs to before it flies back, metres; always under `maxAltitude`.
    public var returnHeight: Double

    public init(place: FlightPlace, maxAltitude: Double, takeOffHeight: Double, linkLoss: LinkLossAction, returnHeight: Double) {
        self.place = place
        self.maxAltitude = maxAltitude
        self.takeOffHeight = takeOffHeight
        self.linkLoss = linkLoss
        self.returnHeight = returnHeight
    }

    /// Indoors: the ceiling of the 2026-12-09 hover (1.2 m): height hold stops there, the fence is 0.5 m higher.
    public static let indoor = FlightProfile(place: .indoor, maxAltitude: 1.7, takeOffHeight: 0.6, linkLoss: .land, returnHeight: 0)
    /// Outdoors: low first flights; LAND until the GPS has been seen to work (K22).
    public static let outdoor = FlightProfile(place: .outdoor, maxAltitude: 30, takeOffHeight: 1.5, linkLoss: .land, returnHeight: 15)

    public static func standard(_ place: FlightPlace) -> FlightProfile { place == .indoor ? .indoor : .outdoor }

    /// Indoors the lean is at most this many degrees (S1, D84; outdoors the 6 degrees of fly_keys.py).
    public static let indoorLean = 4.0
    /// Indoors a full lean builds up over this many seconds (outdoors 0.45 s).
    public static let indoorLeanRise = 0.7

    /// Indoors from 1 m: height hold then still stops at 0.5 m, out of the strongest ground effect.
    public var altitudeRange: ClosedRange<Double> { place == .indoor ? 1.0...3.0 : 3.0...120.0 }

    /// How far under `maxAltitude` height hold stops climbing: the controller's FENCE_MARGIN, and the app's own ceiling.
    /// Indoors 0.5 m (the parameter's documented range starts at 1 m, the code accepts any value of 0 or more and
    /// only asks that the fence span be more than twice the margin: AC_Fence.cpp:553-571).
    public var ceilingMargin: Double { place == .indoor ? 0.5 : 2.0 }

    /// The ceiling of height hold in the app.
    public var ceiling: Double { max(0.5, maxAltitude - ceilingMargin) }

    /// The limits applied to what the pilot typed.
    public func clamped() -> FlightProfile {
        var p = self
        p.maxAltitude = min(max(p.maxAltitude, altitudeRange.lowerBound), altitudeRange.upperBound)
        p.takeOffHeight = min(max(0.3, p.takeOffHeight), p.ceiling)
        if p.place == .indoor { p.linkLoss = .land; p.returnHeight = 0 }
        else { p.returnHeight = min(max(3, p.returnHeight), p.maxAltitude - p.ceilingMargin) }
        return p
    }

    /// The options of the flight loop for this place: ceiling and take-off height of height hold.
    public func apply(to settings: FlightSettings) -> FlightSettings {
        var a = settings
        a.ceiling = clamped().ceiling
        a.jumpHeight = clamped().takeOffHeight
        a.ceilingLimit = place == .indoor ? 2.0 : 118.0
        // S1 (D84): indoors, where nothing measures drift, a gentler lean that builds up more slowly: less speed per tap
        // (B32: a full lean gave 5.5 degrees, half of it after 0.4 s, and the aircraft drifted into an object). Outdoors
        // the values of fly_keys.py. The place sets them; the Mac's "Arrow tilt" can still change the lean until the
        // place changes again.
        a.tilt = place == .indoor ? Self.indoorLean : FlightSettings().tilt
        a.leanRise = place == .indoor ? Self.indoorLeanRise : StickShaper.horizontal.riseTime
        return a
    }
}
