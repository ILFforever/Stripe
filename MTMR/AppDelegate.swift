//
//  AppDelegate.swift
//  MTMR
//
//  Created by Anton Palgunov on 16/03/2018.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//

import Cocoa

class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength) // the STR mark is wider than square

    private var fileSystemSource: DispatchSourceFileSystemObject?

    func applicationDidFinishLaunching(_: Notification) {
        // Starts watching for the displays sleeping, so readouts pause from the first time.
        _ = BarActivity.shared
        // Checked quietly; the prompt comes only when a key-simulating button is used.
        NSLog("Stripe: Accessibility permission \(AccessibilityPermission.isGranted ? "granted" : "not granted yet")")

        TouchBarController.shared.setupControlStripPresence()

        if let button = statusItem.button {
            button.image = #imageLiteral(resourceName: "StatusImage")
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        }
        createMenu()

        reloadOnDefaultConfigChanged()
        DebugHooks.installIfRequested()
    }

    func applicationWillTerminate(_: Notification) {}

    /// Clicking the Dock icon (there's one while Settings is open, even minimized) brings it forward.
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { SettingsWindowController.shared.show() }
        return true
    }

    @objc func requestAccessibility(_: Any?) {
        AccessibilityPermission.request()
    }

    @objc func openSettings(_: Any?) {
        SettingsWindowController.shared.show()
    }

    @objc func openPreferences(_: Any?) {
        let task = Process()
        task.launchPath = "/usr/bin/open"
        task.arguments = [standardConfigPath]
        task.launch()
    }

    @objc func toggleControlStrip(_ item: NSMenuItem) {
        item.state = item.state == .on ? .off : .on
        AppSettings.showControlStripState = item.state == .off
        TouchBarController.shared.resetControlStrip()
    }

    @objc func toggleBlackListedApp(_: Any?) {
        if let appIdentifier = TouchBarController.shared.frontmostApplicationIdentifier {
            if let index = TouchBarController.shared.blacklistAppIdentifiers.firstIndex(of: appIdentifier) {
                TouchBarController.shared.blacklistAppIdentifiers.remove(at: index)
            } else {
                TouchBarController.shared.blacklistAppIdentifiers.append(appIdentifier)
            }
            
            AppSettings.blacklistedAppIds = TouchBarController.shared.blacklistAppIdentifiers
            TouchBarController.shared.updateActiveApp()
        }
    }

    @objc func toggleHapticFeedback(_ item: NSMenuItem) {
        item.state = item.state == .on ? .off : .on
        AppSettings.hapticFeedbackState = item.state == .on
    }

    @objc func toggleMultitouch(_ item: NSMenuItem) {
        item.state = item.state == .on ? .off : .on
        AppSettings.multitouchGestures = item.state == .on
        TouchBarController.shared.basicView?.legacyGesturesEnabled = item.state == .on
    }

    @objc func openPreset(_: Any?) {
        let dialog = NSOpenPanel()

        dialog.title = "Choose a items.json file"
        dialog.showsResizeIndicator = true
        dialog.showsHiddenFiles = true
        dialog.canChooseDirectories = false
        dialog.canCreateDirectories = false
        dialog.allowsMultipleSelection = false
        dialog.allowedFileTypes = ["json"]
        dialog.directoryURL = NSURL.fileURL(withPath: appSupportDirectory, isDirectory: true)

        if dialog.runModal() == .OK, let path = dialog.url?.path {
            TouchBarController.shared.reloadPreset(path: path)
        }
    }

    @objc func toggleStartAtLogin(_: Any?) {
        LaunchAtLoginController().setLaunchAtLogin(!LaunchAtLoginController().launchAtLogin, for: NSURL.fileURL(withPath: Bundle.main.bundlePath))
        createMenu()
    }

    /// The menu is rebuilt each time it opens (menuNeedsUpdate), so the current
    /// app's name and the Accessibility status are always up to date.
    func createMenu() {
        let menu = NSMenu()
        menu.delegate = self
        statusMenu = menu
    }

    private var statusMenu = NSMenu()

    /// Opens the menu ourselves instead of through statusItem.menu. On macOS 26
    /// Control Center draws the menu bar icons, and the frame AppKit keeps for
    /// our item can go stale (seen after the displays changed since launch:
    /// the item drawn at x 1403, its window still at 1876), so AppKit's menu
    /// opened far off to the right. When the click isn't over the item's own
    /// window, the menu opens under the pointer instead.
    @objc func statusItemClicked(_ sender: NSStatusBarButton) {
        let mouse = NSEvent.mouseLocation
        let itemFrame = sender.window?.frame ?? .zero
        sender.highlight(true)
        defer { sender.highlight(false) }
        let onItem = itemFrame.insetBy(dx: -2, dy: -2).contains(mouse)
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let top = screen?.visibleFrame.maxY ?? mouse.y
        let left = onItem ? itemFrame.minX : mouse.x - itemFrame.width / 2
        statusMenu.popUp(positioning: nil, at: NSPoint(x: left, y: top - 4), in: nil)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        // No icons: macOS 26 adds one to Quit by itself, and that's enough.
        menu.addItem(withTitle: "\(Brand.name) Settings…", action: #selector(openSettings(_:)), keyEquivalent: ",")
        let openAtLogin = NSMenuItem(title: "Open at Login", action: #selector(toggleStartAtLogin(_:)), keyEquivalent: "")
        openAtLogin.state = LaunchAtLoginController().launchAtLogin ? .on : .off
        menu.addItem(openAtLogin)

        if !AccessibilityPermission.isGranted {
            let allow = NSMenuItem(title: "Allow Accessibility for Media Keys…", action: #selector(requestAccessibility(_:)), keyEquivalent: "")
            menu.addItem(allow)
        }

        // Hiding the bar for the app in front, named so it's clear what it does.
        if let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier != Bundle.main.bundleIdentifier,
           let name = app.localizedName {
            menu.addItem(.separator())
            let hide = NSMenuItem(title: "Hide \(Brand.name) for \u{201C}\(name)\u{201D}", action: #selector(toggleBlackListedApp(_:)), keyEquivalent: "")
            hide.state = TouchBarController.shared.blacklistAppIdentifiers.contains(app.bundleIdentifier ?? "") ? .on : .off
            menu.addItem(hide)
        }

        menu.addItem(.separator())

        let options = NSMenu()
        let haptics = options.addItem(withTitle: "Haptic Feedback", action: #selector(toggleHapticFeedback(_:)), keyEquivalent: "")
        haptics.state = AppSettings.hapticFeedbackState ? .on : .off
        let controlStrip = options.addItem(withTitle: "Hide Control Strip", action: #selector(toggleControlStrip(_:)), keyEquivalent: "")
        controlStrip.state = AppSettings.showControlStripState ? .off : .on
        let gestures = options.addItem(withTitle: "Volume & Brightness Gestures", action: #selector(toggleMultitouch(_:)), keyEquivalent: "")
        gestures.state = AppSettings.multitouchGestures ? .on : .off
        let optionsItem = menu.addItem(withTitle: "Options", action: nil, keyEquivalent: "")
        optionsItem.submenu = options

        let advanced = NSMenu()
        advanced.addItem(withTitle: "Edit JSON…", action: #selector(openPreferences(_:)), keyEquivalent: "")
        advanced.addItem(withTitle: "Open Preset File…", action: #selector(openPreset(_:)), keyEquivalent: "")
        let advancedItem = menu.addItem(withTitle: "Advanced", action: nil, keyEquivalent: "")
        advancedItem.submenu = advanced

        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit \(Brand.name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    /// Reloads the bar when items.json changes on disk (e.g. "Edit JSON…").
    func reloadOnDefaultConfigChanged() {
        watchConfigFile()
    }

    /// Watches items.json itself. Editors that save by replacing the file (most
    /// do, atomically) leave the watched file deleted or renamed, after which it
    /// never changes again; so on those events the new file is watched instead.
    private func watchConfigFile() {
        fileSystemSource?.cancel()
        fileSystemSource = nil
        let path = standardConfigPath
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else {
            // Not there (mid-replace, or not created yet): look again shortly.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.watchConfigFile() }
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .delete, .rename],
                                                               queue: DispatchQueue(label: "DefaultConfigChanged"))
        source.setEventHandler { [weak self, weak source] in
            let events = source?.data ?? []
            DispatchQueue.main.async {
                if !events.isDisjoint(with: [.delete, .rename]) {
                    // The replacement is usually in place by now; give it a moment anyway.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self?.watchConfigFile() }
                }
                guard Date() > TouchBarController.shared.ignoreFileWatcherUntil else { return }
                TouchBarController.shared.reloadPreset(path: path)
            }
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()
        fileSystemSource = source
    }
}
