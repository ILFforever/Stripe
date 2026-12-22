//
//  UpNextScrubberTouchBarItems.swift
//  MTMR
//
//  Created by Connor Meehan on 13/7/20.
//  Copyright © 2020 Anton Palgunov. All rights reserved.
//
//  The next calendar events, side by side; tapping one opens Calendar. Empty
//  without calendar access or with nothing coming up.
//
//    { "type": "upnext", "from": 0, "to": 12, "maxToShow": 3, "autoResize": false }
//
//  "from" and "to": how many hours from now to look for events between.
//  "autoResize": as wide as its events, rather than scrolling in the room it's given.
//

import Foundation
import EventKit

class UpNextScrubberTouchBarItem: NSCustomTouchBarItem, TearDownable {
    /// The look it was built with (the items it makes later are drawn in it).
    private let theme = Theme.current

    // Dependencies
    private static let queue = DispatchQueue(label: "com.ilfforever.stripe.upNext", qos: .utility)
    private let scrollView = NSScrollView()
    private let activity: NSBackgroundActivityScheduler // Update scheduler
    private var eventSources : [IUpNextSource] = []
    private var items: [UpNextItem] = []

    // Settings
    private let futureSearchCutoff: Double
    private let pastSearchCutoff: Double
    private let maxToShow: Int
    private var widthConstraint: NSLayoutConstraint?
    private let autoResize: Bool

    /// - Parameters:
    ///   - identifier: Unique identifier of widget
    ///   - interval: Update view interval in seconds
    ///   - from: Relative to current time, how far back we search for events in hours
    ///   - to: Relative to current time, how far forward we search for events in hours
    ///   - maxToShow: how many events to show, at least one
    init(identifier: NSTouchBarItem.Identifier, interval: TimeInterval, from: Double, to: Double, maxToShow: Int, autoResize: Bool) {
        // Initialise member properties
        activity = NSBackgroundActivityScheduler(identifier: "\(identifier.rawValue).updateCheck")
        pastSearchCutoff = from * 3600
        futureSearchCutoff = to * 3600
        self.maxToShow = max(maxToShow, 1)
        self.autoResize = autoResize
        // Init super
        super.init(identifier: identifier)
        view = scrollView
        // Add event sources
        // Can optionally pass an update view callback to an event source to redraw element
        // Weakly, here and below: the item holds both, so strong captures kept it (and
        // its calendar observer and updates) alive after the bar replaced it.
        self.eventSources.append(UpNextCalenderSource(updateCallback: { [weak self] in self?.updateView() }))
        // Fallback interactivity via interval
        activity.interval = interval
        activity.repeats = true
        activity.qualityOfService = .utility
        activity.schedule { [weak self] (completion: NSBackgroundActivityScheduler.CompletionHandler) in
            self?.updateView()
            completion(NSBackgroundActivityScheduler.Result.finished)
        }
        updateView()
    }
    
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func tearDown() {
        activity.invalidate()
        eventSources.forEach { $0.stop() }
    }

    deinit {
        activity.invalidate()
    }
    
    /// Reads the calendar off the main thread (it can take a while), then shows the
    /// events on it. The scheduler and the event store call this from any thread.
    private func updateView() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let sources = self.eventSources.filter(\.hasPermission)
            let from = Date(timeIntervalSinceNow: self.pastSearchCutoff), to = Date(timeIntervalSinceNow: self.futureSearchCutoff)
            UpNextScrubberTouchBarItem.queue.async {
                let events = sources.flatMap { $0.getUpcomingEvents(dateLowerBounds: from, dateUpperBounds: to) }
                    .sorted { $0.startDate < $1.startDate }
                DispatchQueue.main.async { [weak self] in self?.show(events) }
            }
        }
    }

    private func show(_ events: [UpNextEventModel]) {
        items = events.prefix(maxToShow).map { event in
            let item = UpNextItem(event: event, stripe: theme.stripeWidgets)
            if !theme.stripeWidgets { item.backgroundColor = getBackgroundColor(startDate: event.startDate) }
            item.actions.append(ItemAction(trigger: .singleTap) { [weak self] in self?.switchToApp(event: event) })
            return item
        }
        reloadData()
        updateSize()
    }

    private func reloadData() {
        let stackView = NSStackView(views: items.compactMap { $0.view })
        stackView.spacing = 5
        stackView.orientation = .horizontal
        let visibleRect = self.scrollView.documentVisibleRect
        self.scrollView.documentView = stackView
        stackView.scroll(visibleRect.origin)
    }
    
    private func updateSize() {
        if self.autoResize {
            widthConstraint?.isActive = false
            let constraint = scrollView.widthAnchor.constraint(equalToConstant: scrollView.documentView?.fittingSize.width ?? 0)
            constraint.isActive = true
            widthConstraint = constraint
        }
    }

    private func switchToApp(event: UpNextEventModel) {
        let bundleIdentifier: String
        switch event.sourceType {
        case .iCalendar: bundleIdentifier = UpNextCalenderSource.bundleIdentifier
        }

        NSWorkspace.shared.launchApplication(withBundleIdentifier: bundleIdentifier, options: [.default], additionalEventParamDescriptor: nil, launchIdentifier: nil)

        // NB: if you can't open app which on another space, try to check mark
        // "When switching to an application, switch to a Space with open windows for the application"
        // in Mission control settings
    }

    
    private func getBackgroundColor(startDate: Date) -> NSColor {
        let distance = startDate.timeIntervalSinceReferenceDate/60 - Date().timeIntervalSinceReferenceDate/60 // Get time difference in minutes
        if (distance < 0 as TimeInterval) { // If it's in the past, draw as blue
            return NSColor.systemBlue
        } else if (distance < 30 as TimeInterval) { // Less than 30 minutes, backround is red
            return NSColor.systemRed
        }
        return NSColor.clear
    }
}

private final class UpNextItem: CustomButtonTouchBarItem {
    /// MTMR's time of day.
    private static let df: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    init(event: UpNextEventModel, stripe: Bool) {
        let identifier = UpNextItem.getIdentifier(event: event)
        let title = UpNextItem.getTitle(event: event)
        super.init(identifier: NSTouchBarItem.Identifier(rawValue: identifier), title: title)
        if stripe { showStripe(event) }
    }

    /// Stripe: a dot in the event's calendar color, its name in bold over when
    /// it starts ("in 12 min · 10:30"), orange once it's under half an hour away.
    private func showStripe(_ event: UpNextEventModel) {
        isBordered = false
        let dot = NSImage(size: NSSize(width: 9, height: 9), flipped: false) { rect in
            (event.color ?? .systemPurple).setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
        dot.isTemplate = false
        image = dot
        let minutes = Int((event.startDate.timeIntervalSinceNow / 60).rounded(.up))
        let time = DateFormatter.localizedString(from: event.startDate, dateStyle: .none, timeStyle: .short)
        let when: String
        if minutes <= 0 {
            when = "now · \(time)"
        } else if minutes < 60 {
            when = "in \(minutes) min · \(time)"
        } else {
            when = time
        }
        let soon = minutes > 0 && minutes < 30
        let name = event.title.count > 24 ? String(event.title.prefix(23)) + "…" : event.title
        attributedTitle = StripeReadout.twoLines(name, when, topFont: .systemFont(ofSize: 12, weight: .semibold), bottomFont: .systemFont(ofSize: 11),
                                                 bottomColor: soon ? Accent.orange : StripeReadout.dim, lineHeight: 13)
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private static func getTitle(event: UpNextEventModel) -> String {
        switch event.sourceType {
        case .iCalendar: return "🗓 \(event.title) - \(df.string(from: event.startDate)) "
        }
    }

    private static func getIdentifier(event: UpNextEventModel) -> String {
        switch event.sourceType {
        case .iCalendar: return "com.mtmr.iCalendarEvent." + event.title
        }
    }
}

enum UpNextSourceType {
    case iCalendar
}
    
// Model for events to be displayed in dock
struct UpNextEventModel {
    let title: String
    let startDate: Date
    let sourceType: UpNextSourceType
    /// The event's calendar color.
    var color: NSColor? = nil
}


// Interface for any event source
protocol IUpNextSource {
    static var bundleIdentifier: String { get }
    var hasPermission: Bool { get }
    
    init(updateCallback: @escaping () -> Void)
    func getUpcomingEvents(dateLowerBounds: Date, dateUpperBounds: Date) -> [UpNextEventModel]
    /// Stops listening for changes.
    func stop()
}

final class UpNextCalenderSource: IUpNextSource {
    static let bundleIdentifier: String = "com.apple.iCal"

    private(set) var hasPermission: Bool = false
    private let eventStore: EKEventStore
    private var updateCallback: () -> Void
    private var observer: NSObjectProtocol?
    
    required init(updateCallback: @escaping () -> Void = {}) {
        self.updateCallback = updateCallback
        eventStore = EKEventStore()
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: eventStore, queue: nil) {
            [weak self] _ in self?.updateCallback()
        }
        if EKEventStore.authorizationStatus(for: .event) != .authorized {
            eventStore.requestAccess(to: .event) { [weak self] granted, _ in
                guard let self = self else { return }
                self.hasPermission = granted
                self.updateCallback()
                if !granted { NSLog("Stripe: Up Next has no calendar access") }
            }
        } else {
            hasPermission = true
            updateCallback()
        }
    }

    func stop() {
        observer.map(NotificationCenter.default.removeObserver)
        observer = nil
        updateCallback = {}
    }

    func getUpcomingEvents(dateLowerBounds: Date, dateUpperBounds: Date) -> [UpNextEventModel] {
        let predicate = eventStore.predicateForEvents(withStart: dateLowerBounds, end: dateUpperBounds, calendars: eventStore.calendars(for: .event))
        return eventStore.events(matching: predicate).compactMap { event in
            guard let start = event.startDate else { return nil }
            return UpNextEventModel(title: event.title ?? "", startDate: start, sourceType: .iCalendar, color: event.calendar?.color)
        }
    }
}
