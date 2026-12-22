//
//  PrimaryInterface.swift
//  Stripe
//
//  Which network interface the Mac's traffic goes out on (Wi-Fi, Ethernet, a
//  VPN's tunnel), for the network item.
//

import Foundation
import SystemConfiguration

/// The interface the Mac's traffic goes out on, kept up to date by the system
/// configuration rather than by asking again and again.
final class PrimaryInterface {
    private static let keys = ["State:/Network/Global/IPv4", "State:/Network/Global/IPv6"]

    /// "en0", "utun4"; nil while offline.
    private(set) var name: String?
    /// Called on the main queue when `name` changes.
    var onChange: (() -> Void)?
    private var store: SCDynamicStore?

    /// What the store's callback gets: retained by the store, so a callback already
    /// on its way when this object goes away finds nil rather than freed memory.
    private final class Link {
        weak var owner: PrimaryInterface?
        init(_ owner: PrimaryInterface) { self.owner = owner }
    }

    init() {
        let link = Link(self)
        var context = SCDynamicStoreContext(version: 0, info: Unmanaged.passUnretained(link).toOpaque(), retain: { info in
            UnsafeRawPointer(Unmanaged<Link>.fromOpaque(info).retain().toOpaque())
        }, release: { info in
            Unmanaged<Link>.fromOpaque(info).release()
        }, copyDescription: nil)
        store = SCDynamicStoreCreate(nil, "Stripe network item" as CFString, { _, _, info in
            guard let info = info else { return }
            Unmanaged<Link>.fromOpaque(info).takeUnretainedValue().owner?.update()
        }, &context)
        withExtendedLifetime(link) {}
        if let store = store {
            SCDynamicStoreSetNotificationKeys(store, PrimaryInterface.keys as CFArray, nil)
            SCDynamicStoreSetDispatchQueue(store, .main)
        }
        update()
    }

    deinit { stop() }

    func stop() {
        if let store = store { SCDynamicStoreSetDispatchQueue(store, nil) }
        store = nil
    }

    private func update() {
        guard let store = store else { return }
        let now = PrimaryInterface.choose(from: PrimaryInterface.keys.map {
            SCDynamicStoreCopyValue(store, $0 as CFString) as? [String: Any]
        })
        guard now != name else { return }
        name = now
        onChange?()
    }

    /// The first of the IPv4 and IPv6 states that names a primary interface.
    static func choose(from states: [[String: Any]?]) -> String? {
        states.lazy.compactMap { $0?["PrimaryInterface"] as? String }.first
    }
}
