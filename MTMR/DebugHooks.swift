//
//  DebugHooks.swift
//  Stripe
//
//  Lets a developer drive the bar without touching it (e.g. when working on a
//  headless Mac, paired with `screencapture -b` to see the result). Only active
//  when launched with STRIPE_DEBUG=1:
//
//    open --env STRIPE_DEBUG=1 build/Stripe.app
//    swift -e 'import Foundation; DistributedNotificationCenter.default().postNotificationName(.init("com.ilfforever.stripe.debug"), object: "popover", deliverImmediately: true)'
//
//  Commands: "performance [cpu|gpu]" (open that performance page), "back" (close an open
//  panel as its back chevron does; bar switches are traced to the log), "popover" (expand the first popover), "group" (open the first group),
//  "dismiss" (return to the main bar), "settings" (open the editor window),
//  "select N" (select the Nth top-level item in the editor), "tap NAME" (tap the
//  first item whose identifier contains NAME, e.g. "tap battery"), "press NAME"
//  (hold down the first button whose identifier or title contains NAME, to see
//  its pressed color), "release" (let go of every held button), "battery" (open
//  the battery panel; "battery left" puts its back chevron on the left), "claude"
//  (open the Claude panel; "claude commands" / "claude stats" on that page;
//  "claude waiting" / "working" / "done" / "idle" plays that mood for a while;
//  "claude cli" / "claude desktop" picks whose plan usage Stats shows).
//

import Cocoa
import SwiftUI
import os

enum DebugHooks {
    private static let logger = Logger(subsystem: "com.ilfforever.stripe", category: "debug")

    /// Debug output: to the system log (where `build-support/stripe-debug log`
    /// reads it, however Stripe was launched) and to stderr.
    static func log(_ message: String) {
        logger.notice("\(message, privacy: .public)")
        FileHandle.standardError.write((message + "\n").data(using: .utf8) ?? Data())
    }
    static let notification = Notification.Name("com.ilfforever.stripe.debug")

    /// With debug on: logs `what` and the three callers above it.
    static func trace(_ what: String) {
        guard isEnabled else { return }
        let callers = Thread.callStackSymbols.dropFirst(2).prefix(3).map { line in
            line.split(separator: " ", omittingEmptySubsequences: true).dropFirst(3).prefix(1).joined()
        }
        log("Stripe trace: \(what) <- \(callers.joined(separator: " <- "))")
    }

    /// Launched with STRIPE_DEBUG=1: debug commands, and extra logging (e.g. each touch on a deck).
    static let isEnabled = ProcessInfo.processInfo.environment["STRIPE_DEBUG"] == "1"

    static func installIfRequested() {
        guard isEnabled else { return }
        log("Stripe debug hooks enabled")
        DistributedNotificationCenter.default().addObserver(forName: notification, object: nil, queue: .main) { note in
            handle(command: note.object as? String ?? "")
        }
    }

    private static func handle(command: String) {
        let items = TouchBarController.shared.items.values
        log("Stripe debug command: \(command)")
        switch command {
        case "popover":
            (items.first { $0 is PopoverBarItem } as? PopoverBarItem)?.expand()
        case "group":
            (items.first { $0 is GroupBarItem } as? GroupBarItem)?.open()
        // Every cards slot on the bar moves together, so one screenshot covers several decks.
        case "cards next", "cards prev":
            for case let cards as CardsBarItem in items { cards.advance(command == "cards next" ? 1 : -1) }
        case let command where command.hasPrefix("cards drag "):
            // Hold the cards slots mid-drag, to screenshot the in-between look.
            if let points = Double(command.dropFirst("cards drag ".count)) {
                for case let cards as CardsBarItem in items { cards.drag(to: CGFloat(points)) }
            }
        case let command where command.hasPrefix("cards swipe "):
            // "cards swipe DX DY [SECONDS] [X]": a finger moving DX across and DY up (points)
            // over SECONDS (0.2 by default), starting X points into each deck (its middle by
            // default), through the same touch handling as a real one.
            let numbers = command.dropFirst("cards swipe ".count).split(separator: " ").compactMap { Double($0) }
            if numbers.count >= 2 {
                let duration = numbers.count > 2 ? numbers[2] : 0.2
                let x = numbers.count > 3 ? CGFloat(numbers[3]) : nil
                for case let cards as CardsBarItem in items {
                    cards.swipe(by: CGVector(dx: numbers[0], dy: numbers[1]), duration: duration, from: x)
                }
            }
        case "cards state":
            for case let cards as CardsBarItem in items { cards.logState() }
        case "cards release":
            for case let cards as CardsBarItem in items { cards.release() }
        case "settings":
            SettingsWindowController.shared.show()
        case "settings close":
            SettingsWindowController.shared.close()
        case let command where command.hasPrefix("background"):
            // Trying out bar backgrounds: "background color|gradient|pattern|video <path>|none".
            let parts = command.split(separator: " ", maxSplits: 2).map(String.init)
            let background: BarBackground
            switch parts.count > 1 ? parts[1] : "none" {
            case "color": background = .color(NSColor(srgbRed: 0.10, green: 0.14, blue: 0.30, alpha: 1))
            case "gradient": background = .gradient([NSColor(srgbRed: 0.35, green: 0.10, blue: 0.45, alpha: 1),
                                                     NSColor(srgbRed: 0.05, green: 0.20, blue: 0.40, alpha: 1)])
            case "pattern": background = .pattern(BarPattern(rawValue: parts.count > 2 ? parts[2] : "") ?? .stripes, [])
            case "video" where parts.count > 2: background = .video(URL(fileURLWithPath: parts[2]))
            default: background = .none
            }
            TouchBarController.shared.basicView?.background?.background = background
        case let command where command.hasPrefix("timer "):
            // "timer 300" starts a 300-second countdown; "timer stopwatch" the stopwatch.
            let argument = String(command.dropFirst(6))
            if argument == "stopwatch" { TimerClock.shared.startStopwatch() } else if let seconds = Double(argument) { TimerClock.shared.start(seconds: seconds) }
        case "back":
            // Closes the open panel the way its back chevron does.
            PerformancePanel.shared.close()
            ChoiceBar.closeShown()
        case let command where command.hasPrefix("choose "):
            // "choose 2": taps the open panel's second tile.
            if let index = Int(command.dropFirst(7)) { ChoiceBar.chooseShown(index) }
        case let page where page.hasPrefix("performance"):
            // "performance", "performance cpu" or "performance gpu": opens that page.
            let kind = PerformancePanelOptions.Kind(rawValue: String(page.dropFirst(12))) ?? .unified
            PerformancePanel.shared.open(options: PerformancePanelOptions(kind: kind, closeSide: .right))
        case let pane where pane.hasPrefix("pane "):
            // "pane library", "pane outline" or "pane bars": the left pane's tab.
            SettingsWindowController.shared.session.leftPane = String(pane.dropFirst(5))
        case "select bar", "select background":
            SettingsWindowController.shared.session.barPanel = .background
        case "select theme":
            SettingsWindowController.shared.session.barPanel = .theme
        case let select where select.hasPrefix("select "):
            // "select 3" selects the 4th top-level item in the editor; "select 3.1"
            // the 2nd item inside it (a folder, group or popover), and so on.
            let editor = SettingsWindowController.shared
            var list = editor.document.items
            var found: EditorItem?
            for part in select.dropFirst(7).split(separator: ".") {
                guard let index = Int(part), list.indices.contains(index) else { found = nil; break }
                found = list[index]
                list = found?.children ?? []
            }
            if let item = found { editor.session.selection = item.id }
        case let pane where pane.hasPrefix("pane "):
            // "pane outline" or "pane library" switches the editor's left pane.
            SettingsWindowController.shared.session.leftPane = String(pane.dropFirst(5))
        case let search where search.hasPrefix("search "):
            // "search vol" types into the editor's sidebar search.
            SettingsWindowController.shared.session.search = String(search.dropFirst(7))
        case let tap where tap.hasPrefix("tap "):
            // "tap battery" taps the first item whose identifier contains "battery".
            let name = tap.dropFirst(4).lowercased()
            // Items on the bar, then items on cards.
            let all = Array(TouchBarController.shared.items.values)
                + TouchBarController.shared.items.values.compactMap { $0 as? CardsBarItem }.flatMap { $0.cardItems }
            let match = all.first { $0.identifier.rawValue.lowercased().contains(name) } as? CustomButtonTouchBarItem
            match?.callActions(for: .singleTap)
        case let gesture where gesture.hasPrefix("double ") || gesture.hasPrefix("hold "):
            // "double music" and "hold music" run the first matching item's double tap or long tap actions.
            let isDouble = gesture.hasPrefix("double ")
            let name = gesture.dropFirst(isDouble ? 7 : 5).lowercased()
            let match = TouchBarController.shared.items
                .first { $0.key.rawValue.lowercased().contains(name) }?.value as? CustomButtonTouchBarItem
            match?.callActions(for: isDouble ? .doubleTap : .longTap)
        case let press where press.hasPrefix("press "):
            let name = press.dropFirst(6).lowercased()
            let match = TouchBarController.shared.items.first { identifier, item in
                identifier.rawValue.lowercased().contains(name)
                    || ((item as? CustomButtonTouchBarItem)?.title.lowercased().contains(name) ?? false)
            }?.value as? CustomButtonTouchBarItem
            match?.isPressed = true
        case "release":
            for case let item as CustomButtonTouchBarItem in items {
                item.isPressed = false
            }
        case "battery", "battery left":
            // With the battery item's own settings when it's on the bar.
            var options = (items.first { $0 is BatteryBarItem } as? BatteryBarItem)?.panelOptions ?? BatteryPanelOptions()
            if command == "battery left" { options.closeSide = .left }
            BatteryPanel.shared.open(options: options)
        case let network where network == "network" || network.hasPrefix("network "):
            // With the network item's own settings when it's on the bar; "network all" shows every
            // tile, "network offline|weak|wired" pretends, "network off" closes it.
            var options = (items.first { $0 is NetworkBarItem } as? NetworkBarItem)?.panelOptions ?? NetworkPanelOptions()
            let arg = String(network.dropFirst(8))
            if arg == "off" { return NetworkPanel.shared.close() }
            if arg == "all" { options.tiles = Set(NetworkPanelOptions.Tile.allCases) }
            if arg == "signal" { options.graphShows = .signal }
            NetworkStats.shared.pretend = arg
            NetworkPanel.shared.open(options: options)
        case let picker where picker.hasPrefix("picker"):
            // "picker [search]": the Add Item picker in a window of its own, for a screenshot.
            let window = NSPanel(contentRect: NSRect(x: 200, y: 300, width: 300, height: 420),
                                 styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Add Item"
            window.contentView = NSHostingView(rootView: AddItemPicker(initialQuery: String(picker.dropFirst(7))) { type in
                log("picked \(type)")
            })
            window.isReleasedWhenClosed = false
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        case "claude":
            ClaudePanel.shared.open(options: ClaudeOptions(), side: .right)
        case let claude where claude.hasPrefix("claude "):
            // "claude waiting|working|done|idle": play that mood, as Claude Buddy's Preview menu does;
            // "claude commands|stats|status" opens the panel on that page.
            let arg = String(claude.dropFirst(7))
            if let source = ClaudeUsageSource(rawValue: arg) {
                // "claude cli" / "claude desktop": whose plan usage Stats shows.
                ClaudeUsageSource.current = source
            } else if let mood = ClaudeMood(rawValue: arg) {
                ClaudeStatusModel.shared.startPreview(mood)
            } else {
                ClaudePanel.shared.open(options: ClaudeOptions(), side: .right)
                ClaudePanel.shared.show(page: arg == "commands" ? .commands : arg == "stats" ? .stats : .status)
            }
        case let add where add.hasPrefix("add "):
            // "add cpu", or "add saved:<id>" for a My Items entry: adds it to the end of the center, as a double-click in the library does.
            let editor = SettingsWindowController.shared
            let item = ItemCatalog.newItem(String(add.dropFirst(4)), align: "center", document: editor.document)
            editor.document.place(item, align: "center", at: .max)
            editor.session.selection = item.id
        case let tab where tab.hasPrefix("tab "):
            // "tab style" shows the editor's Style tab (item, style, behavior, advanced).
            UserDefaults.standard.set(String(tab.dropFirst(4)), forKey: "inspector.tab")
        case let command where command.hasPrefix("preset "):
            // "preset <path>" shows that preset without changing items.json.
            TouchBarController.shared.reloadPreset(path: String(command.dropFirst(7)))
        case let command where command.hasPrefix("group "):
            // "group <title>" opens the folder with that title.
            let title = String(command.dropFirst(6))
            (items.first { ($0 as? GroupBarItem)?.title == title } as? GroupBarItem)?.open()
        case "dismiss":
            for case let item as PopoverBarItem in items {
                item.collapse()
            }
            TouchBarController.shared.restoreMainBar()
        default:
            log("Stripe debug: unknown command \(command)")
        }
    }
}
