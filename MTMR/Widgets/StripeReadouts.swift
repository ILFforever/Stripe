//
//  StripeReadouts.swift
//  Stripe
//
//  Pieces the Stripe designs of readouts share: two small lines stacked beside
//  a figure (a clock's day and date, the weather's high and low), and a
//  little bar meter (CPU), as inline pictures in a key's title, so the key lays
//  them out like any other title. Also the shapes widgets and panels draw alike:
//  a thin bar and a ring that fill, a bold line over a dim one, tinted symbols.
//

import AppKit

enum StripeReadout {
    static let figureFont = NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
    static let smallFont = NSFont.systemFont(ofSize: 9, weight: .medium)
    static let dim = NSColor(white: 1, alpha: 0.55)
    /// The unfilled part of a bar or ring.
    static let track = Theme.stripe.chrome.track

    /// A figure in the readouts' bold style.
    static func figure(_ text: String, color: NSColor = .white) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: figureFont, .foregroundColor: color])
    }

    /// Text in the readouts' small, dim style.
    static func small(_ text: String, color: NSColor = dim) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: smallFont, .foregroundColor: color])
    }

    /// Two small lines, one over the other, as an inline picture centered on the
    /// line it sits in.
    static func stacked(_ top: NSAttributedString, _ bottom: NSAttributedString) -> NSAttributedString {
        let lineHeight: CGFloat = 10.5
        let width = ceil(max(top.size().width, bottom.size().width))
        let size = NSSize(width: width, height: lineHeight * 2)
        let image = NSImage(size: size, flipped: true) { _ in
            top.draw(at: NSPoint(x: 0, y: -0.5))
            bottom.draw(at: NSPoint(x: 0, y: lineHeight - 0.5))
            return true
        }
        image.accessibilityDescription = "\(top.string), \(bottom.string)"
        return attachment(image, size: size)
    }

    /// Four bars rising in height, filled up to `percent`, in `color`.
    static func meter(_ percent: Double, color: NSColor) -> NSAttributedString {
        let size = NSSize(width: 4 * 3 + 3 * 1.5, height: 13)
        let lit = Int((min(max(percent, 0), 100) / 25).rounded(.up))
        let image = NSImage(size: size, flipped: false) { _ in
            for bar in 0 ..< 4 {
                let height = size.height * CGFloat(bar + 1) / 4
                let rect = NSRect(x: CGFloat(bar) * 4.5, y: 0, width: 3, height: height)
                (bar < max(lit, 1) ? color : track).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 1, yRadius: 1).fill()
            }
            return true
        }
        return attachment(image, size: size)
    }

    /// A gap of `width` points in a title.
    static func gap(_ width: CGFloat) -> NSAttributedString {
        NSAttributedString(string: " ", attributes: [.font: NSFont.systemFont(ofSize: 15), .kern: width - 4])
    }

    /// `image` as an inline picture, centered on the figures' line.
    static func attachment(_ image: NSImage, size: NSSize) -> NSAttributedString {
        let attachment = NSTextAttachment()
        attachment.image = image
        // Centered on the figures' line.
        attachment.bounds = NSRect(x: 0, y: (figureFont.capHeight - size.height) / 2, width: size.width, height: size.height)
        return NSAttributedString(attachment: attachment)
    }

    /// `image` in a title, `y` points above the baseline.
    static func inline(_ image: NSImage, y: CGFloat) -> NSAttributedString {
        let attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = NSRect(x: 0, y: y, width: image.size.width, height: image.size.height)
        return NSAttributedString(attachment: attachment)
    }

    /// A bold line over a smaller dim one (left out when empty), the lines
    /// `lineHeight` apart so both sit clear of the key's top and bottom edges.
    static func twoLines(_ top: String, _ bottom: String, topFont: NSFont = .systemFont(ofSize: 11, weight: .semibold),
                         bottomFont: NSFont, topColor: NSColor = .white, bottomColor: NSColor = dim,
                         lineHeight: CGFloat = 12) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = lineHeight
        paragraph.maximumLineHeight = lineHeight
        let text = NSMutableAttributedString(string: top, attributes: [
            .font: topFont, .foregroundColor: topColor, .paragraphStyle: paragraph,
        ])
        if !bottom.isEmpty {
            text.append(NSAttributedString(string: "\n" + bottom, attributes: [
                .font: bottomFont, .foregroundColor: bottomColor, .paragraphStyle: paragraph,
            ]))
        }
        return text
    }

    /// Draws a round-ended bar filled to `fraction` (0...1) in `color`.
    /// `least`: the shortest a fill above zero gets, so a little still shows.
    static func drawBar(in rect: NSRect, fraction: CGFloat, color: NSColor, track: NSColor = track, least: CGFloat = 0) {
        let radius = rect.height / 2
        track.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        guard fraction > 0 else { return }
        var filled = rect
        filled.size.width = max(least, rect.width * min(fraction, 1))
        color.setFill()
        NSBezierPath(roundedRect: filled, xRadius: radius, yRadius: radius).fill()
    }

    /// Draws a ring along `circle`, filled clockwise from the top to `fraction` (0...1)
    /// in `color`. `least`: the smallest share a fill above zero gets.
    static func drawRing(in circle: NSRect, lineWidth: CGFloat, fraction: CGFloat, color: NSColor, track: NSColor = track,
                         least: CGFloat = 0) {
        let base = NSBezierPath(ovalIn: circle)
        base.lineWidth = lineWidth
        track.setStroke()
        base.stroke()
        guard fraction > 0 else { return }
        let arc = NSBezierPath()
        arc.appendArc(withCenter: NSPoint(x: circle.midX, y: circle.midY), radius: circle.width / 2, startAngle: 90,
                      endAngle: 90 - 360 * min(max(fraction, least), 1), clockwise: true)
        arc.lineWidth = lineWidth
        arc.lineCapStyle = .round
        color.setStroke()
        arc.stroke()
    }

    /// A key-sized ring emptying as a countdown runs (Timer, Pomodoro).
    static func countdownRing(remaining: Double, color: NSColor, track: NSColor = track) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            drawRing(in: rect.insetBy(dx: 1.5, dy: 1.5), lineWidth: 2.4, fraction: CGFloat(remaining), color: color, track: track)
            return true
        }
        image.isTemplate = false
        return image
    }

    /// Colors by load, as the CPU readout uses them: white, yellow when busy, orange when heavy.
    static func loadColor(_ percent: Double) -> NSColor {
        percent > 70 ? Accent.orange
            : percent > 30 ? Accent.yellow : .white
    }
}

extension NSImage {
    /// An SF Symbol at a text size, in `color` if given. (The bar ignores a view's tint, so icons are colored themselves.)
    static func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor? = nil,
                       description: String? = nil) -> NSImage? {
        var configuration = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
        if let color = color { configuration = configuration.applying(NSImage.SymbolConfiguration(paletteColors: [color])) }
        return NSImage(systemSymbolName: name, accessibilityDescription: description)?.withSymbolConfiguration(configuration)
    }
}
