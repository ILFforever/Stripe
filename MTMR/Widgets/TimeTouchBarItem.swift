//
//  TimeTouchBarItem.swift
//  MTMR
//
//  A clock. Stripe's design adds the day and date, small beside the time, when
//  the format doesn't show them.
//
//    { "type": "timeButton", "formatTemplate": "HH:mm", "locale": "en_GB", "timeZone": "UTC" }
//

import Cocoa

class TimeTouchBarItem: CustomButtonTouchBarItem, TearDownable {
    override class var spokenName: String? { "Clock" }

    private let dateFormatter = DateFormatter()
    private var timer: RepeatingTimer?

    init(identifier: NSTouchBarItem.Identifier, formatTemplate: String, timeZone: String? = nil, locale: String? = nil) {
        dateFormatter.dateFormat = formatTemplate
        if let locale = locale {
            dateFormatter.locale = Locale(identifier: locale)
        }
        if let abbr = timeZone {
            dateFormatter.timeZone = TimeZone(abbreviation: abbr)
        }
        super.init(identifier: identifier, title: " ")
        // On the second when the format shows seconds, else on the minute: a clock
        // without seconds used to wake the app (and redraw nothing) 60 times a minute.
        let interval: TimeInterval = TimeTouchBarItem.showsSeconds(formatTemplate) ? 1 : 60
        timer = RepeatingTimer(interval: interval, tolerance: interval == 1 ? 0.1 : 0.5, aligned: true) { [weak self] in
            self?.updateTime()
        }
        isBordered = false
        updateTime()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Stripe's clock: the time in bold with the day and date stacked small
    /// beside it, when the format doesn't already show the date.
    private lazy var showsDate: Bool = {
        let format = dateFormatter.dateFormat ?? ""
        return theme.stripeWidgets && !format.contains { "dEMyL".contains($0) }
    }()
    private let dayFormatter = TimeTouchBarItem.formatter("EEE")
    private let dateOnlyFormatter = TimeTouchBarItem.formatter("d MMM")

    private static func formatter(_ template: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter
    }

    private func updateTime() {
        let now = Date()
        guard showsDate else {
            title = dateFormatter.string(from: now)
            return
        }
        let text = NSMutableAttributedString(attributedString: StripeReadout.figure(dateFormatter.string(from: now)))
        text.append(StripeReadout.gap(6))
        text.append(StripeReadout.stacked(StripeReadout.small(dayFormatter.string(from: now)),
                                          StripeReadout.small(dateOnlyFormatter.string(from: now))))
        attributedTitle = text
    }

    func tearDown() {
        timer?.invalidate()
        timer = nil
    }

    /// Whether a date format shows seconds (or finer), outside 'quoted' text.
    static func showsSeconds(_ format: String) -> Bool {
        var quoted = false
        for character in format {
            if character == "'" {
                quoted.toggle()
            } else if !quoted, "sSA".contains(character) {
                return true
            }
        }
        return false
    }
}
