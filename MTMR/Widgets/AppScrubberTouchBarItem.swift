//
//  AppScrubberTouchBarItem.swift
//  MTMR
//
//  Created by Daniel Apatin on 18.04.2018.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//
//  The running apps and the ones kept in it, like the Dock. A tap switches to
//  an app, a hold keeps it (or lets it go), and a longer hold quits it.
//
//    { "type": "dock", "autoResize": true, "filter": "^(Safari|Mail)$" }
//
//  "filter": a regular expression app names must match. "autoResize": as wide
//  as its apps, rather than scrolling in the room it's given.
//

import Cocoa

class AppScrubberTouchBarItem: NSCustomTouchBarItem, TearDownable {
    private let scrollView = NSScrollView()
    /// With autoResize, the apps sit in a plain row instead, sized to fit them.
    /// A scroll view inside the bar's scrolling middle would take every swipe
    /// that lands on it, so the bar could never scroll back past it.
    private let row = NSView()
    private let autoResize: Bool
    private let filter: NSRegularExpression?
    /// The look it was built with, for the app keys it makes later.
    private let theme = Theme.current

    private var persistentAppIdentifiers: [String] = []
    private var runningAppsIdentifiers: [String] = []

    private var applications: [DockItem] = []
    private var items: [DockBarItem] = []

    init(identifier: NSTouchBarItem.Identifier, autoResize: Bool = false, filter: NSRegularExpression? = nil) {
        self.filter = filter
        self.autoResize = autoResize
        super.init(identifier: identifier)
        view = autoResize ? row : scrollView
        // Neither has a height of its own; inside a folder nothing else gives it one.
        view.heightAnchor.constraint(equalToConstant: ItemStyle.barHeight).isActive = true

        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(hardReloadItems), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(hardReloadItems), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(softReloadItems), name: NSWorkspace.didActivateApplicationNotification, object: nil)

        persistentAppIdentifiers = AppSettings.dockPersistentAppIds
        hardReloadItems()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func tearDown() {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    /// An app started or quit: the row again, with every app's key.
    @objc private func hardReloadItems() {
        applications = launchedApplications() + persistentApplications()
        reloadData()
        softReloadItems()
    }

    /// Another app came to the front: only the marks change.
    @objc private func softReloadItems() {
        let frontMostAppId = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let runningAppsIds = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        for barItem in items {
            let bundleId = barItem.dockItem.bundleIdentifier
            barItem.isRunning = runningAppsIds.contains(bundleId)
            barItem.isFrontmost = frontMostAppId == bundleId
        }
    }
    
    private func reloadData() {
        items = applications.map { self.createAppButton(for: $0) }
        let stackView = NSStackView(views: items.compactMap { $0.view })
        stackView.spacing = 1
        stackView.orientation = .horizontal
        if autoResize {
            row.subviews.forEach { $0.removeFromSuperview() }
            stackView.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(stackView)
            NSLayoutConstraint.activate([
                stackView.leadingAnchor.constraint(equalTo: row.leadingAnchor),
                stackView.trailingAnchor.constraint(equalTo: row.trailingAnchor),
                stackView.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            ])
            return
        }
        let visibleRect = self.scrollView.documentVisibleRect
        scrollView.documentView = stackView
        stackView.scroll(visibleRect.origin)
    }

    private func createAppButton(for app: DockItem) -> DockBarItem {
        let outer = Theme.building
        Theme.building = theme
        defer { Theme.building = outer }
        let item = DockBarItem(app)
        item.isBordered = false
        item.actions.append(contentsOf: [
            ItemAction(trigger: .singleTap) { [weak self] in
                self?.switchToApp(app: app)
            },
            ItemAction(trigger: .longTap) { [weak self] in
                self?.handleHalfLongPress(item: app)
            }
        ])
        item.killAppClosure = { [weak self] in self?.handleLongPress(item: app) }
        return item
    }
    
    private func switchToApp(app: DockItem) {
        if app.bundleIdentifier.contains("file://") {
            NSWorkspace.shared.openFile(app.bundleIdentifier.replacingOccurrences(of: "file://", with: ""))
        } else {
            NSWorkspace.shared.launchApplication(withBundleIdentifier: app.bundleIdentifier, options: [.default], additionalEventParamDescriptor: nil, launchIdentifier: nil)
        }
        softReloadItems()

        // NB: if you can't open app which on another space, try to check mark
        // "When switching to an application, switch to a Space with open windows for the application"
        // in Mission control settings
    }
    
    /// Quits the app, by force if it won't.
    private func handleLongPress(item: DockItem) {
        if let pid = item.pid, let app = NSRunningApplication(processIdentifier: pid) {
            if !app.terminate() {
                app.forceTerminate()
            }
            hardReloadItems()
        }
    }
    
    /// Keeps the app in the row when it isn't running, or stops keeping it.
    private func handleHalfLongPress(item: DockItem) {
        if let index = self.persistentAppIdentifiers.firstIndex(of: item.bundleIdentifier) {
            persistentAppIdentifiers.remove(at: index)
            hardReloadItems()
        } else {
            persistentAppIdentifiers.append(item.bundleIdentifier)
        }

        AppSettings.dockPersistentAppIds = persistentAppIdentifiers
    }
    
    private func launchedApplications() -> [DockItem] {
        runningAppsIdentifiers = []
        var returnable: [DockItem] = []
        for app in NSWorkspace.shared.runningApplications {
            guard app.activationPolicy == NSApplication.ActivationPolicy.regular else { continue }
            guard let bundleIdentifier = app.bundleIdentifier else { continue }
            // Stripe is a regular app only while Settings is open; it isn't one to switch to.
            guard bundleIdentifier != Bundle.main.bundleIdentifier else { continue }
            if let filter = self.filter,
                let name = app.localizedName,
                filter.numberOfMatches(in: name, options: [], range: NSRange(location: 0, length: name.count)) == 0 {
                continue
            }
            
            runningAppsIdentifiers.append(bundleIdentifier)

            let dockItem = DockItem(bundleIdentifier: bundleIdentifier, icon: app.icon ?? getIcon(forBundleIdentifier: bundleIdentifier), pid: app.processIdentifier)
            returnable.append(dockItem)
        }
        return returnable
    }

    private func getIcon(forBundleIdentifier bundleIdentifier: String) -> NSImage {
        if let appPath = NSWorkspace.shared.absolutePathForApplication(withBundleIdentifier: bundleIdentifier) {
            return NSWorkspace.shared.icon(forFile: appPath)
        }

        let genericIcon = NSImage(contentsOfFile: "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/GenericDocumentIcon.icns")
        return genericIcon ?? NSImage(size: .zero)
    }

    /// The kept apps that aren't running.
    private func persistentApplications() -> [DockItem] {
        persistentAppIdentifiers.filter { !runningAppsIdentifiers.contains($0) }.map {
            DockItem(bundleIdentifier: $0, icon: getIcon(forBundleIdentifier: $0), pid: nil)
        }
    }
}

struct DockItem {
    let bundleIdentifier: String
    let icon: NSImage
    /// Nil when it isn't running.
    let pid: pid_t?
}

private let iconWidth = 32.0
class DockBarItem: CustomButtonTouchBarItem {
    override var spokenLabel: String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: dockItem.bundleIdentifier)
            .map { FileManager.default.displayName(atPath: $0.path) } ?? dockItem.bundleIdentifier
    }
    override var spokenReading: String? { nil }
    override var spokenState: String? { isFrontmost ? "in front" : isRunning ? "running" : nil }

    private let dotView = NSView(frame: .zero)
    let dockItem: DockItem
    private lazy var killGestureRecognizer = LongPressGestureRecognizer(target: self, action: #selector(firePanGestureRecognizer))
    var killAppClosure: () -> Void = { }
    
    var isRunning = false {
        didSet {
            redrawDotView()
        }
    }
    
    var isFrontmost = false {
        didSet {
            redrawDotView()
        }
    }
    
    init(_ app: DockItem) {
        self.dockItem = app
        super.init(identifier: .init(app.bundleIdentifier), title: "")
        dotView.wantsLayer = true
        // Stripe: the frontmost app sits on a lit tile.
        if theme.stripeWidgets { style.activeBackground = theme.chrome.keyFill }

        image = app.icon
        image?.size = NSSize(width: iconWidth, height: iconWidth)

        killGestureRecognizer.allowedTouchTypes = .direct
        killGestureRecognizer.recognizeTimeout = 1.5
        killGestureRecognizer.minimumPressDuration = 1.5
        killGestureRecognizer.isEnabled = isRunning
        
        finishViewConfiguration = { [weak self] in
            guard let self = self else { return }
            self.dotView.layer?.cornerRadius = 1.5
            self.view.addSubview(self.dotView)
            self.redrawDotView()
            self.view.addGestureRecognizer(self.killGestureRecognizer)
        }
    }
    
    private func redrawDotView() {
        dotView.layer?.backgroundColor = isRunning ? NSColor.white.cgColor : NSColor.clear.cgColor
        if theme.stripeWidgets {
            // Stripe: a round dot under every running app, the frontmost one included.
            isActive = isFrontmost
            dotView.layer?.cornerRadius = 1.5
            dotView.frame.size = NSSize(width: 3, height: 3)
            dotView.setFrameOrigin(NSPoint(x: 18 - 1.5, y: iconWidth - 4))
            return
        }
        dotView.frame.size = NSSize(width: isFrontmost ? iconWidth - 14 : 3, height: 3)
        dotView.setFrameOrigin(NSPoint(x: 18.0 - Double(dotView.frame.size.width) / 2.0, y: iconWidth - 5))
    }
    
    @objc private func firePanGestureRecognizer() {
        self.killAppClosure()
    }
    
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
