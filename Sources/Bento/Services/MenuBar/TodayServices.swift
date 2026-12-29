// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import Combine
import CoreLocation
import EventKit
import Network

/// One event as the Today view shows it. Display values only.
struct TodayEvent: Identifiable, Equatable, ClockCalendarSupport.AgendaEvent {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let allDay: Bool
    let location: String
    let calendarTitle: String
    let color: NSColor
    let meeting: ClockCalendarSupport.MeetingLink?
    let calendarItemIdentifier: String
    // Bento: event-alerts
    var calendarID = ""
    /// Stays the same when the event moves; one per occurrence of a repeating event.
    var alertKey = ""
}

/// Calendar events for the Today view and the clock dropdown.
final class TodayCalendarService: ObservableObject {
    static let shared = TodayCalendarService()

    enum Access: Equatable { case notDetermined, granted, denied }

    @Published private(set) var access: Access = .notDetermined
    @Published private(set) var events: [TodayEvent] = []
    @Published private(set) var loadedRange: DateInterval?

    private let store = EKEventStore.bento
    private var changeObserver: NSObjectProtocol?
    private var lastRequest: DateInterval?
    private var loadGeneration = 0

    private init() {
        refreshAccess()
    }

    func refreshAccess() {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: access = .granted
        case .notDetermined: access = .notDetermined
        default: access = .denied
        }
    }

    func requestAccess() {
        store.requestFullAccessToEvents { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.refreshAccess()
                Permissions.shared.refresh() // Bento: event-alerts
                if let range = self?.lastRequest { self?.load(range) }
            }
        }
    }

    /// Loads events for the visible month plus the next week.
    func load(month: Date, calendar: Calendar = .current) {
        let grid = ClockCalendarSupport.monthGrid(for: month, calendar: calendar)
        guard let first = grid.first, let last = grid.last else { return }
        let now = Date()
        let start = min(first, calendar.startOfDay(for: now))
        let end = max(calendar.date(byAdding: .day, value: 1, to: last) ?? last,
                      calendar.date(byAdding: .day, value: 8, to: now) ?? now)
        load(DateInterval(start: start, end: end))
    }

    func stop() {
        if let changeObserver { NotificationCenter.default.removeObserver(changeObserver) }
        changeObserver = nil
        lastRequest = nil
        loadGeneration += 1
        events = []
        loadedRange = nil
    }

    private func load(_ range: DateInterval) {
        guard AppFeature.menuBarClock.isAvailable else { return }
        lastRequest = range
        loadGeneration += 1
        let generation = loadGeneration
        refreshAccess()
        guard access == .granted else {
            events = []
            loadedRange = nil
            return
        }
        observeChanges()
        let store = self.store
        DispatchQueue.global(qos: .userInitiated).async {
            let events = Self.events(in: range, store: store)
            DispatchQueue.main.async {
                guard self.loadGeneration == generation else { return }
                self.events = events
                self.loadedRange = range
            }
        }
    }

    private static func events(in range: DateInterval, store: EKEventStore) -> [TodayEvent] {
        let predicate = store.predicateForEvents(withStart: range.start, end: range.end, calendars: nil)
        return store.events(matching: predicate).compactMap { event -> TodayEvent? in
            guard event.isShownInBento,
                  let start = event.startDate, let end = event.endDate else { return nil }
            let color = event.calendar.cgColor.flatMap { NSColor(cgColor: $0) } ?? .systemBlue
            return TodayEvent(id: (event.eventIdentifier ?? event.calendarItemIdentifier) + "@\(start.timeIntervalSinceReferenceDate)",
                              title: event.title?.isEmpty == false ? event.title! : "Untitled",
                              start: start, end: end, allDay: event.isAllDay,
                              location: event.location ?? "", calendarTitle: event.calendar.title,
                              color: color,
                              meeting: ClockCalendarSupport.meetingLink(url: event.url?.absoluteString,
                                                                        location: event.location, notes: event.notes),
                              calendarItemIdentifier: event.calendarItemIdentifier,
                              calendarID: event.calendar.calendarIdentifier,
                              alertKey: event.eventIdentifier.map {
                                  let repeats = event.hasRecurrenceRules || event.isDetached
                                  return NotchCalendarSupport.countdownKey(
                                      identifier: $0, occurrence: repeats ? event.occurrenceDate ?? start : nil)
                              } ?? "")
        }
        .sorted { $0.allDay != $1.allDay ? $0.allDay : $0.start < $1.start }
    }

    /// Bento: event-alerts. One read for the alerts, which keep their own
    /// watch so that nothing here stays on for them. Nil without access.
    static func read(_ range: DateInterval, then: @escaping ([TodayEvent]?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let events = EKEventStore.authorizationStatus(for: .event) == .fullAccess
                ? events(in: range, store: .bento) : nil
            DispatchQueue.main.async { then(events) }
        }
    }

    private func observeChanges() {
        guard changeObserver == nil else { return }
        changeObserver = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store,
                                                                queue: .main) { [weak self] _ in
            guard let self, let range = self.lastRequest else { return }
            self.load(range)
        }
    }

    func events(on day: Date, calendar: Calendar = .current) -> [TodayEvent] {
        guard let interval = calendar.dateInterval(of: .day, for: day) else { return [] }
        return events.filter { $0.start < interval.end && $0.end > interval.start }
    }

    /// Saves a quick event to the default calendar. Returns an error text.
    func create(_ draft: QuickEventDraft) -> String? {
        guard access == .granted else { return "Allow Calendar access first." }
        guard let calendar = store.defaultCalendarForNewEvents else { return "No default calendar is set." }
        let event = EKEvent(eventStore: store)
        event.title = draft.title
        event.startDate = draft.start
        event.endDate = draft.end
        event.isAllDay = draft.allDay
        event.location = draft.location
        event.calendar = calendar
        do {
            try store.save(event, span: .thisEvent, commit: true)
            if let range = lastRequest { load(range) }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func openInCalendar(_ event: TodayEvent?) {
        if let event {
            let interval = event.start.timeIntervalSinceReferenceDate
            if let url = URL(string: "ical://ekevent/\(event.calendarItemIdentifier)?method=show&options=more"),
               NSWorkspace.shared.open(url) { return }
            if let url = URL(string: "calshow:\(interval)") { NSWorkspace.shared.open(url); return }
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}

/// Weather from Open-Meteo, cached in preferences so a launch, a wake or a dropdown never waits on
/// the network.
final class WeatherService: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = WeatherService()

    enum Status: Equatable {
        case idle, loading, needsLocation, locationDenied, failed(String)
    }

    @Published private(set) var snapshot: WeatherSnapshot?
    @Published private(set) var status: Status = .idle
    @Published private(set) var searchResults: [WeatherLocation] = []

    private var lastFailure: Date?
    /// How long `lastFailure` holds off the next request.
    private var retryDelay = WeatherSupport.retryAfterFailure
    private var network: NWPathMonitor?
    private var inFlight: URLSessionDataTask?
    private var searchGeneration = 0
    private var searchTask: URLSessionDataTask?
    /// Bumped per request, so a superseded answer never lands.
    private var requestGeneration = 0
    /// A forced refresh waiting for the current location to arrive.
    private var forceNextFetch = false
    private var locationManager: CLLocationManager?
    private var geocoder: CLGeocoder?
    private var timer: Timer?
    /// Open surfaces that show the weather right now.
    private var viewers: Set<UUID> = []
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.httpAdditionalHeaders = ["User-Agent": "Bento"]
        return URLSession(configuration: configuration)
    }()

    private override init() {
        super.init()
        if let data = UserDefaults.standard.data(forKey: DefaultsKey.weatherCache),
           let cached = try? JSONDecoder().decode(WeatherSnapshot.self, from: data) {
            snapshot = cached
        }
    }

    /// Something shows the weather: an open surface, or the menu bar, alone
    /// or joined to the clock.
    var isWanted: Bool {
        AppFeature.menuBarClock.isAvailable
            && (!viewers.isEmpty || WeatherPlacement.menuBar(in: UserDefaults.standard) != .off)
    }

    var fahrenheit: Bool {
        switch UserDefaults.standard.string(forKey: DefaultsKey.weatherUnit) {
        case "fahrenheit": return true
        case "celsius": return false
        default: return WeatherSupport.prefersFahrenheit()
        }
    }

    var savedLocation: WeatherLocation? {
        guard let data = UserDefaults.standard.data(forKey: DefaultsKey.weatherLocation) else { return nil }
        return try? JSONDecoder().decode(WeatherLocation.self, from: data)
    }

    /// The time zone whose city stands in, or nil once a city was chosen.
    private var guessedZone: String? {
        let defaults = UserDefaults.standard
        if defaults.string(forKey: DefaultsKey.weatherLocationGuessedZone) == nil, let savedLocation {
            defaults.set(WeatherSupport.looksGuessed(savedLocation, timeZone: timeZone) ? timeZone : "",
                         forKey: DefaultsKey.weatherLocationGuessedZone)
        }
        let zone = defaults.string(forKey: DefaultsKey.weatherLocationGuessedZone) ?? ""
        return zone.isEmpty ? nil : zone
    }

    func setLocation(_ location: WeatherLocation) {
        UserDefaults.standard.set("", forKey: DefaultsKey.weatherLocationGuessedZone)
        if let data = try? JSONEncoder().encode(location) {
            UserDefaults.standard.set(data, forKey: DefaultsKey.weatherLocation)
        }
        UserDefaults.standard.set(false, forKey: DefaultsKey.weatherUsesCurrentLocation)
        search("")
        refresh(force: true)
    }

    /// The reading to show, if it is still usable.
    var usableSnapshot: WeatherSnapshot? {
        guard let snapshot, WeatherSupport.verdict(for: snapshot, location: savedLocation ?? snapshot.location,
                                                   fahrenheit: snapshot.usesFahrenheit, now: Date()) != .missing else { return nil }
        // Bento: pin — always in the chosen unit, even before the refetch.
        return WeatherSupport.converted(snapshot, fahrenheit: fahrenheit)
    }

    func setVisible(_ visible: Bool, viewer: UUID) {
        let wasWanted = isWanted
        if visible {
            viewers.insert(viewer)
        } else {
            viewers.remove(viewer)
        }
        if wasWanted != isWanted {
            syncWithPreferences()
        } else if visible, status != .loading,
                  WeatherSupport.verdict(for: snapshot, location: savedLocation, fahrenheit: fahrenheit,
                                         now: Date()) != .fresh {
            // The forecast is old, but the timer may not be due yet.
            refresh()
        }
    }

    func syncIfDemandChanged() {
        if isWanted != (timer != nil) { syncWithPreferences() }
    }

    /// Keeps a 30-minute refresh going while weather is shown somewhere.
    func syncWithPreferences() {
        if isWanted {
            refresh()
            if timer == nil {
                let timer = Timer(timeInterval: WeatherSupport.freshFor, repeats: true) { [weak self] _ in self?.refresh() }
                timer.tolerance = 120
                RunLoop.main.add(timer, forMode: .common)
                self.timer = timer
                let network = NWPathMonitor()
                network.pathUpdateHandler = { [weak self] in if $0.status == .satisfied { self?.networkReturned() } }
                network.start(queue: .main)
                self.network = network
            }
        } else {
            timer?.invalidate()
            timer = nil
            network?.cancel()
            network = nil
            inFlight?.cancel()
            inFlight = nil
            forceNextFetch = false
            requestGeneration += 1
            if status == .loading { status = .idle }
            locationManager?.stopUpdatingLocation()
            locationManager = nil
            geocoder?.cancelGeocode()
            geocoder = nil
        }
    }

    private func networkReturned() {
        guard lastFailure != nil, retryDelay == WeatherSupport.retryWhenOffline else { return }
        lastFailure = nil
        refresh()
    }

    func refresh(force: Bool = false) {
        guard isWanted else { return }
        if UserDefaults.standard.bool(forKey: DefaultsKey.weatherUsesCurrentLocation) {
            // The forecast is fetched once the location arrives; a new unit
            // or city must still supersede the request in flight then.
            if force { forceNextFetch = true }
            requestCurrentLocation()
            return
        }
        guard let location = savedLocation, (guessedZone ?? timeZone) == timeZone else {
            guessLocationFromTimeZone(force: force)
            return
        }
        fetch(location, force: force)
    }

    private func fetch(_ location: WeatherLocation, force: Bool) {
        guard isWanted else { return }
        let now = Date()
        let verdict = WeatherSupport.verdict(for: snapshot, location: location, fahrenheit: fahrenheit, now: now)
        guard force || verdict != .fresh else { return }
        guard force || WeatherSupport.mayRequest(lastFailure: lastFailure, retryDelay: retryDelay, now: now) else { return }
        if let running = inFlight {
            // A new city or unit forces a refresh; the old answer must not land.
            guard force else { return }
            inFlight = nil
            running.cancel()
        }
        guard let url = WeatherSupport.forecastURL(for: location, fahrenheit: fahrenheit) else { return }
        status = .loading
        let fahrenheit = self.fahrenheit
        requestGeneration += 1
        let generation = requestGeneration
        let task = session.dataTask(with: url) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self, self.requestGeneration == generation else { return }
                self.inFlight = nil
                let ok = (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
                if let data, ok,
                   let snapshot = WeatherSupport.decodeForecast(data, location: location, fahrenheit: fahrenheit, now: Date()) {
                    self.snapshot = snapshot
                    self.status = .idle
                    self.lastFailure = nil
                    if let encoded = try? JSONEncoder().encode(snapshot) {
                        UserDefaults.standard.set(encoded, forKey: DefaultsKey.weatherCache)
                    }
                } else {
                    self.lastFailure = Date()
                    self.retryDelay = WeatherSupport.retryDelay(after: error)
                    self.status = .failed(error?.localizedDescription ?? "Open-Meteo did not answer.")
                }
            }
        }
        inFlight = task
        task.resume()
    }

    private var timeZone: String { TimeZone.current.identifier }

    /// Until a city is chosen, the time zone's city stands in (New York for
    /// America/New_York), so weather works with zero setup and follows a trip.
    private func guessLocationFromTimeZone(force: Bool) {
        let zone = timeZone
        guard inFlight == nil, force || WeatherSupport.mayRequest(lastFailure: lastFailure, retryDelay: retryDelay, now: Date()) else { return }
        let city = ClockCalendarSupport.cityName(zone)
        guard let url = WeatherSupport.geocodingURL(for: city) else {
            status = .needsLocation
            return
        }
        status = .loading
        requestGeneration += 1
        let generation = requestGeneration
        let task = session.dataTask(with: url) { [weak self] data, _, error in
            let first = WeatherSupport.guess(from: data.map(WeatherSupport.decodeGeocoding) ?? [], timeZone: zone)
            DispatchQueue.main.async {
                guard let self, self.requestGeneration == generation else { return }
                self.inFlight = nil
                let saved = self.savedLocation
                guard self.isWanted, saved == nil || self.guessedZone != nil,
                      !UserDefaults.standard.bool(forKey: DefaultsKey.weatherUsesCurrentLocation) else { return }
                guard let first else {
                    // The last city still has a forecast.
                    if let saved {
                        self.status = .idle
                        self.fetch(saved, force: force)
                        return
                    }
                    self.lastFailure = Date()
                    self.retryDelay = WeatherSupport.retryDelay(after: error)
                    self.status = .needsLocation
                    return
                }
                if let encoded = try? JSONEncoder().encode(first) {
                    UserDefaults.standard.set(encoded, forKey: DefaultsKey.weatherLocation)
                    UserDefaults.standard.set(zone, forKey: DefaultsKey.weatherLocationGuessedZone)
                }
                self.lastFailure = nil
                self.fetch(first, force: false)
            }
        }
        inFlight = task
        task.resume()
    }

    func search(_ query: String) {
        searchGeneration += 1
        let generation = searchGeneration
        searchTask?.cancel()
        searchTask = nil
        guard let url = WeatherSupport.geocodingURL(for: query) else {
            searchResults = []
            return
        }
        searchTask = session.dataTask(with: url) { [weak self] data, _, _ in
            let results = data.map(WeatherSupport.decodeGeocoding) ?? []
            DispatchQueue.main.async {
                guard let self, self.searchGeneration == generation else { return }
                self.searchTask = nil
                self.searchResults = results
            }
        }
        searchTask?.resume()
    }

    // MARK: Current location (optional; asks for Location access)

    func useCurrentLocation() {
        UserDefaults.standard.set(true, forKey: DefaultsKey.weatherUsesCurrentLocation)
        UserDefaults.standard.set("", forKey: DefaultsKey.weatherLocationGuessedZone)
        requestGeneration += 1
        inFlight?.cancel()
        inFlight = nil
        forceNextFetch = true
        requestCurrentLocation()
    }

    private func requestCurrentLocation() {
        let manager = locationManager ?? CLLocationManager()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        locationManager = manager
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            status = .locationDenied
        default:
            manager.requestLocation()
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard locationManager === manager else { return }
        switch manager.authorizationStatus {
        case .authorized, .authorizedAlways:
            manager.requestLocation()
        case .denied, .restricted:
            status = .locationDenied
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard locationManager === manager, let location = locations.last else { return }
        // Without an answer from the lookup, the last city's name only fits a place next to it.
        let near = savedLocation.flatMap {
            abs($0.latitude - location.coordinate.latitude) < 0.05
                && abs($0.longitude - location.coordinate.longitude) < 0.05 ? $0.name : nil
        }
        let name = near ?? "Current Location"
        let place = WeatherLocation(name: name, latitude: location.coordinate.latitude,
                                    longitude: location.coordinate.longitude, timeZone: nil)
        geocoder?.cancelGeocode()
        let geocoder = CLGeocoder()
        self.geocoder = geocoder
        geocoder.reverseGeocodeLocation(location) { [weak self] placemarks, _ in
            DispatchQueue.main.async {
                // The person may have picked a city since this lookup started.
                guard let self, self.locationManager === manager, self.geocoder === geocoder,
                      UserDefaults.standard.bool(forKey: DefaultsKey.weatherUsesCurrentLocation) else { return }
                var place = place
                if let city = placemarks?.first?.locality { place.name = city }
                if let data = try? JSONEncoder().encode(place) {
                    UserDefaults.standard.set(data, forKey: DefaultsKey.weatherLocation)
                }
                let force = self.forceNextFetch
                self.forceNextFetch = false
                self.fetch(place, force: force)
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard locationManager === manager,
              UserDefaults.standard.bool(forKey: DefaultsKey.weatherUsesCurrentLocation) else { return }
        let force = forceNextFetch
        forceNextFetch = false
        if let location = savedLocation { fetch(location, force: force) } else { status = .needsLocation }
    }
}
