import Foundation

/// The clock and the wait of the flight code.
public enum FlightClock {
    /// Seconds since the Mac started: never set back by a time sync, unlike the wall clock.
    public static let uptime: @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }

    /// Waits on a timer of its own: a cancelled task still waits, so the STOP loop keeps its 50 ms pace.
    public static let sleep: @Sendable (Double) async -> Void = { seconds in
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + max(0, seconds)) { continuation.resume() }
        }
    }
}

/// The keyboard of the flight loop: key events go in from the screen, the loop takes them out every 50 ms or as
/// soon as one arrives (`select` on the terminal in fly_keys.py).
public final class FlightKeyQueue: FlightInputSource, @unchecked Sendable {
    private let lock = NSLock()
    private var pending = FlightInput()
    private var waiter: CheckedContinuation<Void, Never>?
    private var waiterID = 0

    public init() {}

    /// The characters one key event typed. Arrows: `FlightKeys.arrowUp` and the other three.
    public func press(_ characters: String) {
        guard !characters.isEmpty else { return }
        add { $0.keys.append(characters) }
    }

    /// The STOP button: the b key.
    public func pressStop() { press("b") }

    public func focusLost(reason: String? = nil) { add { $0.focusLost = true; $0.focusLostReason = reason ?? $0.focusLostReason } }

    /// A reading of the touch sticks: the newest one wins; it does not end the loop's wait (the loop keeps its pace).
    public func sticks(_ sticks: TouchSticks) {
        lock.withLock { pending.sticks = sticks }
    }

    /// Ends the loop through its STOP (Ctrl-C of fly_keys.py).
    public func interrupt() { add { $0.interrupt = true } }

    private func add(_ change: (inout FlightInput) -> Void) {
        let waiting: CheckedContinuation<Void, Never>? = lock.withLock {
            change(&pending)
            defer { waiter = nil }
            return waiter
        }
        waiting?.resume()
    }

    private func take() -> FlightInput {
        lock.withLock {
            defer { pending = FlightInput() }
            return pending
        }
    }

    public func next(timeout: Double) async -> FlightInput {
        if lock.withLock({ pending.wakes }) { return take() }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let id: Int? = lock.withLock {
                if pending.wakes { return nil }
                waiterID += 1
                waiter = continuation
                return waiterID
            }
            guard let id else { continuation.resume(); return }
            DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + timeout) { [self] in
                let waiting: CheckedContinuation<Void, Never>? = lock.withLock {
                    guard waiterID == id, let waiter else { return nil }
                    self.waiter = nil
                    return waiter
                }
                waiting?.resume()
            }
        }
        return take()
    }
}

/// Writes the CSV log of a flight, in the columns of fly_keys.py, flushed after every row.
public final class FlightLogFile: @unchecked Sendable {
    public let url: URL
    private let handle: FileHandle?

    /// `directory/2026-12-10_141500.csv` (`_dry` before the dot in a dry run): the name fly_keys.py gives its logs.
    public init(directory: URL, date: Date = Date(), dry: Bool, timeZone: TimeZone = .current) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd_HHmmss"
        url = directory.appendingPathComponent(formatter.string(from: date) + (dry ? "_dry" : "") + ".csv")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try? FileHandle(forWritingTo: url)
    }

    public func write(line: String) {
        try? handle?.write(contentsOf: Data((line + "\n").utf8))
    }

    public func close() {
        try? handle?.close()
    }
}

/// What a key press in the app's window means while the app holds the controls. The Mac's key events are turned
/// into what a terminal would have given `ground/fly_keys.py`, so that the loop reads them the same way.
public enum FlightKeyMap {
    public enum Action: Sendable, Equatable {
        /// For the flight loop.
        case key(String)
        /// Ctrl-C: motors off and the controls given back.
        case interrupt
        /// Swallowed: while flying, no key may reach a button or a text field.
        case ignore
        /// Left to the system (Command shortcuts).
        case pass
    }

    /// `keyCode`: the Mac's virtual key code (123 ... 126 are the arrows). `characters`: what the key types on the
    /// current layout ("ش" for the a key on the Arabic layout; "لا" for its b key).
    public static func action(keyCode: UInt16, characters: String?, command: Bool, control: Bool) -> Action {
        if command { return .pass }
        switch keyCode {
        case 126: return .key(FlightKeys.arrowUp)
        case 125: return .key(FlightKeys.arrowDown)
        case 124: return .key(FlightKeys.arrowRight)
        case 123: return .key(FlightKeys.arrowLeft)
        default: break
        }
        if control { return keyCode == 8 || characters == "\u{03}" ? .interrupt : .ignore }
        guard let characters, !characters.isEmpty,
              characters.unicodeScalars.allSatisfy({ $0.value > 0x20 && $0.value != 0x7F && !(0xF700...0xF8FF).contains($0.value) }) else { return .ignore }
        return .key(characters)
    }
}
