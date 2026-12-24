//
//  DnDBarItem.swift
//  MTMR
//
//  Created by Anton Palgunov on 29/08/2018.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//
//  Do Not Disturb, on or off (see DoNotDisturb below for how it's switched).
//
//    { "type": "dnd" }
//

import AppKit

class DnDBarItem: CustomButtonTouchBarItem, TearDownable {
    override class var spokenName: String? { "Do Not Disturb" }

    private var timer: RepeatingTimer?
    private var watcher: NSObjectProtocol?
    /// The state last shown, so a check that finds nothing new redraws nothing.
    private var shownState: Bool?

    func tearDown() {
        timer?.invalidate()
        timer = nil
        watcher.map(NotificationCenter.default.removeObserver)
        watcher = nil
    }

    init(identifier: NSTouchBarItem.Identifier) {
        super.init(identifier: identifier, title: "")
        isBordered = false
        if !theme.stripeWidgets { setWidth(value: 32) } // MTMR's narrow key; Stripe sizes it like other keys

        actions.append(ItemAction(trigger: .singleTap) { [weak self] in self?.toggle() })

        timer = RepeatingTimer(interval: 1, tolerance: 0.25) { [weak self] in self?.refresh() }
        // Straight away when macOS says so, not at the next check.
        watcher = NotificationCenter.default.addObserver(forName: DoNotDisturb.didChange, object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        }

        refresh()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func toggle() {
        DoNotDisturb.toggle { [weak self] in self?.refresh() }
    }

    private func refresh() {
        // One read of the Focus file per check (it was read twice), and no new
        // icon, which redraws the key, unless the state changed.
        let on = DoNotDisturb.isEnabled
        guard on != shownState else { return }
        shownState = on
        if theme.stripeWidgets {
            if style.symbol == nil { image = stripeSymbol(on ? "moon.fill" : "moon") }
        } else {
            image = on ? #imageLiteral(resourceName: "dnd-on") : #imageLiteral(resourceName: "dnd-off")
        }
        setBuiltInActive(on)
    }
}

/// Do Not Disturb, as a Focus. macOS 12 replaced the old setting (which MTMR
/// wrote, and which macOS now ignores) with Focus, and gives other apps no way
/// to switch it. So the key presses macOS's own keyboard shortcut for it (see
/// FocusHotKey), which needs Accessibility permission. Without that it runs a
/// shortcut the user can make in Shortcuts, "Stripe Do Not Disturb", whose one
/// action is Set Focus › Do Not Disturb › Toggle.
public enum DoNotDisturb {
    static let shortcutName = "Stripe Do Not Disturb"
    /// Posted on the main queue when macOS says a Focus went on or off.
    static let didChange = Notification.Name("com.ilfforever.stripe.dndDidChange")
    private static let queue = DispatchQueue(label: "com.ilfforever.stripe.dnd")

    /// What macOS last said, or Stripe last set: for when the Focus file can't
    /// be read. Main thread only. Starts watching when first used.
    private static var lastKnown: Bool = {
        let center = DistributedNotificationCenter.default()
        for (name, on) in [("_NSDoNotDisturbEnabledNotification", true), ("_NSDoNotDisturbDisabledNotification", false)] {
            center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { _ in
                lastKnown = on
                NotificationCenter.default.post(name: didChange, object: nil)
            }
        }
        return menuBarState ?? false
    }()

    /// Whether a Focus is on: from the file macOS keeps while one is (readable
    /// only with Full Disk Access), else what macOS last said.
    static var isEnabled: Bool {
        let known = lastKnown
        let path = NSHomeDirectory() + "/Library/DoNotDisturb/DB/Assertions.json"
        return FileManager.default.contents(atPath: path).flatMap(isActive(assertions:)) ?? known
    }

    /// From the contents of the Focus file; nil if they aren't as expected.
    static func isActive(assertions data: Data) -> Bool? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let entries = json["data"] as? [[String: Any]] else { return nil }
        return entries.contains { !(($0["storeAssertionRecords"] as? [Any]) ?? []).isEmpty }
    }

    /// At launch: whether Control Center has the Focus icon in the menu bar.
    private static var menuBarState: Bool? {
        let app = "com.apple.controlcenter" as CFString
        CFPreferencesAppSynchronize(app)
        func number(_ key: String) -> NSNumber? { CFPreferencesCopyAppValue(key as CFString, app) as? NSNumber }
        return isActive(menuBarSetting: number("FocusModes")?.intValue,
                        iconShown: number("NSStatusItem Visible FocusModes")?.boolValue)
    }

    /// The icon follows Focus unless it's set to always show (2) or never (8).
    static func isActive(menuBarSetting: Int?, iconShown: Bool?) -> Bool? {
        menuBarSetting == 2 || menuBarSetting == 8 ? nil : iconShown
    }

    /// Switches it off the main thread, then calls `done` on it. With neither
    /// permission nor the shortcut, explains what to do.
    static func toggle(done: @escaping () -> Void) {
        queue.async {
            // The hot key's result comes back as macOS's own notification.
            let pressed = AccessibilityPermission.isGranted && FocusHotKey.press()
            let ran = pressed || run(["run", shortcutName])
            DispatchQueue.main.async {
                if !ran {
                    explainSetup()
                } else if !pressed {
                    lastKnown.toggle()
                }
                done()
            }
        }
    }

    /// Runs /usr/bin/shortcuts; true if it exited cleanly.
    private static func run(_ arguments: [String]) -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        task.arguments = arguments
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
        } catch {
            return false
        }
        task.waitUntilExit()
        return task.terminationStatus == 0
    }

    private static func explainSetup() {
        let alert = NSAlert()
        alert.messageText = "Allow Stripe to switch Do Not Disturb"
        alert.informativeText = """
        Stripe switches it with macOS's own keyboard shortcut, which needs Accessibility permission. \
        Turn Stripe on in System Settings › Privacy & Security › Accessibility, then tap the key again.
        """
        alert.addButton(withTitle: "Allow Access…")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { AccessibilityPermission.request() }
    }
}

/// macOS's "Turn Do Not Disturb On/Off" keyboard shortcut (Keyboard Shortcuts ›
/// Mission Control), pressed for the user. When it has no keys, which is how
/// macOS comes, it's given some for a moment, then put back as it was.
/// From MTMR 0.29 (jerry-yyy).
enum FocusHotKey {
    struct Binding: Equatable {
        var character: UInt16
        var keyCode: UInt16
        var modifiers: UInt32

        static let noKey: UInt16 = 0xFFFF
        /// F19 with every modifier (and fn, which F-keys need): nothing uses it.
        static let temporary = Binding(character: 0xFFFF, keyCode: 80, modifiers: 0x80_0000 | 0x1E_0000)
    }

    /// What pressing it needs of macOS; the tests bring their own.
    struct System {
        var binding: () -> Binding?
        var isEnabled: () -> Bool
        var bind: (Binding) -> Bool
        var enable: (Bool) -> Bool
        var post: (Binding) -> Void
        /// Gives macOS time to see the keys before they're unbound.
        var wait: () -> Void
    }

    /// False if macOS won't let it.
    static func press() -> Bool {
        windowServer.map(press(with:)) ?? false
    }

    static func press(with system: System) -> Bool {
        guard let original = system.binding() else { return false }
        let wasEnabled = system.isEnabled()
        if wasEnabled, original.keyCode != Binding.noKey {
            system.post(original)
            return true
        }
        defer {
            _ = system.bind(original)
            _ = system.enable(wasEnabled)
        }
        guard system.bind(.temporary), system.enable(true) else { return false }
        system.post(.temporary)
        system.wait()
        return true
    }

    // MARK: The window server's symbolic hot keys (private)

    private typealias IsEnabled = @convention(c) (Int32) -> Bool
    private typealias SetEnabled = @convention(c) (Int32, Bool) -> Int32
    private typealias GetValue = @convention(c) (Int32, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt32>) -> Int32
    private typealias SetValue = @convention(c) (Int32, UInt16, UInt16, UInt32) -> Int32

    private static let windowServer: System? = {
        let id: Int32 = 175 // Turn Do Not Disturb On/Off
        let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        guard let isEnabled = dlsym(handle, "CGSIsSymbolicHotKeyEnabled").map({ unsafeBitCast($0, to: IsEnabled.self) }),
              let setEnabled = dlsym(handle, "CGSSetSymbolicHotKeyEnabled").map({ unsafeBitCast($0, to: SetEnabled.self) }),
              let getValue = dlsym(handle, "CGSGetSymbolicHotKeyValue").map({ unsafeBitCast($0, to: GetValue.self) }),
              let setValue = dlsym(handle, "CGSSetSymbolicHotKeyValue").map({ unsafeBitCast($0, to: SetValue.self) }) else { return nil }
        return System(
            binding: {
                var binding = Binding(character: 0, keyCode: Binding.noKey, modifiers: 0)
                return getValue(id, &binding.character, &binding.keyCode, &binding.modifiers) == 0 ? binding : nil
            },
            isEnabled: { isEnabled(id) },
            bind: { setValue(id, $0.character, $0.keyCode, $0.modifiers) == 0 },
            enable: { setEnabled(id, $0) == 0 },
            post: { binding in
                let source = CGEventSource(stateID: .hidSystemState)
                for down in [true, false] {
                    let event = CGEvent(keyboardEventSource: source, virtualKey: binding.keyCode, keyDown: down)
                    event?.flags = CGEventFlags(rawValue: UInt64(binding.modifiers))
                    event?.post(tap: .cghidEventTap)
                }
            },
            wait: { Thread.sleep(forTimeInterval: 0.15) }
        )
    }()
}
