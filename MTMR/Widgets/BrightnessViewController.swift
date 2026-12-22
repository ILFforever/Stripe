//
//  BrightnessViewController.swift
//  MTMR
//
//  The built-in display's brightness slider. macOS doesn't announce changes, so
//  it looks every "refreshInterval" seconds.
//
//    { "type": "brightness", "refreshInterval": 0.5, "image": { … } }   // "image": a knob of your own
//

import AppKit

class BrightnessViewController: SliderBarItem, TearDownable {
    private var timer: RepeatingTimer?

    override var level: Float {
        get { BrightnessViewController.getBrightness() }
        set { BrightnessViewController.setBrightness(level: newValue) }
    }

    init(identifier: NSTouchBarItem.Identifier, refreshInterval: Double, image: NSImage? = nil) {
        super.init(identifier: identifier, name: "Brightness", icons: ("sun.min.fill", "sun.max.fill"), knob: image)
        timer = RepeatingTimer(interval: refreshInterval, common: true) { [weak self] in self?.showLevel() }
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func tearDown() {
        timer?.invalidate()
        timer = nil
    }

    /// The built-in display's brightness, 0...1.
    static func getBrightness() -> Float32 {
        DisplayServices.brightness ?? Float32(CoreDisplay_Display_GetUserBrightness(0))
    }

    static func setBrightness(level: Float) {
        if !DisplayServices.setBrightness(level) { CoreDisplay_Display_SetUserBrightness(0, Double(level)) }
    }
}

/// The built-in display's brightness through DisplayServices, which works on
/// Apple silicon, where CoreDisplay's setter does nothing. Nil or false when
/// there's no built-in display online (a closed lid) or the call fails.
enum DisplayServices {
    private typealias Getter = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Setter = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static let getter = dlsym(handle, "DisplayServicesGetBrightness").map { unsafeBitCast($0, to: Getter.self) }
    private static let setter = dlsym(handle, "DisplayServicesSetBrightness").map { unsafeBitCast($0, to: Setter.self) }

    private static var builtInDisplay: CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return nil }
        return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    static var brightness: Float? {
        guard let getter = getter, let display = builtInDisplay else { return nil }
        var level: Float = 0
        return getter(display, &level) == 0 ? level : nil
    }

    static func setBrightness(_ level: Float) -> Bool {
        guard let setter = setter, let display = builtInDisplay else { return false }
        return setter(display, level) == 0
    }
}
