import Foundation

/// Records every byte the app sends, before it is written to the socket. One text line per write:
///
///     2026-12-10T10:30:00.123Z mav 198.51.100.46:5760 fd0900...
///
/// `OutboundLog.audit(fileAt:)` and `q450-tool verify-log` read such a file back and check it against the
/// whitelist of `OutboundGate`.
public final class OutboundLog: @unchecked Sendable {
    public struct Entry: Sendable, Equatable {
        public var date: Date
        public var kind: ApprovedBytes.Kind
        public var destination: String
        public var data: Data
    }

    public let fileURL: URL?
    private let lock = NSLock()
    private var handle: FileHandle?
    private var memory: [Entry] = []
    private var total = 0
    private let memoryLimit = 2000

    /// `directory` nil keeps the record in memory only (tests).
    public init(directory: URL?, now: Date = Date()) {
        guard let directory else { fileURL = nil; return }
        let stamp = Self.fileStamp(now)
        let url = directory.appendingPathComponent("outbound-\(stamp).log")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try? FileHandle(forWritingTo: url)
        fileURL = handle == nil ? nil : url
    }

    deinit { try? handle?.close() }

    func record(_ approved: ApprovedBytes, destination: String, at date: Date = Date()) {
        // A settings write is kept without its body (it holds the Wi-Fi password).
        let kept = approved.logged ?? approved.data
        let line = "\(Self.stamp(date)) \(approved.kind.rawValue) \(destination) \(kept.map { String(format: "%02x", $0) }.joined())\n"
        lock.lock(); defer { lock.unlock() }
        total += approved.data.count
        memory.append(Entry(date: date, kind: approved.kind, destination: destination, data: kept))
        if memory.count > memoryLimit { memory.removeFirst(memory.count - memoryLimit) }
        try? handle?.write(contentsOf: Data(line.utf8))
    }

    /// The most recent writes (all of them in a short session).
    public var entries: [Entry] {
        lock.lock(); defer { lock.unlock() }
        return memory
    }

    public var byteCount: Int {
        lock.lock(); defer { lock.unlock() }
        return total
    }

    // MARK: Reading a log back

    public enum ReadError: Error, Equatable { case badLine(Int) }

    public static func parse(_ text: String) throws -> [Entry] {
        var entries: [Entry] = []
        for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: true).enumerated() {
            let parts = line.split(separator: " ")
            guard parts.count == 4, let date = try? Date(String(parts[0]), strategy: lineStyle),
                  let kind = ApprovedBytes.Kind(rawValue: String(parts[1])), let data = Data(hex: parts[3]) else {
                throw ReadError.badLine(index + 1)
            }
            entries.append(Entry(date: date, kind: kind, destination: String(parts[2]), data: data))
        }
        return entries
    }

    /// Checks a whole recording: MAVLink bytes are joined per destination in the order sent, web requests one by one.
    public static func audit(_ entries: [Entry]) -> OutboundGate.Audit {
        var audit = OutboundGate.Audit()
        var streams: [String: Data] = [:]
        var order: [String] = []
        // Frames sent under the fly permission are marked "fly" in the log and checked against the flight list;
        // a flight frame on a "mav" line is a violation, as it always was.
        var flightStreams: [String: Data] = [:]
        var flightOrder: [String] = []
        for entry in entries {
            switch entry.kind {
            case .http:
                OutboundGate.audit(httpRequest: entry.data, asLogged: true, into: &audit)
            case .mavlink:
                if streams[entry.destination] == nil { order.append(entry.destination) }
                streams[entry.destination, default: Data()].append(entry.data)
            case .flight:
                if flightStreams[entry.destination] == nil { flightOrder.append(entry.destination) }
                flightStreams[entry.destination, default: Data()].append(entry.data)
            case .safety:
                OutboundGate.audit(safetyStream: entry.data, into: &audit)
            }
        }
        for destination in order {
            OutboundGate.audit(mavlinkStream: streams[destination] ?? Data(), into: &audit)
        }
        for destination in flightOrder {
            OutboundGate.audit(flightStream: flightStreams[destination] ?? Data(), into: &audit)
        }
        return audit
    }

    public static func audit(fileAt url: URL) throws -> OutboundGate.Audit {
        audit(try parse(String(decoding: try Data(contentsOf: url), as: UTF8.self)))
    }

    private static let lineStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    private static func stamp(_ date: Date) -> String { date.formatted(lineStyle) }

    /// Local time as 2026-12-10_103000, for the file name.
    private static func fileStamp(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "%04d-%02d-%02d_%02d%02d%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }
}

extension Data {
    init?<S: StringProtocol>(hex: S) {
        guard hex.count % 2 == 0 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        self.init(bytes)
    }
}
