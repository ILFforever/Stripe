//
//  WeatherLocation.swift
//  Stripe
//
//  Where the Mac is, for the weather items. Location updates run only until a
//  recent fix arrives, then stop until the next weather refresh asks again:
//  the weather needs a new place no more often than it needs new weather.
//

import CoreLocation

final class WeatherLocation: NSObject, CLLocationManagerDelegate {
    /// The last fix; nil until the first one.
    private(set) var current: CLLocation?
    private(set) var isLocating = false

    /// A fix older than this (the system hands over its last one first) is
    /// used for now, while waiting for a newer one.
    private static let freshAge: TimeInterval = 300
    /// Closer than this, a newer fix isn't worth asking for the weather again.
    private static let sameWeather: CLLocationDistance = 1000

    private let patience: TimeInterval
    private let updates: (Bool) -> Void
    /// Time to ask for the weather, at `current` if there is one.
    private let ready: () -> Void
    /// Held to clear its delegate, which it doesn't retain or watch.
    private var manager: CLLocationManager?
    private var giveUp: Timer?
    /// The place `ready` was last called for during this search.
    private var reported: CLLocation?

    /// Nil when location is off for the Mac or for Stripe.
    static func ifAllowed(ready: @escaping () -> Void) -> WeatherLocation? {
        let manager = CLLocationManager()
        guard manager.authorizationStatus != .restricted, manager.authorizationStatus != .denied else {
            print("User permission not given")
            return nil
        }
        guard CLLocationManager.locationServicesEnabled() else {
            print("Location services not enabled")
            return nil
        }
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        let location = WeatherLocation(updates: { $0 ? manager.startUpdatingLocation() : manager.stopUpdatingLocation() }, ready: ready)
        location.manager = manager
        manager.delegate = location
        return location
    }

    /// - Parameters:
    ///   - updates: starts (true) or stops location updates.
    ///   - patience: how long to wait for a recent fix once there's an older one to use.
    init(updates: @escaping (Bool) -> Void, patience: TimeInterval = 30, ready: @escaping () -> Void) {
        self.updates = updates
        self.patience = patience
        self.ready = ready
        super.init()
    }

    deinit {
        manager?.delegate = nil
        stop()
    }

    /// Finds where the Mac is now, then calls `ready`. Without any fix yet it
    /// keeps looking until there is one (say, until Wi-Fi is back).
    func locate() {
        guard !isLocating else { return }
        isLocating = true
        reported = nil
        if current != nil { startGivingUp() }
        updates(true)
    }

    func stop() {
        giveUp?.invalidate()
        giveUp = nil
        guard isLocating else { return }
        isLocating = false
        updates(false)
    }

    func received(_ location: CLLocation, now: Date = Date()) {
        guard isLocating else { return }
        let isFirst = current == nil
        current = location
        if now.timeIntervalSince(location.timestamp) <= WeatherLocation.freshAge {
            finish()
        } else if isFirst {
            startGivingUp()
            report()
        }
    }

    func failed(_ error: Error) {
        guard isLocating else { return }
        // Not found yet: the system keeps trying, and so does the first search.
        let denied = (error as? CLError)?.code == .denied
        if denied || current != nil { finish() }
    }

    private func startGivingUp() {
        giveUp?.invalidate()
        giveUp = Timer.scheduledTimer(withTimeInterval: patience, repeats: false) { [weak self] _ in self?.finish() }
    }

    private func finish() {
        stop()
        if let reported = reported, let current = current, current.distance(from: reported) < WeatherLocation.sameWeather { return }
        report()
    }

    private func report() {
        reported = current
        ready()
    }

    // MARK: CLLocationManagerDelegate

    func locationManager(_: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let location = locations.last { received(location) }
    }

    func locationManager(_: CLLocationManager, didFailWithError error: Error) {
        print(error)
        failed(error)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        // Allowed after a refusal stopped the search.
        if manager.authorizationStatus == .authorizedAlways, current == nil { locate() }
    }
}
