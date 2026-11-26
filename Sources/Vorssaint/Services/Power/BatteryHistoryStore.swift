// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct BatteryHistoryPoint: Codable, Identifiable {
    let time: Date
    let charge: Int
    let temperature: Double?
    let systemWatts: Double?
    let adapterConnected: Bool
    var id: Date { time }
}

/// Local and bounded, with five-minute samples retained for 30 days.
/// The queue keeps file I/O off the monitor's live sampling path.
final class BatteryHistoryStore {
    static let shared = BatteryHistoryStore()
    private static let interval: TimeInterval = 300
    private static let retention: TimeInterval = 30 * 24 * 3600
    private let worker = DispatchQueue(label: "com.sachinmitra.bento.power.history", qos: .utility)
    private var points: [BatteryHistoryPoint]?
    private var backgroundSampler: PowerSampler?
    private var timer: Timer?

    func syncWithPreferences() {
        guard AppFeature.monitorPower.isAvailable, PowerSampler.hasInternalBattery else {
            timer?.invalidate()
            timer = nil
            worker.async { self.backgroundSampler = nil }
            return
        }
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            self?.sampleInBackground()
        }
        timer?.tolerance = 15
        sampleInBackground()
    }

    private func sampleInBackground() {
        worker.async {
            let now = Date()
            guard AppFeature.monitorPower.isAvailable, self.isDue(now) else { return }
            if self.backgroundSampler == nil { self.backgroundSampler = PowerSampler(smc: SMCClient()) }
            guard let reading = self.backgroundSampler?.sample(includeBatteryHealth: false) else { return }
            self.append(reading, now: now)
        }
    }

    func record(_ reading: PowerReading, now: Date) {
        guard reading.chargePercent != nil else { return }
        worker.async {
            guard AppFeature.monitorPower.isAvailable, self.isDue(now) else { return }
            self.append(reading, now: now)
        }
    }

    private func isDue(_ now: Date) -> Bool {
        guard let last = load().last else { return true }
        let elapsed = now.timeIntervalSince(last.time)
        return abs(elapsed) >= Self.interval
    }

    private func append(_ reading: PowerReading, now: Date) {
        guard let charge = reading.chargePercent else { return }
        let point = BatteryHistoryPoint(time: now, charge: charge, temperature: reading.battery?.temperature,
                                        systemWatts: reading.systemWatts,
                                        adapterConnected: reading.battery?.adapterPresent ?? reading.externalConnected)
        let cutoff = now.addingTimeInterval(-Self.retention)
        var points = load()
        points.removeAll { $0.time < cutoff || $0.time >= now }
        points.append(point)
        self.points = points
        guard let url = fileURL, let data = try? JSONEncoder().encode(points),
              PrivateFileStore.createDirectory(at: url.deletingLastPathComponent()) else { return }
        PrivateFileStore.write(data, to: url)
    }

    func recent(_ completion: @escaping ([BatteryHistoryPoint]) -> Void) {
        worker.async {
            let cutoff = Date().addingTimeInterval(-Self.retention)
            let result = self.load().filter { $0.time >= cutoff }
            DispatchQueue.main.async { completion(result) }
        }
    }

    private var fileURL: URL? { PrivateFileStore.containerURL?.appendingPathComponent("BatteryHistory.json") }

    private func load() -> [BatteryHistoryPoint] {
        if let points { return points }
        let stored = fileURL.flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode([BatteryHistoryPoint].self, from: $0) } ?? []
        points = stored
        return stored
    }
}
