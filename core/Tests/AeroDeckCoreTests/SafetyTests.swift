import Foundation
import Testing
@testable import AeroDeckCore

// Stage A4.1: flight profiles, the controller's safety settings, the third gate permission and the pre-flight checklist.

@Suite struct FlightProfiles {
    @Test func indoorsTheLinkLossActionIsAlwaysLand() {
        var p = FlightProfile.indoor
        p.linkLoss = .returnToLaunch
        p.returnHeight = 10
        let c = p.clamped()
        #expect(c.linkLoss == .land && c.returnHeight == 0)
    }

    @Test func theMaximumAltitudeStaysInsideThePlacesRange() {
        var p = FlightProfile.indoor
        p.maxAltitude = 10
        #expect(p.clamped().maxAltitude == 3)
        p.maxAltitude = 0.2
        #expect(p.clamped().maxAltitude == 1)
        var o = FlightProfile.outdoor
        o.maxAltitude = 1
        #expect(o.clamped().maxAltitude == 3)
        o.maxAltitude = 500
        #expect(o.clamped().maxAltitude == 120)
    }

    @Test func heightHoldStopsAMarginUnderTheMaximum() {
        #expect(abs(FlightProfile.indoor.ceiling - 1.2) < 1e-9)
        #expect(FlightProfile.outdoor.ceiling == 28)
        var p = FlightProfile.indoor
        p.maxAltitude = 1
        #expect(p.clamped().ceiling == 0.5)
    }

    @Test func takeOffAndReturnHeightsStayUnderTheCeiling() {
        var p = FlightProfile.indoor
        p.takeOffHeight = 2.5
        #expect(abs(p.clamped().takeOffHeight - 1.2) < 1e-9)
        var o = FlightProfile.outdoor
        o.maxAltitude = 10
        o.linkLoss = .returnToLaunch
        o.returnHeight = 15
        #expect(o.clamped().returnHeight == 8)
        o.returnHeight = 1
        #expect(o.clamped().returnHeight == 3)
    }

    @Test func theProfileSetsTheFlightLoopsCeiling() {
        let indoor = FlightProfile.indoor.apply(to: FlightSettings()).clamped()
        #expect(abs(indoor.ceiling - 1.2) < 1e-9 && indoor.jumpHeight == 0.6 && indoor.ceilingLimit == 2)
        let outdoor = FlightProfile.outdoor.apply(to: FlightSettings()).clamped()
        #expect(outdoor.ceiling == 28 && outdoor.jumpHeight == 1.5 && outdoor.ceilingLimit == 118)
        // Without a profile the limit of fly_keys.py stands.
        var plain = FlightSettings()
        plain.ceiling = 5
        #expect(plain.clamped().ceiling == 2)
    }

    @Test func thePlaceSetsTheLean() {
        // S1 (D84): indoors 4 degrees reached over 0.7 s; outdoors and without a profile the 6 degrees of fly_keys.py, 0.45 s.
        let indoor = FlightProfile.indoor.apply(to: .forScreen()).clamped()
        #expect(indoor.tilt == 4 && indoor.leanRise == 0.7)
        let back = FlightProfile.outdoor.apply(to: indoor).clamped()
        #expect(back.tilt == 6 && back.leanRise == 0.45)
        #expect(FlightSettings().tilt == 6 && FlightSettings().leanRise == 0.45)
        var odd = FlightSettings(); odd.leanRise = 9
        #expect(odd.clamped().leanRise == 1.5)
    }

    @Test func aProfileSurvivesStorage() throws {
        var o = FlightProfile.outdoor
        o.linkLoss = .returnToLaunch
        let back = try JSONDecoder().decode(FlightProfile.self, from: JSONEncoder().encode(o))
        #expect(back == o)
    }
}

@Suite struct ControllerSafetySettings {
    static func values(_ s: ControllerSafety) -> [String: Double] {
        Dictionary(uniqueKeysWithValues: s.settings.map { ($0.name, $0.wanted) })
    }

    @Test func indoorsEveryWayOutEndsInLand() {
        let v = Self.values(ControllerSafety(for: .indoor))
        #expect(v["FS_THR_ENABLE"] == 3 && v["FS_GCS_ENABLE"] == 5 && v["FENCE_ACTION"] == 2)
        #expect(v["FENCE_ENABLE"] == 1 && v["FENCE_TYPE"] == 1 && v["FENCE_AUTOENABLE"] == 0)
        #expect(v["FENCE_ALT_MAX"] == 1.7 && v["FENCE_MARGIN"] == 0.5)
        #expect(v["RTL_ALT_M"] == nil)
    }

    @Test func outdoorsRTLOnlyWhenChosen() {
        let land = Self.values(ControllerSafety(for: .outdoor))
        #expect(land["FS_THR_ENABLE"] == 3 && land["FS_GCS_ENABLE"] == 5 && land["FENCE_ACTION"] == 2 && land["RTL_ALT_M"] == nil)
        var p = FlightProfile.outdoor
        p.linkLoss = .returnToLaunch
        let rtl = Self.values(ControllerSafety(for: p))
        #expect(rtl["FS_THR_ENABLE"] == 1 && rtl["FS_GCS_ENABLE"] == 1 && rtl["FENCE_ACTION"] == 1)
        #expect(rtl["RTL_ALT_M"] == 15 && rtl["FENCE_ALT_MAX"] == 30 && rtl["FENCE_MARGIN"] == 2)
    }

    @Test func onlyTheNineNamesCanBeWritten() {
        #expect(ControllerSafety.writable.count == 9)
        for profile in [FlightProfile.indoor, .outdoor, { var p = FlightProfile.outdoor; p.linkLoss = .returnToLaunch; return p }()] {
            for s in ControllerSafety(for: profile).settings { #expect(ControllerSafety.writable.contains(s.name)) }
        }
        #expect(!ControllerSafety.writable.contains("ARMING_CHECK") && !ControllerSafety.writable.contains("ARMING_SKIPCHK"))
    }

    @Test func todaysAircraftIsNotSetForIndoors() {
        // The real controller on 2026-12-10 (APP_PLAN 9.1): radio failsafe RTL, no fence.
        let today: [String: Float] = ["FS_THR_ENABLE": 1, "FS_GCS_ENABLE": 5, "FENCE_ENABLE": 0, "FENCE_TYPE": 7, "FENCE_AUTOENABLE": 0,
                                      "FENCE_ALT_MAX": 100, "FENCE_MARGIN": 2, "FENCE_ACTION": 1, "RTL_ALT_M": 15]
        let safety = ControllerSafety(for: .indoor)
        #expect(safety.allRead(today))
        #expect(Set(safety.differences(today).map(\.name)) == ["FS_THR_ENABLE", "FENCE_ENABLE", "FENCE_TYPE", "FENCE_ALT_MAX", "FENCE_MARGIN", "FENCE_ACTION"])
    }

    @Test func valuesReadBackAsFloatsMatch() {
        let safety = ControllerSafety(for: .indoor)
        var read: [String: Float] = [:]
        for s in safety.settings { read[s.name] = Float(s.wanted) }
        #expect(safety.differences(read).isEmpty)
        read["FENCE_ALT_MAX"] = 1.8
        #expect(safety.differences(read).map(\.name) == ["FENCE_ALT_MAX"])
        read["FENCE_MARGIN"] = nil
        #expect(!safety.allRead(read))
    }
}

@Suite struct SafetyGate {
    static let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    static func write(_ name: String, _ value: Double, permit: SafetyWritePermit, disarmed: Bool = true, at: Date = t0) throws(OutboundRejection) -> ApprovedBytes {
        try OutboundGate.approve(safety: name, value: value, targetSystem: 1, targetComponent: 1, sequence: 7, permit: permit,
                                 controllerDisarmed: disarmed, at: at)
    }

    @Test func aConfirmedValueBecomesOneParamSetFromTheGroundStation() throws {
        let permit = SafetyWritePermit()
        permit.open(["FENCE_ALT_MAX": 1.7], at: Self.t0)
        let approved = try Self.write("FENCE_ALT_MAX", 1.7, permit: permit)
        #expect(approved.kind == .safety)
        let b = [UInt8](approved.data)
        #expect(b[7] == 23 && b[5] == OutboundGate.stationSystemID && b[6] == OutboundGate.stationComponentID)
        let (name, value) = try OutboundGate.classify(safetyFrame: approved.data)
        #expect(name == "FENCE_ALT_MAX" && abs(value - 1.7) < 1e-6)
        // The parser of the app reads it back as the same message the controller receives.
        var parser = MAVLinkParser()
        let frames = parser.feed(approved.data)
        #expect(frames.count == 1 && frames.first?.messageID == MAVLinkDialect.paramSet)
    }

    @Test func aNameOutsideTheListIsRefusedEvenWithAPermit() {
        let permit = SafetyWritePermit()
        permit.open(["ARMING_CHECK": 0, "FENCE_ENABLE": 1], at: Self.t0)
        #expect(throws: OutboundRejection.safetyWriteNotPermitted) { try Self.write("ARMING_CHECK", 0, permit: permit) }
        #expect((try? Self.write("FENCE_ENABLE", 1, permit: permit)) != nil)
    }

    @Test func nothingIsWrittenWithoutTheConfirmationOfThatValue() {
        let permit = SafetyWritePermit()
        #expect(throws: OutboundRejection.safetyWriteNotPermitted) { try Self.write("FENCE_ENABLE", 1, permit: permit) }
        permit.open(["FENCE_ALT_MAX": 1.7], at: Self.t0)
        #expect(throws: OutboundRejection.safetyWriteNotPermitted) { try Self.write("FENCE_ALT_MAX", 3, permit: permit) }
        #expect(throws: OutboundRejection.safetyWriteNotPermitted) { try Self.write("FENCE_ALT_MAX", .nan, permit: permit) }
        permit.close()
        #expect(throws: OutboundRejection.safetyWriteNotPermitted) { try Self.write("FENCE_ALT_MAX", 1.7, permit: permit) }
    }

    @Test func nothingIsWrittenWhileTheAircraftMayBeArmed() {
        let permit = SafetyWritePermit()
        permit.open(["FS_THR_ENABLE": 3], at: Self.t0)
        #expect(throws: OutboundRejection.safetyWriteNotPermitted) { try Self.write("FS_THR_ENABLE", 3, permit: permit, disarmed: false) }
    }

    @Test func theConfirmationLastsOneMinute() {
        let permit = SafetyWritePermit()
        permit.open(["FS_THR_ENABLE": 3], at: Self.t0)
        #expect((try? Self.write("FS_THR_ENABLE", 3, permit: permit, at: Self.t0.addingTimeInterval(59))) != nil)
        #expect(throws: OutboundRejection.safetyWriteNotPermitted) {
            try Self.write("FS_THR_ENABLE", 3, permit: permit, at: Self.t0.addingTimeInterval(61))
        }
    }

    @Test func theOtherTwoPathsStillRefuseAParamSet() throws {
        let permit = SafetyWritePermit()
        permit.open(["FENCE_ENABLE": 1], at: Self.t0)
        let approved = try Self.write("FENCE_ENABLE", 1, permit: permit)
        #expect(throws: OutboundRejection.messageNotAllowed(23)) { try OutboundGate.inspect(mavlinkFrame: approved.data) }
        #expect(throws: OutboundRejection.self) { try OutboundGate.classify(flightFrame: approved.data) }
    }

    @Test func theAuditCountsWritesAndCatchesForgedOnes() throws {
        let permit = SafetyWritePermit()
        permit.open(["FENCE_ALT_MAX": 1.7, "FS_THR_ENABLE": 3], at: Self.t0)
        var stream = try Self.write("FENCE_ALT_MAX", 1.7, permit: permit).data
        stream.append(try Self.write("FS_THR_ENABLE", 3, permit: permit).data)
        var audit = OutboundGate.Audit()
        OutboundGate.audit(safetyStream: stream, into: &audit)
        #expect(audit.isClean && !audit.isReadOnly)
        #expect(audit.safetyWrites == ["FENCE_ALT_MAX=1.7", "FS_THR_ENABLE=3"])
        #expect(audit.summary.contains("SAFETY SETTINGS WRITTEN: FENCE_ALT_MAX=1.7, FS_THR_ENABLE=3"))

        // A PARAM_SET of another name, made outside the gate, is a violation in a recording.
        let name = Array("ARMING_CHECK".utf8) + [UInt8](repeating: 0, count: 4)
        let payload = withUnsafeBytes(of: Float(0).bitPattern.littleEndian, Array.init) + [1, 1] + name + [9]
        let forged = MAVLinkEncoder.encode(messageID: 23, payload: payload, sequence: 0, systemID: 254, componentID: 190)!
        var bad = OutboundGate.Audit()
        OutboundGate.audit(safetyStream: Data(forged), into: &bad)
        #expect(!bad.isClean && bad.safetyWrites.isEmpty)
    }

    @Test func theLogFileKeepsSafetyWritesApart() throws {
        let permit = SafetyWritePermit()
        permit.open(["FENCE_ENABLE": 1], at: Self.t0)
        let approved = try Self.write("FENCE_ENABLE", 1, permit: permit)
        let log = OutboundLog(directory: nil)
        log.record(approved, destination: "127.0.0.1:14550", at: Self.t0)
        let audit = OutboundLog.audit(log.entries)
        #expect(audit.isClean && audit.safetyWrites == ["FENCE_ENABLE=1"] && audit.flight.total == 0)
    }
}

@Suite struct PreflightChecklist {
    static let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    static func frame(_ id: UInt32) -> MAVLinkFrame { MAVLinkFrame(sequence: 0, systemID: 1, componentID: 1, messageID: id, payload: []) }

    static let vitalBits: UInt32 = 0x01 | 0x02 | 0x04 | 0x08 | 0x20_0000 | 0x8000 | 0x1000_0000

    struct Bench {
        var telemetry = TelemetryState()
        var link = LinkStats()
        var settings = FlightSettings()
        var profile = FlightProfile.indoor
        var others: [String]? = []
        var touch = false

        init(mode: FlightSettings.Mode = .heightHold, profile: FlightProfile = .indoor, armed: Bool = false,
             health: UInt32 = PreflightChecklist.vitalBits, volts: UInt16 = 12_400, ekfFlags: UInt16 = 0x0001 | 0x0020 | 0x0010,
             parameters: [String: Float]? = nil) {
            let now = PreflightChecklist.now
            self.profile = profile
            settings = profile.apply(to: FlightSettings.forScreen())
            settings.mode = mode
            telemetry.apply(.heartbeat(Heartbeat(customMode: 0, type: 2, autopilot: 3, baseMode: armed ? 0xD1 : 0x51, systemStatus: 3, mavlinkVersion: 3)),
                            from: PreflightChecklist.frame(0), at: now.addingTimeInterval(-0.4))
            telemetry.apply(.sysStatus(SysStatus(sensorsPresent: PreflightChecklist.vitalBits, sensorsEnabled: PreflightChecklist.vitalBits, sensorsHealth: health,
                                                 load: 100, voltageMillivolts: volts, currentCentiamps: 50, batteryRemaining: -1)),
                            from: PreflightChecklist.frame(1), at: now)
            telemetry.apply(.ekfStatus(EKFStatus(flags: ekfFlags, velocityVariance: 0.1, horizontalPositionVariance: 0.1, verticalPositionVariance: 0.1,
                                                 compassVariance: 0.1, terrainVariance: 0)), from: PreflightChecklist.frame(193), at: now)
            var values: [String: Float] = [:]
            for s in ControllerSafety(for: profile).settings { values[s.name] = Float(s.wanted) }
            for (name, value) in parameters ?? values {
                telemetry.apply(.paramValue(ParamValue(name: name, value: value, type: 9, count: 900, index: 0)), from: PreflightChecklist.frame(22), at: now)
            }
            // Ten seconds of telemetry at 10 Hz without a gap, heartbeat every second.
            for i in 0..<100 {
                let t = now.addingTimeInterval(-10 + Double(i) * 0.1)
                link.noteBytes(40, at: t)
                link.noteFrame(MAVLinkFrame(sequence: UInt8(i), systemID: 1, componentID: 1, messageID: 30, payload: []), at: t)
                if i % 10 == 6 { link.noteHeartbeat(at: t) }
            }
        }

        var input: Preflight.Input {
            Preflight.Input(now: PreflightChecklist.now, telemetry: telemetry, link: link, settings: settings, profile: profile,
                            othersOnBridge: others, touchScreen: touch)
        }
        var items: [Preflight.Item] { Preflight.evaluate(input) }
        func item(_ id: String) -> Preflight.Item? { items.first { $0.id == id } }
        var critical: [String] { items.filter { $0.level == .critical }.map(\.id) }
    }

    @Test func aHealthyAircraftSetForIndoorsHasNoCriticalItem() {
        let bench = Bench()
        #expect(bench.critical.isEmpty, "\(bench.items.filter { $0.level == .critical })")
        #expect(bench.item("failsafe.link")?.level == .ok && bench.item("altitude.fence")?.level == .ok)
        #expect(bench.item("altitude.indoor")?.level == .warning)
        #expect(bench.item("position.indoor")?.level == .ok)
        let manual = Preflight.manualChecks(.indoor, dry: false)
        let verdict = Preflight.verdict(items: bench.items, manual: manual, ticked: Set(manual.map(\.id)), declarationAccepted: true)
        #expect(verdict.mayTakeControls && verdict.blocking.isEmpty)
    }

    @Test func theDeclarationAndTheManualChecksAreNeeded() {
        let bench = Bench()
        let manual = Preflight.manualChecks(.indoor, dry: false)
        let all = Set(manual.map(\.id))
        let noDeclaration = Preflight.verdict(items: bench.items, manual: manual, ticked: all, declarationAccepted: false)
        #expect(!noDeclaration.mayTakeControls && noDeclaration.blocking == ["the pilot declaration is not accepted"])
        let oneMissing = Preflight.verdict(items: bench.items, manual: manual, ticked: all.subtracting(["props"]), declarationAccepted: true)
        #expect(!oneMissing.mayTakeControls && oneMissing.blocking == ["1 manual check not ticked"])
    }

    @Test func acceptingNeverOverridesACriticalItem() {
        let bench = Bench(armed: true)
        let manual = Preflight.manualChecks(.indoor, dry: false)
        let verdict = Preflight.verdict(items: bench.items, manual: manual, ticked: Set(manual.map(\.id)), declarationAccepted: true)
        #expect(!verdict.mayTakeControls)
        #expect(verdict.blocking.contains { $0.hasPrefix("Motors disarmed") })
    }

    @Test func theControllerMustBeHeardDisarmedAndReady() {
        var silent = Bench()
        silent.telemetry = TelemetryState()
        silent.link = LinkStats()
        #expect(silent.critical.contains("link.heartbeat") && silent.critical.contains("fc.type") && silent.critical.contains("fc.prearm"))
        #expect(silent.critical.contains("battery.volts") && silent.critical.contains("sensors.health") && silent.critical.contains("failsafe.read"))
        #expect(Bench(armed: true).critical == ["fc.disarmed"])
        let preArmFails = Bench(health: Self.vitalBits & ~0x1000_0000)
        #expect(preArmFails.critical == ["fc.prearm"])
    }

    /// A heartbeat received a moment after the checklist's `now` showed "last heartbeat -0.1 s ago" (seen on the Mac app).
    @Test func aHeartbeatAgeIsNeverNegative() {
        var b = Bench()
        b.link.noteHeartbeat(at: Self.now.addingTimeInterval(0.08))
        let item = b.item("link.heartbeat")
        #expect(item?.level == .ok)
        #expect(item?.detail == "last heartbeat 0.0 s ago")
    }

    /// The real aircraft (no receiver) and SITL both say "PreArm: RC not found" until the first stick command: that one
    /// reason alone does not block taking the controls; with any other reason in the same report, the item stays critical.
    @Test func rcNotFoundAloneIsAWarning() {
        func bench(_ lines: [(String, Double)]) -> Bench {
            var b = Bench(health: Self.vitalBits & ~0x1000_0000)
            for (i, (text, ago)) in lines.enumerated() {
                b.telemetry.apply(.statusText(StatusText(severity: 2, text: text, id: UInt16(i), chunkSequence: 0)), from: Self.frame(253),
                                  at: Self.now.addingTimeInterval(-ago))
            }
            return b
        }
        let rcOnly = bench([("PreArm: RC not found", 3)])
        #expect(rcOnly.critical.isEmpty && rcOnly.item("fc.prearm")?.level == .warning)
        #expect(bench([("PreArm: RC not found", 3), ("PreArm: Gyros inconsistent", 3.2)]).critical == ["fc.prearm"])
        #expect(bench([("PreArm: Battery 1 below minimum arming voltage", 3)]).critical == ["fc.prearm"])
        // An older report does not count: only the lines sent together with the newest one.
        let older = bench([("PreArm: Compass not calibrated", 40), ("PreArm: RC not found", 3)])
        #expect(older.critical.isEmpty)
        #expect(bench([]).critical == ["fc.prearm"])
        // Left by an earlier program that held the controls (SITL, after the app was closed while it flew).
        let leftOver = bench([("PreArm: GCS failsafe on", 3), ("PreArm: Radio failsafe on", 3.1)])
        #expect(leftOver.critical.isEmpty && leftOver.item("fc.prearm")?.detail.contains("GCS failsafe on") == true)
        #expect(bench([("PreArm: Radio failsafe on", 3), ("PreArm: Throttle below failsafe", 3)]).critical == ["fc.prearm"])
    }

    @Test func aVitalSensorIsCriticalTheCompassAWarning() {
        #expect(Bench(health: Self.vitalBits & ~0x01).item("sensors.health")?.level == .critical)
        let compass = Bench(health: Self.vitalBits & ~0x04).item("sensors.health")
        #expect(compass?.level == .warning && compass?.detail.contains("Compass") == true)
    }

    @Test func aBadHeightEstimateBlocksHeightHoldOnly() {
        #expect(Bench(mode: .heightHold, ekfFlags: 0x0001).item("sensors.ekf")?.level == .critical)
        #expect(Bench(mode: .stabilize, ekfFlags: 0x0001).item("sensors.ekf")?.level == .warning)
    }

    @Test func theBatteryFloorIsTheArmingVoltage() {
        #expect(Bench(volts: 11_400).item("battery.volts")?.level == .critical)
        #expect(Bench(volts: 11_800).item("battery.volts")?.level == .warning)
        #expect(Bench(mode: .dryRun, volts: 11_000).item("battery.volts")?.level == .warning)
        #expect(Bench(volts: 12_500).item("battery.volts")?.level == .ok)
    }

    @Test func todaysControllerSettingsBlockARealFlightIndoors() {
        let today: [String: Float] = ["FS_THR_ENABLE": 1, "FS_GCS_ENABLE": 5, "FENCE_ENABLE": 0, "FENCE_TYPE": 7, "FENCE_AUTOENABLE": 0,
                                      "FENCE_ALT_MAX": 100, "FENCE_MARGIN": 2, "FENCE_ACTION": 1, "RTL_ALT_M": 15]
        let bench = Bench(parameters: today)
        #expect(bench.critical == ["failsafe.link", "altitude.fence"])
        #expect(bench.item("failsafe.link")?.detail.contains("FS_THR_ENABLE should be 3") == true)
        #expect(bench.item("altitude.fence")?.detail.contains("FENCE_ALT_MAX should be 1.7") == true)
        // Without propellers the same settings are a warning: the dry run is how they are tested.
        let dry = Bench(mode: .dryRun, parameters: today)
        #expect(dry.critical.isEmpty && dry.item("failsafe.link")?.level == .warning)
        // Not read yet.
        #expect(Bench(parameters: [:]).critical == ["failsafe.read"])
    }

    @Test func stabilizeIsNotOfferedOnTheTouchScreen() {
        var mac = Bench(mode: .stabilize)
        #expect(mac.item("mode.choice")?.level == .warning)
        mac.touch = true
        #expect(mac.critical == ["mode.choice"])
    }

    @Test func rtlOutdoorsNeedsAGoodFix() {
        var p = FlightProfile.outdoor
        p.linkLoss = .returnToLaunch
        var bench = Bench(profile: p)
        #expect(bench.critical == ["position.rtl"])
        bench.telemetry.apply(.gpsRaw(GPSRaw(timeUsec: 0, fixType: 3, latitude: 0, longitude: 0, altitudeMillimeters: 0, eph: 90, epv: 120,
                                             velocity: 0, courseOverGround: 0, satellites: 11)), from: Self.frame(24), at: Self.now)
        #expect(bench.critical.isEmpty && bench.item("position.rtl")?.level == .ok)
        bench.telemetry.apply(.gpsRaw(GPSRaw(timeUsec: 0, fixType: 3, latitude: 0, longitude: 0, altitudeMillimeters: 0, eph: 250, epv: 300,
                                             velocity: 0, courseOverGround: 0, satellites: 6)), from: Self.frame(24), at: Self.now)
        #expect(bench.critical == ["position.rtl"])
        // LAND outdoors does not need the GPS.
        #expect(Bench(profile: .outdoor).item("position.outdoor")?.level == .ok)
    }

    @Test func aPoorLinkIsCritical() {
        var bench = Bench()
        for i in 0..<20 {   // every second frame missing for the last two seconds
            let t = Self.now.addingTimeInterval(-2 + Double(i) * 0.1)
            bench.link.noteFrame(MAVLinkFrame(sequence: UInt8(100 + i * 2), systemID: 1, componentID: 1, messageID: 30, payload: []), at: t)
        }
        #expect(bench.item("link.loss")?.level == .critical)
        var quiet = Bench()
        quiet.link.noteBytes(40, at: Self.now.addingTimeInterval(1.5))
        let late = Preflight.evaluate(Preflight.Input(now: Self.now.addingTimeInterval(1.5), telemetry: quiet.telemetry, link: quiet.link,
                                                      settings: quiet.settings, profile: quiet.profile, othersOnBridge: []))
        #expect(late.first { $0.id == "link.silence" }?.level == .critical)
    }

    @Test func otherProgramsOnTheBridgeAreAWarning() {
        var bench = Bench()
        #expect(bench.item("bridge.others")?.level == .ok)
        bench.others = ["192.168.2.3:50123"]
        #expect(bench.item("bridge.others")?.level == .warning)
        bench.others = nil
        #expect(bench.item("bridge.others") == nil)
    }

    @Test func theManualChecksFitThePlaceAndTheDryRun() {
        let dryIndoor = Preflight.manualChecks(.indoor, dry: true)
        #expect(dryIndoor.first?.id == "props.off" && dryIndoor.contains { $0.text.contains("3 m") })
        let outdoor = Preflight.manualChecks(.outdoor, dry: false)
        #expect(outdoor.first?.id == "props" && outdoor.contains { $0.text.contains("10 m") })
        #expect(Preflight.declaration.contains("full responsibility") && Preflight.declaration.contains("does not override"))
    }
}
