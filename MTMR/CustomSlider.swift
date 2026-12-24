//
//  CustomSlider.swift
//  MTMR
//
//  Created by Anton Palgunov on 15/04/2018.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//

import AppKit

class CustomSliderCell: NSSliderCell {
    var knobImage: NSImage!
    private var _currentKnobRect: NSRect!
    private var _barRect: NSRect!

    required init(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
    }

    override init() {
        super.init()
    }

    init(knob: NSImage?) {
        knobImage = knob
        super.init()
    }

    override func drawKnob(_ knobRect: NSRect) {
        if knobImage == nil {
            super.drawKnob(knobRect)
            return
        }

        _currentKnobRect = knobRect
        drawBar(inside: _barRect, flipped: true)

        let x = (knobRect.origin.x * (_barRect.size.width - (knobImage.size.width - knobRect.size.width)) / _barRect.size.width) + 1
        let y = knobRect.origin.y + 3

        knobImage.draw(
            at: NSPoint(x: x, y: y),
            from: NSZeroRect,
            operation: NSCompositingOperation.sourceOver,
            fraction: 1
        )
    }

    override func drawBar(inside aRect: NSRect, flipped _: Bool) {
        _barRect = aRect

        let barRadius = CGFloat(2)

        var bgRect = aRect
        bgRect.size.height = CGFloat(4)

        let bg = NSBezierPath(roundedRect: bgRect, xRadius: barRadius, yRadius: barRadius)
        NSColor.lightGray.setFill()
        bg.fill()

        var activeRect = bgRect

        activeRect.size.width = CGFloat((Double(bgRect.size.width) / (maxValue - minValue)) * doubleValue)
        let active = NSBezierPath(roundedRect: activeRect, xRadius: barRadius, yRadius: barRadius)
        NSColor.darkGray.setFill()
        active.fill()
    }
}

/// Draws a slider like Apple's Control Strip ones: a thin rounded track that is
/// white up to the value, and a round white knob.
class StripSliderCell: NSSliderCell {
    static let knobDiameter: CGFloat = 22
    static let trackHeight: CGFloat = 4
    /// The knob is drawn this much smaller than its rect on each side, and goes that much further to reach the slider's ends.
    private static let knobInset: CGFloat = 1
    /// The track starts and ends this far in, so none of it shows beyond the knob at the ends (off looked slightly on).
    static let trackInset: CGFloat = 2

    override func knobRect(flipped: Bool) -> NSRect {
        let bar = barRect(flipped: flipped)
        let d = StripSliderCell.knobDiameter
        let fraction = maxValue > minValue ? CGFloat((doubleValue - minValue) / (maxValue - minValue)) : 0
        let over = StripSliderCell.knobInset
        let x = bar.minX - over + fraction * (bar.width - d + 2 * over)
        return NSRect(x: x, y: bar.midY - d / 2, width: d, height: d)
    }

    override func drawBar(inside aRect: NSRect, flipped: Bool) {
        let h = StripSliderCell.trackHeight
        let track = NSRect(x: aRect.minX, y: aRect.midY - h / 2, width: aRect.width, height: h).insetBy(dx: StripSliderCell.trackInset, dy: 0)
        NSColor(white: 1, alpha: 0.3).setFill()
        NSBezierPath(roundedRect: track, xRadius: h / 2, yRadius: h / 2).fill()

        var filled = track
        filled.size.width = knobRect(flipped: flipped).midX - track.minX
        NSColor.white.setFill()
        NSBezierPath(roundedRect: filled, xRadius: h / 2, yRadius: h / 2).fill()
    }

    override func drawKnob(_ knobRect: NSRect) {
        let knob = NSBezierPath(ovalIn: knobRect.insetBy(dx: StripSliderCell.knobInset, dy: StripSliderCell.knobInset))
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(white: 0, alpha: 0.5)
        shadow.shadowBlurRadius = 2
        shadow.set()
        NSColor.white.setFill()
        knob.fill()
        NSGraphicsContext.restoreGraphicsState()
    }
}

extension NSSlider {
    /// Wraps the slider in a row with small SF Symbols at each end, like the
    /// Control Strip's volume and brightness sliders.
    func withEndIcons(min minSymbol: String, max maxSymbol: String) -> NSView {
        func icon(_ name: String) -> NSImageView {
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
            let view = NSImageView(image: NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(config) ?? NSImage())
            view.contentTintColor = NSColor(white: 1, alpha: 0.7)
            view.setContentHuggingPriority(.required, for: .horizontal)
            return view
        }
        let row = NSStackView(views: [icon(minSymbol), self, icon(maxSymbol)])
        row.orientation = .horizontal
        row.spacing = 10
        row.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        // Sit on a rounded gray panel, like the Control Strip's expanded sliders.
        row.wantsLayer = true
        row.layer?.backgroundColor = Theme.current.chrome.keyFill.cgColor
        row.layer?.cornerRadius = Theme.current.chrome.keyRadius // the standard Touch Bar key rounding
        row.heightAnchor.constraint(equalToConstant: 30).isActive = true // full bar height, like the buttons
        return row
    }
}

class CustomSlider: NSSlider {
    var currentValue: CGFloat = 0

    /// How long after the user's last movement the system's values wait: they
    /// lag behind a drag, and would pull the knob back from under the finger.
    static let userHold: TimeInterval = 1
    private var lastUserMove = -TimeInterval.infinity
    /// The newest system value to arrive while the user was moving the slider.
    private var heldValue: Float?

    /// The user moved the slider (called for them by its own drags).
    func userMoved() {
        lastUserMove = ProcessInfo.processInfo.systemUptime
    }

    /// Continuous sliders send their action for each movement of a finger, and only then.
    override func sendAction(_ action: Selector?, to target: Any?) -> Bool {
        userMoved()
        return super.sendAction(action, to: target)
    }

    /// Shows a level read from the system: now, or once the user has let go for a moment.
    func showSystemValue(_ value: Float) {
        let wait = lastUserMove + CustomSlider.userHold - ProcessInfo.processInfo.systemUptime
        guard wait > 0 else {
            if floatValue != value { floatValue = value }
            return
        }
        let waiting = heldValue != nil
        heldValue = value
        guard !waiting else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self = self, let value = self.heldValue else { return }
            self.heldValue = nil
            self.showSystemValue(value)
        }
    }

    override func setNeedsDisplay(_ invalidRect: NSRect) {
        super.setNeedsDisplay(invalidRect)
    }

    override func awakeFromNib() {
        super.awakeFromNib()
        if (cell?.isKind(of: CustomSliderCell.self)) == false {
            let cell: CustomSliderCell = CustomSliderCell()
            self.cell = cell
        }
    }

    convenience init(knob: NSImage) {
        self.init()
        cell = CustomSliderCell(knob: knob)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        // Without a custom knob image, use the Control Strip look.
        cell = StripSliderCell()
    }

    func knobImage() -> NSImage {
        let cell = self.cell as! CustomSliderCell
        return cell.knobImage
    }

    func setKnobImage(image: NSImage) {
        let cell = self.cell as! CustomSliderCell
        cell.knobImage = image
    }
}
