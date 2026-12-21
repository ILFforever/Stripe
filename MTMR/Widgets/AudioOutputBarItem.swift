//
//  AudioOutputBarItem.swift
//  Stripe
//
//  Switches where sound plays: shows the current output device (its icon and
//  name), and a tap lists every output across the bar to pick one, the current
//  one lit. Pairs with the volume slider.
//
//    { "type": "audioOutput" }
//    { "type": "audioOutput", "tap": "next", "showName": false }
//
//  "tap": "list" (default) or "next" (step to the next output); a hold does
//  the other. "showName" (default true) shows the device's name beside its icon.
//

import AppKit
import CoreAudio

final class AudioOutputBarItem: CustomButtonTouchBarItem, TearDownable {
    enum TapAction: String { case list, next }

    private let showName: Bool
    private let closeSide: Align
    private var watcher: AudioOutputs.Watcher?

    init(identifier: NSTouchBarItem.Identifier, tap: TapAction, showName: Bool, closeSide: Align) {
        self.showName = showName
        self.closeSide = closeSide
        super.init(identifier: identifier, title: "")
        let list = { [weak self] in self?.openList() ?? () }
        let next = { AudioOutputs.selectNext() }
        actions.append(ItemAction(trigger: .singleTap, tap == .list ? list : next))
        actions.append(ItemAction(trigger: .longTap, tap == .list ? next : list))
        watcher = AudioOutputs.Watcher { [weak self] in self?.refresh() }
        refresh()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func tearDown() {
        watcher?.stop()
        watcher = nil
    }

    override var style: ItemStyle {
        didSet { refresh() }
    }

    private func refresh() {
        let current = AudioOutputs.current
        if style.symbol == nil { image = stripeSymbol(current?.symbol ?? "speaker.wave.2") }
        attributedTitle = showName && current != nil
            ? ChoiceBar.title(current!.name, maxWidth: theme.choices.maxTextWidth) : NSAttributedString()
    }

    private func openList() {
        let current = AudioOutputs.currentID
        let choices = AudioOutputs.all().map { device in
            ChoiceBar.Choice(caption: device.kindName, value: ChoiceBar.text(device.name),
                             mark: device.id == current ? "In use" : nil,
                             action: { AudioOutputs.select(device.id) })
        }
        ChoiceBar(choices: choices, closeSide: closeSide).open()
    }
}

/// The Mac's sound output devices, through CoreAudio.
enum AudioOutputs {
    struct Device {
        let id: AudioObjectID
        let name: String
        let transport: UInt32

        /// The kind of connection, as a panel tile's caption.
        var kindName: String {
            switch transport {
            case kAudioDeviceTransportTypeBuiltIn: return "Built-in"
            case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "Bluetooth"
            case kAudioDeviceTransportTypeHDMI: return "HDMI"
            case kAudioDeviceTransportTypeDisplayPort: return "Display"
            case kAudioDeviceTransportTypeAirPlay: return "AirPlay"
            case kAudioDeviceTransportTypeUSB: return "USB"
            case kAudioDeviceTransportTypeThunderbolt: return "Thunderbolt"
            case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate: return "Virtual"
            default: return "Output"
            }
        }

        /// The SF Symbol for the kind of device, as Control Center pictures it.
        var symbol: String {
            let lower = name.lowercased()
            let candidates: [String]
            if lower.contains("airpods max") {
                candidates = ["airpodsmax", "headphones"]
            } else if lower.contains("airpods pro") {
                candidates = ["airpodspro", "airpods", "headphones"]
            } else if lower.contains("airpods") {
                candidates = ["airpods", "headphones"]
            } else if lower.contains("beats") {
                candidates = ["beats.headphones", "headphones"]
            } else if lower.contains("headphone") {
                candidates = ["headphones"]
            } else {
                switch transport {
                case kAudioDeviceTransportTypeBuiltIn: candidates = ["laptopcomputer"]
                case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: candidates = ["headphones"]
                case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: candidates = ["tv"]
                case kAudioDeviceTransportTypeAirPlay: candidates = ["airplayaudio"]
                case kAudioDeviceTransportTypeUSB, kAudioDeviceTransportTypeThunderbolt: candidates = ["hifispeaker"]
                default: candidates = []
                }
            }
            return candidates.first { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil } ?? "speaker.wave.2"
        }
    }

    /// Every device that can play sound, except hidden ones, in CoreAudio's order.
    static func all() -> [Device] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = self.address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter { hasOutput($0) && !isHidden($0) }.compactMap(device)
    }

    static var currentID: AudioObjectID {
        var address = self.address(kAudioHardwarePropertyDefaultOutputDevice)
        var id = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return id
    }

    static var current: Device? {
        let id = currentID
        return id == 0 ? nil : device(id)
    }

    /// Plays sound through `id` from now on, as choosing it in Sound settings does.
    static func select(_ id: AudioObjectID) {
        var device = id
        let size = UInt32(MemoryLayout<AudioObjectID>.size)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var output = address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectSetPropertyData(system, &output, 0, nil, size, &device)
        // Alerts and sound effects follow too, as Sound settings does by default.
        var effects = address(kAudioHardwarePropertyDefaultSystemOutputDevice)
        AudioObjectSetPropertyData(system, &effects, 0, nil, size, &device)
    }

    /// Steps to the device after the current one, wrapping round.
    static func selectNext() {
        let devices = all()
        guard devices.count > 1 else { return }
        let index = devices.firstIndex { $0.id == currentID } ?? -1
        select(devices[(index + 1) % devices.count].id)
    }

    /// Calls back on the main thread when the current device changes, or a device comes or goes.
    final class Watcher {
        private let onChange: () -> Void
        private lazy var listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.onChange() }
        private static let selectors = [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDevices]

        init(onChange: @escaping () -> Void) {
            self.onChange = onChange
            for selector in Watcher.selectors {
                var address = AudioOutputs.address(selector)
                AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
            }
        }

        func stop() {
            for selector in Watcher.selectors {
                var address = AudioOutputs.address(selector)
                AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
            }
        }
    }

    // MARK: CoreAudio

    private static func device(_ id: AudioObjectID) -> Device? {
        var address = self.address(kAudioObjectPropertyName)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name) == noErr,
              let text = name?.takeRetainedValue() as String? else { return nil }
        var transportAddress = self.address(kAudioDevicePropertyTransportType)
        var transport: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(id, &transportAddress, 0, nil, &size, &transport)
        return Device(id: id, name: text, transport: transport)
    }

    private static func hasOutput(_ id: AudioObjectID) -> Bool {
        var address = self.address(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > 0
    }

    private static func isHidden(_ id: AudioObjectID) -> Bool {
        var address = self.address(kAudioDevicePropertyIsHidden)
        var hidden: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &hidden) == noErr && hidden != 0
    }

    fileprivate static func address(_ selector: AudioObjectPropertySelector,
                                    scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
}
