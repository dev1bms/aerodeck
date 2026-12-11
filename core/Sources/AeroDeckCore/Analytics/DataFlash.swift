import Foundation

/// An ArduPilot DataFlash (`.bin`) log, read with no third-party library (AeroDeck Analytics, phase E2 of docs/ROADMAP.md). A port of
/// `analytics/df_read.py`: the message formats come from the log's own FMT records; field types follow
/// AP_Logger/LogStructure.h of ArduCopter 4.7.3; c/C/e/E are scaled by 1/100 and L (latitude/longitude) by 1e-7, as the
/// ArduPilot tools do. Text fields end at their first NUL. A record that does not fit is skipped and the reader looks for
/// the next 0xA3 0x95 header (counted as a resync). Core's tests check it against `df_read.py` on a generated log.
public struct DataFlashLog: Sendable {
    public enum Value: Sendable, Equatable {
        case number(Double)
        case text(String)
        /// An int16[32] field (`a`).
        case array([Double])

        public var number: Double? { if case .number(let v) = self { v } else { nil } }
        public var text: String? { if case .text(let v) = self { v } else { nil } }
    }

    public struct Table: Sendable {
        public var columns: [String]
        public var rows: [[Value]]

        public func index(_ column: String) -> Int? { columns.firstIndex(of: column) }
    }

    struct Format {
        var type: UInt8
        var length: Int
        var name: String
        var format: [UInt8]
        var columns: [String]
    }

    /// Size in bytes of each field type.
    static let sizes: [UInt8: Int] = [
        UInt8(ascii: "a"): 64, UInt8(ascii: "b"): 1, UInt8(ascii: "B"): 1, UInt8(ascii: "h"): 2, UInt8(ascii: "H"): 2,
        UInt8(ascii: "i"): 4, UInt8(ascii: "I"): 4, UInt8(ascii: "f"): 4, UInt8(ascii: "d"): 8, UInt8(ascii: "n"): 4,
        UInt8(ascii: "N"): 16, UInt8(ascii: "Z"): 64, UInt8(ascii: "c"): 2, UInt8(ascii: "C"): 2, UInt8(ascii: "e"): 4,
        UInt8(ascii: "E"): 4, UInt8(ascii: "L"): 4, UInt8(ascii: "M"): 1, UInt8(ascii: "q"): 8, UInt8(ascii: "Q"): 8,
        UInt8(ascii: "g"): 2,
    ]

    public private(set) var bytes = 0
    public private(set) var resyncs = 0
    public private(set) var tables: [String: Table] = [:]

    /// The first bytes of every DataFlash log: a FMT record (header 0xA3 0x95, type 128).
    public static func looksLikeDataFlash(_ data: Data) -> Bool { data.count >= 3 && data.prefix(3).elementsEqual([0xA3, 0x95, 0x80]) }

    /// Reads the log. `only`: keep the rows of these message names (FMT is always read to decode the rest).
    public init(data: Data, only: Set<String>? = nil) {
        let b = [UInt8](data)
        bytes = b.count
        var formats: [UInt8: Format] = [128: Format(type: 128, length: 89, name: "FMT", format: Array("BBnNZ".utf8),
                                                   columns: ["Type", "Length", "Name", "Format", "Columns"])]
        var i = 0
        let n = b.count
        while i + 3 <= n {
            guard b[i] == 0xA3, b[i + 1] == 0x95 else {
                resyncs += 1
                guard let next = Self.findHeader(b, from: i + 1) else { break }
                i = next
                continue
            }
            guard let f = formats[b[i + 2]], i + f.length <= n, let row = Self.decode(b, at: i + 3, f) else {
                i += 1
                resyncs += 1
                continue
            }
            if f.type == 128, case .number(let t)? = row.first, case .number(let length)? = row.dropFirst().first,
               case .text(let name)? = row.dropFirst(2).first, case .text(let format)? = row.dropFirst(3).first,
               case .text(let columns)? = row.dropFirst(4).first,
               format.utf8.allSatisfy({ Self.sizes[$0] != nil }) {
                formats[UInt8(t)] = Format(type: UInt8(t), length: Int(length), name: name, format: Array(format.utf8),
                                           columns: columns.split(separator: ",", omittingEmptySubsequences: false).map(String.init))
            }
            if only == nil || only!.contains(f.name) {
                tables[f.name, default: Table(columns: f.columns, rows: [])].rows.append(row)
            }
            i += f.length
        }
    }

    static func findHeader(_ b: [UInt8], from start: Int) -> Int? {
        var j = start
        while j + 1 < b.count {
            if b[j] == 0xA3 && b[j + 1] == 0x95 { return j }
            j += 1
        }
        return nil
    }

    static func decode(_ b: [UInt8], at start: Int, _ f: Format) -> [Value]? {
        var p = start
        var out: [Value] = []
        out.reserveCapacity(f.format.count)
        func u(_ size: Int) -> UInt64 {
            var v: UInt64 = 0
            for k in 0..<size { v |= UInt64(b[p + k]) << (8 * UInt64(k)) }
            return v
        }
        for c in f.format {
            guard let size = sizes[c], p + size <= b.count else { return nil }
            switch c {
            case UInt8(ascii: "b"): out.append(.number(Double(Int8(bitPattern: UInt8(u(1))))))
            case UInt8(ascii: "B"), UInt8(ascii: "M"): out.append(.number(Double(u(1))))
            case UInt8(ascii: "h"): out.append(.number(Double(Int16(bitPattern: UInt16(u(2))))))
            case UInt8(ascii: "c"): out.append(.number(Double(Int16(bitPattern: UInt16(u(2)))) * 0.01))
            case UInt8(ascii: "H"): out.append(.number(Double(u(2))))
            case UInt8(ascii: "C"): out.append(.number(Double(u(2)) * 0.01))
            case UInt8(ascii: "i"): out.append(.number(Double(Int32(bitPattern: UInt32(u(4))))))
            case UInt8(ascii: "e"): out.append(.number(Double(Int32(bitPattern: UInt32(u(4)))) * 0.01))
            case UInt8(ascii: "L"): out.append(.number(Double(Int32(bitPattern: UInt32(u(4)))) * 1e-7))
            case UInt8(ascii: "I"): out.append(.number(Double(u(4))))
            case UInt8(ascii: "E"): out.append(.number(Double(u(4)) * 0.01))
            case UInt8(ascii: "f"): out.append(.number(Double(Float(bitPattern: UInt32(u(4))))))
            case UInt8(ascii: "d"): out.append(.number(Double(bitPattern: u(8))))
            case UInt8(ascii: "q"): out.append(.number(Double(Int64(bitPattern: u(8)))))
            case UInt8(ascii: "Q"): out.append(.number(Double(u(8))))
            case UInt8(ascii: "g"): out.append(.number(half(UInt16(u(2)))))
            case UInt8(ascii: "n"), UInt8(ascii: "N"), UInt8(ascii: "Z"):
                let raw = b[p..<(p + size)].prefix { $0 != 0 }
                out.append(.text(String(decoding: raw.map { $0 < 0x80 ? $0 : UInt8(ascii: "?") }, as: UTF8.self)))
            case UInt8(ascii: "a"):
                out.append(.array((0..<32).map { k in Double(Int16(bitPattern: UInt16(b[p + 2 * k]) | UInt16(b[p + 2 * k + 1]) << 8)) }))
            default: return nil
            }
            p += size
        }
        return out
    }

    /// IEEE 754 half precision (`g`), decoded by hand: `Float16` is not available on Intel Macs.
    static func half(_ h: UInt16) -> Double {
        let sign: Double = h & 0x8000 != 0 ? -1 : 1
        let exponent = Int((h >> 10) & 0x1F), fraction = Double(h & 0x3FF)
        switch exponent {
        case 0: return sign * fraction / 1024 * pow(2, -14)
        case 31: return fraction == 0 ? sign * .infinity : .nan
        default: return sign * (1 + fraction / 1024) * pow(2, Double(exponent - 15))
        }
    }

    // MARK: Columns as time series

    /// One column of one message as (seconds since boot, value), optionally only the rows whose `instance` column holds
    /// `value` (e.g. VIBE with IMU 0). Rows without a number there are left out.
    public func series(_ name: String, _ column: String, instance: (column: String, value: Double)? = nil) -> TimeSeries {
        guard let table = tables[name], let k = table.index(column), let tk = table.index("TimeUS") else { return TimeSeries(t: [], v: []) }
        let ik = instance.flatMap { table.index($0.column) }
        var t: [Double] = [], v: [Double] = []
        for row in table.rows {
            if let ik, let instance, row[ik].number != instance.value { continue }
            guard let time = row[tk].number, let value = row[k].number else { continue }
            t.append(time / 1e6)
            v.append(value)
        }
        return TimeSeries(t: t, v: v)
    }

    /// Column values of every row of a message, by column name.
    public func rows(_ name: String) -> [[String: Value]] {
        guard let table = tables[name] else { return [] }
        return table.rows.map { row in
            var d: [String: Value] = [:]
            for (k, c) in table.columns.enumerated() where k < row.count { d[c] = row[k] }
            return d
        }
    }
}

/// Samples of one column in time order, read the way `analytics/df_read.py`'s users read them.
public struct TimeSeries: Sendable {
    public var t: [Double]
    public var v: [Double]

    public var isEmpty: Bool { t.isEmpty }

    /// The sample nearest to `time` (the earlier one on a tie), like `Series.at` of the analysis scripts.
    public func at(_ time: Double) -> Double? {
        guard !t.isEmpty else { return nil }
        let i = lowerBound(time)
        if i <= 0 { return v[0] }
        if i >= t.count { return v[v.count - 1] }
        return t[i] - time < time - t[i - 1] ? v[i] : v[i - 1]
    }

    /// The samples with `a <= t <= b`.
    public func window(_ a: Double, _ b: Double) -> (t: ArraySlice<Double>, v: ArraySlice<Double>) {
        let i = lowerBound(a), j = upperBound(b)
        guard i < j else { return ([], []) }
        return (t[i..<j], v[i..<j])
    }

    func lowerBound(_ x: Double) -> Int {
        var lo = 0, hi = t.count
        while lo < hi { let mid = (lo + hi) / 2; if t[mid] < x { lo = mid + 1 } else { hi = mid } }
        return lo
    }

    func upperBound(_ x: Double) -> Int {
        var lo = 0, hi = t.count
        while lo < hi { let mid = (lo + hi) / 2; if t[mid] <= x { lo = mid + 1 } else { hi = mid } }
        return lo
    }
}
