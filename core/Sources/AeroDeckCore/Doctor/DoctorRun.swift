import Foundation

/// One Doctor run through the app's own read-only session: find the aircraft, listen until the readings the report
/// needs are in (or the time is up), optionally hold a 20 s rest check, read the bridge's settings page, then stop and
/// audit everything that was sent. Used by `aerodeck doctor` and by the tests against the fake aircraft.
@MainActor
public enum DoctorRun {
    public struct Options: Sendable {
        public var profile: FlightProfile = .indoor
        /// The run ends after this many seconds even if a reading is still missing (the report says what is missing).
        public var timeout: TimeInterval = 60
        /// Seconds of listening after the controller is heard, so the 10 s link windows are full.
        public var settle: TimeInterval = 12
        /// After `settle`, how long to wait more for a reading that is still missing (a parameter the firmware lacks).
        public var grace: TimeInterval = 10
        /// Hold the 20 s rest check (the aircraft disarmed and still).
        public var rest = false
        /// The pilot checked the floor under the aircraft with a spirit level (the rest check judges the level only then).
        public var levelSurface = false
        /// Read every parameter, not only the ones the app needs (slower; the report counts them).
        public var allParameters = false
        /// What is checked, in words, without an address.
        public var target = "aircraft"

        public init() {}
    }

    public static func run(_ session: AircraftSession, options: Options, progress: @escaping (String) -> Void = { _ in }) async -> Doctor.Report {
        let started = Date()
        let deadline = started.addingTimeInterval(options.timeout)
        var onlineSince: Date?
        var heard = false
        var bridgeSettings: BridgeLinkSettings?
        var askedSettings = false, askedAll = false
        var route: String?, bridgeVersion: String?
        session.start()

        while Date() < deadline {
            try? await Task.sleep(for: .milliseconds(200))
            let now = Date()
            guard session.isOnline, let found = session.aircraft else { continue }
            if onlineSince == nil {
                onlineSince = now
                route = found.route.rawValue
                bridgeVersion = (found.identity.version.map { "\($0) " } ?? "") + "(build \(found.identity.buildVersion))"
                progress("found the bridge (\(found.route.rawValue)); listening")
            }
            let t = session.telemetry
            if t.heartbeat != nil { heard = true }
            if !askedSettings {
                askedSettings = true
                if case .success(let read) = await BridgeClient.readLinkSettings(host: found.address, port: session.config.httpPort, log: session.log) {
                    bridgeSettings = read
                }
            }
            if options.allParameters, !askedAll, session.rateRequests == .confirmed {
                askedAll = true
                session.readAllParameters()
                progress("reading every parameter")
            }
            let listened = now.timeIntervalSince(onlineSince ?? now)
            guard listened >= options.settle, session.rateRequests == .confirmed else { continue }
            let parameters = options.allParameters
                ? session.parameterRead == .done
                : AircraftSession.neededParameters.allSatisfy { t.parameters[$0] != nil }
            let complete = parameters && t.version != nil && t.sensors != nil && t.logCount != nil && session.bridgeStats != nil
            if complete || listened >= options.settle + options.grace { break }
        }

        var rest: [RestCheck.Finding]?
        if options.rest, heard, session.isOnline {
            progress("rest check: keep the aircraft disarmed and still for \(Int(RestCheck.duration)) s")
            var check = RestCheck()
            let end = Date().addingTimeInterval(RestCheck.duration + 5)
            while Date() < end {
                let now = Date()
                check.add(session.telemetry, at: now)
                if check.isComplete(at: now) { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            rest = check.findings(levelSurface: options.levelSurface)
        }

        let now = Date()
        let telemetry = session.telemetry, link = session.link, stats = session.bridgeStats?.value
        let transport = session.transportInUse?.rawValue
        let others = stats.map { s in
            s.udpClientAddresses.filter { $0 != session.ownBridgeEntry }.map { _ in "UDP client" }
                + (s.tcpClients > 0 ? ["\(s.tcpClients) TCP"] : [])
        }
        let confirmed = session.rateRequests == .confirmed
        session.stop()
        // The session takes its address off the bridge's UDP list after it stops (a detached task): wait for that, at
        // most 4 s, so the bridge does not keep sending to a closed port and the clear is in the audit. It is skipped
        // when another program is on the list (BridgeClient.forgetUDPClient).
        if OutboundLog.audit(session.log.entries).udpRegistrations > 0 {
            let end = Date().addingTimeInterval(4)
            var clearedAt: Date?
            while Date() < end {
                try? await Task.sleep(for: .milliseconds(100))
                if clearedAt == nil, OutboundLog.audit(session.log.entries).udpClears > 0 { clearedAt = Date() }
                if let clearedAt, Date().timeIntervalSince(clearedAt) > 1.5 { break }
            }
        }
        let audit = OutboundLog.audit(session.log.entries)

        let input = Doctor.Input(now: now, telemetry: telemetry, link: link, profile: options.profile, heard: heard, ratesConfirmed: confirmed,
                                 othersOnBridge: others, bridgeSettings: bridgeSettings, rest: rest)
        let target = route.map { "\(options.target), found by \($0)" } ?? options.target
        return Doctor.Report(generated: now, target: target, profile: options.profile.place.rawValue, seconds: now.timeIntervalSince(started),
                             facts: Doctor.facts(input, transport: transport, route: route, bridgeVersion: bridgeVersion, bridgeStats: stats),
                             items: Doctor.evaluate(input), sent: audit.summary, sentReadOnly: audit.isReadOnly)
    }
}
