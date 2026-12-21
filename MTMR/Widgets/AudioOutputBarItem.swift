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
//  "design": "today" (default), "icon" or "volume": the key's and the panel's
//  look (see the Design canvas, "Sound output designs"). "icon": just the icon;
//  the panel lights the output in use and puts virtual devices last. "volume":
//  the icon and a volume meter; the panel ends in a volume slider.
//

import AppKit
import AudioToolbox
import CoreAudio

final class AudioOutputBarItem: CustomButtonTouchBarItem, TearDownable {
    enum TapAction: String { case list, next }

    /// The look of the key and its panel (Design canvas, "Sound output designs").
    enum Design: String, CaseIterable {
        /// The device's icon and name; tiles with the kind as caption, IN USE marked.
        case today
        /// Just the icon; tiles of icon and name, the one in use lit, virtual devices last and dimmed.
        case icon
        /// The icon and a small volume meter; the panel ends in a volume slider.
        case volume
    }

    private let showName: Bool
    private let design: Design
    private let closeSide: Align
    private var watcher: AudioOutputs.Watcher?
    private var volumeWatcher: AudioOutputs.VolumeWatcher?
    /// The open panel's slider, kept in step with the volume.
    private weak var panelSlider: NSSlider?

    init(identifier: NSTouchBarItem.Identifier, tap: TapAction, showName: Bool, design: Design = .today, closeSide: Align) {
        self.showName = showName
        self.design = design
        self.closeSide = closeSide
        super.init(identifier: identifier, title: "")
        let list = { [weak self] in self?.openList() ?? () }
        let next = { AudioOutputs.selectNext() }
        actions.append(ItemAction(trigger: .singleTap, tap == .list ? list : next))
        actions.append(ItemAction(trigger: .longTap, tap == .list ? next : list))
        watcher = AudioOutputs.Watcher { [weak self] in
            self?.volumeWatcher?.follow(AudioOutputs.currentID)
            self?.refresh()
        }
        if design == .volume {
            volumeWatcher = AudioOutputs.VolumeWatcher { [weak self] in self?.volumeChanged() }
            volumeWatcher?.follow(AudioOutputs.currentID)
        }
        refresh()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func tearDown() {
        watcher?.stop()
        watcher = nil
        volumeWatcher?.stop()
        volumeWatcher = nil
    }

    override var style: ItemStyle {
        didSet { refresh() }
    }

    private func refresh() {
        let current = AudioOutputs.current
        if style.symbol == nil { image = stripeSymbol(current?.symbol ?? "speaker.wave.2") }
        switch design {
        case .today:
            attributedTitle = showName && current != nil
                ? ChoiceBar.title(current!.name, maxWidth: theme.choices.maxTextWidth) : NSAttributedString()
        case .icon:
            attributedTitle = NSAttributedString()
        case .volume:
            attributedTitle = AudioOutputBarItem.meterTitle(CGFloat(VolumeViewController.getInputGain()))
        }
    }

    private func volumeChanged() {
        let level = VolumeViewController.getInputGain()
        attributedTitle = AudioOutputBarItem.meterTitle(CGFloat(level))
        // A drag's own changes come back equal, so only outside changes (the volume keys) move it.
        if let slider = panelSlider, abs(slider.floatValue - level * 100) > 0.5 { slider.floatValue = level * 100 }
    }

    /// A short level meter as the key's title, after the icon.
    private static func meterTitle(_ fraction: CGFloat) -> NSAttributedString {
        let size = NSSize(width: 28, height: 3)
        let image = NSImage(size: size, flipped: false) { rect in
            let radius = rect.height / 2
            NSColor(white: 1, alpha: 0.18).setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            let level = min(max(fraction, 0), 1)
            guard level > 0 else { return true }
            NSColor.white.setFill()
            let filled = NSRect(x: 0, y: 0, width: max(rect.height, rect.width * level), height: rect.height)
            NSBezierPath(roundedRect: filled, xRadius: radius, yRadius: radius).fill()
            return true
        }
        let attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = NSRect(x: 0, y: 3, width: size.width, height: size.height)
        return NSAttributedString(attachment: attachment)
    }

    private func openList() {
        let current = AudioOutputs.currentID
        switch design {
        case .today:
            let choices = AudioOutputs.all().map { device in
                ChoiceBar.Choice(caption: device.kindName, value: ChoiceBar.text(device.name),
                                 mark: device.id == current ? "In use" : nil,
                                 action: { AudioOutputs.select(device.id) })
            }
            ChoiceBar(choices: choices, closeSide: closeSide).open()
        case .icon, .volume:
            // The one in use first, then the rest; virtual devices last, after a divider, faded.
            let all = AudioOutputs.all()
            let real = all.filter { !$0.isVirtual }, virtual = all.filter(\.isVirtual)
            let ordered = real.filter { $0.id == current } + real.filter { $0.id != current }
                + virtual.filter { $0.id == current } + virtual.filter { $0.id != current }
            var firstVirtual = true
            let choices: [ChoiceBar.Choice] = ordered.map { device in
                var choice: ChoiceBar.Choice
                if design == .icon {
                    choice = ChoiceBar.Choice(caption: "", value: ChoiceBar.control(device.isVirtual ? "waveform" : device.symbol,
                                                                                        AudioOutputBarItem.fitted(device.name)),
                                              action: { AudioOutputs.select(device.id) })
                    choice.lit = device.id == current
                } else {
                    choice = ChoiceBar.Choice(caption: device.kindName, value: ChoiceBar.text(device.name),
                                              mark: device.id == current ? "In use" : nil,
                                              action: { AudioOutputs.select(device.id) })
                }
                if device.isVirtual {
                    choice.dimmed = device.id != current
                    choice.dividerBefore = firstVirtual && !real.isEmpty
                    firstVirtual = false
                }
                return choice
            }
            ChoiceBar(choices: choices, closeSide: closeSide, end: design == .volume ? volumeTile() : nil).open()
        }
    }

    /// A name cut short to the panels' longest value.
    private static func fitted(_ name: String) -> String {
        ChoiceBar.text(name).string
    }

    /// The volume of the device in use as a draggable slider on a tile, speaker icons at its ends.
    private func volumeTile() -> NSView {
        let slider = CustomSlider() // the Control Strip look (StripSliderCell)
        slider.minValue = 0
        slider.maxValue = 100
        slider.floatValue = VolumeViewController.getInputGain() * 100
        slider.target = self
        slider.action = #selector(sliderMoved(_:))
        slider.widthAnchor.constraint(equalToConstant: 150).isActive = true
        panelSlider = slider
        func icon(_ name: String) -> NSImageView {
            let view = NSImageView(image: NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)) ?? NSImage())
            view.contentTintColor = Theme.current.chrome.secondaryText
            view.setContentHuggingPriority(.required, for: .horizontal)
            return view
        }
        let row = NSStackView(views: [icon("speaker.fill"), slider, icon("speaker.wave.3.fill")])
        row.orientation = .horizontal
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 0, left: PanelTile.padding, bottom: 0, right: PanelTile.padding)
        row.wantsLayer = true
        row.layer?.backgroundColor = Theme.current.chrome.tileFill.cgColor
        row.layer?.cornerRadius = Theme.current.chrome.tileRadius
        row.heightAnchor.constraint(equalToConstant: ItemStyle.barHeight).isActive = true
        row.setContentHuggingPriority(.required, for: .horizontal)
        row.setContentCompressionResistancePriority(.required, for: .horizontal)
        return row
    }

    @objc private func sliderMoved(_ sender: NSSlider) {
        // As the volume slider does: 0 mutes, anything else unmutes.
        _ = VolumeViewController.setInputGain(sender.floatValue / 100)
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

        /// A software device (a virtual or aggregate one), not a real speaker.
        var isVirtual: Bool {
            transport == kAudioDeviceTransportTypeVirtual || transport == kAudioDeviceTransportTypeAggregate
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

    /// Calls back on the main thread when one device's volume changes; `follow` moves it to another device.
    final class VolumeWatcher {
        private let onChange: () -> Void
        private var device = AudioObjectID(0)
        private lazy var listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.onChange() }
        private static var address = AudioOutputs.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                                          scope: kAudioDevicePropertyScopeOutput)

        init(onChange: @escaping () -> Void) {
            self.onChange = onChange
        }

        func follow(_ id: AudioObjectID) {
            guard id != device else { return }
            stop()
            device = id
            guard id != 0 else { return }
            var address = VolumeWatcher.address
            AudioObjectAddPropertyListenerBlock(id, &address, .main, listener)
            onChange()
        }

        func stop() {
            guard device != 0 else { return }
            var address = VolumeWatcher.address
            AudioObjectRemovePropertyListenerBlock(device, &address, .main, listener)
            device = 0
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
