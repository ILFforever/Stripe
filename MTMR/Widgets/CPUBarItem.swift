//
//  CPUBarItem.swift
//  MTMR
//
//  Created by bobrosoft on 17/08/2021.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//
//  The CPU's load. A tap opens the CPU page (PerformancePanel); holding opens
//  Activity Monitor on its CPU tab.
//
//    { "type": "cpu", "refreshInterval": 5 }
//    { "type": "cpu", "panelTiles": ["cpu", "graph", "apps"], "panelCloseSide": "left", "colors": "sky" }
//

import AppKit

class CPUBarItem: CustomButtonTouchBarItem, TearDownable {
    override class var spokenName: String? { "CPU" }

    private var statsUse: PerformanceStats.Use?
    private var timer: RepeatingTimer?
    /// The color of the icon as drawn.
    private var shownTint: NSColor?
    private static let openActivityMonitor = "activate application \"Activity Monitor\"\rtell application \"System Events\"\r\ttell process \"Activity Monitor\"\r\t\ttell radio button \"CPU\" of radio group 1 of group 2 of toolbar 1 of window 1 to perform action \"AXPress\"\r\tend tell\rend tell"

    init(identifier: NSTouchBarItem.Identifier, refreshInterval: TimeInterval, panel: PerformancePanelOptions) {
        super.init(identifier: identifier, title: "")
        hideUntilFirstTitle()
        if theme.stripeWidgets {
            isBordered = false // the figure and a meter sit straight on the bar
        } else {
            image = #imageLiteral(resourceName: "cpu").resize(maxSize: NSSize(width: 24, height: 24))
        }
        actions.append(ItemAction(trigger: .longTap) {
            DispatchQueue.appleScriptQueue.async { _ = runAppleScript(CPUBarItem.openActivityMonitor) }
        })
        opensPerformancePanel(panel)
        statsUse = PerformanceStats.shared.use()

        DispatchQueue.main.async { [weak self] in self?.refresh() }
        timer = RepeatingTimer(interval: refreshInterval) { [weak self] in self?.refresh() }
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func tearDown() {
        timer?.invalidate()
        timer = nil
        statsUse = nil
    }

    private func refresh() {
        let usage = 100 - CPU.systemUsage().idle
        guard usage.isFinite else { return }
        if theme.stripeWidgets {
            showStripe(usage)
        } else {
            showLoad(usage, format: "%.1f%%")
        }
    }

    /// Stripe's CPU: a dim chip icon, the figure, and a four-bar meter, all
    /// turning yellow when busy and orange when heavy.
    private func showStripe(_ usage: Double) {
        let color = StripeReadout.loadColor(usage)
        let tint = usage > 30 ? color : StripeReadout.dim
        // A new icon redraws the key; make one only when its color changes.
        if style.symbol == nil, tint != shownTint {
            shownTint = tint
            image = NSImage.symbol("cpu", size: 16, color: tint)
        }
        let text = NSMutableAttributedString(attributedString: StripeReadout.figure(String(format: "%.0f%%", usage), color: color))
        text.append(StripeReadout.gap(6))
        text.append(StripeReadout.meter(usage, color: color))
        attributedTitle = text
        // Room for "100%", so the key doesn't jump as the figure changes. (Set once:
        // each change lays the bar out again.)
        let room = ceil(StripeReadout.figure("100%").size().width) + 6 + 17
        if minimumTitleWidth != room { minimumTitleWidth = room }
    }
}
