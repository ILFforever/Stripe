//
//  ShortcutBarItem.swift
//  Stripe
//
//  Runs a named Apple Shortcut, as `shortcuts run` does, lit while it runs.
//
//    { "type": "shortcut", "name": "Start Work Day" }
//
//  The key shows the shortcut's name unless it's given a "title" (or an icon
//  and an empty title). If the shortcut can't be found or fails, the key
//  shows a warning sign for a moment.
//

import AppKit

final class ShortcutBarItem: CustomButtonTouchBarItem {
    private let name: String
    private var running = false
    private static let queue = DispatchQueue(label: "com.ilfforever.stripe.shortcuts", qos: .userInitiated, attributes: .concurrent)

    init(identifier: NSTouchBarItem.Identifier, name: String) {
        self.name = name
        super.init(identifier: identifier, title: name.isEmpty ? "Shortcut" : name)
        actions.append(ItemAction(trigger: .singleTap) { [weak self] in self?.run() })
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func run() {
        guard !running, !name.isEmpty else { return }
        running = true
        setBuiltInActive(true)
        let name = self.name
        ShortcutBarItem.queue.async { [weak self] in
            let ok = ShortcutBarItem.runShortcut(name)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.running = false
                self.setBuiltInActive(false)
                if !ok { self.flashWarning() }
            }
        }
    }

    /// A warning sign in place of the icon for two seconds.
    private func flashWarning() {
        NSSound.beep()
        let previous = image
        image = stripeSymbol("exclamationmark.triangle.fill")?.tinted(theme.readouts.low)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.image = previous }
    }

    /// Runs /usr/bin/shortcuts; true if the shortcut finished without an error.
    private static func runShortcut(_ name: String) -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        task.arguments = ["run", name]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
        } catch {
            NSLog("Stripe: couldn't run shortcuts: \(error)")
            return false
        }
        task.waitUntilExit()
        if task.terminationStatus != 0 { NSLog("Stripe: shortcut \u{201C}\(name)\u{201D} failed (\(task.terminationStatus))") }
        return task.terminationStatus == 0
    }
}
