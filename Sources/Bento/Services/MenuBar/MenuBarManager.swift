// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit
import Combine

/// Hides menu bar items behind a chevron, Ice/Bartender style, without any
/// permission: two divider status items that grow to 10 000 pt push every item
/// to their left off the bar. Items are arranged by Command-dragging them
/// across the dividers (macOS's own gesture), or from Settings.
///
///   [always hidden] ┊ [hidden] │ [visible …] ‹ [Bento]
///
/// Off, it creates no status items, installs no monitors and runs no timers.
final class MenuBarManager: NSObject, ObservableObject {
    static let shared = MenuBarManager()

    @Published private(set) var state: MenuBarRevealState = .collapsed
    @Published private(set) var isRunning = false
    @Published private(set) var items: [MenuBarItemInfo] = []

    private var chevron: NSStatusItem?
    private var hiddenDivider: NSStatusItem?
    private var alwaysHiddenDivider: NSStatusItem?
    private var monitors: [Any] = []
    private var rehideTimer: Timer?
    private var revealedAt: Date?
    private var pointerLeftBarAt: Date?
    private var hoverStartedAt: Date?
    private var defaultsObserver: AnyCancellable?
    private let hotkey = QuickToolHotkey(id: 801)
    private lazy var bentoBar = BentoBarController()

    private override init() {
        super.init()
    }

    private var defaults: UserDefaults { .standard }

    var isEnabled: Bool {
        AppFeature.menuBarManager.isAvailable && defaults.bool(forKey: DefaultsKey.menuBarManagerEnabled)
            && MenuBarHidingSupport.isSupported() // Bento: refine — no hiding on macOS 27+
    }

    // MARK: Lifecycle

    func syncWithPreferences() {
        if isEnabled { start() } else { stop() }
        if defaultsObserver == nil {
            defaultsObserver = NotificationCenter.default
                .publisher(for: UserDefaults.didChangeNotification)
                .debounce(for: .milliseconds(250), scheduler: DispatchQueue.main)
                .sink { [weak self] _ in self?.applyPreferences() }
        }
    }

    private func applyPreferences() {
        if isEnabled != isRunning {
            syncWithPreferences()
            return
        }
        guard isRunning else { return }
        installMonitors()
        syncHotkey()
        applyState(animated: false)
    }

    private func start() {
        guard !isRunning else { return }
        seedPositionsIfNeeded()
        // macOS places a newborn item at the left end of the status area, so
        // creating them right to left leaves chevron │ hidden ┊ in order:
        // the chevron right of its divider, the always-hidden one leftmost.
        chevron = makeItem(name: MenuBarInventory.chevronName)
        hiddenDivider = makeItem(name: MenuBarInventory.hiddenDividerName)
        alwaysHiddenDivider = makeItem(name: MenuBarInventory.alwaysHiddenDividerName)
        if let button = chevron?.button {
            button.target = self
            button.action = #selector(chevronClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        for divider in [hiddenDivider, alwaysHiddenDivider] {
            divider?.button?.target = self
            divider?.button?.action = #selector(dividerClicked(_:))
            divider?.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        isRunning = true
        state = .collapsed
        applyState(animated: false)
        installMonitors()
        syncHotkey()
        refreshItems()
    }

    func stop() {
        guard isRunning else { return }
        removeMonitors()
        inlineOverride = false
        hotkey.unregister()
        rehideTimer?.invalidate()
        rehideTimer = nil
        bentoBar.close()
        for item in [chevron, hiddenDivider, alwaysHiddenDivider].compactMap({ $0 }) {
            NSStatusBar.system.removeStatusItem(item)
        }
        chevron = nil
        hiddenDivider = nil
        alwaysHiddenDivider = nil
        isRunning = false
        state = .collapsed
    }

    private func makeItem(name: String) -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = name
        // Dividers may be Command-dragged around like any item, never off.
        item.behavior = []
        item.isVisible = true
        item.button?.setAccessibilityIdentifier(name)
        switch name {
        case MenuBarInventory.hiddenDividerName:
            item.button?.setAccessibilityLabel(MenuBarInventory.hiddenDividerLabel)
        case MenuBarInventory.alwaysHiddenDividerName:
            item.button?.setAccessibilityLabel(MenuBarInventory.alwaysHiddenDividerLabel)
        default:
            break
        }
        return item
    }

    /// First run: place the three items right next to Bento's own icon, in
    /// order, instead of wherever macOS puts a newcomer. Written only to
    /// Bento's own domain, and only when nothing was remembered.
    private func seedPositionsIfNeeded() {
        let prefix = MenuBarLayoutSupport.legacyPositionPrefix
        let names = [MenuBarInventory.chevronName, MenuBarInventory.hiddenDividerName,
                     MenuBarInventory.alwaysHiddenDividerName]
        guard names.allSatisfy({ defaults.object(forKey: prefix + $0) == nil }) else { return }
        let mainKey = StatusItemPlacementSupport.preferredPositionKey(for: StatusItemPlacementSupport.mainAutosaveName(in: defaults))
        let agentMain = MenuBarInventory.rawEntries().first {
            $0.owner == MenuBarInventory.ownBundleID && $0.itemName == StatusItemPlacementSupport.mainAutosaveName(in: defaults)
        }?.position
        let base = agentMain ?? (defaults.object(forKey: mainKey) as? Double) ?? 0
        defaults.set(base + 1, forKey: prefix + MenuBarInventory.chevronName)
        defaults.set(base + 2, forKey: prefix + MenuBarInventory.hiddenDividerName)
        // Far left: nothing is "always hidden" until the person puts it there.
        defaults.set(base + 5_000, forKey: prefix + MenuBarInventory.alwaysHiddenDividerName)
    }

    // MARK: State

    func handle(_ event: MenuBarRevealEvent) {
        guard isRunning else { return }
        let next = MenuBarRevealPolicy.next(state, on: event)
        guard next != state else {
            if next.showsHidden { revealedAt = Date() }
            return
        }
        state = next
        if !next.showsHidden { inlineOverride = false }
        revealedAt = next.showsHidden ? Date() : nil
        pointerLeftBarAt = nil
        applyState(animated: true)
    }

    func toggle() { handle(.hotkey) }

    /// What is wrong with the arrangement of Bento's own items, if anything.
    @Published private(set) var layoutProblem: MenuBarLayoutProblem?

    private func applyState(animated: Bool) {
        layoutProblem = MenuBarManager.currentLayoutProblem()
        // A chevron left of its own divider would be pushed off with the
        // items it is meant to reveal: never fold in that state.
        let lengths = layoutProblem == .chevronInsideHidden
            ? MenuBarRevealPolicy.dividerLengths(for: .revealedAll)
            : MenuBarRevealPolicy.dividerLengths(for: state)
        let showDividers = defaults.bool(forKey: DefaultsKey.menuBarShowDividers)
        let useBar = state.showsHidden && usesBentoBar()
        // With the Bento Bar standing in, the bar itself stays folded.
        hiddenDivider?.length = useBar ? MenuBarRevealPolicy.collapsedDividerLength : lengths.hidden
        alwaysHiddenDivider?.length = useBar ? MenuBarRevealPolicy.collapsedDividerLength : lengths.alwaysHidden
        hiddenDivider?.button?.image = (lengths.hidden < 100 && !useBar && showDividers) ? Self.dividerImage(dashed: false) : nil
        alwaysHiddenDivider?.button?.image = (lengths.alwaysHidden < 100 && !useBar && showDividers) ? Self.dividerImage(dashed: true) : nil
        updateChevron()
        if useBar {
            refreshItems()
            bentoBar.show(items: items.filter { $0.section != .visible || $0.underNotch },
                          showAll: state == .revealedAll, anchor: chevron?.button)
        } else {
            bentoBar.close()
        }
        scheduleRehideTimer()
    }

    private func updateChevron() {
        let label = state.showsHidden ? "Hide menu bar items" : "Show hidden menu bar items"
        chevron?.button?.image = Self.chevronImage(revealed: state.showsHidden)
        chevron?.button?.setAccessibilityLabel(label)
        chevron?.button?.toolTip = state.showsHidden ? label : label + " (⌥-click: all)"
    }

    /// Set while an item opened from the Bento Bar needs to be really in the
    /// bar for its menu to open there; cleared when the bar folds again.
    private var inlineOverride = false

    private func usesBentoBar() -> Bool {
        if inlineOverride { return false }
        let raw = defaults.string(forKey: DefaultsKey.menuBarNotchStrategy) ?? ""
        let strategy = MenuBarNotchStrategy(rawValue: raw) ?? .automatic
        // Every display has a bar; the one in use is where the pointer is
        // (the click or hover that is revealing). macOS 27 can leave a status
        // window's own screen at its birthplace, so it is only a fallback.
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? chevron?.button?.window?.screen ?? NSScreen.main
        let notch = screen.map { $0.safeAreaInsets.top > 0 } ?? false
        let free = Double(screen?.auxiliaryTopRightArea?.width ?? 0)
        let hiddenWidth = items.filter { $0.section == .hidden || (state == .revealedAll && $0.section == .alwaysHidden) }
            .count * Int(MenuBarLayoutSupport.typicalItemWidth)
        let visibleWidth = (items.filter { $0.section == .visible }.map(\.position).max() ?? 0)
            + MenuBarLayoutSupport.typicalItemWidth
        return MenuBarRevealPolicy.usesBentoBar(strategy: strategy, screenHasNotch: notch,
                                                hiddenWidth: Double(hiddenWidth),
                                                freeWidthRightOfNotch: max(0, free - visibleWidth))
    }

    private func scheduleRehideTimer() {
        rehideTimer?.invalidate()
        rehideTimer = nil
        guard state.showsHidden,
              MenuBarRevealPolicy.sanitizedRehideDelay(defaults.integer(forKey: DefaultsKey.menuBarAutoRehideSeconds)) > 0 else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.rehideTick() }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        rehideTimer = timer
    }

    private func rehideTick() {
        let seconds = MenuBarRevealPolicy.sanitizedRehideDelay(defaults.integer(forKey: DefaultsKey.menuBarAutoRehideSeconds))
        let inBar = pointerIsInStatusBand() || bentoBar.containsPointer
        if !inBar, pointerLeftBarAt == nil { pointerLeftBarAt = Date() }
        if inBar { pointerLeftBarAt = nil }
        if MenuBarRevealPolicy.shouldRehide(state: state, revealedAt: revealedAt, now: Date(),
                                            autoRehideAfter: seconds == 0 ? nil : TimeInterval(seconds),
                                            pointerInBar: inBar,
                                            menuOpen: Self.aMenuIsOpen(),
                                            pointerLeftBarAt: pointerLeftBarAt) {
            handle(.rehide)
        }
    }

    // MARK: Clicks

    @objc private func chevronClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu(from: sender)
            return
        }
        handle(event?.modifierFlags.contains(.option) == true ? .chevronOptionClick : .chevronClick)
    }

    /// Folded, a divider stretches across the bar's empty space, so a plain
    /// click on it is a click on empty bar: it reveals, no permission needed.
    /// Right-click (or a click while shown) opens the menu.
    @objc private func dividerClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .leftMouseUp, event?.modifierFlags.contains(.control) != true, state == .collapsed,
           defaults.bool(forKey: DefaultsKey.menuBarRevealOnEmptyClick) {
            handle(event?.modifierFlags.contains(.option) == true ? .chevronOptionClick : .emptyBarClick)
            return
        }
        showMenu(from: sender)
    }

    private func showMenu(from button: NSStatusBarButton) {
        let menu = NSMenu()
        menu.addItem(withTitle: state.showsHidden ? "Hide Items" : "Show Hidden Items",
                     action: #selector(menuToggle), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Show All Items", action: #selector(menuShowAll), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Search Menu Bar…", action: #selector(menuSearch), keyEquivalent: "").target = self
        menu.addItem(.separator())
        let hint = NSMenuItem(title: "⌘-drag icons left of │ to hide them", action: nil, keyEquivalent: "")
        hint.isEnabled = false
        menu.addItem(hint)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Menu Bar Settings…", action: #selector(menuSettings), keyEquivalent: "").target = self
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    @objc private func menuToggle() { handle(.chevronClick) }
    @objc private func menuShowAll() { handle(.search) }
    @objc private func menuSearch() { showSearch() }
    @objc private func menuSettings() {
        SettingsRouter.shared.request(AppFeature.menuBarManager.settingsDestination)
        appDelegate()?.openSettingsWindow()
    }

    /// The search: everything, in the Bento Bar, with the field focused.
    func showSearch() {
        // Bento: refine — search lists and opens items with or without the
        // dividers (they are unavailable on macOS 27+).
        refreshItems()
        bentoBar.show(items: items, showAll: true, anchor: chevron?.button, focusSearch: true)
        if isRunning, state == .collapsed {
            state = .revealedAll
            revealedAt = Date()
            scheduleRehideTimer()
            pointerLeftBarAt = nil
            updateChevron()
        }
    }

    /// Opens an item: presses it through Accessibility, else reveals the bar
    /// so it can be clicked, and for an item under the notch opens its app.
    func activate(_ item: MenuBarItemInfo, openOwnerOnFailure: Bool = false) {
        let viaBar = usesBentoBar() || item.underNotch
        if isRunning, item.section != .visible || viaBar {
            // Unfold in place so the item has a real spot to open its menu at.
            inlineOverride = MenuBarInventory.accessibilityTrusted
            state = item.section == .alwaysHidden || state == .revealedAll ? .revealedAll : .revealed
            revealedAt = Date()
            applyState(animated: false)
        }
        bentoBar.close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            if MenuBarInventory.press(item) { return }
            if viaBar || openOwnerOnFailure, let pid = item.pid,
               let app = NSRunningApplication(processIdentifier: pid) {
                if let url = app.bundleURL {
                    NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                } else {
                    app.activate()
                }
            }
        }
    }

    /// Moves an item to a section by Command-dragging it (Accessibility).
    /// Returns false when that is not possible right now.
    @discardableResult
    func move(_ item: MenuBarItemInfo, to section: MenuBarLayoutSupport.Section) -> Bool {
        guard MenuBarInventory.accessibilityTrusted, isRunning else { return false }
        handle(.search)
        let name: String
        switch section {
        case .visible: name = MenuBarInventory.chevronName
        case .hidden: name = MenuBarInventory.hiddenDividerName
        case .alwaysHidden: name = MenuBarInventory.alwaysHiddenDividerName
        }
        let fallback: NSStatusItem? = section == .visible ? chevron : (section == .hidden ? hiddenDivider : alwaysHiddenDivider)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            // Accessibility reports where the item really is; macOS 27 can
            // leave a status window's own frame at its birthplace.
            guard let frame = MenuBarInventory.ownItemFrame(named: name) ?? fallback?.button?.window?.frame else { return }
            MenuBarInventory.commandDrag(item, toX: frame.minX - 6)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.refreshItems() }
        }
        return true
    }

    func refreshItems() {
        items = MenuBarInventory.items()
        let problem = MenuBarManager.currentLayoutProblem()
        if problem != layoutProblem {
            layoutProblem = problem
            if isRunning { applyState(animated: false) }
        }
    }

    static func currentLayoutProblem() -> MenuBarLayoutProblem? {
        let own = MenuBarInventory.ownBundleID
        let entries = MenuBarInventory.rawEntries().filter { $0.owner == own }
        func position(_ name: String) -> Double? { entries.first { $0.itemName == name }?.position }
        return MenuBarLayoutProblem.check(chevron: position(MenuBarInventory.chevronName),
                                          hidden: position(MenuBarInventory.hiddenDividerName),
                                          alwaysHidden: position(MenuBarInventory.alwaysHiddenDividerName),
                                          notchFreeWidth: MenuBarInventory.freeWidthRightOfNotch())
    }

    /// Positions that put the chevron and its divider just left of Bento's
    /// own icon and the always-hidden divider at the far left, for the
    /// "Place next to the Bento icon" repair (written only on request).
    static func repairPositions() -> [String: Double] {
        let own = MenuBarInventory.ownBundleID
        let entries = MenuBarInventory.rawEntries()
        let main = StatusItemPlacementSupport.mainAutosaveName(in: .standard)
        let mainPosition = entries.first { $0.owner == own && $0.itemName == main }?.position ?? 0
        let farthest = entries.map(\.position).max() ?? 0
        return [
            MenuBarLayoutSupport.makeKey(owner: own, itemName: MenuBarInventory.chevronName): mainPosition + 0.25,
            MenuBarLayoutSupport.makeKey(owner: own, itemName: MenuBarInventory.hiddenDividerName): mainPosition + 0.5,
            MenuBarLayoutSupport.makeKey(owner: own, itemName: MenuBarInventory.alwaysHiddenDividerName): farthest + 40,
        ]
    }

    // MARK: Hotkey

    private func syncHotkey() {
        guard isRunning, defaults.bool(forKey: DefaultsKey.menuBarRevealShortcutEnabled),
              let shortcut = GlobalShortcutRole.menuBarReveal.assignedShortcut() else {
            hotkey.unregister()
            return
        }
        hotkey.onPress = { [weak self] in self?.handle(.hotkey) }
        hotkey.sync(enabled: true, shortcut: shortcut, storageKey: DefaultsKey.menuBarRevealShortcut)
    }

    // MARK: Pointer and scroll

    private func installMonitors() {
        removeMonitors()
        guard isRunning else { return }
        let hover = defaults.bool(forKey: DefaultsKey.menuBarRevealOnHover)
        let scroll = defaults.bool(forKey: DefaultsKey.menuBarRevealOnScroll)
        let click = defaults.bool(forKey: DefaultsKey.menuBarRevealOnEmptyClick)
        var mask: NSEvent.EventTypeMask = []
        if hover { mask.insert(.mouseMoved) }
        if scroll { mask.insert(.scrollWheel) }
        if click { mask.insert(.leftMouseDown) }
        guard !mask.isEmpty else { return }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.handleGlobal(event)
        }) {
            monitors.append(monitor)
        }
    }

    private func removeMonitors() {
        hoverStartedAt = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    private func handleGlobal(_ event: NSEvent) {
        switch event.type {
        case .mouseMoved:
            guard state == .collapsed else { hoverStartedAt = nil; return }
            guard pointerIsInStatusBand() else { hoverStartedAt = nil; return }
            guard hoverStartedAt == nil else { return }
            let started = Date()
            hoverStartedAt = started
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self, self.hoverStartedAt == started else { return }
                self.hoverStartedAt = nil
                if self.state == .collapsed, self.pointerIsInStatusBand() { self.handle(.hover) }
            }
        case .scrollWheel:
            guard pointerIsInStatusBand(), abs(event.scrollingDeltaY) > 1.5 else { return }
            handle(event.scrollingDeltaY * (event.isDirectionInvertedFromDevice ? -1 : 1) < 0 ? .scrollReveal : .scrollHide)
        case .leftMouseDown:
            guard pointerIsInStatusBand(), Self.clickLandsOnEmptyBar(NSEvent.mouseLocation) else { return }
            handle(.emptyBarClick)
        default:
            break
        }
    }

    /// Pointer on the status side of the bar of the screen it is on: right of
    /// the notch on a notched screen, else right of the app menus' usual span.
    private func pointerIsInStatusBand() -> Bool {
        let location = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(location) }) else { return false }
        let barHeight = screen.frame.maxY - screen.visibleFrame.maxY
        let appMenusEnd: CGFloat
        if let right = screen.auxiliaryTopRightArea, screen.safeAreaInsets.top > 0 {
            appMenusEnd = right.minX
        } else {
            appMenusEnd = screen.frame.minX + screen.frame.width * 0.45
        }
        return MenuBarRevealPolicy.pointerIsInStatusBand(pointerX: Double(location.x),
                                                         pointerYFromTop: Double(screen.frame.maxY - location.y),
                                                         barHeight: Double(max(barHeight, 24)),
                                                         appMenusEndX: Double(appMenusEnd))
    }

    /// Whether a click hit bare menu bar, not an item. Needs Accessibility to
    /// tell; without it, clicks never reveal (an item's own click must not).
    private static func clickLandsOnEmptyBar(_ cocoaPoint: NSPoint) -> Bool {
        guard MenuBarInventory.accessibilityTrusted,
              let top = NSScreen.screens.first?.frame.maxY else { return false }
        let point = CGPoint(x: cocoaPoint.x, y: top - cocoaPoint.y)
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &element) == .success,
              let element else { return false }
        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
        return (role as? String) == (kAXMenuBarRole as String)
    }

    /// A menu from the bar is open: its window sits at the pop-up menu level.
    /// Window owners and levels are readable without any permission.
    static func aMenuIsOpen() -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        let menuLevel = Int(CGWindowLevelForKey(.popUpMenuWindow))
        return list.contains { ($0[kCGWindowLayer as String] as? Int) == menuLevel }
    }

    // MARK: Images

    static func chevronImage(revealed: Bool) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        let image = NSImage(systemSymbolName: revealed ? "chevron.compact.right" : "chevron.compact.left",
                            accessibilityDescription: revealed ? "Hide menu bar items" : "Show hidden menu bar items")?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        return image
    }

    static func dividerImage(dashed: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 6, height: 16), flipped: false) { rect in
            NSColor.black.withAlphaComponent(0.55).setFill()
            if dashed {
                for y in stride(from: 1, to: rect.height - 1, by: 3.5) {
                    NSBezierPath(roundedRect: NSRect(x: 2.25, y: y, width: 1.5, height: 2), xRadius: 0.75, yRadius: 0.75).fill()
                }
            } else {
                NSBezierPath(roundedRect: NSRect(x: 2.25, y: 1, width: 1.5, height: rect.height - 2),
                             xRadius: 0.75, yRadius: 0.75).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
