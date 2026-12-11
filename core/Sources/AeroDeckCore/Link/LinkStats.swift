import Foundation

/// Link quality of one connection: packets lost by sequence number, heartbeat gaps, silences.
public struct LinkStats: Sendable, Equatable {
    public struct Silence: Sendable, Equatable {
        public var endedAt: Date
        public var seconds: TimeInterval
    }

    /// A silence at least this long is kept in `stalls` (the telemetry normally arrives every 0.25 s).
    public static let stallThreshold: TimeInterval = 1.5
    /// Window of the "recent" numbers.
    public static let window: TimeInterval = 10

    public private(set) var bytesReceived = 0
    public private(set) var framesReceived = 0
    public private(set) var framesLost = 0
    public var checksumFailures = 0
    public private(set) var firstByteAt: Date?
    public private(set) var lastByteAt: Date?
    public private(set) var lastHeartbeatAt: Date?
    /// Time between the last two heartbeats of the flight controller (it sends one per second).
    public private(set) var lastHeartbeatGap: TimeInterval?
    public private(set) var heartbeatCount = 0
    public private(set) var stalls: [Silence] = []

    private struct Bucket: Sendable, Equatable {
        var second: Int
        var received = 0
        var lost = 0
        var bytes = 0
        var longestSilence: TimeInterval = 0
        var longestHeartbeatGap: TimeInterval = 0
    }

    private var buckets: [Bucket] = []
    private var lastSequence: [UInt16: UInt8] = [:]

    public init() {}

    public mutating func noteBytes(_ count: Int, at now: Date) {
        if let last = lastByteAt {
            let silence = now.timeIntervalSince(last)
            bucket(at: now) { $0.longestSilence = max($0.longestSilence, silence) }
            if silence >= Self.stallThreshold {
                stalls.append(Silence(endedAt: now, seconds: silence))
                if stalls.count > 20 { stalls.removeFirst(stalls.count - 20) }
            }
        } else {
            firstByteAt = now
        }
        lastByteAt = now
        bytesReceived += count
        bucket(at: now) { $0.bytes += count }
    }

    /// Counts one received frame and the frames missing before it (each sender numbers its frames 0...255).
    public mutating func noteFrame(_ frame: MAVLinkFrame, at now: Date) {
        let source = UInt16(frame.systemID) << 8 | UInt16(frame.componentID)
        var lost = 0
        if let last = lastSequence[source] {
            lost = Int(frame.sequence &- last &- 1)
        }
        lastSequence[source] = frame.sequence
        framesReceived += 1
        framesLost += lost
        bucket(at: now) { $0.received += 1; $0.lost += lost }
    }

    public mutating func noteHeartbeat(at now: Date) {
        if let last = lastHeartbeatAt {
            let gap = now.timeIntervalSince(last)
            lastHeartbeatGap = gap
            bucket(at: now) { $0.longestHeartbeatGap = max($0.longestHeartbeatGap, gap) }
        }
        lastHeartbeatAt = now
        heartbeatCount += 1
    }

    // MARK: Recent numbers (last 10 s)

    /// Share of frames lost, 0...1; nil before any frame arrived in the window.
    public func recentLoss(at now: Date) -> Double? {
        let recent = recentBuckets(at: now)
        let received = recent.reduce(0) { $0 + $1.received }, lost = recent.reduce(0) { $0 + $1.lost }
        return received + lost == 0 ? nil : Double(lost) / Double(received + lost)
    }

    public func recentFramesPerSecond(at now: Date) -> Double {
        Double(recentBuckets(at: now).reduce(0) { $0 + $1.received }) / Self.window
    }

    public func recentBytesPerSecond(at now: Date) -> Double {
        Double(recentBuckets(at: now).reduce(0) { $0 + $1.bytes }) / Self.window
    }

    /// Longest pause between two arrivals of data, including the pause still running at `now`.
    public func recentLongestSilence(at now: Date) -> TimeInterval? {
        guard let last = lastByteAt else { return nil }
        return max(recentBuckets(at: now).map(\.longestSilence).max() ?? 0, now.timeIntervalSince(last))
    }

    /// Longest time between two heartbeats, including the wait still running at `now`.
    public func recentLongestHeartbeatGap(at now: Date) -> TimeInterval? {
        guard let last = lastHeartbeatAt else { return nil }
        return max(recentBuckets(at: now).map(\.longestHeartbeatGap).max() ?? 0, now.timeIntervalSince(last))
    }

    public func secondsSinceHeartbeat(at now: Date) -> TimeInterval? {
        lastHeartbeatAt.map { now.timeIntervalSince($0) }
    }

    public var totalLoss: Double? {
        framesReceived + framesLost == 0 ? nil : Double(framesLost) / Double(framesReceived + framesLost)
    }

    private func recentBuckets(at now: Date) -> [Bucket] {
        let newest = Int(now.timeIntervalSinceReferenceDate.rounded(.down))
        return buckets.filter { $0.second > newest - Int(Self.window) }
    }

    private mutating func bucket(at now: Date, _ change: (inout Bucket) -> Void) {
        let second = Int(now.timeIntervalSinceReferenceDate.rounded(.down))
        if buckets.last?.second != second {
            buckets.append(Bucket(second: second))
            if buckets.count > 60 { buckets.removeFirst(buckets.count - 60) }
        }
        change(&buckets[buckets.count - 1])
    }
}
