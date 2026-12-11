#if DEBUG && os(macOS)
import AppKit
import AeroDeckCore

/// Development aid, DEBUG builds only, and only in demo mode against a simulator ON THIS MAC (the demo host must
/// be the loopback address): `-demoPilot "take; until flying; key a; until armed; key j; wait 6; shot hover; key l"`
/// plays the pilot on the Fly screen, so that the real window can be checked against ArduPilot SITL without
/// anybody at the keyboard. Keys are posted as real key events of this app, so they take the same way as a
/// key press (the window's key monitor, the key map, the flight loop). It can never point at the aircraft:
/// with any other host, or outside demo mode, the argument is ignored.
///
/// Steps, separated by ";":  set dry|hold [LIFTMAX]|stabilize [JUMP] · place indoor|outdoor · safety (Apply safety
/// settings, confirmed) · checklist (every manual check ticked, the declaration accepted) · take (through the
/// checklist: refused, and logged, while it blocks) · key X · press X (straight to the flight) · import (CSV logs in import-demo) · arrow up|down|left|right [N] · ctrl-c · stop (the STOP button's action)
/// · blur (the app is told it is no longer in front) · wait SECONDS · until flying|armed|disarmed|off|high|ready
/// · shot NAME · cmd-q · quit
@MainActor
enum DemoPilot {
    static func startIfAsked(model: AppModel, snapshots: URL) {
        guard let script = UserDefaults.standard.string(forKey: "demoPilot"), !script.isEmpty else { return }
        let host = model.session.config.manualAddress ?? model.session.config.directAddress ?? ""
        guard model.session.config.isDemo, ["127.0.0.1", "::1", "localhost"].contains(UserDefaults.standard.string(forKey: "demoHost") ?? "127.0.0.1") else {
            NSLog("demoPilot ignored: not a simulator on this Mac (%@)", host)
            return
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            for step in script.split(separator: ";").map({ $0.trimmingCharacters(in: .whitespaces) }) where !step.isEmpty {
                await run(step, model: model, snapshots: snapshots)
            }
        }
    }

    private static func run(_ step: String, model: AppModel, snapshots: URL) async {
        let words = step.split(separator: " ").map(String.init)
        let flight = model.flight
        NSLog("demoPilot: %@  [%@] %@", step, flight.statusLine, flight.lastResult ?? "")
        switch words.first {
        case "take":
            _ = await until(30) { model.flightTarget != nil && model.session.isOnline }
            let verdict = model.preflightVerdict
            NSLog("demoPilot: checklist %@", verdict.mayTakeControls ? "passed" : "BLOCKS: " + verdict.blocking.joined(separator: " | "))
            model.takeControls()
        case "place":
            model.profile = .standard(words.count > 1 && words[1] == "outdoor" ? .outdoor : .indoor)
        case "safety":
            _ = await until(30) { model.session.mayAsk && model.safetySettings.allRead(model.session.telemetry.parameters) }
            model.applySafetySettings()
            _ = await until(20) { model.session.safetyWrite.map { $0.state != .writing } ?? true }
            NSLog("demoPilot: safety settings %@", String(describing: model.session.safetyWrite?.state))
        case "checklist":
            model.ticked = Set(model.manualChecks.map(\.id))
            model.declarationAccepted = true
        case "set":
            // The simulated quad lifts off at a higher motor command than the real one: `set hold 65`.
            switch words.count > 1 ? words[1] : "" {
            case "dry": flight.settings.dry = true
            case "hold":
                flight.settings.dry = false; flight.settings.hold = true
                if words.count > 2, let liftMax = Double(words[2]) { flight.settings.liftMax = liftMax }
            case "stabilize":
                flight.settings.mode = .stabilize
                if words.count > 2, let jump = Double(words[2]) { flight.settings.jump = jump }
            default: NSLog("demoPilot: unknown setting %@", step)
            }
        case "key":
            if words.count > 1 { post(characters: words[1], keyCode: 0) }
        case "import":
            // fly_keys.py logs copied into the app's own folder (import-demo), read into the demo flight store.
            let folder = snapshots.deletingLastPathComponent().appendingPathComponent("import-demo", isDirectory: true)
            let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == "csv" }
            model.importFlyKeysLogs(files)
            NSLog("demoPilot: imported %d file(s): %@", files.count, model.importNote ?? "")
        case "press":
            // The key straight to the flight (as a touch button does): for an app opened behind other windows, which
            // gets no key events.
            if words.count > 1 { flight.key(words[1]) }
        case "arrow":
            let code: UInt16 = switch words.count > 1 ? words[1] : "" {
            case "up": 126
            case "down": 125
            case "left": 123
            default: 124
            }
            for _ in 0..<(words.count > 2 ? Int(words[2]) ?? 1 : 1) {
                post(characters: "\u{F700}", keyCode: code)
                try? await Task.sleep(for: .milliseconds(100))
            }
        case "ctrl-c":
            post(characters: "\u{03}", keyCode: 8, flags: .control)
        case "stop":
            flight.stopNow()
        case "blur":
            NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        case "wait":
            try? await Task.sleep(for: .seconds(Double(words.count > 1 ? words[1] : "") ?? 1))
        case "until":
            let what = words.count > 1 ? words[1] : ""
            let reached = await until(what == "armed" ? 90 : 60) {
                switch what {
                case "flying": flight.isFlying
                case "armed": flight.isArmed
                case "disarmed": flight.isFlying && !flight.snapshot.armed
                case "high": (flight.snapshot.height ?? 0) > 0.4
                case "ready": model.preflightVerdict.mayTakeControls
                default: flight.isOff
                }
            }
            NSLog("demoPilot: until %@ -> %@", what, reached ? "yes" : "NO")
        case "shot":
            guard words.count > 1, let view = NSApp.windows.first(where: { $0.contentView != nil })?.contentView,
                  let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try? FileManager.default.createDirectory(at: snapshots, withIntermediateDirectories: true)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: snapshots.appendingPathComponent(words[1] + ".png"))
        case "cmd-q":
            // The real way out: the key equivalent of the Quit menu item, from the event loop.
            post(characters: "q", keyCode: 12, flags: .command)
        case "quit":
            // Not from inside this task: the "terminate later" answer waits in a nested run loop, which does not run
            // the main queue's work while one of its own jobs (this one) is still on the stack.
            NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
        default:
            NSLog("demoPilot: unknown step %@", step)
        }
    }

    /// Arming is asked again every 4 s while the simulator's pre-arm checks still refuse.
    private static func until(_ timeout: Double, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    private static func post(characters: String, keyCode: UInt16, flags: NSEvent.ModifierFlags = []) {
        guard let window = NSApp.windows.first(where: { $0.contentView != nil }),
              let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, characters: characters,
                                           charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode) else { return }
        NSApp.postEvent(event, atStart: false)
    }
}
#endif
