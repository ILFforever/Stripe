//
//  ClipboardBarItem.swift
//  Stripe
//
//  Clipboard history: a tap shows the last few things copied as a strip across
//  the bar, and tapping one pastes it into the app in front.
//
//    { "type": "clipboard" }
//    { "type": "clipboard", "count": 5, "paste": false }
//
//  "count": how many to show (8 by default). "paste": false only copies the
//  one tapped, without pasting it. Pasting presses ⌘V, which needs the
//  Accessibility permission Stripe already asks for.
//
//  Only text is kept, and only in memory: nothing is written to disk, and
//  copies that apps mark as passwords or temporary (the nspasteboard.org
//  types password managers use) are skipped.
//

import AppKit

final class ClipboardBarItem: CustomButtonTouchBarItem {
    private let count: Int
    private let paste: Bool
    private let closeSide: Align

    init(identifier: NSTouchBarItem.Identifier, count: Int, paste: Bool, closeSide: Align) {
        self.count = count
        self.paste = paste
        self.closeSide = closeSide
        super.init(identifier: identifier, title: "")
        ClipboardHistory.shared.start()
        image = stripeSymbol("doc.on.clipboard", pointSize: 12.5)
        actions.append(ItemAction(trigger: .singleTap) { [weak self] in self?.openStrip() })
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The copies across the bar, each drawn for what it holds (a link's site,
    /// a color's swatch, code in mono); pinned ones first, before a divider.
    /// A tap pastes; a hold pins or unpins.
    private func openStrip() {
        let history = ClipboardHistory.shared
        history.check() // anything copied in the last moment
        let paste = self.paste
        let pinned = history.pinned
        let reopen: () -> Void = { [weak self] in self?.openStrip() }
        var choices = pinned.map { text in
            ClipboardBarItem.choice(text: text, caption: "Pinned", pinned: true, paste: paste, reopen: reopen)
        }
        let recent = history.entries.filter { !pinned.contains($0.text) }.prefix(count)
        for (index, entry) in recent.enumerated() {
            var choice = ClipboardBarItem.choice(text: entry.text, caption: ClipboardHistory.age(of: entry.date),
                                                 pinned: false, paste: paste, reopen: reopen)
            choice.dividerBefore = index == 0 && !pinned.isEmpty
            choices.append(choice)
        }
        if choices.isEmpty {
            choices = [ChoiceBar.Choice(caption: "Clipboard", value: ChoiceBar.text("Nothing copied yet", dim: true))]
        } else if !recent.isEmpty {
            choices.append(ChoiceBar.Choice(caption: "History", value: ChoiceBar.text("Clear"), action: { ClipboardHistory.shared.clear() }))
        }
        ChoiceBar(choices: choices, closeSide: closeSide).open()
    }

    private static func choice(text: String, caption: String, pinned: Bool, paste: Bool,
                               reopen: @escaping () -> Void) -> ChoiceBar.Choice {
        let kind = ClipboardHistory.Kind(of: text)
        let value: NSAttributedString
        let leading: NSView
        switch kind {
        case let .link(host):
            value = ChoiceBar.text(host)
            leading = symbolView("link")
        case let .color(color, hex):
            value = mono(hex)
            leading = swatch(color)
        case .code:
            value = mono(text)
            leading = symbolView("chevron.left.forwardslash.chevron.right")
        case .text:
            value = ChoiceBar.text(text)
            leading = symbolView("text.alignleft")
        }
        var choice = ChoiceBar.Choice(caption: caption, value: value,
                                      action: { ClipboardHistory.shared.use(text, paste: paste) })
        choice.leading = pinned ? symbolView("pin.fill", color: Theme.current.readouts.low) : leading
        choice.holdAction = {
            ClipboardHistory.shared.togglePin(text)
            reopen()
        }
        return choice
    }

    private static func mono(_ text: String) -> NSAttributedString {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 12.5, weight: .medium), .foregroundColor: NSColor.white,
        ]
        let short = ChoiceBar.text(text, maxWidth: Theme.current.choices.maxTextWidth).string
        return NSAttributedString(string: short, attributes: attributes)
    }

    private static func symbolView(_ name: String, color: NSColor = StripeReadout.dim) -> NSView {
        let view = NSImageView()
        view.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
                .applying(NSImage.SymbolConfiguration(paletteColors: [color])))
        view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalToConstant: 22).isActive = true
        view.heightAnchor.constraint(equalToConstant: 22).isActive = true
        return view
    }

    private static func swatch(_ color: NSColor) -> NSView {
        let holder = NSView()
        holder.translatesAutoresizingMaskIntoConstraints = false
        holder.widthAnchor.constraint(equalToConstant: 22).isActive = true
        holder.heightAnchor.constraint(equalToConstant: 22).isActive = true
        let chip = NSView(frame: NSRect(x: 4, y: 4, width: 14, height: 14))
        chip.wantsLayer = true
        chip.layer?.backgroundColor = color.cgColor
        chip.layer?.cornerRadius = 4
        chip.layer?.borderWidth = 0.5
        chip.layer?.borderColor = NSColor(white: 1, alpha: 0.3).cgColor
        holder.addSubview(chip)
        return holder
    }
}

/// Text copied since Stripe started, newest first. Watches the pasteboard's
/// change count, a cheap number to read, rather than its contents.
final class ClipboardHistory {
    static let shared = ClipboardHistory()

    struct Entry {
        let text: String
        let date: Date
    }

    private(set) var entries: [Entry] = []
    private let limit = 20
    private var timer: RepeatingTimer?
    private var lastChange = -1

    /// Copies apps ask clipboard managers to leave alone (nspasteboard.org).
    private static let skipped: Set<String> = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
                                               "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword"]

    func start() {
        guard timer == nil else { return }
        // Debug: STRIPE_SAMPLE_CLIPBOARD=1 fills the history with one copy of each kind, leaving the real clipboard alone.
        if DebugHooks.isEnabled, ProcessInfo.processInfo.environment["STRIPE_SAMPLE_CLIPBOARD"] == "1", entries.isEmpty {
            let now = Date()
            entries = [Entry(text: "git push origin feature/cards", date: now.addingTimeInterval(-20)),
                       Entry(text: "https://github.com/ILFforever/Stripe", date: now.addingTimeInterval(-300)),
                       Entry(text: "#0A84FF", date: now.addingTimeInterval(-3600)),
                       Entry(text: "The new panels match the CPU page.", date: now.addingTimeInterval(-90000))]
            lastChange = NSPasteboard.general.changeCount
        }
        check()
        // Paused while the displays sleep; checks at once on waking.
        timer = RepeatingTimer(interval: 0.75, tolerance: 0.25, common: true) { [weak self] in self?.check() }
    }

    func check() {
        let pasteboard = NSPasteboard.general
        guard pasteboard.changeCount != lastChange else { return }
        lastChange = pasteboard.changeCount
        let types = Set((pasteboard.types ?? []).map(\.rawValue))
        guard types.isDisjoint(with: ClipboardHistory.skipped),
              let text = pasteboard.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        entries.removeAll { $0.text == text }
        entries.insert(Entry(text: text, date: Date()), at: 0)
        if entries.count > limit { entries.removeLast(entries.count - limit) }
    }

    /// Puts `text` back on the clipboard (to the top of the history) and, with `paste`, presses ⌘V.
    func use(_ text: String, paste: Bool) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        check()
        guard paste else { return }
        AccessibilityPermission.requestIfNeeded()
        // Once the bar is back and the pasteboard has settled.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            let source = CGEventSource(stateID: .hidSystemState)
            let vKey: CGKeyCode = 9
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: down)
                event?.flags = .maskCommand
                event?.post(tap: .cghidEventTap)
            }
        }
    }

    /// "Just now", "5 min ago", "2 h ago", "Yesterday", for a tile's caption.
    static func age(of date: Date, now: Date = Date()) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "Just now" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min ago" }
        if seconds < 86400 { return "\(Int(seconds / 3600)) h ago" }
        return Calendar.current.isDateInYesterday(date) ? "Yesterday" : "\(Int(seconds / 86400)) days ago"
    }

    /// Copies kept at the front of the panel, saved between launches (the
    /// rest of the history stays in memory only).
    private(set) var pinned: [String] = UserDefaults.standard.stringArray(forKey: "clipboard.pinned") ?? []

    func togglePin(_ text: String) {
        if let index = pinned.firstIndex(of: text) { pinned.remove(at: index) } else { pinned.insert(text, at: 0) }
        UserDefaults.standard.set(pinned, forKey: "clipboard.pinned")
    }

    /// What a copy holds, to draw it for its kind.
    enum Kind {
        case link(host: String)
        case color(NSColor, hex: String)
        case code
        case text

        init(of text: String) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.contains(where: \.isWhitespace), let url = URL(string: trimmed),
               ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let host = url.host {
                self = .link(host: host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)
                return
            }
            if let color = Kind.hexColor(trimmed) {
                self = .color(color, hex: trimmed.uppercased())
                return
            }
            let firstLine = trimmed.split(separator: "\n").first.map(String.init) ?? trimmed
            let codeHints = ["{", "}", ";", "=>", "()", "$ ", "git ", "cd ", "./", "sudo ", "npm ", "make ", "brew ", "func ", "let ", "const "]
            if codeHints.contains(where: { firstLine.contains($0) }) || trimmed.contains("\n    ") {
                self = .code
                return
            }
            self = .text
        }

        /// "#0A84FF" or "#FA0" as a color.
        private static func hexColor(_ text: String) -> NSColor? {
            guard text.hasPrefix("#") else { return nil }
            var hex = String(text.dropFirst())
            guard [3, 6].contains(hex.count), hex.allSatisfy(\.isHexDigit), let value = UInt32(hex.count == 3
                ? hex.map { "\($0)\($0)" }.joined() : hex, radix: 16) else { return nil }
            hex = ""
            return NSColor(srgbRed: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255,
                           blue: CGFloat(value & 0xFF) / 255, alpha: 1)
        }
    }

    func clear() {
        entries = []
    }
}
