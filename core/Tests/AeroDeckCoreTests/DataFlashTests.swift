import Foundation
import Testing
@testable import AeroDeckCore

/// AeroDeck Analytics (phase E2): the Swift DataFlash reader against `analytics/df_read.py` on the synthetic log made by
/// `lab/recordings/make_dataflash_vector.py`, and the analysis against the values that log was built with.
@Suite struct DataFlashReading {
    static func file(_ name: String, _ ext: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Vectors/dataflash"))
        return try Data(contentsOf: url)
    }

    static let log: DataFlashLog = { DataFlashLog(data: try! file("synthetic", "bin")) }()
    nonisolated(unsafe) static let expected: [String: Any] = { try! JSONSerialization.jsonObject(with: try! file("synthetic.expected", "json")) as! [String: Any] }()
    static let report = DataFlashAnalysis.analyze(log, file: "synthetic.bin")

    @Test func readsWhatDfReadReads() {
        let log = Self.log
        #expect(DataFlashLog.looksLikeDataFlash(try! Self.file("synthetic", "bin")))
        #expect(log.bytes == Self.expected["bytes"] as? Int)
        #expect(log.resyncs == Self.expected["resyncs"] as? Int)
        let counts = Self.expected["counts"] as! [String: Int]
        #expect(Dictionary(uniqueKeysWithValues: log.tables.map { ($0.key, $0.value.rows.count) }) == counts)
    }

    @Test func everyFieldTypeDecodesAsDfReadDoes() throws {
        let tst = Self.expected["tst"] as! [String: Any]
        let columns = tst["columns"] as! [String], row = tst["row"] as! [Any]
        let table = try #require(Self.log.tables["TST"])
        #expect(table.columns == columns)
        let mine = try #require(table.rows.first)
        #expect(mine.count == row.count)
        for (k, (value, reference)) in zip(mine, row).enumerated() {
            switch value {
            case .number(let v):
                let r = try #require((reference as? NSNumber)?.doubleValue, "column \(columns[k])")
                #expect(v == r, "column \(columns[k]): \(v) vs \(r)")
            case .text(let s):
                #expect(s == reference as? String, "column \(columns[k])")
            case .array(let a):
                #expect(a == (reference as? [NSNumber])?.map(\.doubleValue), "column \(columns[k])")
            }
        }
    }

    @Test func halfFloatsByHand() {
        #expect(DataFlashLog.half(0x3E00) == 1.5 && DataFlashLog.half(0xB400) == -0.25 && DataFlashLog.half(0x0001) == pow(2, -24))
        #expect(DataFlashLog.half(0x7C00) == .infinity && DataFlashLog.half(0x7E00).isNaN)
    }

    @Test func aFileThatIsNotDataFlashIsNotTakenForOne() {
        #expect(!DataFlashLog.looksLikeDataFlash(Data("t,armed,mode\n".utf8)) && !DataFlashLog.looksLikeDataFlash(Data("{}".utf8)))
        let empty = DataFlashLog(data: Data([0xA3, 0x95]))
        #expect(empty.tables.isEmpty)
    }

    @Test func theArmedStretchModesAndEvents() throws {
        let r = Self.report
        #expect(r.vehicle == "ArduCopter V4.7.3 (d9c5097c)" && r.frame == "QUAD/X")
        let span = try #require(r.spans.first)
        #expect(r.spans.count == 1 && abs(span.start - 10) < 1e-6 && abs(span.end - 40) < 1e-6 && span.disarm == "landed")
        #expect(span.modes.isEmpty, "the modes were chosen before arming")
        #expect(r.events.map(\.text).contains("ERR THRUST_LOSS_CHECK code 1") && r.events.map(\.text).contains("ERR THRUST_LOSS_CHECK code 0 (resolved)"))
        #expect(r.events.map(\.text).contains("EV NOT_LANDED") && r.events.map(\.text).contains("MODE ALT_HOLD (GCS command)"))
        #expect(abs((span.batteryStart ?? 0) - 12.4) < 1e-4 && (span.batteryMin ?? 0) > 11.59 && (span.batteryMin ?? 0) < 11.61)
        #expect(span.vibrationMax?[2] == 35 && span.clipping == 3)
        #expect(r.gps == "best status 1 (3 = 3D fix), at most 0 satellites")
    }

    @Test func motorsAreTurnedIntoMotorOrderByTheLogsOwnServoFunctions() throws {
        let r = Self.report
        #expect(r.motorOfOutput == [3, 2, 4, 1])
        #expect(abs((r.outputLimit ?? 0) - 1950) < 0.01, "MOT_SPIN_MAX is a float32 in the log: 0.95 reads 0.9499999881")
        let span = try #require(r.spans.first)
        let steady = try #require(span.steady)
        #expect(steady.motors == [1549, 1570, 1498, 1496])
        #expect(abs(steady.seconds - 24.0) < 0.05)
        // Mean output above the minimum: (1549 + 1570 + 1498 + 1496) / 4 - 1000 = 528.25 µs.
        #expect(abs((steady.ccwMinusCw ?? 0) - 62.5) < 1e-9 && abs((steady.ccwMinusCwPercent ?? 0) - 62.5 / 528.25 * 100) < 1e-9)
        #expect(abs((steady.rightLeft ?? 0) + 11.5) < 1e-9 && abs((steady.frontBack ?? 0) + 9.5) < 1e-9)
        // Only M2 reached the limit, for 1.0 s (ten 0.1 s samples).
        let atLimit = try #require(span.secondsAtLimit)
        #expect(abs(atLimit[1] - 1.0) < 1e-6 && atLimit[0] == 0 && atLimit[2] == 0 && atLimit[3] == 0)
        #expect(span.motorMax?[1] == 1950)
    }

    @Test func theCompassFieldAgainstThrottle() throws {
        let c = try #require(Self.report.spans.first?.compass)
        // Built as X -550, Y +860, Z -1030 mGauss per unit ThO, stored as whole mGauss.
        #expect(abs(c.slope[0] + 550) < 3 && abs(c.slope[1] - 860) < 3 && abs(c.slope[2] + 1030) < 3)
        #expect(c.r[0] < -0.999 && c.r[1] > 0.999 && c.r[2] < -0.999)
        #expect(abs(c.atHoverThrottle - 0.3 * (550.0 * 550 + 860 * 860 + 1030 * 1030).squareRoot()) < 2)
    }

    @Test func reportsLeaveOutDeviceIdsAndPositions() throws {
        let r = Self.report
        let encoder = JSONEncoder()
        let everything = r.text + r.markdown + String(decoding: try encoder.encode(r), as: UTF8.self)
        #expect(!everything.contains("0123ABCD") && !everything.contains("89ABCDEF"))
        #expect(everything.contains("MatekF405-TE <id> <id> <id>"))
        #expect(!everything.contains("Lat") && !everything.contains("Lng"))
        #expect(DataFlashAnalysis.redact("bridge 02:00:00:45:00:01 at 192.0.2.10, git d9c5097c") == "bridge <hardware address> at <address>, git d9c5097c")
    }

    @Test func withoutServoFunctionsOutputsStayOutputs() {
        var data = try! Self.file("synthetic", "bin")
        // Rename SERVO1_FUNCTION in the PARM records so the map is incomplete (same length, so the log stays valid).
        let from = Data("SERVO1_FUNCTION".utf8), to = Data("SERVOX_FUNCTION".utf8)
        while let range = data.range(of: from) { data.replaceSubrange(range, with: to) }
        let r = DataFlashAnalysis.analyze(DataFlashLog(data: data), file: "x.bin")
        #expect(r.motorOfOutput == nil && r.notes.contains { $0.hasPrefix("SERVO1-4_FUNCTION") })
        #expect(r.spans.first?.steady?.ccwMinusCw == nil)
        #expect(r.text.contains("out1"))
    }
}
