//
//  YandexWeatherBarItem.swift
//  MTMR
//
//  Created by bobrosoft on 22/07/2019.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//
//  The weather where the Mac is, read from Yandex's weather page every
//  "refreshInterval" seconds; a tap opens that page.
//
//    { "type": "yandexWeather", "refreshInterval": 1800 }
//

import Cocoa

class YandexWeatherBarItem: CustomButtonTouchBarItem, TearDownable {
    override class var spokenName: String? { "Weather" }

    private let activity: NSBackgroundActivityScheduler
    private var place: WeatherLocation?
    private static let icons = [
        "clear": "☀️",
        "mostly-clear": "🌤",
        "partly-cloudy": "⛅️",
        "overcast": "☁️",
        "cloudy": "☁️",
        "light-rain": "🌦",
        "drizzle": "💦",
        "rain": "🌧",
        "heavy-rain": "⛈",
        "storm": "🌩",
        "thunderstorm-with-rain": "⛈",
        "sleet": "☔️",
        "light-snow": "❄️",
        "snow": "🌨",
        "fog": "🌫"
    ]
    private var updateWeatherTask: URLSessionDataTask?

    init(identifier: NSTouchBarItem.Identifier, interval: TimeInterval) {
        activity = NSBackgroundActivityScheduler(identifier: "\(identifier.rawValue).updatecheck")
        activity.interval = interval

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
        updateWeather()
        place.locate()
        
        actions.append(ItemAction(trigger: .singleTap) { [weak self] in
            if let url = self?.pageURL { NSWorkspace.shared.open(url) }
        })
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The temperature and condition on Yandex's page, as the key shows them; nil if they aren't on it.
    static func parse(_ page: String) -> String? {
        guard let temperature = page.matchingStrings(regex: "fact__temp.*?temp__value.*?>(.*?)<").first?.item(at: 1) else { return nil }
        let condition = page.matchingStrings(regex: "\"condition\":\"(.*?)\"").first?.item(at: 1)
        return "\(condition.map { icons[$0] ?? $0 } ?? "?") \(temperature)°C"
    }

    private func updateWeather() {
        guard let url = pageURL else { return }
        var request = URLRequest(url: url)
        request.addValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_14_4) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/75.0.3770.100 Safari/537.36", forHTTPHeaderField: "user-agent") // important for the right format
        updateWeatherTask?.cancel()
        updateWeatherTask = URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            guard let text = (data?.utf8string).flatMap(YandexWeatherBarItem.parse) else { return }
            DispatchQueue.main.async { self?.title = text }
        }
        updateWeatherTask?.resume()
    }

    /// The page for where the Mac is; until that's known, Yandex goes by its network address.
    private var pageURL: URL? {
        let here = place?.current.map { "lat=\($0.coordinate.latitude)&lon=\($0.coordinate.longitude)&" } ?? ""
        return URL(string: "https://yandex.ru/pogoda/?\(here)lang=ru")
    }

    func tearDown() {
        activity.invalidate()
        updateWeatherTask?.cancel()
        place?.stop()
        place = nil
    }

    deinit {
        activity.invalidate()
    }
}

extension String {
    func matchingStrings(regex: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: regex, options: []) else { return [] }
        let nsString = self as NSString
        let results = regex.matches(in: self, options: [], range: NSMakeRange(0, nsString.length))
        return results.map { result in
            (0 ..< result.numberOfRanges).map {
                result.range(at: $0).location != NSNotFound
                    ? nsString.substring(with: result.range(at: $0))
                    : ""
            }
        }
    }
}

extension Array {
    func item(at index: Int) -> Element? {
        return indices.contains(index) ? self[index] : nil
    }
}
