// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import CoreServices

/// Rows that answer what was typed, the way a sum does: currency conversions
/// with cached rates, the time somewhere else, a dictionary definition.
enum LauncherAnswers {
    static func entries(for query: String) -> [CommandBarEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2 else { return [] }
        if let currency = LauncherAnswerParsing.currency(trimmed) {
            return currencyEntries(currency)
        }
        if let place = LauncherAnswerParsing.timePlace(trimmed),
           let zone = LauncherAnswerParsing.timeZone(for: place) {
            return [timeEntry(place: place, zone: zone)]
        }
        if let term = LauncherAnswerParsing.defineTerm(trimmed), let entry = defineEntry(term) {
            return [entry]
        }
        return []
    }

    // MARK: - Currency

    private static func currencyEntries(_ query: LauncherAnswerParsing.CurrencyQuery) -> [CommandBarEntry] {
        let text = FeatureStrings.launcher(L10n.shared.language)
        let local = Locale.current.currency?.identifier ?? "USD"
        var targets: [String]
        if let to = query.to {
            targets = [to]
        } else {
            targets = [local, "USD", "EUR"].filter { $0 != query.from }
            var seen = Set<String>()
            targets = targets.filter { seen.insert($0).inserted }.prefix(2).map { $0 }
        }
        let rates = LauncherCurrencyRates.shared
        rates.refreshIfStale()
        return targets.compactMap { target in
            let pair = "\(query.from) → \(target)"
            guard let eurRates = rates.eurRates else {
                return CommandBarEntry(id: "math.currency.\(target)", title: pair,
                                       subtitle: rates.fetching ? text.pageLoading : text.currencyRetry,
                                       icon: .symbol("dollarsign.arrow.circlepath"),
                                       countsUsage: false, keepsBarOpen: true) { _ in
                    guard !rates.fetching else { return }
                    rates.refreshIfStale(retry: true)
                    LauncherRegistry.shared.providerDidChange()
                }
            }
            guard let value = LauncherAnswerParsing.convert(query.amount, from: query.from, to: target,
                                                            eurRates: eurRates) else { return nil }
            let formatted = format(value, code: target)
            let source = format(query.amount, code: query.from)
            var row = CommandBarEntry(
                id: "math.currency.\(target)", title: formatted,
                subtitle: "\(source) · \(rates.isFresh ? text.currencyCaption : text.currencyStale)",
                icon: .symbol("dollarsign.arrow.circlepath"),
                isAnswer: true, countsUsage: false,
                run: { _ in LauncherActions.copyText(plain(value, code: target)) })
            row.launcher = LauncherRowDetail(primaryActionTitle: text.primaryCopy, copyText: plain(value, code: target))
            return row
        }
    }

    static func format(_ value: Double, code: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = code
        formatter.maximumFractionDigits = value >= 1 ? 2 : 4
        formatter.minimumFractionDigits = code == "JPY" || code == "KRW" ? 0 : 2
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f %@", locale: Locale.current, value, code)
    }

    private static func plain(_ value: Double, code: String) -> String {
        String(format: value >= 1 ? "%.2f" : "%.4f", locale: Locale.current, value)
    }

    // MARK: - Time zones

    private static func timeEntry(place: String, zone: TimeZone) -> CommandBarEntry {
        let text = FeatureStrings.launcher(L10n.shared.language)
        let now = Date()
        let time = DateFormatter()
        time.timeZone = zone
        time.timeStyle = .short
        time.dateStyle = .none
        let day = DateFormatter()
        day.timeZone = zone
        day.setLocalizedDateFormatFromTemplate("EEEE MMMd")
        let name = LauncherAnswerParsing.placeName(place, zone: zone)
        let offset = LauncherAnswerParsing.offsetDescription(zone, from: .current, at: now)
        let abbreviation = zone.abbreviation(for: now) ?? zone.identifier
        let value = time.string(from: now)
        var row = CommandBarEntry(
            id: "math.time.\(zone.identifier)", title: value,
            subtitle: String(format: text.timeZoneCaptionFormat, name, day.string(from: now))
                + " · \(abbreviation) · \(offset)",
            icon: .symbol("globe"), isAnswer: true, countsUsage: false,
            run: { _ in LauncherActions.copyText(value) })
        row.launcher = LauncherRowDetail(primaryActionTitle: text.primaryCopy, copyText: value)
        return row
    }

    // MARK: - Dictionary

    static func definition(of term: String) -> String? {
        let range = CFRange(location: 0, length: (term as NSString).length)
        guard let definition = DCSCopyTextDefinition(nil, term as CFString, range)?.takeRetainedValue() else {
            return nil
        }
        return definition as String
    }

    private static func defineEntry(_ term: String) -> CommandBarEntry? {
        guard let definition = definition(of: term) else { return nil }
        let text = FeatureStrings.launcher(L10n.shared.language)
        var row = CommandBarEntry(
            id: "math.define", title: term,
            subtitle: CommandBarText.preview(definition.replacingOccurrences(of: "\n", with: " "), limit: 110),
            icon: .symbol("character.book.closed"), countsUsage: false, keepsBarOpen: true,
            run: { _ in
                let model = LauncherDetailModel(
                    body: LauncherAnswers.readableDefinition(definition),
                    icon: .symbol("character.book.closed"),
                    actions: [
                        .init(id: "copy", title: text.actionCopy, symbolName: "doc.on.doc") {
                            LauncherActions.copyText(definition)
                        },
                        .init(id: "dictionary", title: "Open in Dictionary", symbolName: "book") {
                            CommandBarService.shared.hide()
                            var allowed = CharacterSet.urlPathAllowed
                            allowed.remove(charactersIn: "/")
                            let encoded = term.addingPercentEncoding(withAllowedCharacters: allowed) ?? term
                            if let url = URL(string: "dict://\(encoded)") { NSWorkspace.shared.open(url) }
                        },
                    ])
                LauncherNavigator.shared.push(.detail(term, icon: .symbol("character.book.closed"), model: model))
            })
        row.launcher = LauncherRowDetail(primaryActionTitle: text.actionOpen, copyText: definition)
        return row
    }

    /// The dictionary returns one run-on paragraph; numbered senses and
    /// the parts of speech read better on lines of their own.
    static func readableDefinition(_ raw: String) -> String {
        var text = raw
        for marker in [" noun ", " verb ", " adjective ", " adverb ", " ORIGIN ", " PHRASES ", " DERIVATIVES "] {
            text = text.replacingOccurrences(of: marker, with: "\n\n" + marker.trimmingCharacters(in: .whitespaces) + " ")
        }
        for number in 2...9 {
            text = text.replacingOccurrences(of: " \(number) ", with: "\n\(number) ")
        }
        return text
    }
}

/// ECB reference rates from frankfurter.app, cached on this Mac. Fetched at
/// most twice a day and only after a conversion is typed.
final class LauncherCurrencyRates {
    static let shared = LauncherCurrencyRates()

    private struct Cache: Codable {
        let fetchedAt: Date
        let rates: [String: Double]
    }

    private var cache: Cache?
    private(set) var fetching = false
    private var retryAfter = Date.distantPast

    private init() {
        if let data = UserDefaults.standard.data(forKey: DefaultsKey.launcherCurrencyRates) {
            cache = try? JSONDecoder().decode(Cache.self, from: data)
        }
    }

    var eurRates: [String: Double]? { cache?.rates }
    var isFresh: Bool { cache.map { Date().timeIntervalSince($0.fetchedAt) < 36 * 3600 } ?? false }

    func refreshIfStale(retry: Bool = false) {
        guard retry || Date() >= retryAfter else { return }
        if let cache, Date().timeIntervalSince(cache.fetchedAt) < 12 * 3600 { return }
        guard !fetching, let url = URL(string: "https://api.frankfurter.app/latest?from=EUR") else { return }
        fetching = true
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        URLSession.shared.dataTask(with: request) { [weak self] data, response, _ in
            let rates = data.flatMap { LauncherCurrencyRates.parse($0) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.fetching = false
                guard let rates, (response as? HTTPURLResponse)?.statusCode == 200 else {
                    self.retryAfter = Date().addingTimeInterval(60)
                    if self.cache == nil { LauncherRegistry.shared.providerDidChange() }
                    return
                }
                let cache = Cache(fetchedAt: Date(), rates: rates)
                self.cache = cache
                if let data = try? JSONEncoder().encode(cache) {
                    UserDefaults.standard.set(data, forKey: DefaultsKey.launcherCurrencyRates)
                }
                LauncherRegistry.shared.providerDidChange()
            }
        }.resume()
    }

    static func parse(_ data: Data) -> [String: Double]? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rates = object["rates"] as? [String: Double], !rates.isEmpty else { return nil }
        return rates
    }
}
