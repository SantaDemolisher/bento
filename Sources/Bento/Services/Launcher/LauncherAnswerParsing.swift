// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

/// Reading what was typed as a question the launcher can answer on the spot.
/// Pure, so every phrasing is pinned by tests.
enum LauncherAnswerParsing {
    // MARK: - Currency

    struct CurrencyQuery: Equatable {
        let amount: Double
        let from: String
        /// Nil when no target was named: the answer uses the Mac's currency.
        let to: String?
    }

    /// The currencies the European Central Bank publishes reference rates for.
    static let currencyCodes: Set<String> = [
        "AUD", "BGN", "BRL", "CAD", "CHF", "CNY", "CZK", "DKK", "EUR", "GBP", "HKD", "HUF",
        "IDR", "ILS", "INR", "ISK", "JPY", "KRW", "MXN", "MYR", "NOK", "NZD", "PHP", "PLN",
        "RON", "SEK", "SGD", "THB", "TRY", "USD", "ZAR",
    ]

    private static let currencyWords: [String: String] = [
        "$": "USD", "us$": "USD", "dollar": "USD", "dollars": "USD", "bucks": "USD",
        "€": "EUR", "euro": "EUR", "euros": "EUR",
        "£": "GBP", "pound": "GBP", "pounds": "GBP", "quid": "GBP",
        "¥": "JPY", "yen": "JPY", "₹": "INR", "rupee": "INR", "rupees": "INR",
        "franc": "CHF", "francs": "CHF", "₩": "KRW", "won": "KRW",
        "yuan": "CNY", "rmb": "CNY", "renminbi": "CNY", "r$": "BRL", "real": "BRL", "reais": "BRL",
        "peso": "MXN", "pesos": "MXN", "lira": "TRY", "₺": "TRY", "c$": "CAD", "a$": "AUD",
        "zloty": "PLN", "krona": "SEK", "kronor": "SEK", "rand": "ZAR", "shekel": "ILS", "₪": "ILS",
    ]

    static func currencyCode(_ word: String) -> String? {
        let lower = word.lowercased()
        if let code = currencyWords[lower] { return code }
        let upper = word.uppercased()
        return currencyCodes.contains(upper) ? upper : nil
    }

    /// "100 usd to eur", "usd to eur 100", "$50 in gbp", "€20", "30 eur", "1.5k jpy to usd".
    static func currency(_ query: String, locale: Locale = .current) -> CurrencyQuery? {
        var text = query.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: .widthInsensitive, locale: nil).lowercased()
        guard !text.isEmpty, text.count <= 48 else { return nil }
        let grouping = locale.groupingSeparator ?? ","
        if let separator = grouping.first, separator.isWhitespace, grouping.count == 1 {
            // A pasted number can contain the locale's whitespace thousands
            // separator. Preserve it only where it connects digits.
            let characters = Array(text)
            text = String(characters.indices.map { index in
                if characters[index] == separator, index > 0, index + 1 < characters.count,
                   characters[index - 1].isNumber, characters[index + 1].isNumber { return "'" }
                return characters[index]
            })
        }
        // Symbols glued to a number become their own word: "$100" → "$ 100".
        for symbol in ["us$", "r$", "c$", "a$"] {
            if let code = currencyWords[symbol] {
                text = text.replacingOccurrences(of: symbol, with: " \(code) ")
            }
        }
        for symbol in ["$", "€", "£", "¥", "₹", "₩", "₺", "₪"] {
            text = text.replacingOccurrences(of: symbol, with: " \(symbol) ")
        }
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        // Glued codes: "100usd" → "100 usd".
        words = words.flatMap { word -> [String] in
            guard let split = word.firstIndex(where: { $0.isLetter }), split != word.startIndex,
                  word[..<split].allSatisfy({ $0.isNumber || $0 == "." || $0 == "," || $0 == "'" || String($0) == grouping }),
                  currencyCode(String(word[split...])) != nil else { return [word] }
            return [String(word[..<split]), String(word[split...])]
        }
        // "100 usd to eur =" asks for the same answer.
        let endsWithEquals = words.last == "="
        if endsWithEquals { words.removeLast() }
        guard !words.isEmpty else { return nil }
        var amount: Double?
        var codes: [String] = []
        var sawConnector = false
        for (index, word) in words.enumerated() {
            if ["to", "in", "into", "=", "as", "->", "→"].contains(word) {
                // One currency follows, then the amount if it wasn't first.
                guard codes.count == 1, !sawConnector,
                      index == words.count - (amount == nil ? 3 : 2) else { return nil }
                sawConnector = true
                continue
            }
            if let code = currencyCode(word) {
                codes.append(code)
                continue
            }
            if amount == nil, !sawConnector || codes.count == 2, let value = number(word, locale: locale) {
                amount = value
                continue
            }
            return nil
        }
        guard let value = amount, let from = codes.first, codes.count <= 2 else { return nil }
        if codes.count == 2 { return CurrencyQuery(amount: value, from: from, to: codes[1]) }
        // "to eur" with no source is not a conversion.
        return sawConnector || endsWithEquals ? nil : CurrencyQuery(amount: value, from: from, to: nil)
    }

    /// "1,234.5", "2k", "1.5m".
    private static func number(_ word: String, locale: Locale) -> Double? {
        var text = word
        var scale = 1.0
        if text.hasSuffix("k") { scale = 1_000; text.removeLast() }
        else if text.hasSuffix("m") { scale = 1_000_000; text.removeLast() }
        if text.hasPrefix("+") { text.removeFirst() }
        guard let value = CommandBarExpressions.numericLiteral(text, locale: locale),
              value.isFinite, value >= 0 else { return nil }
        let scaled = value * scale
        return scaled.isFinite ? scaled : nil
    }

    /// Converts through the euro, which is what ECB rates are quoted against.
    static func convert(_ amount: Double, from: String, to: String, eurRates: [String: Double]) -> Double? {
        func perEuro(_ code: String) -> Double? { code == "EUR" ? 1 : eurRates[code] }
        guard let fromRate = perEuro(from), let toRate = perEuro(to),
              fromRate.isFinite, fromRate > 0, toRate.isFinite, toRate > 0 else { return nil }
        let result = amount / fromRate * toRate
        return result.isFinite ? result : nil
    }

    // MARK: - Time zones

    /// The place in "time in tokyo", "tokyo time", "what time is it in nyc".
    static func timePlace(_ query: String) -> String? {
        let text = query.trimmingCharacters(in: .whitespaces).lowercased()
            .replacingOccurrences(of: "?", with: "")
        let prefixes = ["what time is it in ", "what's the time in ", "time in ", "now in ", "time at ", "clock in "]
        for prefix in prefixes where text.hasPrefix(prefix) {
            let place = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            return place.isEmpty ? nil : place
        }
        if text.hasSuffix(" time") {
            let place = String(text.dropLast(5)).trimmingCharacters(in: .whitespaces)
            return place.isEmpty ? nil : place
        }
        return nil
    }

    private static let placeAliases: [String: String] = [
        "nyc": "America/New_York", "new york city": "America/New_York", "ny": "America/New_York",
        "boston": "America/New_York", "miami": "America/New_York", "washington": "America/New_York",
        "dc": "America/New_York", "atlanta": "America/New_York", "philadelphia": "America/New_York",
        "sf": "America/Los_Angeles", "san francisco": "America/Los_Angeles", "bay area": "America/Los_Angeles",
        "seattle": "America/Los_Angeles", "la": "America/Los_Angeles", "silicon valley": "America/Los_Angeles",
        "san diego": "America/Los_Angeles", "portland": "America/Los_Angeles",
        "austin": "America/Chicago", "dallas": "America/Chicago", "houston": "America/Chicago",
        "denver": "America/Denver", "phoenix": "America/Phoenix", "toronto": "America/Toronto",
        "uk": "Europe/London", "england": "Europe/London", "britain": "Europe/London",
        "germany": "Europe/Berlin", "munich": "Europe/Berlin", "france": "Europe/Paris",
        "spain": "Europe/Madrid", "italy": "Europe/Rome", "netherlands": "Europe/Amsterdam",
        "switzerland": "Europe/Zurich", "sweden": "Europe/Stockholm", "poland": "Europe/Warsaw",
        "portugal": "Europe/Lisbon", "ireland": "Europe/Dublin", "turkey": "Europe/Istanbul",
        "russia": "Europe/Moscow", "ukraine": "Europe/Kyiv", "kyiv": "Europe/Kyiv",
        "japan": "Asia/Tokyo", "india": "Asia/Kolkata", "mumbai": "Asia/Kolkata", "delhi": "Asia/Kolkata",
        "new delhi": "Asia/Kolkata", "bangalore": "Asia/Kolkata", "bengaluru": "Asia/Kolkata",
        "china": "Asia/Shanghai", "beijing": "Asia/Shanghai", "korea": "Asia/Seoul",
        "south korea": "Asia/Seoul", "singapore": "Asia/Singapore", "hong kong": "Asia/Hong_Kong",
        "taiwan": "Asia/Taipei", "dubai": "Asia/Dubai", "uae": "Asia/Dubai", "israel": "Asia/Jerusalem",
        "tel aviv": "Asia/Jerusalem", "australia": "Australia/Sydney", "melbourne": "Australia/Melbourne",
        "new zealand": "Pacific/Auckland", "nz": "Pacific/Auckland", "brazil": "America/Sao_Paulo",
        "mexico": "America/Mexico_City", "argentina": "America/Argentina/Buenos_Aires",
        "south africa": "Africa/Johannesburg", "egypt": "Africa/Cairo", "nigeria": "Africa/Lagos",
        "kenya": "Africa/Nairobi", "hawaii": "Pacific/Honolulu", "alaska": "America/Anchorage",
        "utc": "UTC", "gmt": "GMT", "zulu": "UTC",
    ]

    /// The time zone a place names: an alias, an IANA city, or an abbreviation.
    static func timeZone(for place: String) -> TimeZone? {
        let key = place.lowercased().trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return nil }
        if let identifier = placeAliases[key] { return TimeZone(identifier: identifier) }
        let underscored = key.replacingOccurrences(of: " ", with: "_")
        if let identifier = TimeZone.knownTimeZoneIdentifiers.first(where: {
            let name = $0.lowercased()
            return name == underscored || name.split(separator: "/").last.map(String.init) == underscored
        }) {
            return TimeZone(identifier: identifier)
        }
        if key.count <= 5, let zone = TimeZone(abbreviation: key.uppercased()) { return zone }
        return nil
    }

    /// "Tokyo" from "Asia/Tokyo"; the place as typed, capitalized, for aliases.
    static func placeName(_ place: String, zone: TimeZone) -> String {
        if placeAliases[place.lowercased()] == nil,
           let city = zone.identifier.split(separator: "/").last, zone.identifier.contains("/") {
            return city.replacingOccurrences(of: "_", with: " ")
        }
        return place.count <= 3 ? place.uppercased() : place.capitalized
    }

    /// "+9 h", "−4.5 h", "same time" relative to here.
    static func offsetDescription(_ zone: TimeZone, from local: TimeZone, at date: Date) -> String {
        let seconds = zone.secondsFromGMT(for: date) - local.secondsFromGMT(for: date)
        if seconds == 0 { return "same time as here" }
        let hours = Double(seconds) / 3600
        let magnitude = abs(hours)
        let text = magnitude.formatted(.number.precision(.fractionLength(0...2)))
        return hours > 0 ? "\(text) h ahead" : "\(text) h behind"
    }

    // MARK: - Definitions

    /// The word in "define serendipity", "serendipity meaning", "meaning of X".
    static func defineTerm(_ query: String) -> String? {
        let text = query.trimmingCharacters(in: .whitespaces)
        let lower = text.lowercased()
        for prefix in ["define ", "definition of ", "meaning of ", "dict "] where lower.hasPrefix(prefix) {
            let term = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            return term.isEmpty || term.count > 40 ? nil : term
        }
        for suffix in [" meaning", " definition"] where lower.hasSuffix(suffix) {
            let term = String(text.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
            return term.isEmpty || term.count > 40 ? nil : term
        }
        return nil
    }
}
