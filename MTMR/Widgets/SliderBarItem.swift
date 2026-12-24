//
//  SliderBarItem.swift
//  Stripe
//
//  What the volume, brightness and keyboard light sliders share: the slider in the Control
//  Strip's look with an icon at each end (MTMR's theme keeps its plain one, and
//  a preset "image" becomes its knob), and the level behind it.
//

import AppKit

/// A slider for a system level; subclasses say which by overriding `level`.
class SliderBarItem: NSCustomTouchBarItem, SlidableItem, HasSliderDetents {
    let detents = SliderDetents()
    private let slider: CustomSlider

    /// The system's level, 0...1.
    var level: Float {
        get { 0 }
        set {}
    }

    /// `name`: what VoiceOver calls it. `icons`: SF Symbols at the low and high ends.
    init(identifier: NSTouchBarItem.Identifier, name: String, icons: (min: String, max: String), knob: NSImage?) {
        slider = knob.map { CustomSlider(knob: $0) } ?? CustomSlider()
        super.init(identifier: identifier)
        let panel = knob == nil && Theme.current.sliderPanels
        if knob == nil, !panel {
            // The MTMR theme's plain slider: the system knob, no panel or end icons.
            // (Set first: the range and value set below live in the cell.)
            slider.cell = CustomSliderCell()
            // A plain slider has no width of its own; a preset "width" still wins.
            let width = slider.widthAnchor.constraint(equalToConstant: 240)
            width.priority = .defaultLow
            width.isActive = true
        }
        slider.target = self
        slider.action = #selector(sliderMoved(_:))
        slider.minValue = 0
        slider.maxValue = 100
        slider.floatValue = level * 100
        slider.setAccessibilityLabel(name)
        view = panel ? slider.withEndIcons(min: icons.min, max: icons.max) : slider
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Moves the slider to the system's level, unless the user is moving it.
    func showLevel() {
        slider.showSystemValue(level * 100)
    }

    /// 0...1, used by press-and-hold sliding on a collapsed popover.
    var sliderValue: Double {
        get { Double(level) }
        set {
            let clamped = min(max(newValue, 0), 1)
            level = Float(clamped)
            slider.userMoved()
            slider.floatValue = Float(clamped * 100)
            detents.update(clamped)
        }
    }

    @objc private func sliderMoved(_ sender: NSSlider) {
        level = Float(sender.intValue) / 100
        detents.update(Double(sender.intValue) / 100)
    }
}

/// Writes a setting that's slow to change off the main thread, in order. While
/// one write runs only the newest value waits, so a drag never queues up.
/// Used from the main thread.
final class LatestValueWriter {
    private let queue: DispatchQueue
    private let write: (Float) -> Void
    private var pending: Float?
    private var isWriting = false

    init(label: String, write: @escaping (Float) -> Void) {
        queue = DispatchQueue(label: label, qos: .userInteractive)
        self.write = write
    }

    func set(_ value: Float) {
        pending = value
        writeNext()
    }

    private func writeNext() {
        guard !isWriting, let value = pending else { return }
        pending = nil
        isWriting = true
        queue.async {
            self.write(value)
            DispatchQueue.main.async {
                self.isWriting = false
                self.writeNext()
            }
        }
    }
}
