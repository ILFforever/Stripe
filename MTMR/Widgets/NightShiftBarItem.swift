//
//  NightShiftBarItem.swift
//  MTMR
//
//  Created by Anton Palgunov on 28/08/2018.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//
//  Night Shift, on or off.
//
//    { "type": "nightShift" }
//

import AppKit

class NightShiftBarItem: CustomButtonTouchBarItem, TearDownable {
    override class var spokenName: String? { "Night Shift" }

    private let nsclient = CBBlueLightClient()
    private var timer: RepeatingTimer?
    /// The state last shown, so a check that finds nothing new redraws nothing.
    private var shownState: Bool?

    private var isNightShiftEnabled: Bool {
        var status = Status()
        nsclient.getBlueLightStatus(&status)
        return status.enabled.boolValue
    }

    init(identifier: NSTouchBarItem.Identifier) {
        super.init(identifier: identifier, title: "")
        isBordered = false
        if !theme.stripeWidgets { setWidth(value: 28) } // MTMR's narrow key; Stripe sizes it like other keys
        
        actions.append(ItemAction(trigger: .singleTap) { [weak self] in self?.toggle() })

        timer = RepeatingTimer(interval: 1, tolerance: 0.25) { [weak self] in self?.refresh() }

        refresh()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func toggle() {
        nsclient.setEnabled(!isNightShiftEnabled)
        refresh()
    }

    private func refresh() {
        // One status query per check (it made three), and no new icon, which
        // redraws the key, unless the state changed.
        let on = isNightShiftEnabled
        guard on != shownState else { return }
        shownState = on
        if theme.stripeWidgets {
            if style.symbol == nil { image = stripeSymbol(on ? "sun.haze.fill" : "sun.haze") }
        } else {
            image = on ? #imageLiteral(resourceName: "nightShiftOn") : #imageLiteral(resourceName: "nightShiftOff")
        }
        setBuiltInActive(on)
    }

    func tearDown() {
        timer?.invalidate()
        timer = nil
    }
}
