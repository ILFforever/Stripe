//
//  KeyboardLightSlider.swift
//  Stripe
//
//  The keyboard backlight as a slider. macOS doesn't announce changes, so it
//  looks every "refreshInterval" seconds. The item type and the way in to
//  CoreBrightness come from MTMR 0.29 (louitz).
//
//    { "type": "keyboardBrightness", "refreshInterval": 0.5, "image": { … } }   // "image": a knob of your own
//

import AppKit

class KeyboardLightSlider: SliderBarItem, TearDownable {
    private var timer: RepeatingTimer?

    override var level: Float {
        get { KeyboardBacklight.level ?? 0 }
        set { KeyboardBacklight.setLevel(newValue) }
    }

    init(identifier: NSTouchBarItem.Identifier, refreshInterval: Double, image: NSImage? = nil) {
        super.init(identifier: identifier, name: "Keyboard Light", icons: ("light.min", "light.max"), knob: image)
        timer = RepeatingTimer(interval: refreshInterval, common: true) { [weak self] in self?.showLevel() }
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func tearDown() {
        timer?.invalidate()
        timer = nil
    }
}

/// The built-in keyboard's backlight, through CoreBrightness's private
/// KeyboardBrightnessClient: the public keys only step it. Everything is looked
/// up as it runs, so where macOS lacks it, or the keyboard has no backlight,
/// the level is nil and setting it does nothing.
enum KeyboardBacklight {
    private typealias Getter = @convention(c) (AnyObject, Selector, UInt64) -> Float
    private typealias Setter = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool

    private static let getSelector = NSSelectorFromString("brightnessForKeyboard:")
    private static let setSelector = NSSelectorFromString("setBrightness:forKeyboard:")

    private struct Keyboard {
        let client: NSObject
        let id: UInt64
        let getter: Getter
        let setter: Setter
    }

    private static let keyboard: Keyboard? = {
        let idsSelector = NSSelectorFromString("copyKeyboardBacklightIDs")
        guard let type = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type,
              type.instancesRespond(to: idsSelector),
              let getter = class_getInstanceMethod(type, getSelector),
              let setter = class_getInstanceMethod(type, setSelector) else { return nil }
        let client = type.init()
        // "copy": the caller owns what it returns.
        let ids = client.perform(idsSelector)?.takeRetainedValue() as? [NSNumber]
        guard let id = ids?.first?.uint64Value else { return nil }
        return Keyboard(client: client, id: id,
                        getter: unsafeBitCast(method_getImplementation(getter), to: Getter.self),
                        setter: unsafeBitCast(method_getImplementation(setter), to: Setter.self))
    }()

    /// 0...1.
    static var level: Float? {
        keyboard.map { $0.getter($0.client, getSelector, $0.id) }
    }

    static func setLevel(_ level: Float) {
        guard let keyboard = keyboard else { return }
        _ = keyboard.setter(keyboard.client, setSelector, min(max(level, 0), 1), keyboard.id)
    }
}
