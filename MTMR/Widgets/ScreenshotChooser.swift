//
//  ScreenshotChooser.swift
//  Stripe
//
//  The Screenshot key as a popover: with "tap": "choose" (or "hold"), the
//  kinds of capture open across the bar to pick from.
//
//    { "type": "screenshot", "tap": "choose" }
//

import AppKit

extension ScreenshotCapture {
    /// The Screenshot key's "choose": area, window, screen and the toolbar,
    /// across the bar, like the choices in macOS's Screenshot toolbar.
    func choose(closeSide: Align) {
        let modes: [(Mode, String, String)] = [(.area, "Capture", "Area"), (.window, "Capture", "Window"),
                                               (.screen, "Capture", "Screen"), (.toolbar, "Toolbar", "Options")]
        let choices = modes.map { mode, caption, title in
            ChoiceBar.Choice(caption: caption, value: ChoiceBar.text(title), action: { self.run(mode) })
        }
        ChoiceBar(choices: choices, closeSide: closeSide).open()
    }
}
