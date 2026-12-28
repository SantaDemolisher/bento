// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import Combine
import SwiftUI

/// Bento: pin — the live pin state the panel's menus read, and the one
/// place that writes a pin (through the preferences Settings already uses).
final class MenuBarPins: ObservableObject {
    static let shared = MenuBarPins()

    /// Ids (`MenuBarPin.id`) of what is pinned and showing right now.
    @Published private(set) var pinnedIDs: Set<String> = []
    @Published private var enabledAIProviders = Set(NotchAgentSupport.providers().map(\.rawValue))
    private var observer: NSObjectProtocol?

    let store = MenuBarPinSupport.Store(defaults: .standard,
                                        metricKey: { MenuBarMetric(rawValue: $0)?.defaultsKey })

    private init() {
        pinnedIDs = Set(pinned.map(\.id))
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            // Collapse bursts (status items write their positions here too).
            DispatchQueue.main.async { self?.reload() }
        }
    }

    private func reload() {
        let enabled = Set(NotchAgentSupport.providers().map(\.rawValue))
        if enabledAIProviders != enabled { enabledAIProviders = enabled }
        let next = Set(pinned.map(\.id))
        if next != pinnedIDs { pinnedIDs = next }
    }

    /// The pin is installed and the hardware has it, so pinning shows something.
    func isOffered(_ pin: MenuBarPin) -> Bool {
        switch pin {
        case .metric(let raw):
            guard let metric = MenuBarMetric(rawValue: raw) else { return false }
            guard metric.feature.isAvailable && metric.isAvailableOnCurrentHardware else { return false }
            // Accessory battery draws nothing until an accessory reports one,
            // so it is offered only then (or to unpin it).
            if metric == .peripheralBattery {
                return store.isPinned(pin) || !SystemMonitor.shared.snapshot.peripheralBatteries.isEmpty
            }
            return true
        case .aiUsage(let provider): return aiUsagePin(provider) != nil
        case .clock: return AppFeature.menuBarClock.isAvailable
        case .section(let raw):
            guard MenuBarPinSupport.sectionPin(raw) != nil, let section = PanelSectionID(rawValue: raw) else { return false }
            return PanelLayout.isVisibleInPanel(section)
        // Bento: notes
        case .weather: return AppFeature.menuBarClock.isAvailable
        case .scratchpad: return AppFeature.scratchpad.isAvailable
        }
    }

    private func aiUsagePin(_ requested: MenuBarPinSupport.AIUsage) -> MenuBarPin? {
        guard AppFeature.agentUsage.isAvailable else { return nil }
        return MenuBarPinSupport.visibleAIUsage(requested, enabled: enabledAIProviders).map(MenuBarPin.aiUsage)
    }

    func isPinned(_ pin: MenuBarPin) -> Bool {
        if case .aiUsage(let request) = pin { return aiUsagePin(request).map(store.isPinned) ?? false }
        return isOffered(pin) && store.isPinned(pin)
    }

    /// Everything pinned and showing, in menu bar order: metrics as the
    /// metric order has them, then the clock, the weather, AI Usage, pinned
    /// tabs and the Scratchpad.
    var pinned: [MenuBarPin] {
        var result = MenuBarMetric.order(in: .standard).map { MenuBarPin.metric($0.rawValue) }.filter(isPinned)
        result += [MenuBarPin.clock, .weather].filter(isPinned)
        if let ai = store.aiUsage, let pin = aiUsagePin(ai) { result.append(pin) }
        result += store.sections.map(MenuBarPin.section).filter(isPinned)
        if isPinned(.scratchpad) { result.append(.scratchpad) }
        return result
    }

    @discardableResult
    func set(_ pin: MenuBarPin, pinned: Bool) -> Bool {
        if case .aiUsage(let request) = pin {
            guard let available = aiUsagePin(request), store.set(available, pinned: pinned) else { return false }
            AgentUsageDashboard.shared.syncWithPreferences()
        } else {
            guard isOffered(pin), store.set(pin, pinned: pinned) else { return false }
        }
        reload()
        return true
    }

    // MARK: Presentation

    func title(_ pin: MenuBarPin) -> String {
        switch pin {
        case .metric(let raw): return MenuBarMetric(rawValue: raw)?.title(L10n.shared.s) ?? raw
        case .clock: return "Clock"
        case .section(let raw): return PanelSectionID(rawValue: raw)?.navigationTitle ?? raw
        case .aiUsage(let provider):
            switch provider {
            case .both: return "AI Usage"
            case .codex: return "AI Usage · Codex"
            case .claude: return "AI Usage · Claude"
            case .closest: return "AI Usage · Closest to Its Limit"
            }
        // Bento: notes
        case .weather: return "Weather"
        case .scratchpad: return FeatureStrings.scratchpad(L10n.shared.language).pageTitle
        }
    }

    func symbol(_ pin: MenuBarPin) -> String {
        switch pin {
        case .metric(let raw):
            if raw.hasSuffix("Temperature") { return "thermometer.medium" }
            return MenuBarMetric(rawValue: raw)?.symbolName ?? "pin"
        case .clock: return "clock"
        case .aiUsage: return AppFeature.agentUsage.symbolName
        case .section(let raw): return PanelSectionID(rawValue: raw)?.symbolName ?? "pin"
        // Bento: notes
        case .weather: return PanelSectionID.weather.symbolName
        case .scratchpad: return AppFeature.scratchpad.symbolName
        }
    }

    func tint(_ pin: MenuBarPin) -> Color {
        if case .aiUsage = pin { return .purple }
        if pin == .scratchpad { return .orange } // Bento: notes
        if case .section(let raw) = pin { return PanelSectionID(rawValue: raw)?.accent ?? .accentColor }
        let section = PanelSectionID.allCases.first { MenuBarPinSupport.pins(forSection: $0.rawValue).contains(pin) }
        return section?.accent ?? .accentColor
    }

    /// How a right-click menu names a pin next to the tab's other pins:
    /// the tab's icon versus its readings.
    func menuName(_ pin: MenuBarPin) -> String {
        if case .section = pin { return title(pin) + " Icon" }
        return title(pin)
    }

    /// A short current reading for the drag preview; nil when unknown.
    func reading(_ pin: MenuBarPin) -> String? {
        let snapshot = SystemMonitor.shared.snapshot
        let unit = TemperatureUnit.current()
        switch pin {
        case .clock:
            return ClockStatusController.shared.text()
        case .weather:
            return WeatherService.shared.usableSnapshot.map { WeatherSupport.temperatureText($0.current.temperature) }
        case .aiUsage, .section, .scratchpad:
            return nil
        case .metric(let raw):
            switch MenuBarMetric(rawValue: raw) {
            case .battery: return snapshot.power?.chargePercent.map { "\($0)%" }
            case .batteryTime:
                return snapshot.power?.timeRemainingSeconds.map { PanelOverviewSupport.duration($0) }
            case .cpu: return snapshot.cpuUsage.map(MetricFormat.percent)
            case .gpu: return snapshot.gpuUsage.map(MetricFormat.percent)
            case .memory:
                guard let used = MonitorMemoryMetric.current.value(in: snapshot), let total = snapshot.memoryTotal, total > 0 else { return nil }
                return MetricFormat.percent(Double(used) / Double(total))
            case .cpuTemperature: return snapshot.cpuTemperature.map { MetricFormat.temperature($0, unit: unit) }
            case .gpuTemperature: return snapshot.gpuTemperature.map { MetricFormat.temperature($0, unit: unit) }
            case .batteryTemperature: return snapshot.batteryTemperature.map { MetricFormat.temperature($0, unit: unit) }
            case .network: return snapshot.netDownBytesPerSec.map { "↓ " + MetricFormat.networkRate($0) }
            case .fanSpeed: return snapshot.fanSpeeds.max().map { "\(Int($0.rounded())) rpm" }
            case .wifi: return snapshot.wifi.map { PanelOverviewSupport.wifiLine(state: $0, ssid: nil) }
            case .peripheralBattery:
                return snapshot.peripheralBatteries.first.map { "\($0.name) \($0.percent)%" }
            default: return nil
            }
        }
    }
}

// MARK: - Drag source

/// What the drag shows under the pointer: the item's icon and its reading.
struct MenuBarPinPreview {
    var symbol: String
    var tint: Color
    var title: String
    var value: String?
}

extension View {
    /// Bento: pin — drag this onto the menu bar to pin `pin`; right-click
    /// to pin or unpin. Nil leaves the view as it is.
    func menuBarPinSource(_ pin: MenuBarPin?, extraPins: [MenuBarPin] = [],
                          preview: @escaping () -> MenuBarPinPreview) -> some View {
        modifier(MenuBarPinSourceModifier(pin: pin, extraPins: extraPins, preview: preview))
    }

    /// Bento: pin — the default preview for a pin: its icon, title and reading.
    func menuBarPinSource(_ pin: MenuBarPin?, extraPins: [MenuBarPin] = []) -> some View {
        menuBarPinSource(pin, extraPins: extraPins) {
            let pins = MenuBarPins.shared
            guard let pin else { return MenuBarPinPreview(symbol: "pin", tint: .accentColor, title: "") }
            return MenuBarPinPreview(symbol: pins.symbol(pin), tint: pins.tint(pin), title: pins.title(pin),
                                     value: pins.reading(pin))
        }
    }
}

private struct MenuBarPinSourceModifier: ViewModifier {
    let pin: MenuBarPin?
    let extraPins: [MenuBarPin]
    let preview: () -> MenuBarPinPreview
    @StateObject private var anchor = MenuBarPinDragAnchor.Handle()
    @ObservedObject private var pins = MenuBarPins.shared
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if let pin, pins.isOffered(pin) {
            content
                .background(MenuBarPinDragAnchor(handle: anchor).allowsHitTesting(false))
                .simultaneousGesture(
                    DragGesture(minimumDistance: 6, coordinateSpace: .global)
                        .onChanged { _ in anchor.begin(pin: pin, preview: preview(), dark: colorScheme == .dark) }
                        .onEnded { _ in anchor.gestureEnded() }
                )
                .contextMenu { menu(pin) }
        } else {
            content
        }
    }

    private func menu(_ primary: MenuBarPin) -> some View {
        var all = [primary]
        for pin in extraPins where !all.contains(pin) && pins.isOffered(pin) { all.append(pin) }
        return ForEach(all, id: \.id) { pin in
            let name = all.count > 1 ? " " + pins.menuName(pin) : ""
            if pins.isPinned(pin) {
                Button {
                    pins.set(pin, pinned: false)
                } label: {
                    Label("Unpin\(name) from Menu Bar", systemImage: "pin.slash")
                }
            } else {
                Button {
                    pins.set(pin, pinned: true)
                } label: {
                    Label("Pin\(name) to Menu Bar", systemImage: "pin")
                }
            }
        }
    }
}

/// A view behind the draggable item that owns the AppKit dragging session,
/// so the end point is known in screen coordinates. It never takes clicks.
private struct MenuBarPinDragAnchor: NSViewRepresentable {
    final class Handle: ObservableObject {
        weak var view: AnchorView?
        private var dragging = false

        func begin(pin: MenuBarPin, preview: MenuBarPinPreview, dark: Bool) {
            guard !dragging, let view else { return }
            dragging = view.beginDrag(pin: pin, preview: preview, dark: dark) { [weak self] in self?.dragging = false }
        }

        func gestureEnded() {}
    }

    let handle: Handle

    func makeNSView(context: Context) -> AnchorView {
        let view = AnchorView()
        handle.view = view
        return view
    }

    func updateNSView(_ view: AnchorView, context: Context) {
        handle.view = view
    }

    final class AnchorView: NSView, NSDraggingSource {
        static let pasteboardType = NSPasteboard.PasteboardType("com.sachinmitra.bento.menu-bar-pin")
        private var pin: MenuBarPin?
        private var images: (idle: NSImage, armed: NSImage)?
        private var armed = false
        private var finished: (() -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        /// Starts the system drag from the mouse-dragged event SwiftUI is
        /// handling right now. False when there is no such event.
        func beginDrag(pin: MenuBarPin, preview: MenuBarPinPreview, dark: Bool, finished: @escaping () -> Void) -> Bool {
            guard let window, let event = NSApp.currentEvent, event.type == .leftMouseDragged,
                  event.window === window else { return false }
            let scale = window.backingScaleFactor
            let idle = MenuBarPinDragImage.render(preview, armed: false, scale: scale)
            let armedImage = MenuBarPinDragImage.render(preview, armed: true, scale: scale)
            self.pin = pin
            self.images = (idle, armedImage)
            self.armed = false
            self.finished = finished
            let item = NSPasteboardItem()
            item.setString(pin.id, forType: Self.pasteboardType)
            let dragging = NSDraggingItem(pasteboardWriter: item)
            let point = convert(event.locationInWindow, from: nil)
            // The pointer sits on the preview's icon, like picking the row up by it.
            dragging.setDraggingFrame(NSRect(x: point.x - 22, y: point.y - idle.size.height / 2,
                                             width: idle.size.width, height: idle.size.height),
                                      contents: idle)
            let session = beginDraggingSession(with: [dragging], event: event, source: self)
            session.animatesToStartingPositionsOnCancelOrFail = true
            session.draggingFormation = .none
            NSAccessibility.post(element: self, notification: .announcementRequested,
                                 userInfo: [.announcement: "Drop on the menu bar to pin", .priority: NSAccessibilityPriorityLevel.medium.rawValue])
            return true
        }

        func draggingSession(_ session: NSDraggingSession,
                             sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            .copy
        }

        func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

        func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
            let over = MenuBarDropZone.contains(screenPoint)
            guard over != armed, let images else { return }
            armed = over
            session.animatesToStartingPositionsOnCancelOrFail = !over
            let image = over ? images.armed : images.idle
            session.enumerateDraggingItems(options: [], for: nil, classes: [NSPasteboardItem.self],
                                           searchOptions: [:]) { item, _, _ in
                item.setDraggingFrame(NSRect(origin: item.draggingFrame.origin, size: image.size), contents: image)
            }
            if over { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint,
                             operation: NSDragOperation) {
            defer {
                pin = nil
                images = nil
                armed = false
                finished?()
                finished = nil
            }
            guard let pin, MenuBarDropZone.contains(screenPoint) else { return }
            if MenuBarPins.shared.set(pin, pinned: true) {
                NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
                NSAccessibility.post(element: self, notification: .announcementRequested,
                                     userInfo: [.announcement: "\(MenuBarPins.shared.title(pin)) pinned to the menu bar",
                                                .priority: NSAccessibilityPriorityLevel.high.rawValue])
            }
        }
    }
}

/// Bento: pin — the live screens' menu bar strips.
enum MenuBarDropZone {
    static func contains(_ point: NSPoint) -> Bool {
        let screens = NSScreen.screens.map { screen in
            MenuBarPinSupport.Screen(frame: screen.frame, visibleFrame: screen.visibleFrame,
                                     safeAreaTop: screen.safeAreaInsets.top)
        }
        return MenuBarPinSupport.isMenuBarDrop(point, screens: screens, thickness: NSStatusBar.system.thickness)
    }
}

/// The picture that follows the pointer: icon chip, name and reading, and
/// a hint that turns into "Release to pin" over the menu bar.
enum MenuBarPinDragImage {
    @MainActor
    static func render(_ preview: MenuBarPinPreview, armed: Bool, scale: CGFloat) -> NSImage {
        let renderer = ImageRenderer(content: MenuBarPinDragCard(preview: preview, armed: armed))
        renderer.scale = scale
        return renderer.nsImage ?? NSImage(systemSymbolName: preview.symbol, accessibilityDescription: nil) ?? NSImage()
    }
}

struct MenuBarPinDragCard: View {
    let preview: MenuBarPinPreview
    let armed: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: preview.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(LinearGradient(colors: [preview.tint.opacity(0.95), preview.tint.opacity(0.7)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                    )
                VStack(alignment: .leading, spacing: 0) {
                    Text(preview.title)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                    if let value = preview.value, !value.isEmpty {
                        Text(value)
                            .font(.system(size: 13, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                    }
                }
                .lineLimit(1)
            }
            HStack(spacing: 4) {
                Image(systemName: armed ? "pin.fill" : "menubar.arrow.up.rectangle")
                    .font(.system(size: 9, weight: .bold))
                Text(armed ? "Release to pin" : "Drop on the menu bar to pin")
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(armed ? Color(red: 0.45, green: 0.95, blue: 0.6) : .white.opacity(0.75))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(minWidth: 150, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(white: 0.12).opacity(0.94))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(armed ? preview.tint.opacity(0.9) : .white.opacity(0.14), lineWidth: armed ? 1.5 : 0.7)
        )
        .padding(2)
        .environment(\.colorScheme, .dark)
    }
}
