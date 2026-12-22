//
//  DarkModeBarItem.swift
//  MTMR
//
//  Dark Mode, on or off. Switching it goes through System Events, which macOS
//  asks to allow the first time.
//
//    { "type": "darkMode" }
//

import AppKit

class DarkModeBarItem: CustomButtonTouchBarItem, TearDownable {
    static let identifier = "com.toxblh.mtmr.darkmode"

    override class var spokenName: String? { "Dark Mode" }

    private var timer: RepeatingTimer?
    /// The state last shown, so a check that finds nothing new redraws nothing.
    private var shownState: Bool?

    private var themeObserver: NSObjectProtocol?

    func tearDown() {
        timer?.invalidate()
        timer = nil
        themeObserver.map(DistributedNotificationCenter.default().removeObserver)
        themeObserver = nil
    }

    init(identifier: NSTouchBarItem.Identifier) {
        super.init(identifier: identifier, title: "")
        isBordered = false
        if !theme.stripeWidgets { setWidth(value: 24) } // MTMR's narrow key; Stripe sizes it like other keys

        actions.append(ItemAction(trigger: .singleTap) { [weak self] in self?.toggle() })

        // macOS announces appearance changes; the slow check is only a fallback.
        themeObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        }
        timer = RepeatingTimer(interval: 30, tolerance: 5) { [weak self] in self?.refresh() }

        refresh()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func toggle() {
        // Through System Events, which can take a second: off the main thread, so
        // the bar doesn't freeze meanwhile.
        let enable = !DarkMode.isEnabled
        DispatchQueue.appleScriptQueue.async { [weak self] in
            DarkMode.isEnabled = enable
            DispatchQueue.main.async { self?.refresh() }
        }
    }

    private func refresh() {
        // No new icon, which redraws the key, unless the state changed.
        let on = DarkMode.isEnabled
        guard on != shownState else { return }
        shownState = on
        if theme.stripeWidgets {
            if style.symbol == nil { image = stripeSymbol("circle.lefthalf.filled") }
        } else {
            image = on ? #imageLiteral(resourceName: "dark-mode-on") : #imageLiteral(resourceName: "dark-mode-off")
        }
        setBuiltInActive(on)
    }
}


struct DarkMode {
    private static let prefix = "tell application \"System Events\" to tell appearance preferences to"

    static var isEnabled: Bool {
        get {
            return UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        }
        set {
            toggle(force: newValue)
        }
    }

    static func toggle(force: Bool? = nil) {
        let value = force.map(String.init) ?? "not dark mode"
        _ = runAppleScript("\(prefix) set dark mode to \(value)")
    }
}

func runAppleScript(_ source: String) -> String? {
    return NSAppleScript(source: source)?.executeAndReturnError(nil).stringValue
}
