//
//  WindowSnap.swift
//  Stripe
//
//  Moves the front window to a part of its screen (a half, a third, a
//  quarter, the middle), fills the screen with it, or sends it to the next
//  display, through the Accessibility permission Stripe already asks for.
//  Used by the `windowSnap` key:
//
//    { "type": "windowSnap", "to": "left" }    // any Target's raw value
//    { "type": "windowSnap", "to": "choose" }  // a panel of every layout
//
//  "Full" fills the screen without entering full-screen mode, as the Window
//  menu's Fill does. Screens' usable areas leave out the menu bar and Dock.
//

import AppKit
import ApplicationServices

enum WindowSnap {
    enum Target: String, CaseIterable {
        case left, right, full, nextDisplay
        case leftThird, centerThird, rightThird
        case topLeft, topRight, bottomLeft, bottomRight
        case center

        /// The four kept from the start, in the Window Snapping group.
        static let basic: [Target] = [.left, .right, .full, .nextDisplay]
        /// The layouts panel's order.
        static let layouts: [Target] = [.left, .right, .leftThird, .centerThird, .rightThird,
                                        .topLeft, .topRight, .bottomLeft, .bottomRight, .full, .center, .nextDisplay]

        var name: String {
            switch self {
            case .left: return "Left Half"
            case .right: return "Right Half"
            case .full: return "Fill Screen"
            case .nextDisplay: return "Next Display"
            case .leftThird: return "Left Third"
            case .centerThird: return "Center Third"
            case .rightThird: return "Right Third"
            case .topLeft: return "Top Left"
            case .topRight: return "Top Right"
            case .bottomLeft: return "Bottom Left"
            case .bottomRight: return "Bottom Right"
            case .center: return "Center"
            }
        }

        /// The part of the screen it takes, as fractions measured from the
        /// screen's top left; nil for the next display.
        var region: CGRect? {
            let third: CGFloat = 1.0 / 3
            switch self {
            case .left: return CGRect(x: 0, y: 0, width: 0.5, height: 1)
            case .right: return CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
            case .full: return CGRect(x: 0, y: 0, width: 1, height: 1)
            case .nextDisplay: return nil
            case .leftThird: return CGRect(x: 0, y: 0, width: third, height: 1)
            case .centerThird: return CGRect(x: third, y: 0, width: third, height: 1)
            case .rightThird: return CGRect(x: 2 * third, y: 0, width: third, height: 1)
            case .topLeft: return CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
            case .topRight: return CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
            case .bottomLeft: return CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)
            case .bottomRight: return CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
            case .center: return CGRect(x: 0.2, y: 0.15, width: 0.6, height: 0.7)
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
            case .leftThird: candidates = ["rectangle.leftthird.inset.filled", "rectangle.split.3x1"]
            case .centerThird: candidates = ["rectangle.center.inset.filled", "rectangle.split.3x1"]
            case .rightThird: candidates = ["rectangle.rightthird.inset.filled", "rectangle.split.3x1"]
            case .topLeft: candidates = ["rectangle.inset.topleft.filled", "rectangle.split.2x2"]
            case .topRight: candidates = ["rectangle.inset.topright.filled", "rectangle.split.2x2"]
            case .bottomLeft: candidates = ["rectangle.inset.bottomleft.filled", "rectangle.split.2x2"]
            case .bottomRight: candidates = ["rectangle.inset.bottomright.filled", "rectangle.split.2x2"]
            case .center: candidates = ["rectangle.center.inset.filled", "macwindow"]
            }
            return candidates.first { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil } ?? "macwindow"
        }
    }

    /// The layout key's icon (`"to": "choose"`).
    static var chooserSymbol: String {
        ["rectangle.split.2x1", "rectangle.inset.filled"]
            .first { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil } ?? "macwindow"
    }

    /// Where a target with a region puts a window on a screen whose usable
    /// area is `area` (Cocoa coordinates, origin bottom left). Edges are
    /// rounded to whole points, so neighbors (two halves, three thirds) meet.
    static func rect(for region: CGRect, in area: NSRect) -> NSRect {
        let left = (area.minX + region.minX * area.width).rounded()
        let right = (area.minX + region.maxX * area.width).rounded()
        // The region measures down from the top; Cocoa measures up from the bottom.
        let top = (area.maxY - region.minY * area.height).rounded()
        let bottom = (area.maxY - region.maxY * area.height).rounded()
        return NSRect(x: left, y: bottom, width: right - left, height: top - bottom)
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
            if let region = target.region {
                goal = rect(for: region, in: area)
            } else {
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
