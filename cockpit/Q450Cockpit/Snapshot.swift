#if os(macOS)
import AppKit

/// Development aid: `-snapshotAfter 6 [-snapshotWidth 1366 -snapshotHeight 800] [-snapshotName demo] [-snapshotQuit 1]`
/// writes the window's content as a PNG into Application Support/Q450Cockpit/snapshots after that many seconds.
/// The picture is what AppKit draws for the window, so a screen can be checked without bringing it to the front.
@MainActor
enum WindowSnapshot {
    static func scheduleIfAsked(directory: URL) {
        let defaults = UserDefaults.standard
        let seconds = defaults.double(forKey: "snapshotAfter")
        guard seconds > 0 else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.5))
            let name = defaults.string(forKey: "snapshotName") ?? "window"
            let width = defaults.double(forKey: "snapshotWidth"), height = defaults.double(forKey: "snapshotHeight")
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if let window = NSApp.windows.first(where: { $0.contentView != nil }) {
                if width > 0, height > 0 { window.setContentSize(NSSize(width: width, height: height)) }
                // The window number lets `screencapture -l` take the real picture of the window from outside.
                try? Data("\(window.windowNumber)\n".utf8).write(to: directory.appendingPathComponent(name + ".windowid"))
            }
            try? await Task.sleep(for: .seconds(seconds))
            if let view = NSApp.windows.first(where: { $0.contentView != nil })?.contentView,
               let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try? bitmap.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent(name + ".png"))
            }
            // Not from inside this task: the app's "terminate later" answer waits in a nested run loop that does not run
            // this task's continuation, and the app would never end (seen 2026-12-10: windows left running).
            if defaults.bool(forKey: "snapshotQuit") { NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0) }
        }
    }
}
#endif
