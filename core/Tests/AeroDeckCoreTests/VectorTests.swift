import Foundation
import Testing
@testable import AeroDeckCore

/// The Swift encoder and decoder against bytes made by `firmware/tools/mav_params.py` and values read by
/// `ground/fly_keys.py` (see `tools/make_vectors.py`).
enum Vectors {
    nonisolated(unsafe) static let document: [String: Any] = {
        let url = Bundle.module.url(forResource: "vectors", withExtension: "json", subdirectory: "Vectors")!
        return try! JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    }()

    static func list(_ key: String) -> [[String: Any]] { document[key] as! [[String: Any]] }
    static func bytes(_ value: Any?) -> [UInt8] { [UInt8](Data(hex: value as! String)!) }
}

func number(_ value: Any?) -> Double { (value as! NSNumber).doubleValue }

@Suite struct ChecksumVectors {
    @Test func x25MatchesPython() {
        let cases = Vectors.list("x25")
        #expect(cases.count == 5)
        for c in cases {
            #expect(X25.checksum(Vectors.bytes(c["data"])) == UInt16(number(c["crc"])))
        }
    }

    @Test func crcExtraTableMatchesPython() {
        // The Python tools' own table, and the numbers derived from the official field lists for the rest.
        let tools = Vectors.document["crc_extra"] as! [String: Any]
        let derived = (Vectors.document["more"] as! [String: Any])["crc_extra"] as! [String: Any]
        for (id, value) in derived where tools[id] != nil { #expect(number(tools[id]) == number(value), "two tables disagree on \(id)") }
        let python = tools.merging(derived) { old, _ in old }
        for (id, extra) in MAVLinkDialect.crcExtra {
            #expect(python["\(id)"] != nil, "message \(id) is not in the Python table")
            #expect(number(python["\(id)"]) == Double(extra), "CRC_EXTRA of message \(id)")
        }
    }
}

@Suite struct EncoderVectors {
    static func message(_ v: [String: Any]) -> OutboundMessage {
        if v["kind"] as! String == "heartbeat" { return .heartbeat }
        let target = v["target"] as! [NSNumber]
        return .setMessageInterval(messageID: UInt32(number(v["message"])), intervalMicroseconds: Int32(number(v["interval_us"])),
                                   targetSystem: target[0].uint8Value, targetComponent: target[1].uint8Value)
    }

    @Test func framesAreByteIdenticalToPython() {
        let cases = Vectors.list("encode")
        #expect(cases.count == 14)
        #expect(cases.filter { $0["source"] as! String == "mav_params.Link.send" }.count == 8)
        for v in cases {
            let wire = OutboundGate.encode(Self.message(v), sequence: UInt8(number(v["seq"])),
                                           systemID: UInt8(number(v["sysid"])), componentID: UInt8(number(v["compid"])))
            #expect(wire == Vectors.bytes(v["frame"]), "\(v["kind"]!) seq \(v["seq"]!) station \(v["sysid"]!)")
        }
    }

    @Test func approvedBytesAreTheReferenceBytesUnderTheAppsOwnStation() throws {
        let own = Vectors.list("encode").filter { number($0["sysid"]) == Double(OutboundGate.stationSystemID) }
        #expect(own.count == 6)
        for v in own {
            let approved = try OutboundGate.approve(Self.message(v), sequence: UInt8(number(v["seq"])))
            #expect([UInt8](approved.data) == Vectors.bytes(v["frame"]))
            #expect(approved.kind == .mavlink)
        }
    }

    @Test func requestedRatesAreTheOnesFlyKeysAsksFor() {
        // (message, interval) pairs written by mav_params.Link.send in the generator = fly_keys.Drone.connect minus RC_CHANNELS.
        let python = Vectors.list("encode").filter { $0["kind"] as! String == "interval" && number($0["sysid"]) == 255 }
            .map { [number($0["message"]), number($0["interval_us"])] }
        let swift = TelemetryRates.shared.filter { $0.messageID != MAVLinkDialect.rcChannels }.map { [Double($0.messageID), Double($0.intervalMicroseconds)] }
        #expect(python == swift)
    }

    @Test func sharedRatesMatchFlyKeysSource() throws {
        // The line in ground/fly_keys.py that asks for the rates, read as text: the app asks for the same pairs,
        // so the two programs never pull the controller's rates in different directions.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()                                     // the repository root
        let source = try String(contentsOf: root.appendingPathComponent("lab/reference-pilot/fly_keys.py"), encoding: .utf8)
        let line = try #require(source.split(separator: "\n").first { $0.contains("for mid, us in ((30, 50000)") })
        let pairs = line.matches(of: /\((\d+), (\d+)\)/).map { [Int($0.1)!, Int($0.2)!] }
        #expect(pairs == TelemetryRates.shared.map { [Int($0.messageID), Int($0.intervalMicroseconds)] })
    }
}

@Suite struct DecoderVectors {
    @Test func everyFrameDecodesToThePythonValues() throws {
        let cases = Vectors.list("decode")
        #expect(cases.count == 33)
        var seen = Set<UInt32>()
        for v in cases {
            let name = v["name"] as! String
            var parser = MAVLinkParser()
            let frames = parser.feed(Vectors.bytes(v["frame"]))
            try #require(frames.count == 1, "\(name): not read as one frame")
            let frame = frames[0]
            #expect(frame.checksumVerified)
            #expect(frame.systemID == 1 && frame.componentID == 1)
            #expect(frame.sequence == UInt8(number(v["seq"])))
            #expect(frame.messageID == UInt32(number(v["msgid"])))
            #expect(frame.payload == Vectors.bytes(v["payload"]))
            let message = try #require(MAVMessage(frame: frame), "\(name): not decoded")
            seen.insert(frame.messageID)

            let layout = v["layout"] as! [String: Any]
            let reference = v["reference"] as! [String: Any]
            let hasReference = reference["error"] == nil
            switch message {
            case .heartbeat(let h):
                #expect(Double(h.customMode) == number(layout["custom_mode"]) && Double(h.type) == number(layout["type"]))
                #expect(Double(h.autopilot) == number(layout["autopilot"]) && Double(h.baseMode) == number(layout["base_mode"]))
                #expect(Double(h.systemStatus) == number(layout["system_status"]) && Double(h.mavlinkVersion) == number(layout["mavlink_version"]))
                #expect(Double(h.customMode) == number(reference["mode"]), "\(name): mode as fly_keys reads it")
                #expect(h.isArmed == (reference["armed"] as! Bool), "\(name): armed as fly_keys reads it")
                #expect((reference["fc"] as! [NSNumber]).map(\.intValue) == [1, 1])
            case .sysStatus(let s):
                #expect(Double(s.sensorsPresent) == number(layout["present"]) && Double(s.sensorsEnabled) == number(layout["enabled"]))
                #expect(Double(s.sensorsHealth) == number(layout["health"]) && Double(s.load) == number(layout["load"]))
                #expect(Double(s.voltageMillivolts) == number(layout["voltage_mv"]) && Double(s.currentCentiamps) == number(layout["current_ca"]))
                #expect(Double(s.batteryRemaining) == number(layout["battery_remaining"]))
                if hasReference {
                    #expect(abs((s.voltage ?? -1) - number(reference["volt"])) < 1e-9, "\(name): volts as fly_keys reads them")
                    #expect(Double(s.sensorsHealth) == number(reference["health"]))
                    #expect(s.preArmChecksPass == (UInt32(number(reference["health"])) & 0x1000_0000 != 0))
                } else {
                    #expect(name.hasPrefix("sys_status_with_extensions"))
                }
            case .attitude(let a):
                #expect(Double(a.timeBootMs) == number(layout["time_boot_ms"]))
                #expect(a.roll == Float(number(layout["roll"])) && a.pitch == Float(number(layout["pitch"])) && a.yaw == Float(number(layout["yaw"])))
                #expect(abs(a.rollDegrees - number(reference["roll_deg"])) < 1e-9, "\(name): roll as fly_keys reads it")
                #expect(abs(a.pitchDegrees - number(reference["pitch_deg"])) < 1e-9, "\(name): pitch as fly_keys reads it")
            case .globalPositionInt(let p):
                #expect(Double(p.timeBootMs) == number(layout["time_boot_ms"]) && Double(p.latitude) == number(layout["lat"]))
                #expect(Double(p.longitude) == number(layout["lon"]) && Double(p.altitudeMillimeters) == number(layout["alt_mm"]))
                #expect(Double(p.relativeAltitudeMillimeters) == number(layout["relative_alt_mm"]))
                #expect(Double(p.vx) == number(layout["vx"]) && Double(p.vy) == number(layout["vy"]) && Double(p.vz) == number(layout["vz"]))
                #expect(Double(p.heading) == number(layout["hdg"]))
                #expect(abs(p.relativeAltitude - number(reference["alt"])) < 1e-9, "\(name): height as fly_keys reads it")
            case .vfrHUD(let h):
                #expect(h.airspeed == Float(number(layout["airspeed"])) && h.groundspeed == Float(number(layout["groundspeed"])))
                #expect(h.altitude == Float(number(layout["alt"])) && h.climb == Float(number(layout["climb"])))
                #expect(Double(h.heading) == number(layout["heading"]) && Double(h.throttle) == number(layout["throttle"]))
                #expect(Double(h.climb) == number(reference["climb"]), "\(name): climb as fly_keys reads it")
                #expect(Double(h.throttle) == number(reference["throttle_out"]))
            case .commandAck(let ack):
                #expect(Double(ack.command) == number(layout["command"]) && Double(ack.result) == number(layout["result"]))
                let acks = reference["acks"] as! [[NSNumber]]
                #expect(acks.count == 1 && acks[0].map(\.intValue) == [Int(ack.command), Int(ack.result)])
            case .vibration(let vib):
                let clipping = (layout["clipping"] as! [NSNumber]).map(\.uint32Value)
                #expect(Double(vib.timeUsec) == number(layout["time_usec"]))
                #expect(vib.x == Float(number(layout["x"])) && vib.y == Float(number(layout["y"])) && vib.z == Float(number(layout["z"])))
                #expect([vib.clipping0, vib.clipping1, vib.clipping2] == clipping)
                #expect(vib.worstAxis == number(reference["vib_max"]), "\(name): worst axis as fly_keys reads it")
                #expect(Double(vib.clippingTotal) == number(reference["clip_sum"]))
            case .statusText(let s):
                #expect(Double(s.severity) == number(layout["severity"]) && s.text == layout["text"] as! String)
                #expect(Double(s.id) == number(layout["id"]) && Double(s.chunkSequence) == number(layout["chunk_seq"]))
                if s.id == 0 {
                    // With an id, fly_keys glues the id bytes to a 50-character text; only plain texts are compared.
                    #expect((reference["texts"] as! [String]) == [s.text], "\(name): text as fly_keys reads it")
                }
            default:
                Issue.record("\(name): decoded as a message this suite does not cover")
            }
        }
        #expect(seen == [0, 1, 30, 33, 74, 77, 241, 253])
    }
}

@Suite struct StreamVectors {
    static func expected(_ v: [String: Any]) -> [MAVLinkFrame] {
        (v["frames"] as! [[String: Any]]).map {
            MAVLinkFrame(sequence: 0, systemID: UInt8(number($0["sysid"])), componentID: UInt8(number($0["compid"])),
                         messageID: UInt32(number($0["msgid"])), payload: Vectors.bytes($0["payload"]))
        }
    }

    static func same(_ a: [MAVLinkFrame], _ b: [MAVLinkFrame]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { $0.messageID == $1.messageID && $0.payload == $1.payload && $0.systemID == $1.systemID }
    }

    @Test(arguments: [1, 2, 3, 7, 64, 4096])
    func noisyStreamGivesTheFramesPythonFinds(chunk: Int) {
        let v = (Vectors.document["streams"] as! [String: Any])["noisy"] as! [String: Any]
        let stream = Vectors.bytes(v["stream"])
        var parser = MAVLinkParser()
        var frames: [MAVLinkFrame] = []
        for start in stride(from: 0, to: stream.count, by: chunk) {
            frames += parser.feed(stream[start..<min(start + chunk, stream.count)])
        }
        let expected = Self.expected(v)
        // RC_CHANNELS (65) is in the app's table since the wider instrument set: every frame is verified.
        #expect(Self.same(frames, expected) && frames.allSatisfy(\.checksumVerified))
        let rc = frames.first { $0.messageID == 65 }.flatMap { MAVMessage(frame: $0) }
        if case .rcChannels(let channels)? = rc { #expect(channels.channels.prefix(18).allSatisfy { $0 == 1500 }) } else { Issue.record("RC_CHANNELS not decoded") }
        #expect(parser.counters.checksumFailures == Int(number(v["checksum_failures"])))
        #expect(parser.counters.verifiedFrames == 6 && parser.counters.unverifiedFrames == 0)
    }

    @Test(arguments: [1, 5, 4096])
    func loneStartBytesDoNotHideFrames(chunk: Int) {
        let v = (Vectors.document["streams"] as! [String: Any])["stray_start_bytes"] as! [String: Any]
        let stream = Vectors.bytes(v["stream"])
        var parser = MAVLinkParser()
        var frames: [MAVLinkFrame] = []
        for start in stride(from: 0, to: stream.count, by: chunk) {
            frames += parser.feed(stream[start..<min(start + chunk, stream.count)])
        }
        #expect(Self.same(frames, Self.expected(v)))
    }

    @Test func signedFramesAndUnknownFlagsAreHandled() {
        let heartbeat = MAVLinkEncoder.encode(messageID: 0, payload: [0, 0, 0, 0, 2, 3, 81, 3, 3], sequence: 1, systemID: 1, componentID: 1)!
        // Signed: flag bit 0 and 13 bytes after the checksum; the checksum covers the flag.
        var signed = heartbeat
        signed[2] = 1
        let crc = X25.checksum(signed[1..<19] + [50])
        signed[19] = UInt8(crc & 0xFF); signed[20] = UInt8(crc >> 8)
        signed += [UInt8](repeating: 0xAB, count: 13)
        var unknownFlag = heartbeat
        unknownFlag[2] = 2
        var parser = MAVLinkParser()
        let frames = parser.feed(signed + unknownFlag + heartbeat)
        #expect(frames.count == 2 && frames.allSatisfy { $0.messageID == 0 && $0.checksumVerified })
    }

    @Test func trimmedAndFullPayloadsDecodeAlike() {
        let payload: [UInt8] = [0x10, 0x27, 0, 0] + [UInt8](repeating: 0, count: 24)
        let full = MAVLinkEncoder.encode(messageID: 30, payload: payload, sequence: 0, systemID: 1, componentID: 1)!
        let trimmed = MAVLinkEncoder.encode(messageID: 30, payload: payload, sequence: 0, systemID: 1, componentID: 1, trimTrailingZeros: true)!
        #expect(full.count == 40 && trimmed.count == 14)
        var parser = MAVLinkParser()
        let frames = parser.feed(full + trimmed)
        #expect(frames.count == 2)
        #expect(MAVMessage(frame: frames[0]) == MAVMessage(frame: frames[1]))
        #expect(MAVMessage(frame: frames[0]) == .attitude(Attitude(timeBootMs: 10000, roll: 0, pitch: 0, yaw: 0)))
    }
}


/// The wider instrument set and the app's questions, against frames built from the official field lists by
/// tools/make_vectors.py ("more").
@Suite struct MoreVectors {
    nonisolated(unsafe) static let more = Vectors.document["more"] as! [String: Any]
    static func list(_ key: String) -> [[String: Any]] { more[key] as! [[String: Any]] }

    static func ints(_ value: Any?) -> [Int] { (value as! [NSNumber]).map(\.intValue) }

    @Test func everyInstrumentFrameDecodes() throws {
        let cases = Self.list("decode")
        #expect(cases.count == 23)
        var seen = Set<UInt32>()
        for v in cases {
            let name = v["name"] as! String
            let f = v["fields"] as! [String: Any]
            var parser = MAVLinkParser()
            let frames = parser.feed(Vectors.bytes(v["frame"]))
            try #require(frames.count == 1 && frames[0].checksumVerified, "\(name): not one verified frame")
            let message = try #require(MAVMessage(frame: frames[0]), "\(name): not decoded")
            seen.insert(frames[0].messageID)
            func n(_ key: String) -> Double { number(f[key]) }
            switch message {
            case .systemTime(let m):
                #expect(Double(m.unixUsec) == n("time_unix_usec") && Double(m.bootMs) == n("time_boot_ms"), "\(name)")
            case .paramValue(let m):
                #expect(m.name == f["param_id"] as! String && Double(m.value) == Double(Float(n("param_value"))), "\(name)")
                #expect(Double(m.type) == n("param_type") && Double(m.count) == n("param_count") && Double(m.index) == n("param_index"), "\(name)")
            case .gpsRaw(let m):
                #expect(Double(m.timeUsec) == n("time_usec") && Double(m.fixType) == n("fix_type") && Double(m.latitude) == n("lat"), "\(name)")
                #expect(Double(m.longitude) == n("lon") && Double(m.altitudeMillimeters) == n("alt") && Double(m.eph) == n("eph"), "\(name)")
                #expect(Double(m.epv) == n("epv") && Double(m.velocity) == n("vel") && Double(m.courseOverGround) == n("cog"), "\(name)")
                #expect(Double(m.satellites) == n("satellites_visible"), "\(name)")
            case .rawIMU(let m):
                #expect(Double(m.timeUsec) == n("time_usec"))
                #expect(m.acceleration.map(Double.init) == [n("xacc"), n("yacc"), n("zacc")])
                #expect(m.rotation.map(Double.init) == [n("xgyro"), n("ygyro"), n("zgyro")])
                #expect(m.magneticField.map(Double.init) == [n("xmag"), n("ymag"), n("zmag")])
            case .scaledPressure(let m):
                #expect(Double(m.timeBootMs) == n("time_boot_ms") && Double(m.absolute) == n("press_abs") && Double(m.temperature) == n("temperature"))
            case .servoOutputRaw(let m):
                #expect(Double(m.timeUsec) == n("time_usec") && Double(m.port) == n("port"))
                #expect(m.outputs.prefix(8).map(Double.init) == (1...8).map { f["servo\($0)_raw"].map(number) ?? 0 })
            case .rcChannels(let m):
                #expect(Double(m.timeBootMs) == n("time_boot_ms") && Double(m.count) == n("chancount") && Double(m.rssi) == n("rssi"))
                #expect(m.channels.prefix(18).map(Double.init) == (1...18).map { f["chan\($0)_raw"].map(number) ?? 0 })
            case .radioStatus(let m):
                #expect(Double(m.rssi) == n("rssi") && Double(m.remoteRSSI) == n("remrssi") && Double(m.txBuffer) == n("txbuf"))
                #expect(Double(m.noise) == n("noise") && Double(m.remoteNoise) == n("remnoise") && Double(m.rxErrors) == n("rxerrors") && Double(m.fixed) == n("fixed"))
            case .logEntry(let m):
                #expect(Double(m.id) == n("id") && Double(m.count) == n("num_logs") && Double(m.lastID) == n("last_log_num"), "\(name)")
                #expect(Double(m.timeUTC) == n("time_utc") && Double(m.size) == n("size"), "\(name)")
            case .logData(let m):
                let count = Int(n("count"))
                #expect(Double(m.id) == n("id") && Double(m.offset) == n("ofs") && m.bytes.count == count, "\(name)")
                #expect(m.bytes.map(Int.init) == Array(Self.ints(f["data"]).prefix(count)), "\(name)")
            case .powerStatus(let m):
                #expect(Double(m.vccMillivolts) == n("Vcc") && Double(m.servoMillivolts) == n("Vservo") && Double(m.flags) == n("flags"))
            case .batteryStatus(let m):
                #expect(Double(m.id) == n("id") && Double(m.consumedMilliampHours) == n("current_consumed") && Double(m.energyConsumed) == n("energy_consumed"))
                #expect(Double(m.temperature) == n("temperature") && m.cellMillivolts.map(Int.init) == Self.ints(f["voltages"]))
                #expect(Double(m.currentCentiamps) == n("current_battery") && Double(m.remainingPercent) == n("battery_remaining"))
            case .autopilotVersion(let m):
                #expect(Double(m.capabilities) == n("capabilities") && Double(m.flightVersion) == n("flight_sw_version"))
                #expect(Double(m.boardVersion) == n("board_version") && Double(m.vendorID) == n("vendor_id") && Double(m.productID) == n("product_id"))
                #expect(m.flightCustomVersion.map(Int.init) == Self.ints(f["flight_custom_version"]) && m.osCustomVersion.map(Int.init) == Self.ints(f["os_custom_version"]))
                #expect(m.uid == UInt64(truncating: f["uid"] as! NSNumber))
                #expect(m.versionText == "4.7.3" && m.gitHash == "d9c5097c" && m.releaseType == "stable")
            case .memInfo(let m):
                #expect(Double(m.freeBytes) == (f["freemem32"].map(number) ?? n("freemem")), "\(name)")
            case .hwStatus(let m):
                #expect(Double(m.vccMillivolts) == n("Vcc") && Double(m.i2cErrors) == n("I2Cerr"))
            case .ekfStatus(let m):
                #expect(Double(m.flags) == n("flags") && Double(m.velocityVariance) == n("velocity_variance"))
                #expect(Double(m.horizontalPositionVariance) == n("pos_horiz_variance") && Double(m.verticalPositionVariance) == n("pos_vert_variance"))
                #expect(Double(m.compassVariance) == n("compass_variance") && Double(m.terrainVariance) == n("terrain_alt_variance"))
            case .escTelemetry(let m):
                #expect(m.temperature.map(Int.init) == Self.ints(f["temperature"]) && m.centivolts.map(Int.init) == Self.ints(f["voltage"]))
                #expect(m.centiamps.map(Int.init) == Self.ints(f["current"]) && m.totalMilliampHours.map(Int.init) == Self.ints(f["totalcurrent"]))
                #expect(m.rpm.map(Int.init) == Self.ints(f["rpm"]) && m.count.map(Int.init) == Self.ints(f["count"]))
            case .mcuStatus(let m):
                #expect(Double(m.temperature) == n("MCU_temperature") && Double(m.millivolts) == n("MCU_voltage"))
                #expect(Double(m.minMillivolts) == n("MCU_voltage_min") && Double(m.maxMillivolts) == n("MCU_voltage_max"))
            default:
                Issue.record("\(name): decoded as \(message)")
            }
        }
        #expect(seen == [2, 22, 24, 27, 29, 36, 65, 109, 118, 120, 125, 147, 148, 152, 165, 193, 11030, 11039])
    }

    @Test func theQuestionsAreFramedLikeTheReference() throws {
        for v in Self.list("encode") {
            let name = v["name"] as! String
            let f = v["fields"] as! [String: Any]
            let message: OutboundMessage
            switch name {
            case "request_version": message = .requestMessage(messageID: 148, targetSystem: 1, targetComponent: 1)
            case "parameter_read", "parameter_read_16_chars": message = .paramRequestRead(name: f["param_id"] as! String, targetSystem: 1, targetComponent: 1)
            case "parameter_list": message = .paramRequestList(targetSystem: 1, targetComponent: 1)
            case "log_list": message = .logRequestList(targetSystem: 1, targetComponent: 1)
            case "log_data_request": message = .logRequestData(id: 7, offset: 5760, count: 5760, targetSystem: 1, targetComponent: 1)
            case "log_end": message = .logRequestEnd(targetSystem: 1, targetComponent: 1)
            default: Issue.record("unknown vector \(name)"); continue
            }
            let approved = try OutboundGate.approve(message, sequence: 11)
            #expect([UInt8](approved.data) == Vectors.bytes(v["frame"]), "\(name)")
        }
        #expect(Self.list("encode").count == 7)
    }
}
