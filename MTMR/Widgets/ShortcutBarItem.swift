//
//  ShortcutBarItem.swift
//  Stripe
//
//  Runs a named Apple Shortcut, as `shortcuts run` does.
//
//    { "type": "shortcut", "name": "Start Work Day" }
//    { "type": "shortcut", "name": "Focus", "design": "color", "color": "#5E5CE6", "symbol": "bolt.fill" }
//
//  Designs:
//  - "today" (default): a pill with the name, lit while it runs. If the
//    shortcut can't be found or fails, it shows a warning sign for a moment.
//  - "color": a key filled with the shortcut's color ("color", default the
//    system purple) with a glyph ("symbol", an SF Symbol, default bolt.fill)
//    beside the name. While it runs the glyph turns into a spinner; on a
//    failure the key goes gray with a red warning sign for a few seconds.
//
//  The key shows the shortcut's name unless it's given a "title" (or an icon
//  and an empty title).
//

import AppKit

final class ShortcutBarItem: CustomButtonTouchBarItem, TearDownable {
    enum Design: String { case today, color }

    /// The Color design's fill when the preset gives none: the system purple.
    static let defaultColor = NSColor(srgbRed: 0x5E / 255, green: 0x5C / 255, blue: 0xE6 / 255, alpha: 1)
    static let defaultSymbol = "bolt.fill"
    private static let failureRed = NSColor(srgbRed: 1, green: 0x45 / 255, blue: 0x3A / 255, alpha: 1)

    private let name: String
    let design: Design
    private var running = false
    /// The Color design's spinner, redrawn while the shortcut runs.
    private var spinner: RepeatingTimer?
    private var spinnerAngle: CGFloat = 0
    /// The icon to put back after the spinner or the warning sign.
    private var restingImage: NSImage?
    /// The key's own fill while the warning shows it gray; nil otherwise.
    private var fillUnderWarning: NSColor?
    private static let queue = DispatchQueue(label: "com.ilfforever.stripe.shortcuts", qos: .userInitiated, attributes: .concurrent)

    init(identifier: NSTouchBarItem.Identifier, name: String, design: Design = .today, color: NSColor? = nil) {
        self.name = name
        self.design = design
        super.init(identifier: identifier, title: name.isEmpty ? "Shortcut" : name)
        if design == .color {
            backgroundColor = color ?? ShortcutBarItem.defaultColor
            // A preset "symbol" replaces this when the item's style is applied.
            image = stripeSymbol(ShortcutBarItem.defaultSymbol, pointSize: 14)?.tinted(.white)
        }
        actions.append(ItemAction(trigger: .singleTap) { [weak self] in self?.run() })
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func tearDown() {
        spinner?.invalidate()
        spinner = nil
    }

    private func run() {
        guard !running, !name.isEmpty else { return }
        running = true
        if design == .color { startSpinner() } else { setBuiltInActive(true) }
        let name = self.name
        ShortcutBarItem.queue.async { [weak self] in
            let ok = ShortcutBarItem.runShortcut(name)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.running = false
                if self.design == .color { self.stopSpinner() } else { self.setBuiltInActive(false) }
                if !ok { self.flashWarning() }
            }
        }
    }

    // MARK: Spinner

    private func startSpinner() {
        if let fill = fillUnderWarning {
            // Run again while the last failure shows: back to the key's color first.
            backgroundColor = fill
            fillUnderWarning = nil
        } else {
            restingImage = image
        }
        spinnerAngle = 0
        image = spinnerImage(angle: 0)
        spinner = RepeatingTimer(interval: 1.0 / 20, tolerance: 0.01, common: true) { [weak self] in
            guard let self = self else { return }
            self.spinnerAngle = (self.spinnerAngle + 18).truncatingRemainder(dividingBy: 360)
            self.image = self.spinnerImage(angle: self.spinnerAngle)
        }
    }

    private func stopSpinner() {
        spinner?.invalidate()
        spinner = nil
        image = restingImage
    }

    /// Three quarters of a ring, turned by `angle` degrees, the size of the glyph.
    private func spinnerImage(angle: CGFloat) -> NSImage {
        let side: CGFloat = 15
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let path = NSBezierPath()
            let center = NSPoint(x: rect.midX, y: rect.midY)
            // Clockwise, like the system's spinners: the start runs backwards with time.
            path.appendArc(withCenter: center, radius: side / 2 - 1.5, startAngle: 90 - angle, endAngle: -180 - angle, clockwise: true)
            path.lineWidth = 1.8
            path.lineCapStyle = .round
            NSColor.white.setStroke()
            path.stroke()
            return true
        }
        return image
    }

    // MARK: Failure

    /// A warning sign in place of the icon for a moment.
    private func flashWarning() {
        NSSound.beep()
        if design == .color {
            // The normal gray key with a red sign, for three seconds.
            guard let fill = backgroundColor else { return }
            fillUnderWarning = fill
            backgroundColor = nil
            let warning = stripeSymbol("exclamationmark.triangle.fill", pointSize: 14)?.tinted(ShortcutBarItem.failureRed)
            image = warning
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                // Unless it has been run again since.
                guard let self = self, self.image === warning, let fill = self.fillUnderWarning else { return }
                self.fillUnderWarning = nil
                self.backgroundColor = fill
                self.image = self.restingImage
            }
            return
        }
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
