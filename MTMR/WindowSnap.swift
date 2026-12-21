//
//  WindowSnap.swift
//  Stripe
//
//  Moves the front window to the left or right half of its screen, fills the
//  screen with it, or sends it to the next display, through the Accessibility
//  permission Stripe already asks for. Used by the `windowSnap` key:
//
//    { "type": "windowSnap", "to": "left" }   // "right", "full", "nextDisplay"
//
//  "Full" fills the screen without entering full-screen mode, as the Window
//  menu's Fill does. Screens' usable areas leave out the menu bar and Dock.
//

import AppKit
import ApplicationServices

enum WindowSnap {
    enum Target: String, CaseIterable {
        case left, right, full, nextDisplay

        var name: String {
            switch self {
            case .left: return "Left Half"
            case .right: return "Right Half"
            case .full: return "Fill Screen"
            case .nextDisplay: return "Next Display"
            }
        }

        /// The key's icon: the first of these SF Symbols this macOS has.
        var symbol: String {
            let candidates: [String]
            switch self {
            case .left: candidates = ["rectangle.lefthalf.inset.filled", "rectangle.lefthalf.filled"]
            case .right: candidates = ["rectangle.righthalf.inset.filled", "rectangle.righthalf.filled"]
            case .full: candidates = ["rectangle.inset.filled", "rectangle.fill"]
            case .nextDisplay: candidates = ["display.2", "rectangle.on.rectangle"]
            }
            return candidates.first { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil } ?? "macwindow"
        }
    }

    private static let queue = DispatchQueue(label: "com.ilfforever.stripe.windowSnap", qos: .userInitiated)

    /// Moves the front app's focused window. Without permission, asks for it.
    static func snap(_ target: Target) {
        guard AccessibilityPermission.isGranted else {
            AccessibilityPermission.request()
            return
        }
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        // Screens are read here, on the main thread; the window is moved off it,
        // since an app that's busy can keep an Accessibility call waiting.
        let screens = NSScreen.screens.map { (frame: $0.frame, visible: $0.visibleFrame) }
        guard let primary = screens.first else { return }
        let pid = app.processIdentifier
        queue.async {
            let axApp = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(axApp, 1)
            var focused: CFTypeRef?
            guard AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &focused) == .success,
                  let windowRef = focused, CFGetTypeID(windowRef) == AXUIElementGetTypeID() else { return }
            let window = windowRef as! AXUIElement
            guard let current = frame(of: window, primaryHeight: primary.frame.maxY) else { return }
            // The screen holding the window's middle, else the main one.
            let center = NSPoint(x: current.midX, y: current.midY)
            let index = screens.firstIndex { $0.frame.contains(center) } ?? 0
            let area = screens[index].visible
            var goal: NSRect
            switch target {
            case .left:
                goal = NSRect(x: area.minX, y: area.minY, width: (area.width / 2).rounded(), height: area.height)
            case .right:
                let width = (area.width / 2).rounded()
                goal = NSRect(x: area.maxX - width, y: area.minY, width: width, height: area.height)
            case .full:
                goal = area
            case .nextDisplay:
                guard screens.count > 1 else { return }
                // Left to right, wrapping round; the window keeps its place and share of the screen.
                let order = screens.indices.sorted { screens[$0].frame.minX < screens[$1].frame.minX }
                let next = screens[order[(order.firstIndex(of: index)! + 1) % order.count]].visible
                let scaleX = next.width / area.width, scaleY = next.height / area.height
                let width = min(current.width * scaleX, next.width), height = min(current.height * scaleY, next.height)
                let x = next.minX + (current.minX - area.minX) * scaleX
                let y = next.minY + (current.minY - area.minY) * scaleY
                goal = NSRect(x: min(max(x, next.minX), next.maxX - width), y: min(max(y, next.minY), next.maxY - height),
                                 width: width, height: height)
            }
            move(window, to: goal, primaryHeight: primary.frame.maxY)
        }
    }

    /// The window's frame in Cocoa's coordinates (origin at the main screen's bottom left).
    private static func frame(of window: AXUIElement, primaryHeight: CGFloat) -> NSRect? {
        var positionRef: CFTypeRef?, sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &positionRef) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let positionValue = positionRef, let sizeValue = sizeRef else { return nil }
        var position = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &position),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) else { return nil }
        // Accessibility measures from the main screen's top left, downwards.
        return NSRect(x: position.x, y: primaryHeight - position.y - size.height, width: size.width, height: size.height)
    }

    private static func move(_ window: AXUIElement, to rect: NSRect, primaryHeight: CGFloat) {
        var position = CGPoint(x: rect.minX, y: primaryHeight - rect.maxY)
        var size = CGSize(width: rect.width, height: rect.height)
        guard let positionValue = AXValueCreate(.cgPoint, &position), let sizeValue = AXValueCreate(.cgSize, &size) else { return }
        // Size, move, then size again: a window too big for where it's going
        // can't grow there until it has moved, and one moving to a smaller
        // screen may be pushed back if it's still too big.
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, positionValue)
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
    }
}
