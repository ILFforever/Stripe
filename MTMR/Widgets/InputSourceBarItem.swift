//
//  InputSourceBarItem.swift
//  MTMR
//
//  Created by Daniel Apatin on 22.04.2018.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//
//  The keyboard's input source; a tap switches to another.
//
//    { "type": "inputsource" }
//

import Carbon
import Cocoa

class InputSourceBarItem: CustomButtonTouchBarItem, TearDownable {
    override class var spokenName: String? { "Input source" }
    override var spokenReading: String? { TISInputSource.current?.name }

    private static let iconSize = NSSize(width: 21, height: 21)

    init(identifier: NSTouchBarItem.Identifier) {
        super.init(identifier: identifier, title: "")
        hideUntilFirstTitle()
        // Immediately: by default macOS may hold these back while Stripe is in the background, as it nearly always is.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(refresh), name: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil, suspensionBehavior: .deliverImmediately)
        refresh()
        actions.append(ItemAction(trigger: .singleTap) { InputSourceBarItem.switchSource() })
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func tearDown() {
        DistributedNotificationCenter.default().removeObserver(self)
    }

    @objc private func refresh() {
        guard let source = TISInputSource.current else { return }
        // Stripe: a globe and the language's code, on a pill.
        if theme.stripeWidgets {
            if style.symbol == nil { image = stripeSymbol("globe") }
            attributedTitle = NSAttributedString(string: source.shortCode, attributes: [
                .font: NSFont.systemFont(ofSize: 14, weight: .semibold), .kern: 0.6, .foregroundColor: NSColor.white,
            ])
            return
        }
        if let icon = source.icon {
            icon.size = InputSourceBarItem.iconSize
            image = icon
            title = ""
        } else {
            title = source.name
        }
    }

    /// Selects the first keyboard input source that isn't the current one.
    private static func switchSource() {
        guard let current = TISInputSource.current,
              let sources = TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] else { return }
        if let next = sources.first(where: { $0.isKeyboard && $0.isSelectable && $0.id != current.id }) { TISSelectInputSource(next) }
    }
}

extension TISInputSource {
    static var current: TISInputSource? { TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() }

    private func property(_ key: CFString) -> AnyObject? {
        TISGetInputSourceProperty(self, key).map { Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() }
    }

    var id: String { property(kTISPropertyInputSourceID) as? String ?? "" }
    var name: String { property(kTISPropertyLocalizedName) as? String ?? "" }
    var isKeyboard: Bool { property(kTISPropertyInputSourceCategory) as? String == kTISCategoryKeyboardInputSource as String }
    var isSelectable: Bool { property(kTISPropertyInputSourceIsSelectCapable) as? Bool ?? false }

    /// "EN", "TH", "JA": the source's first language, else the start of its name.
    var shortCode: String {
        if let languages = property(kTISPropertyInputSourceLanguages) as? [String], let first = languages.first {
            return String(first.prefix(2)).uppercased()
        }
        return String(name.prefix(2)).uppercased()
    }

    var icon: NSImage? {
        if let url = property(kTISPropertyIconImageURL) as? URL, let image = NSImage(contentsOf: url) { return image }
        return (OpaquePointer(TISGetInputSourceProperty(self, kTISPropertyIconRef)) as IconRef?).map { NSImage(iconRef: $0) }
    }
}
