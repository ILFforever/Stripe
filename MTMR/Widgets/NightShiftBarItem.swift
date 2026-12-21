//
//  NightShiftBarItem.swift
//  MTMR
//
//  Created by Anton Palgunov on 28/08/2018.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//

import Foundation

class NightShiftBarItem: CustomButtonTouchBarItem, TearDownable {
    private let nsclient = CBBlueLightClient()
    private var timer: RepeatingTimer?
    /// The state last shown, so a check that finds nothing new redraws nothing.
    private var shownState: Bool?

    private var blueLightStatus: Status {
        var status: Status = Status()
        nsclient.getBlueLightStatus(&status)
        return status
    }

    private var isNightShiftEnabled: Bool {
        return blueLightStatus.enabled.boolValue
    }

    private func setNightShift(state: Bool) {
        nsclient.setEnabled(state)
    }

    init(identifier: NSTouchBarItem.Identifier) {
        super.init(identifier: identifier, title: "")
        isBordered = false
        if !theme.stripeWidgets { setWidth(value: 28) } // MTMR's narrow key; Stripe sizes it like other keys
        
        actions.append(ItemAction(trigger: .singleTap) { [weak self] in self?.nightShiftAction() })

        timer = RepeatingTimer(interval: 1, tolerance: 0.25) { [weak self] in self?.refresh() }

        refresh()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func nightShiftAction() {
        setNightShift(state: !isNightShiftEnabled)
        refresh()
    }

    @objc func refresh() {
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
