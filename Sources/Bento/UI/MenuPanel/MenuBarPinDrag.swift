// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import Combine
import SwiftUI

/// Bento: pin — the live pin state the panel draws badges from, and the one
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
            return metric.feature.isAvailable && metric.isAvailableOnCurrentHardware
        case .aiUsage(let provider): return aiUsagePin(provider) != nil
        case .clock: return AppFeature.menuBarClock.isAvailable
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
    /// metric order has them, then the clock, then AI Usage.
    var pinned: [MenuBarPin] {
        var result = MenuBarMetric.order(in: .standard).map { MenuBarPin.metric($0.rawValue) }.filter(isPinned)
        if isPinned(.clock) { result.append(.clock) }
        if let ai = store.aiUsage, let pin = aiUsagePin(ai) { result.append(pin) }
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
        case .aiUsage(let provider):
            switch provider {
            case .both: return "AI Usage"
            case .codex: return "AI Usage · Codex"
            case .claude: return "AI Usage · Claude"
            }
        }
    }

    func symbol(_ pin: MenuBarPin) -> String {
        switch pin {
        case .metric(let raw):
            if raw.hasSuffix("Temperature") { return "thermometer.medium" }
            return MenuBarMetric(rawValue: raw)?.symbolName ?? "pin"
        case .clock: return "clock"
        case .aiUsage: return AppFeature.agentUsage.symbolName
        }
    }

    func tint(_ pin: MenuBarPin) -> Color {
        if case .aiUsage = pin { return .purple }
        let section = PanelSectionID.allCases.first { MenuBarPinSupport.pins(forSection: $0.rawValue).contains(pin) }
        return section?.accent ?? .accentColor
    }

    /// A short current reading for the drag preview; nil when unknown.
    func reading(_ pin: MenuBarPin) -> String? {
        let snapshot = SystemMonitor.shared.snapshot
        let unit = TemperatureUnit.current()
        switch pin {
        case .clock:
            return ClockStatusController.shared.text()
        case .aiUsage:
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

    @ViewBuilder
    private func menu(_ primary: MenuBarPin) -> some View {
        let all = [primary] + extraPins.filter { $0 != primary && pins.isOffered($0) }
        ForEach(all, id: \.id) { pin in
            if pins.isPinned(pin) {
                Button {
                    pins.set(pin, pinned: false)
                } label: {
                    Label(all.count > 1 ? "Unpin \(pins.title(pin)) from Menu Bar" : "Unpin from Menu Bar",
                          systemImage: "pin.slash")
                }
            } else {
                Button {
                    pins.set(pin, pinned: true)
                } label: {
                    Label(all.count > 1 ? "Pin \(pins.title(pin)) to Menu Bar" : "Pin to Menu Bar", systemImage: "pin")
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

// MARK: - Badge and Pinned row

/// A small pin on an item that is in the menu bar.
struct MenuBarPinBadge: View {
    var tint: Color = .accentColor
    var size: CGFloat = 8

    var body: some View {
        Image(systemName: "pin.fill")
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(tint)
            .rotationEffect(.degrees(35))
            .accessibilityLabel("Pinned to the menu bar")
            .help("Pinned to the menu bar. Right-click to unpin.")
    }
}

/// Bento: pin — the Overview's compact list of what is in the menu bar,
/// each with a remove button. Hidden while nothing is pinned.
struct PanelPinnedRow: View {
    /// Fixed pins for snapshots; nil reads the live state.
    var fixed: [MenuBarPin]?
    @ObservedObject private var pins = MenuBarPins.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.notchPresentation) private var notchPresentation
    @State private var hovered: String?

    var body: some View {
        let list = fixed ?? pins.pinned
        if !list.isEmpty {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "pin.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .rotationEffect(.degrees(35))
                    .frame(width: 22, height: 22)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.accentColor.opacity(colorScheme == .dark || notchPresentation ? 0.20 : 0.13))
                    )
                    .accessibilityHidden(true)
                Text("Pinned")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 66, height: 22, alignment: .leading)
                PanelPinFlow(spacing: 4) {
                    ForEach(list, id: \.id) { pin in chip(pin) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(.spring(response: 0.3, dampingFraction: 0.85), value: list.map(\.id))
            }
            .panelRowInsets()
            .padding(.vertical, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .panelCard(interactive: false, padded: false)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Pinned to the menu bar")
        }
    }

    private func chip(_ pin: MenuBarPin) -> some View {
        let tint = pins.tint(pin)
        return HStack(spacing: 3) {
            Image(systemName: pins.symbol(pin))
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(tint)
            Text(pins.title(pin))
                .font(.system(size: 10.5, weight: .medium))
                .lineLimit(1)
            Button {
                pins.set(pin, pinned: false)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(hovered == pin.id ? Color.primary : Color.secondary)
                    .frame(width: 13, height: 13)
                    .background(Circle().fill(Color.primary.opacity(hovered == pin.id ? 0.14 : 0.06)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { hovered = $0 ? pin.id : (hovered == pin.id ? nil : hovered) }
            .help("Unpin \(pins.title(pin)) from the menu bar")
            .accessibilityLabel("Unpin \(pins.title(pin))")
        }
        .padding(.leading, 6)
        .padding(.trailing, 3)
        .frame(height: 20)
        .background(Capsule().fill(tint.opacity(colorScheme == .dark || notchPresentation ? 0.18 : 0.11)))
        .overlay(Capsule().strokeBorder(tint.opacity(0.25), lineWidth: 0.6))
        .transition(.scale(scale: 0.85).combined(with: .opacity))
    }
}

/// Wraps chips onto as many lines as they need.
struct PanelPinFlow: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = arrange(width: width, subviews: subviews)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let used = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? used, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var index = 0
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for _ in 0..<row.count {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y + (row.height - size.height) / 2),
                                      proposal: ProposedViewSize(size))
                x += size.width + spacing
                index += 1
            }
        }
    }

    private struct Row { var count = 0; var width: CGFloat = 0; var height: CGFloat = 0; var y: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            let needed = current.count == 0 ? size.width : current.width + spacing + size.width
            if current.count > 0, needed > width {
                rows.append(current)
                current = Row(y: current.y + current.height + spacing)
            }
            current.width = current.count == 0 ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.count += 1
        }
        if current.count > 0 { rows.append(current) }
        return rows
    }
}
