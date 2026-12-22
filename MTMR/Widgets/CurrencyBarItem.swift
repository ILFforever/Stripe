//
//  CurrencyBarItem.swift
//  MTMR
//
//  Created by Daniel Apatin on 18.04.2018.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//
//  An exchange rate, from Coinbase every "refreshInterval" seconds. Stays
//  hidden without a reading.
//
//    { "type": "currency", "from": "BTC", "to": "USD", "full": false, "refreshInterval": 600 }
//
//  "full": both currencies' symbols and all the decimals, in MTMR's look.
//

import Cocoa

class CurrencyBarItem: CustomButtonTouchBarItem, TearDownable {
    private let activity: NSBackgroundActivityScheduler
    private let from: String
    private let to: String
    private let full: Bool
    private var request: URLSessionDataTask?
    private var oldValue: Float32?
    /// The first reading since Stripe started, for the change Stripe's design shows.
    private var firstValue: Float32?

    private static let symbols = [
        "USD": "$",
        "EUR": "€",
        "RUB": "₽",
        "JPY": "¥",
        "GBP": "₤",
        "CAD": "$",
        "KRW": "₩",
        "CNY": "¥",
        "AUD": "$",
        "BRL": "R$",
        "IDR": "Rp",
        "MXN": "$",
        "SGD": "$",
        "BTC": "฿",
        "LTC": "Ł",
        "ETH": "Ξ",
        "SOL": "◎",
        "DOT": "●",
        "DOGE": "Ð",
        "XMR": "ɱ",
        "ADA": "₳",
        "PLN": "zł",
        "UAH": "₴",
    ]
    private static let decimals = [
        "USD": 4,
        "EUR": 4,
        "RUB": 2,
        "JPY": 2,
        "GBP": 4,
        "CAD": 4,
        "KRW": 4,
        "CNY": 4,
        "AUD": 4,
        "BRL": 4,
        "IDR": 1,
        "MXN": 2,
        "SGD": 4,
        "CHF": 4,
        "BTC": 3,
        "LTC": 2,
        "ETH": 2,
        "DOT": 3,
        "DOGE": 4,
        "ADA": 3,
        "USDT": 3
    ]

    init(identifier: NSTouchBarItem.Identifier, interval: TimeInterval, from: String, to: String, full: Bool) {
        activity = NSBackgroundActivityScheduler(identifier: "\(identifier.rawValue).updatecheck")
        activity.interval = interval
        self.from = from
        self.to = to
        self.full = full

        super.init(identifier: identifier, title: "")
        keyName = "\(from) in \(to)"
        hideUntilFirstTitle()

        activity.repeats = true
        activity.qualityOfService = .utility
        // Weakly: the scheduler holds this block, so a strong capture kept the item
        // (and its updates) alive after the bar replaced it.
        activity.schedule { [weak self] (completion: NSBackgroundActivityScheduler.CompletionHandler) in
            DispatchQueue.main.async { self?.updateCurrency() }
            completion(NSBackgroundActivityScheduler.Result.finished)
        }
        updateCurrency()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static func url(from: String) -> URL? {
        var components = URLComponents(string: "https://api.coinbase.com/v2/exchange-rates")
        components?.queryItems = [URLQueryItem(name: "currency", value: from)]
        return components?.url
    }

    /// The rate `to` in Coinbase's reply; nil when the reply isn't one, or doesn't have it.
    static func parse(_ data: Data, to: String) -> Float32? {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let rates = (json?["data"] as? [String: Any])?["rates"] as? [String: Any]
        return (rates?[to] as? String).flatMap { Float32($0) }
    }

    /// MTMR's text: "$1.23", or with `full` "€$‣1.2345" (as many decimals as suit the currency).
    static func text(_ value: Float32, from: String, to: String, full: Bool) -> String {
        let prefix = symbols[from] ?? from
        guard full else { return String(format: "%@%.2f", prefix, value) }
        let scale = pow(10, Float(decimals[to] ?? 2))
        return "\(prefix)\(symbols[to] ?? to)‣\((value * scale).rounded() / scale)"
    }

    private func updateCurrency() {
        guard let url = CurrencyBarItem.url(from: from) else { return }
        let to = self.to
        request?.cancel()
        request = URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let value = data.flatMap({ CurrencyBarItem.parse($0, to: to) }) else { return }
            DispatchQueue.main.async { self?.show(value) }
        }
        request?.resume()
    }

    private func show(_ value: Float32) {
        if theme.stripeWidgets {
            showStripe(value)
            return
        }
        let color: NSColor = oldValue.map { $0 < value ? .green : $0 > value ? .red : .white } ?? .white
        oldValue = value
        let title = CurrencyBarItem.text(value, from: from, to: to, full: full)

        // The title is empty until the first reading arrives.
        let regularFont = (attributedTitle.length > 0 ? attributedTitle.attribute(.font, at: 0, effectiveRange: nil) as? NSFont : nil)
            ?? NSFont.systemFont(ofSize: 15)
        let newTitle = NSMutableAttributedString(string: title, attributes: [.foregroundColor: color, .font: regularFont, .baselineOffset: 1])
        newTitle.setAlignment(.center, range: NSRange(location: 0, length: title.count))
        attributedTitle = newTitle
    }

    /// Stripe's currency: the pair stacked small, the price in bold, and how far
    /// it has moved since Stripe started, green up and red down.
    private func showStripe(_ value: Float32) {
        let first = firstValue ?? value
        firstValue = first
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = value >= 1000 ? 0 : value >= 1 ? 2 : 4
        formatter.minimumFractionDigits = value >= 1000 ? 0 : 2
        let price = formatter.string(from: NSNumber(value: value)) ?? String(value)

        let text = NSMutableAttributedString(attributedString: StripeReadout.stacked(StripeReadout.small(from), StripeReadout.small(to)))
        text.append(StripeReadout.gap(5))
        text.append(StripeReadout.figure(price))
        let change = first == 0 ? 0 : Double((value - first) / first * 100)
        if abs(change) >= 0.05 {
            let up = change > 0
            let color = up ? Accent.green
                : Accent.red
            text.append(StripeReadout.gap(5))
            text.append(NSAttributedString(string: String(format: "%@ %.1f%%", up ? "▲" : "▼", abs(change)), attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium), .foregroundColor: color,
            ]))
        }
        attributedTitle = text
    }
    
    func tearDown() {
        activity.invalidate()
        request?.cancel()
    }

    deinit {
        activity.invalidate()
    }
}
