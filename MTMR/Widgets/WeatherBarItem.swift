//
//  WeatherBarItem.swift
//  MTMR
//
//  Created by Daniel Apatin on 18.04.2018.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//
//  The weather where the Mac is, from OpenWeather every "refreshInterval"
//  seconds. Stays hidden without a reading.
//
//    { "type": "weather", "api_key": "…", "units": "metric", "icon_type": "images", "refreshInterval": 1800 }
//
//  "api_key": your own OpenWeather key, rather than the shared one.
//  "units": "metric", "imperial" or "standard". "icon_type": "text" or "images", for MTMR's look.
//

import Cocoa

class WeatherBarItem: CustomButtonTouchBarItem, TearDownable {
    override class var spokenName: String? { "Weather" }

    private let activity: NSBackgroundActivityScheduler
    private var place: WeatherLocation?
    private let units: String
    private let apiKey: String
    private var request: URLSessionDataTask?
    private static let iconImages = ["01d": "☀️", "01n": "☀️", "02d": "⛅️", "02n": "⛅️", "03d": "☁️", "03n": "☁️", "04d": "☁️", "04n": "☁️", "09d": "⛅️", "09n": "⛅️", "10d": "🌦", "10n": "🌦", "11d": "🌩", "11n": "🌩", "13d": "❄️", "13n": "❄️", "50d": "🌫", "50n": "🌫"]
    private static let iconTexts = ["01d": "☀", "01n": "☀", "02d": "☁", "02n": "☁", "03d": "☁", "03n": "☁", "04d": "☁", "04n": "☁", "09d": "☂", "09n": "☂", "10d": "☂", "10n": "☂", "11d": "☈", "11n": "☈", "13d": "☃", "13n": "☃", "50d": "♨", "50n": "♨"]
    private let icons: [String: String]

    init(identifier: NSTouchBarItem.Identifier, interval: TimeInterval, units: String, api_key: String, icon_type: String? = "text") {
        activity = NSBackgroundActivityScheduler(identifier: "\(identifier.rawValue).updatecheck")
        activity.interval = interval
        self.units = units
        apiKey = api_key

        icons = icon_type == "images" ? WeatherBarItem.iconImages : WeatherBarItem.iconTexts

        super.init(identifier: identifier, title: "")
        hideUntilFirstTitle()

        guard let place = WeatherLocation.ifAllowed(ready: { [weak self] in self?.updateWeather() }) else { return }
        self.place = place

        activity.repeats = true
        activity.qualityOfService = .utility
        // Weakly: the scheduler holds this block, so a strong capture kept the item
        // (and its updates) alive after the bar replaced it.
        activity.schedule { [weak self] (completion: NSBackgroundActivityScheduler.CompletionHandler) in
            // The scheduler calls this off the main thread.
            DispatchQueue.main.async { self?.place?.locate() }
            completion(NSBackgroundActivityScheduler.Result.finished)
        }
        place.locate()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// One reply from OpenWeather.
    struct Reading: Equatable {
        var temperature: Int
        /// OpenWeather's code for the condition ("01d"); empty when it's missing.
        var icon = ""
        var low: Int?
        var high: Int?
    }

    static func url(latitude: Double, longitude: Double, units: String, apiKey: String) -> URL? {
        var components = URLComponents(string: "https://api.openweathermap.org/data/2.5/weather")
        components?.queryItems = [URLQueryItem(name: "lat", value: "\(latitude)"), URLQueryItem(name: "lon", value: "\(longitude)"),
                                  URLQueryItem(name: "units", value: units), URLQueryItem(name: "appid", value: apiKey)]
        return components?.url
    }

    /// Nil when the reply isn't a weather report (an error, a captive portal's page).
    static func parse(_ data: Data) -> Reading? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let main = json["main"] as? [String: Any], let temperature = main["temp"] as? Double else { return nil }
        let condition = (json["weather"] as? [[String: Any]])?.first
        return Reading(temperature: Int(temperature), icon: condition?["icon"] as? String ?? "",
                       low: (main["temp_min"] as? Double).map { Int($0.rounded()) },
                       high: (main["temp_max"] as? Double).map { Int($0.rounded()) })
    }

    private func updateWeather() {
        guard let here = place?.current?.coordinate,
              let url = WeatherBarItem.url(latitude: here.latitude, longitude: here.longitude, units: units, apiKey: apiKey) else { return }
        request?.cancel()
        request = URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let reading = data.flatMap(WeatherBarItem.parse) else { return }
            DispatchQueue.main.async { self?.show(reading) }
        }
        request?.resume()
    }

    private func show(_ reading: Reading) {
        if theme.stripeWidgets {
            showStripe(reading)
        } else {
            title = "\(icons[reading.icon] ?? "") \(reading.temperature)\(units == "metric" ? "°C" : "°F")"
        }
    }

    /// Stripe's weather: the condition as a colored symbol, the temperature in
    /// bold, and the day's high and low stacked small beside it.
    private func showStripe(_ reading: Reading) {
        let (symbol, color) = WeatherBarItem.condition(reading.icon)
        if style.symbol == nil {
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)
                    .applying(NSImage.SymbolConfiguration(paletteColors: color)))
        }
        let text = NSMutableAttributedString(attributedString: StripeReadout.figure("\(reading.temperature)°"))
        if let low = reading.low, let high = reading.high {
            text.append(StripeReadout.gap(5))
            text.append(StripeReadout.stacked(StripeReadout.small("H \(high)"), StripeReadout.small("L \(low)")))
        }
        attributedTitle = text
    }

    /// OpenWeather's icon code as an SF Symbol and its colors (day and night alike).
    static func condition(_ code: String) -> (String, [NSColor]) {
        let sun = Accent.yellow, rain = Accent.cyan
        let cloud = NSColor(white: 0.9, alpha: 1)
        let night = code.hasSuffix("n")
        switch code.prefix(2) {
        case "01": return night ? ("moon.stars.fill", [cloud, sun]) : ("sun.max.fill", [sun])
        case "02": return night ? ("cloud.moon.fill", [cloud, sun]) : ("cloud.sun.fill", [cloud, sun])
        case "03", "04": return ("cloud.fill", [cloud])
        case "09", "10": return ("cloud.rain.fill", [cloud, rain])
        case "11": return ("cloud.bolt.rain.fill", [cloud, sun])
        case "13": return ("snowflake", [cloud])
        case "50": return ("cloud.fog.fill", [cloud])
        default: return ("thermometer.medium", [cloud])
        }
    }

    func tearDown() {
        activity.invalidate()
        request?.cancel()
        place?.stop()
        place = nil
    }

    deinit {
        activity.invalidate()
    }
}
