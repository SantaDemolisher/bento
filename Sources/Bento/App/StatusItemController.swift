// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Combine

/// Owns the menu bar presence: the black hole glyph, the optional countdown
/// title and the tooltip. Click handling is delegated back to the AppDelegate.
final class StatusItemController {
    /// Receives what was clicked and the button it's in.
    var onLeftClick: ((MenuBarClickTarget, NSStatusBarButton) -> Void)?
    /// Receives the button that was clicked, so a menu can open from it
    /// while the main item is out of the bar.
    var onRightClick: ((NSStatusBarButton?) -> Void)?
    var onClipboardPreviewClick: (() -> Void)?
    var onFileDrop: (([URL]) -> Void)?

    private(set) var statusItem: NSStatusItem!
    /// The optional "show latest copy" item, fed by ClipboardHistoryService.
    private var clipboardPreviewStatusItem: NSStatusItem?
    private var metricStatusItems: [String: NSStatusItem] = [:]
    private var metricStatusItemFocus: [String: MenuBarMetric] = [:]
    /// Bento: section-pins — panel tabs pinned as their own icons, by raw value.
    private var sectionStatusItems: [PanelSectionID: NSStatusItem] = [:]
    private var cancellables = Set<AnyCancellable>()
    private var titleTimer: Timer?
    private var defaultsObserver: NSObjectProtocol?
    /// Last combination applied by updateIconAppearance, so refresh ticks
    /// don't re-render an unchanged icon every 2 seconds.
    private var lastIconStateKey = ""
    /// Mirrors only the island's fullscreen presentation state. A notification
    /// avoids loading NotchService when its feature was never installed.
    private(set) var islandHiddenInFullscreen = false
    /// True while the app itself keeps the main item out of the bar; recovery leaves it alone.
    private(set) var mainItemHiddenByChoice = false
    private var heldMicBadgeActive: Bool?
    private var heldKeepAwakeSignal: Bool?
    /// A settings reply already waiting for the next turn of the run loop.
    private var settingsSyncScheduled = false
    /// How many readings in a row each metric has failed to render, so an
    /// item is kept through a hiccup but not forever.
    private var metricEmptyRenders: [String: Int] = [:]
    /// Metric items actually showing a reading; an empty one must not make the main item step aside.
    private var renderedMetricItemCount = 0
    /// True while a refresh runs; menu bar announcements during it are answered once afterwards.
    private var isRefreshing = false
    private var refreshRequestedWhileRunning = false
    /// Set once the clipboard preview is wired up; touching the service earlier would load its history.
    private var clipboardBindingsInstalled = false
    private static let mainAutosaveName = "BentoMenuBarItem"
    private static let metricAutosavePrefix = "BentoMetric"
    private static let clipboardPreviewAutosaveName = "BentoClipboardPreview"
    private static let emptyStatusImage = NSImage()

    /// One separate menu bar item: a metric, or a metric with its temperature
    /// when the two are combined.
    struct MetricStatusGroup {
        let id: String
        let metrics: [MenuBarMetric]
        let focusMetric: MenuBarMetric
        let title: String
    }

    /// Cached so the countdown tooltip doesn't allocate a DateFormatter (expensive)
    /// on every refresh while a keep-awake session is active.
    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        return formatter
    }()

    var button: NSStatusBarButton? { statusItem.button }

    func containsStatusItem(at screenPoint: NSPoint) -> Bool {
        let items = [statusItem, clipboardPreviewStatusItem].compactMap { $0 } + Array(metricStatusItems.values)
            + Array(sectionStatusItems.values)
        // A hidden item keeps its last frame, which another app's item may
        // occupy by now.
        let buttons = items.filter(\.isVisible).compactMap(\.button)
        // Bound once for the whole scan: a default argument is evaluated per
        // call, so leaving it to the default would rebuild this per button.
        let screenFrames = NSScreen.screens.map(\.frame)
        return buttons.contains { button in
            guard let frame = button.window?.frame,
                  StatusItemAnchorSupport.isTrustworthyStatusFrame(frame, screenFrames: screenFrames)
            else { return false }
            return frame.insetBy(dx: -4, dy: -8).contains(screenPoint)
        }
    }

    init() {
        installStatusItem()
        bind()
        syncSectionStatusItems()
    }

    /// Creates the status item. An empty behavior set keeps it from being dragged off the bar
    /// (reordering still works), and isVisible undoes hidden state macOS may have persisted.
    private func installStatusItem() {
        // Never touch the saved placement here. A fresh item starts blank, so reset the memoized icon state.
        lastIconStateKey = ""
        // Recovery must place the full content, or a fitting square slot looks like success.
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // A stable identity so macOS remembers the item's position across launches
        // and across rebuilds, instead of re-placing it at the crowded default spot.
        statusItem.autosaveName = StatusItemPlacementSupport.mainAutosaveName(in: .standard)
        statusItem.behavior = []
        statusItem.isVisible = true
        if let button = statusItem.button {
            button.image = BlackHoleGlyph.image(active: false)
            button.font = MenuBarRenderer.statusFont(stacked: false)
            button.alignment = .left
            button.cell?.lineBreakMode = .byClipping
            button.cell?.usesSingleLineMode = false
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            let dropTarget = StatusItemDropTarget(frame: button.bounds)
            dropTarget.autoresizingMask = [.width, .height]
            dropTarget.onDrop = { [weak self] in self?.onFileDrop?($0) }
            button.addSubview(dropTarget)
        }
        refresh()
        syncMonitorMode()
        updateIconAppearance()
    }

    /// Rebuilds the item, dropping macOS's remembered hidden state but keeping the arranged spot.
    func recreateStatusItem() {
        // Remove first: AppKit writes placement and visibility back as the item is removed.
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        StatusItemPlacementSupport.clearRememberedVisibility(in: .standard)
        installStatusItem()
    }

    /// Last resort: start over under a new identity, giving up the saved position too.
    func resetStatusItemPlacementIdentity() {
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        StatusItemPlacementSupport.bumpPlacementGeneration(in: .standard)
        installStatusItem()
    }

    private func bind() {
        KeepAwakeManager.shared.$isActive
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateIconAppearance()
                self?.refresh()
            }
            .store(in: &cancellables)

        UpdateService.shared.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateIconAppearance() }
            .store(in: &cancellables)

        let micMute = MicMuteService.shared
        micMute.$isMuted.combineLatest(micMute.$warning)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)

        let awake = KeepAwakeManager.shared
        awake.$endDate.combineLatest(awake.$activeAutomationConditions, awake.$waitingForPower)
            .removeDuplicates { $0 == $1 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)

        L10n.shared.$language
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)

        SystemMonitor.shared.$snapshot
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard MenuBarMetric.anyEnabled(in: .standard) else { return }
                self?.refresh()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NotchService.fullscreenVisibilityDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                guard let self, let hidden = notification.userInfo?["hidden"] as? Bool,
                      hidden != self.islandHiddenInFullscreen else { return }
                self.islandHiddenInFullscreen = hidden
                self.refresh()
            }
            .store(in: &cancellables)

        bindClipboardPreviewIfAvailable()

        defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
                                                                  object: nil,
                                                                  queue: .main) { [weak self] _ in
            // Showing an item writes and announces its position in this domain while we're still on the
            // stack, so reply next turn and collapse bursts.
            self?.scheduleSettingsSync()
        }
    }

    private func scheduleSettingsSync() {
        guard !settingsSyncScheduled else { return }
        settingsSyncScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.settingsSyncScheduled = false
            self.syncMonitorMode()
            self.updateIconAppearance()
            self.refresh()
            self.bindClipboardPreviewIfAvailable()
            self.syncClipboardPreviewItem()
            self.syncSectionStatusItems()
        }
    }

    /// Wires up the clipboard preview the first time the feature is available, so the service never
    /// loads for people who don't use it.
    private func bindClipboardPreviewIfAvailable() {
        guard !clipboardBindingsInstalled, AppFeature.clipboardHistory.isAvailable else { return }
        clipboardBindingsInstalled = true
        ClipboardHistoryService.shared.$latestPasteboardEntry
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncClipboardPreviewItem() }
            .store(in: &cancellables)

        ClipboardHistoryService.shared.$isRunning
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncClipboardPreviewItem() }
            .store(in: &cancellables)
    }

    /// Keeps the background sampler in step with the menu bar settings: it runs
    /// continuously only while at least one metric is pinned to the menu bar.
    private func syncMonitorMode() {
        let defaults = UserDefaults.standard
        let interval = Defaults.sanitizedMonitorInterval(defaults.integer(forKey: DefaultsKey.monitorInterval))
        SystemMonitor.shared.setInterval(seconds: interval)
        SystemMonitor.shared.setMenuBarActive(MenuBarMetric.anyEnabled(in: defaults))
    }

    private func syncTitleTimer(keepAwakeActive: Bool,
                                showsCountdown: Bool,
                                endDate: Date?) {
        let shouldRun = MenuBarSpacingSupport.needsTitleRefreshTimer(
            keepAwakeActive: keepAwakeActive,
            showsCountdown: showsCountdown,
            hasEndDate: endDate != nil)
        guard shouldRun else {
            titleTimer?.invalidate()
            titleTimer = nil
            return
        }
        guard titleTimer == nil else { return }
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        titleTimer = timer
    }

    private var currentMicBadgeActive: Bool {
        MicMuteService.shared.isMuted
            && UserDefaults.standard.bool(forKey: DefaultsKey.micMuteMenuBarIndicator)
    }

    private var renderedMicBadgeActive: Bool {
        heldMicBadgeActive ?? currentMicBadgeActive
    }

    private var currentKeepAwakeSignal: Bool {
        MenuBarSpacingSupport.keepAwakeSignals(active: KeepAwakeManager.shared.isActive,
                                               tint: .current, style: .current)
    }

    /// Whether a running Keep Awake session brings back the glyph the
    /// metrics option hides. Held with the mic badge while a panel is open.
    private var keepAwakeSignal: Bool {
        heldKeepAwakeSignal ?? currentKeepAwakeSignal
    }

    /// Keeps the mic badge and Keep Awake glyph unchanged while an item anchors an open panel,
    /// so the panel doesn't move; the current state is rendered after it closes.
    func setMicBadgeHeld(_ held: Bool) {
        if held {
            guard heldMicBadgeActive == nil else { return }
            heldMicBadgeActive = currentMicBadgeActive
            heldKeepAwakeSignal = currentKeepAwakeSignal
            return
        }
        guard heldMicBadgeActive != nil else { return }
        heldMicBadgeActive = nil
        heldKeepAwakeSignal = nil
        // The title's leading space follows the glyph, so the whole refresh
        // runs, not just the icon; refresh() ends with updateIconAppearance().
        refresh()
    }

    /// Reflects keep-awake state, updates and the mic mute badge in the icon. Reads the button's
    /// title, so refresh() calls this after writing it.
    private func updateIconAppearance() {
        guard let button = statusItem?.button else { return }
        let defaults = UserDefaults.standard
        let updateAvailable: Bool
        if case .available = UpdateService.shared.state {
            updateAvailable = true
        } else {
            updateAvailable = false
        }
        let micBadgeActive = renderedMicBadgeActive
        let optionEnabled = defaults.bool(forKey: DefaultsKey.menuBarHideIconWithMetrics)
        let separateMetrics = defaults.bool(forKey: DefaultsKey.menuBarSeparateMetrics)
        let signal = updateAvailable || micBadgeActive
        let islandHides = MenuBarSpacingSupport.islandHidesStatusIcon(
            in: defaults, hiddenInFullscreen: islandHiddenInFullscreen) && !signal
        let hidden = islandHides || MenuBarSpacingSupport.shouldHideStatusIcon(
            optionEnabled: optionEnabled,
            separateMetrics: separateMetrics,
            metricsEnabled: MenuBarMetric.anyEnabled(in: defaults),
            renderedTitleLength: button.attributedTitle.length,
            mustShowForSignal: signal || keepAwakeSignal)
        // In separate-items mode, or with Dynamic Island standing in, the whole item steps aside.
        let mainItemHidden = (islandHides && button.attributedTitle.length == 0)
            || MenuBarSpacingSupport.shouldHideMainStatusItem(
                optionEnabled: optionEnabled,
                separateMetrics: separateMetrics,
                metricItemsShown: renderedMetricItemCount,
                renderedTitleLength: button.attributedTitle.length,
                mustShowForSignal: signal || keepAwakeSignal)
        mainItemHiddenByChoice = mainItemHidden
        let keepAwakeActive = KeepAwakeManager.shared.isActive

        // Only re-render the image when an ingredient changed; this runs every monitor tick.
        let stateKey = [String(hidden), String(mainItemHidden), String(updateAvailable),
                        String(keepAwakeActive), KeepAwakeIconTint.current.rawValue,
                        KeepAwakeActiveIcon.current.rawValue, BlackHoleGlyph.chosenSymbolName,
                        String(micBadgeActive)].joined(separator: "|")
        guard stateKey != lastIconStateKey else { return }
        lastIconStateKey = stateKey

        statusItem.isVisible = !mainItemHidden

        guard !hidden else {
            // A non-nil image lets macOS apply the inactive-display appearance
            // to the title while keeping the glyph visually absent.
            button.image = Self.emptyStatusImage
            return
        }
        let stateImage: NSImage?
        if updateAvailable {
            stateImage = BlackHoleGlyph.attentionImage()
        } else {
            stateImage = BlackHoleGlyph.image(active: keepAwakeActive)
        }
        if micBadgeActive {
            button.image = BlackHoleGlyph.micMutedImage(over: stateImage) ?? stateImage
        } else {
            button.image = stateImage
        }
    }

    @objc private func clicked() {
        guard let button = statusItem.button else { return }
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp {
            onRightClick?(button)
            return
        }
        let mark = MenuBarTitleHitTest.point(of: event, in: button)
            .flatMap { MenuBarTitleHitTest.mark(at: $0, in: button) }
        #if BENTO_DEVELOPMENT
        MenuBarClickProbe.record(event: event, button: button, target: MenuBarClickTarget(mark: mark))
        #endif
        onLeftClick?(MenuBarClickTarget(mark: mark), button)
    }

    #if BENTO_DEVELOPMENT
    /// Where each clickable part is on screen, for `MenuBarClickProbe`.
    func clickMapForProbe() -> [[String: Any]] {
        var parts: [[String: Any]] = []
        if let button = statusItem.button, statusItem.isVisible {
            let frame = button.accessibilityFrame()
            func screen(_ rect: CGRect) -> CGRect {
                let sx = frame.width / max(button.bounds.width, 1), sy = frame.height / max(button.bounds.height, 1)
                let y = button.isFlipped ? button.bounds.height - rect.maxY : rect.minY
                return CGRect(x: frame.minX + rect.minX * sx, y: frame.minY + y * sy,
                              width: rect.width * sx, height: rect.height * sy)
            }
            if let cell = button.cell as? NSButtonCell {
                let iconIsDrawn = (button.image?.size.width ?? 0) > 0 && button.imagePosition != .noImage
                if iconIsDrawn { parts.append(MenuBarClickProbe.part("icon", screen(cell.imageRect(forBounds: button.bounds)), item: frame)) }
                for region in MenuBarTitleHitTest.regions(in: button.attributedTitle,
                                                          titleRect: cell.titleRect(forBounds: button.bounds)) {
                    parts.append(MenuBarClickProbe.part(region.mark, screen(region.frame), item: frame))
                }
            }
        }
        for item in metricStatusItems.values where item.isVisible {
            guard let button = item.button else { continue }
            if case .metric(let metric) = clickTarget(from: button) {
                parts.append(MenuBarClickProbe.part("separate:" + metric.rawValue, button.accessibilityFrame(),
                                                    item: button.accessibilityFrame()))
            }
        }
        for (section, item) in sectionStatusItems where item.isVisible {
            guard let frame = item.button?.accessibilityFrame() else { continue }
            parts.append(MenuBarClickProbe.part("section:" + section.rawValue, frame, item: frame))
        }
        return parts
    }
    #endif

    /// The item a right-click menu opens from: the main one while it is in the bar, else the clicked one.
    func menuHost(for button: NSStatusBarButton?) -> NSStatusItem {
        guard !statusItem.isVisible, let button else { return statusItem }
        let others = [clipboardPreviewStatusItem].compactMap { $0 } + Array(metricStatusItems.values)
            + Array(sectionStatusItems.values)
        return others.first { $0.button === button } ?? statusItem
    }

    /// Bento: settingslinks — the Settings a right-click on `button` opens, or nil for Bento's own icon.
    func settingsDestination(for button: NSStatusBarButton?) -> FeatureSettingsDestination? {
        guard let button, button !== statusItem.button else { return nil }
        if button === clipboardPreviewStatusItem?.button { return AppFeature.clipboardHistory.settingsDestination }
        guard case .metric(let metric) = clickTarget(from: button) else { return nil }
        return metric.feature.settingsDestination
    }

    /// Updates the countdown title and tooltip from the current session state.
    func refresh() {
        guard !isRefreshing else {
            refreshRequestedWhileRunning = true
            return
        }
        isRefreshing = true
        defer {
            isRefreshing = false
            if refreshRequestedWhileRunning {
                refreshRequestedWhileRunning = false
                DispatchQueue.main.async { [weak self] in self?.refresh() }
            }
        }
        performRefresh()
    }

    private func performRefresh() {
        guard let button = statusItem?.button else { return }
        let manager = KeepAwakeManager.shared
        let strings = L10n.shared.s
        let defaults = UserDefaults.standard
        let snapshot = SystemMonitor.shared.snapshot
        let metrics = MenuBarMetric.enabled(in: defaults)
        let separateMetrics = defaults.bool(forKey: DefaultsKey.menuBarSeparateMetrics)

        syncTitleTimer(keepAwakeActive: manager.isActive,
                       showsCountdown: defaults.bool(forKey: DefaultsKey.showCountdown),
                       endDate: manager.endDate)

        // Keep-awake countdown then pinned metrics; attributed so the memory pressure dot keeps its color.
        let title = NSMutableAttributedString()
        var includesCountdown = false
        if manager.isActive, defaults.bool(forKey: DefaultsKey.showCountdown) {
            let countdown: String
            if let end = manager.endDate {
                let remaining = max(0, Int(end.timeIntervalSinceNow))
                let hours = remaining / 3600
                let minutes = (remaining % 3600) / 60
                countdown = hours > 0 ? String(format: "%d:%02d", hours, minutes) : "\(max(minutes, 1)) min"
            } else {
                countdown = "∞"
            }
            title.append(MenuBarClickSupport.countdown(countdown))
            includesCountdown = true
        }
        if separateMetrics {
            refreshMetricStatusItems(metrics: metrics, snapshot: snapshot, strings: strings)
        } else {
            removeMetricStatusItems(except: Set<String>())
            renderedMetricItemCount = 0
        }
        if !separateMetrics, !metrics.isEmpty {
            let metricsTitle = MenuBarRenderer.attributed(for: snapshot,
                                                          metrics: metrics,
                                                          allowStacked: !includesCountdown,
                                                          linePrefix: " ")
            if metricsTitle.length > 0 {
                if title.length > 0 { title.append(NSAttributedString(string: "  ")) }
                title.append(metricsTitle)
            }
        }

        // Skip no-op writes: each one relayouts and redraws the status window every tick.
        if statusItem.length != NSStatusItem.variableLength {
            statusItem.length = NSStatusItem.variableLength
        }

        if title.length == 0 {
            if button.attributedTitle.length != 0 {
                button.attributedTitle = NSAttributedString(string: "")
            }
            if button.imagePosition != .imageOnly {
                button.imagePosition = .imageOnly
            }
        } else {
            // No leading space when the glyph is hidden (same inputs as updateIconAppearance).
            let updateAvailable: Bool
            if case .available = UpdateService.shared.state {
                updateAvailable = true
            } else {
                updateAvailable = false
            }
            let signal = updateAvailable || renderedMicBadgeActive
            let glyphHidden = (MenuBarSpacingSupport.islandHidesStatusIcon(
                in: defaults, hiddenInFullscreen: islandHiddenInFullscreen) && !signal)
                || MenuBarSpacingSupport.shouldHideStatusIcon(
                    optionEnabled: defaults.bool(forKey: DefaultsKey.menuBarHideIconWithMetrics),
                    separateMetrics: separateMetrics,
                    metricsEnabled: !metrics.isEmpty,
                    renderedTitleLength: 1,
                    mustShowForSignal: signal || keepAwakeSignal)
            let stacked = title.string.contains("\n")
            let full = NSMutableAttributedString()
            // Stacked lines each start with the same plain space.
            if !glyphHidden { full.append(stacked ? NSAttributedString(string: " ") : MenuBarRenderer.gap()) }
            full.append(title)
            let font = MenuBarRenderer.statusFont(stacked: stacked)
            full.addAttribute(.font, value: font, range: NSRange(location: 0, length: full.length))
            if stacked {
                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = .left
                paragraph.lineBreakMode = .byClipping
                paragraph.minimumLineHeight = MenuBarRenderer.statusLineHeight(stacked: true)
                paragraph.maximumLineHeight = MenuBarRenderer.statusLineHeight(stacked: true)
                full.addAttribute(.paragraphStyle,
                                  value: paragraph,
                                  range: NSRange(location: 0, length: full.length))
                full.addAttribute(.baselineOffset,
                                  value: -0.4,
                                  range: NSRange(location: 0, length: full.length))
            }
            if !full.isEqual(to: button.attributedTitle) {
                button.font = font
                button.attributedTitle = full
            }
            if button.imagePosition != .imageLeading {
                button.imagePosition = .imageLeading
            }
        }

        var toolTip: String
        if manager.isActive {
            if manager.sessionTrigger == .automation {
                toolTip = FeatureStrings.keepAwakeAutomation(L10n.shared.language)
                    .activeStatus(for: manager.activeAutomationConditions,
                                  waitingForPower: manager.waitingForPower)
            } else if let end = manager.endDate {
                toolTip = "\(strings.statusActiveUntil) \(Self.timeFormatter.string(from: end))"
            } else {
                toolTip = strings.statusActiveIndefinite
            }
        } else {
            toolTip = strings.statusIdleTooltip
        }
        if UserDefaults.standard.bool(forKey: DefaultsKey.micMuteMenuBarIndicator), let warning = MicMuteService.shared.warning {
            toolTip += "\n" + warning.message
        }
        if button.toolTip != toolTip {
            button.toolTip = toolTip
        }

        // The icon decision depends on the title just written, so it re-runs here.
        updateIconAppearance()
    }

    private func refreshMetricStatusItems(metrics: [MenuBarMetric],
                                          snapshot: SystemSnapshot,
                                          strings: Strings) {
        let groups = Self.metricStatusGroups(for: metrics, strings: strings)
        let wanted = Set(groups.map(\.id))
        removeMetricStatusItems(except: wanted)
        var rendered = 0
        defer { renderedMetricItemCount = rendered }

        for group in groups {
            let title = MenuBarRenderer.attributed(for: snapshot,
                                                   metrics: group.metrics,
                                                   allowStacked: false)
            let empties = title.length > 0 ? 0 : (metricEmptyRenders[group.id] ?? 0) + 1
            metricEmptyRenders[group.id] = empties
            guard MenuBarSpacingSupport.keepsMetricStatusItem(
                hasRenderedTitle: title.length > 0,
                itemExists: metricStatusItems[group.id] != nil,
                consecutiveEmptyRenders: empties) else {
                // The reading has been gone long enough to call it gone.
                removeMetricStatusItem(for: group.id)
                continue
            }
            if title.length > 0 { rendered += 1 }

            metricStatusItemFocus[group.id] = group.focusMetric
            let item = metricStatusItems[group.id] ?? installMetricStatusItem(for: group)
            if item.length != NSStatusItem.variableLength {
                item.length = NSStatusItem.variableLength
            }
            guard let button = item.button else { continue }

            let full = NSMutableAttributedString(attributedString: title)
            let font = MenuBarRenderer.statusFont(stacked: false)
            full.addAttribute(.font,
                              value: font,
                              range: NSRange(location: 0, length: full.length))
            if button.font?.isEqual(font) != true {
                button.font = font
            }
            if !full.isEqual(to: button.attributedTitle) {
                button.attributedTitle = full
            }
            if button.image !== Self.emptyStatusImage {
                button.image = Self.emptyStatusImage
            }
            if button.imagePosition != .noImage {
                button.imagePosition = .noImage
            }
            if button.toolTip != group.title {
                button.toolTip = group.title
            }
        }
    }

    /// How the enabled metrics split into separate items. Static so the
    /// Settings preview draws the same split the bar does.
    static func metricStatusGroups(for metrics: [MenuBarMetric], strings: Strings) -> [MetricStatusGroup] {
        guard MenuBarMetricAppearance.current.allowsCombinedTemperatures,
              UserDefaults.standard.bool(forKey: DefaultsKey.menuBarCombineTemperatures) else {
            return metrics.map {
                MetricStatusGroup(id: $0.rawValue, metrics: [$0], focusMetric: $0, title: $0.title(strings))
            }
        }

        let enabled = Set(metrics)
        var emittedIDs = Set<String>()
        var groups: [MetricStatusGroup] = []

        func appendComponentGroup(id: String,
                                  primary: MenuBarMetric,
                                  temperature: MenuBarMetric,
                                  primaryTitle: String) {
            guard emittedIDs.insert(id).inserted else { return }
            var groupedMetrics: [MenuBarMetric] = []
            if enabled.contains(primary) { groupedMetrics.append(primary) }
            if enabled.contains(temperature) { groupedMetrics.append(temperature) }
            guard let focusMetric = groupedMetrics.first else { return }
            let title = groupedMetrics.count > 1 ? primaryTitle : focusMetric.title(strings)
            groups.append(MetricStatusGroup(id: id,
                                            metrics: groupedMetrics,
                                            focusMetric: focusMetric,
                                            title: title))
        }

        for metric in metrics {
            switch metric {
            case .cpu, .cpuTemperature:
                appendComponentGroup(id: "cpu",
                                     primary: .cpu,
                                     temperature: .cpuTemperature,
                                     primaryTitle: strings.monitorShowCPU)
            case .gpu, .gpuTemperature:
                appendComponentGroup(id: "gpu",
                                     primary: .gpu,
                                     temperature: .gpuTemperature,
                                     primaryTitle: strings.monitorShowGPU)
            case .battery, .batteryTemperature:
                appendComponentGroup(id: "battery",
                                     primary: .battery,
                                     temperature: .batteryTemperature,
                                     primaryTitle: strings.batteryLabel)
            case .memory, .network, .diskUsage, .diskActivity, .batteryTime, .peripheralBattery, .power,
                 .fanSpeed, .connectedDevices, .wifi:
                let id = metric.rawValue
                guard emittedIDs.insert(id).inserted else { continue }
                groups.append(MetricStatusGroup(id: id,
                                                metrics: [metric],
                                                focusMetric: metric,
                                                title: metric.title(strings)))
            }
        }

        return groups
    }

    private func installMetricStatusItem(for group: MetricStatusGroup) -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "\(Self.metricAutosavePrefix).\(group.id)"
        item.behavior = []
        // Register before showing: showing announces a position write while this call is on the stack.
        metricStatusItems[group.id] = item
        metricStatusItemFocus[group.id] = group.focusMetric
        item.isVisible = true
        if let button = item.button {
            button.font = MenuBarRenderer.statusFont(stacked: false)
            button.alignment = .left
            button.cell?.lineBreakMode = .byClipping
            button.cell?.usesSingleLineMode = true
            button.target = self
            button.action = #selector(metricClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.identifier = NSUserInterfaceItemIdentifier("\(Self.metricAutosavePrefix).\(group.id)")
        }
        return item
    }

    @objc private func metricClicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            onRightClick?(sender)
            return
        }
        #if BENTO_DEVELOPMENT
        MenuBarClickProbe.record(event: NSApp.currentEvent, button: sender, target: clickTarget(from: sender))
        #endif
        onLeftClick?(clickTarget(from: sender), sender)
    }

    /// The metric a separate item shows.
    private func clickTarget(from button: NSStatusBarButton) -> MenuBarClickTarget {
        let prefix = "\(Self.metricAutosavePrefix)."
        guard let identifier = button.identifier?.rawValue,
              identifier.hasPrefix(prefix) else { return .icon }
        return metricStatusItemFocus[String(identifier.dropFirst(prefix.count))].map(MenuBarClickTarget.metric) ?? .icon
    }

    private func removeMetricStatusItems(except wanted: Set<String>) {
        let staleMetrics = metricStatusItems.keys.filter { !wanted.contains($0) }
        for id in staleMetrics {
            removeMetricStatusItem(for: id)
        }
    }

    private func removeMetricStatusItem(for id: String) {
        metricStatusItemFocus.removeValue(forKey: id)
        metricEmptyRenders.removeValue(forKey: id)
        guard let item = metricStatusItems.removeValue(forKey: id) else { return }
        NSStatusBar.system.removeStatusItem(item)
    }

    // MARK: - Pinned tab items

    /// Bento: section-pins — one icon per pinned tab the panel shows, in pin order.
    private func syncSectionStatusItems() {
        let wanted = MenuBarPinSupport.Store(defaults: .standard, metricKey: { _ in nil }).sections
            .compactMap(PanelSectionID.init(rawValue:))
            .filter(PanelLayout.isVisibleInPanel)
        for (section, item) in sectionStatusItems where !wanted.contains(section) {
            sectionStatusItems.removeValue(forKey: section)
            NSStatusBar.system.removeStatusItem(item)
        }
        for section in wanted {
            let item = sectionStatusItems[section] ?? installSectionStatusItem(for: section)
            guard let button = item.button else { continue }
            let title = section.title(L10n.shared.s)
            if button.toolTip != title {
                button.toolTip = title
                button.setAccessibilityLabel(title)
                button.image = Self.sectionImage(section)
            }
        }
    }

    private func installSectionStatusItem(for section: PanelSectionID) -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "\(Self.sectionAutosavePrefix).\(section.rawValue)"
        // Unpinned from its right-click menu or the tab, never dragged off,
        // so the saved pin and the bar can't disagree.
        item.behavior = []
        // Registered before it is shown, for the same reason as a metric item.
        sectionStatusItems[section] = item
        item.isVisible = true
        if let button = item.button {
            button.image = Self.sectionImage(section)
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(sectionClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.identifier = NSUserInterfaceItemIdentifier("\(Self.sectionAutosavePrefix).\(section.rawValue)")
        }
        return item
    }

    private static let sectionAutosavePrefix = "BentoSection"

    private static func sectionImage(_ section: PanelSectionID) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        let image = NSImage(systemSymbolName: section.symbolName, accessibilityDescription: section.navigationTitle)?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        return image
    }

    /// The tab a pinned icon opens, or nil for any other item.
    func pinnedSection(for button: NSStatusBarButton) -> PanelSectionID? {
        sectionStatusItems.first { $0.value.button === button }?.key
    }

    @objc private func sectionClicked(_ sender: NSStatusBarButton) {
        guard let section = pinnedSection(for: sender) else { return }
        if NSApp.currentEvent?.type == .rightMouseUp {
            onRightClick?(sender)
            return
        }
        #if BENTO_DEVELOPMENT
        MenuBarClickProbe.record(event: NSApp.currentEvent, button: sender, target: .section(section))
        #endif
        onLeftClick?(.section(section), sender)
    }

    // MARK: - Clipboard preview item

    /// Creates or removes the clipboard preview item and keeps its text current; hidden rather than
    /// removed when there is nothing to show.
    private func syncClipboardPreviewItem() {
        let defaults = UserDefaults.standard
        // Checked before touching ClipboardHistoryService.shared, which would load its history.
        guard AppFeature.clipboardHistory.isAvailable,
              defaults.bool(forKey: DefaultsKey.clipboardHistoryEnabled),
              defaults.bool(forKey: DefaultsKey.clipboardHistoryMenuBarPreview)
        else {
            removeClipboardPreviewStatusItem()
            return
        }
        let history = ClipboardHistoryService.shared
        guard history.isRunning else {
            removeClipboardPreviewStatusItem()
            return
        }

        // Keep the item alive (hidden) with nothing to show: macOS doesn't reliably restore a dragged
        // position for a recreated item. No fallback to recentEntries: nil means the pasteboard was cleared.
        let entry = history.latestPasteboardEntry
        let maxCharacters = Defaults.sanitizedClipboardMenuBarPreviewLength(
            defaults.integer(forKey: DefaultsKey.clipboardHistoryMenuBarPreviewLength))
        let text = entry?.menuBarText(maxCharacters: maxCharacters) ?? ""

        let item = clipboardPreviewStatusItem ?? installClipboardPreviewStatusItem()
        if item.length != NSStatusItem.variableLength {
            item.length = NSStatusItem.variableLength
        }
        if item.isVisible != (entry != nil) {
            item.isVisible = entry != nil
        }
        guard let button = item.button else { return }
        // A non-nil empty image so the text dims on an inactive display like the metric items.
        if button.image !== Self.emptyStatusImage {
            button.image = Self.emptyStatusImage
        }
        if button.imagePosition != .noImage {
            button.imagePosition = .noImage
        }
        let font = MenuBarRenderer.statusFont(stacked: false)
        if button.font?.isEqual(font) != true {
            button.font = font
        }
        if button.title != text {
            button.title = text
        }
        // menuBarText bounds file lists; tooltipCharacters keeps a page of prose out of the tooltip.
        let tooltip = entry?.menuBarText(maxCharacters: ClipboardHistoryEditing.tooltipCharacters) ?? ""
        if button.toolTip != tooltip {
            button.toolTip = tooltip
        }
    }

    private func installClipboardPreviewStatusItem() -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = Self.clipboardPreviewAutosaveName
        item.behavior = []
        // Registered before it is shown, as in installMetricStatusItem.
        clipboardPreviewStatusItem = item
        item.isVisible = true
        if let button = item.button {
            button.font = MenuBarRenderer.statusFont(stacked: false)
            button.alignment = .left
            button.cell?.lineBreakMode = .byClipping
            button.cell?.usesSingleLineMode = true
            button.target = self
            button.action = #selector(clipboardPreviewClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        return item
    }

    @objc private func clipboardPreviewClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            onRightClick?(clipboardPreviewStatusItem?.button)
            return
        }
        onClipboardPreviewClick?()
    }

    private func removeClipboardPreviewStatusItem() {
        guard let item = clipboardPreviewStatusItem else { return }
        clipboardPreviewStatusItem = nil
        NSStatusBar.system.removeStatusItem(item)
    }
}

/// The bundled template mark, or a system symbol chosen in the menu bar settings.
enum BlackHoleGlyph {
    /// Glyph size in points (mark is ~1.97:1); Tools/MakeIcon.swift and `--selftest` agree on it.
    static let pointSize = NSSize(width: 26, height: 20)

    /// Ink height for active-state symbols, taller so they read as the same size as the wide mark.
    private static let symbolHeight: CGFloat = 16

    /// Both scale representations go into one NSImage — loading the 1x file
    /// alone would render blurry on Retina menu bars.
    private static let base: NSImage? = {
        let image = NSImage(size: pointSize)
        for resource in ["MenuBarIcon", "MenuBarIcon@2x"] {
            guard let url = Bundle.main.url(forResource: resource, withExtension: "png"),
                  let data = try? Data(contentsOf: url),
                  let rep = NSBitmapImageRep(data: data)
            else { continue }
            rep.size = pointSize
            image.addRepresentation(rep)
        }
        guard !image.representations.isEmpty else { return nil }
        image.isTemplate = true
        return image
    }()

    /// The symbol named in the menu bar settings, empty for the mark.
    static var chosenSymbolName: String {
        Defaults.sanitizedMenuBarIconSymbol(
            UserDefaults.standard.string(forKey: DefaultsKey.menuBarIconSymbol))
    }

    /// What every state starts from: the chosen symbol, or the bundled mark
    /// when none is chosen or this Mac has no symbol by that name.
    static func mark(symbolName: String = BlackHoleGlyph.chosenSymbolName) -> NSImage? {
        customMark(named: symbolName) ?? base
    }

    /// A system symbol on the active canvas, or nil when this Mac has no symbol by that name.
    static func customMark(named name: String) -> NSImage? {
        guard !name.isEmpty else { return nil }
        return fixedSizeSymbol(named: name)
    }

    static func image(active: Bool) -> NSImage? {
        let tint = KeepAwakeIconTint.current
        guard active else { return mark() ?? fallback(active: false) }
        return activeImage(style: .current, tint: tint)
    }

    static func activeImage(style: KeepAwakeActiveIcon,
                            tint: KeepAwakeIconTint = .orange) -> NSImage? {
        let source: NSImage?
        if let symbolName = style.systemSymbolName {
            source = fixedSizeSymbol(named: symbolName, drop: style.menuBarDrop)
        } else {
            source = mark()
        }
        guard let source else { return fallback(active: tint != .none) }
        guard let color = color(for: tint) else {
            source.isTemplate = true
            return source
        }
        return tintedImage(source, color: color) ?? fallback(active: true)
    }

    /// Centers a symbol in the glyph canvas, sized by its ink rather than its padded bounding box.
    private static func fixedSizeSymbol(named name: String, drop: CGFloat = 0,
                                        weight: NSFont.Weight = .semibold) -> NSImage? {
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 15, weight: weight)),
              symbol.size.width > 0,
              symbol.size.height > 0,
              let ink = inkBounds(of: symbol),
              ink.width > 0, ink.height > 0 else { return nil }
        let scale = min(symbolHeight / ink.height, (pointSize.width - 2) / ink.width)
        let drawSize = NSSize(width: symbol.size.width * scale,
                              height: symbol.size.height * scale)
        // Offsets used to center the ink rather than the padded box.
        let inkOrigin = NSPoint(x: ink.minX * scale, y: ink.minY * scale)
        let inkSize = NSSize(width: ink.width * scale, height: ink.height * scale)
        let image = NSImage(size: pointSize, flipped: false) { rect in
            let target = NSRect(x: rect.midX - inkOrigin.x - inkSize.width / 2,
                                y: rect.midY - inkOrigin.y - inkSize.height / 2 - drop,
                                width: drawSize.width,
                                height: drawSize.height)
            symbol.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        image.isTemplate = true
        return image
    }

    /// Bounding box of an image's visible pixels, in its own (bottom-up) point
    /// space. Only runs when the menu bar icon changes, so rasterizing is cheap.
    private static func inkBounds(of image: NSImage) -> NSRect? {
        let sampling = 2
        let wide = Int(ceil(image.size.width)) * sampling
        let high = Int(ceil(image.size.height)) * sampling
        guard wide > 0, high > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: wide, pixelsHigh: high,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        // The context draws in pixels; fill the whole bitmap.
        image.draw(in: NSRect(x: 0, y: 0, width: CGFloat(wide), height: CGFloat(high)))
        NSGraphicsContext.restoreGraphicsState()

        var minX = wide, minY = high, maxX = -1, maxY = -1
        for y in 0..<high {
            for x in 0..<wide where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.05 {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        // colorAt() reads top-down; NSImage coordinates run bottom-up.
        let unit = CGFloat(sampling)
        return NSRect(x: CGFloat(minX) / unit,
                      y: CGFloat(high - 1 - maxY) / unit,
                      width: CGFloat(maxX - minX + 1) / unit,
                      height: CGFloat(maxY - minY + 1) / unit)
    }

    /// A blue, full-strength glyph used to flag an available update. Non-template
    /// (a real color), drawn by masking blue into the glyph's shape.
    static func attentionImage() -> NSImage? {
        guard let glyph = mark() else { return fallback(active: true) }
        return tintedImage(glyph, color: .systemBlue) ?? fallback(active: true)
    }

    /// The state image with a red slashed mic beside it; not a template, but drawn against the
    /// destination appearance so the glyph stays legible.
    static func micMutedImage(over underlying: NSImage?) -> NSImage? {
        guard let underlying else { return nil }
        guard let badge = NSImage(systemSymbolName: "mic.slash.fill",
                                  accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold)) else { return nil }
        let gap: CGFloat = 2
        let badgeSize = badge.size
        let height = max(underlying.size.height, badgeSize.height)
        let size = NSSize(width: underlying.size.width + gap + badgeSize.width, height: height)
        let composed = NSImage(size: size, flipped: false) { _ in
            let glyphRect = NSRect(x: 0, y: (height - underlying.size.height) / 2,
                                   width: underlying.size.width, height: underlying.size.height)
            underlying.draw(in: glyphRect, from: .zero, operation: .sourceOver, fraction: 1)
            if underlying.isTemplate {
                // Template pixels carry no usable color of their own.
                NSColor.labelColor.setFill()
                glyphRect.fill(using: .sourceAtop)
            }
            let badgeRect = NSRect(x: underlying.size.width + gap,
                                   y: (height - badgeSize.height) / 2,
                                   width: badgeSize.width, height: badgeSize.height)
            badge.draw(in: badgeRect, from: .zero, operation: .sourceOver, fraction: 1)
            NSColor.systemRed.setFill()
            badgeRect.fill(using: .sourceAtop)
            return true
        }
        composed.isTemplate = false
        return composed
    }

    private static func tintedImage(_ source: NSImage, color: NSColor) -> NSImage? {
        let tinted = NSImage(size: source.size, flipped: false) { rect in
            source.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
            color.setFill()
            rect.fill(using: .sourceAtop)
            return true
        }
        tinted.isTemplate = false
        return tinted
    }

    private static func color(for tint: KeepAwakeIconTint) -> NSColor? {
        switch tint {
        case .orange: return .systemOrange
        case .green: return .systemGreen
        case .blue: return .systemBlue
        case .purple: return .systemPurple
        case .pink: return .systemPink
        case .none: return nil
        }
    }

    /// Keeps a recognizable presence if the bundled asset is ever missing
    /// (e.g. running the bare binary from build/).
    private static func fallback(active: Bool) -> NSImage? {
        if let symbol = fixedSizeSymbol(named: "circle.fill", weight: active ? .bold : .regular) {
            symbol.accessibilityDescription = AppInfo.name
            return symbol
        }
        // Guaranteed last resort: draw a filled circle so the button always has a
        // visible, clickable image and can never become a zero-width, invisible item.
        let drawn = NSImage(size: pointSize, flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(ovalIn: NSRect(x: rect.midX - 5, y: rect.midY - 5, width: 10, height: 10)).fill()
            return true
        }
        drawn.isTemplate = true
        drawn.accessibilityDescription = AppInfo.name
        return drawn
    }
}
