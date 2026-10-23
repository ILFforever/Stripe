//
//  ScreenshotCapture.swift
//  Stripe
//
//  What the Screenshot key's tap and hold do: open macOS's Screenshot toolbar,
//  or capture an area, a window or the whole screen straight away with
//  /usr/sbin/screencapture, to the clipboard, a file or Preview.
//

import AppKit

struct ScreenshotCapture {
    enum Mode: String {
        case toolbar, area, window, screen
    }

    enum Destination: String {
        case clipboard, file, preview
    }

    var destination = Destination.clipboard
    /// Seconds to wait before capturing.
    var delay = 0
    var sound = true

    func run(_ mode: Mode) {
        if mode == .toolbar {
            // The toolbar has its own Options (save location, timer), so none of ours apply.
            launch("/usr/bin/open", ["-a", "Screenshot"])
        } else {
            launch("/usr/sbin/screencapture", arguments(for: mode))
        }
        ScreenshotWatcher.shared.checkSoon()
    }

    private func arguments(for mode: Mode) -> [String] {
        var arguments: [String]
        switch mode {
        case .toolbar: return []
        case .area: arguments = ["-i"] // space switches to picking a window, as with ⇧⌘4
        case .window: arguments = ["-i", "-W"] // and space switches back
        case .screen: arguments = ["-m"] // the main display, so it's one picture
        }
        if delay > 0 { arguments += ["-T", String(delay)] }
        if !sound { arguments.append("-x") }
        switch destination {
        case .clipboard:
            arguments.append("-c")
        case .file:
            arguments.append(ScreenshotCapture.newFile(in: ScreenshotCapture.saveFolder))
        case .preview:
            arguments += ["-P", ScreenshotCapture.newFile(in: FileManager.default.temporaryDirectory.path)]
        }
        return arguments
    }

    private func launch(_ executable: String, _ arguments: [String]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        try? process.run()
    }

    /// Where macOS's own screenshots go: the folder picked in the Screenshot
    /// toolbar's Options, or the Desktop.
    private static var saveFolder: String {
        let defaults = UserDefaults(suiteName: "com.apple.screencapture")
        let folder = (defaults?.string(forKey: "location") ?? "~/Desktop") as NSString
        return folder.expandingTildeInPath
    }

    /// "Screenshot 2026-10-10 at 09.28.12.png", as macOS names them.
    private static func newFile(in folder: String) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return (folder as NSString).appendingPathComponent("Screenshot \(formatter.string(from: Date())).png")
    }
}
