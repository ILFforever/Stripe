//
//  WindowVisibility.swift
//  Stripe
//
//  Tells a SwiftUI view whether its window can be seen. The Settings window is
//  kept when it closes, and SwiftUI then calls neither onDisappear nor, when it
//  opens again, onAppear, so live previews can't rely on those alone.
//

import SwiftUI

struct WindowVisibility: NSViewRepresentable {
    /// Called with true once the window shows, and false once it's closed,
    /// minimized or covered.
    let changed: (Bool) -> Void

    func makeNSView(context _: Context) -> TrackingView { TrackingView(changed: changed) }

    func updateNSView(_ view: TrackingView, context _: Context) { view.changed = changed }

    final class TrackingView: NSView {
        var changed: (Bool) -> Void
        private var observer: NSObjectProtocol?
        private var wasVisible: Bool?

        init(changed: @escaping (Bool) -> Void) {
            self.changed = changed
            super.init(frame: .zero)
        }

        required init?(coder _: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            observer.map(NotificationCenter.default.removeObserver)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observer.map(NotificationCenter.default.removeObserver)
            observer = nil
            guard let window = window else { return } // removed: onDisappear covers it
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                                              object: window, queue: .main) { [weak self] _ in
                self?.report()
            }
        }

        private func report() {
            guard let window = window else { return }
            let visible = window.occlusionState.contains(.visible)
            guard visible != wasVisible else { return }
            wasVisible = visible
            changed(visible)
        }
    }
}
