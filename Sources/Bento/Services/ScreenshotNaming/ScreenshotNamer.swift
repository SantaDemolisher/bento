// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import AppKit

/// Reads each new screenshot on this Mac, renames its file to say what it
/// shows and gives it that name in Recent captures. Does nothing while off.
final class ScreenshotNamer {
    static let shared = ScreenshotNamer()

    struct Suggestion: Equatable, Sendable {
        /// Nil when the picture says nothing worth a name.
        let title: String?
        let app: String?
        /// The words in the picture without private details, for searching.
        /// Empty when it mentions passwords or codes.
        let text: String
    }

    /// What travels with one capture: what was on screen, and its name in the making.
    final class Capture {
        let id: UUID
        let date: Date
        let area: CGRect
        fileprivate let surroundings: Task<[ScreenshotSurroundings], Never>
        fileprivate(set) var suggestion: Task<Suggestion?, Never>

        fileprivate init(id: UUID, date: Date = Date(), area: CGRect, surroundings: Task<[ScreenshotSurroundings], Never>,
                         suggestion: Task<Suggestion?, Never>) {
            self.id = id
            self.date = date
            self.area = area
            self.surroundings = surroundings
            self.suggestion = suggestion
        }
    }

    /// A name that comes later than this would surprise whoever is using the file.
    static let patience: TimeInterval = 15

    private var isPrepared = false
    private var renamed: [UUID: SavedScreenshot] = [:]
    private var before: Task<ScreenshotSurroundings, Never>?
    private var strings: ScreenshotNamingStrings { FeatureStrings.screenshotNaming(L10n.shared.language) }

    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        AppFeature.screenshot.isAvailable && defaults.bool(forKey: DefaultsKey.screenshotAutoName)
    }

    /// A name pattern is somebody's own choice, kept unless they say otherwise.
    static func renamesFiles(_ defaults: UserDefaults = .standard) -> Bool {
        let pattern = (defaults.string(forKey: DefaultsKey.screenshotFileNamePattern) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return isEnabled(defaults)
            && (pattern.isEmpty || defaults.bool(forKey: DefaultsKey.screenshotAutoNameOverPattern))
    }

    /// macOS takes a minute or more to ready its text recognition the first
    /// time a new version of an app uses it, then a fraction of a second. One
    /// made-up picture, once a launch, keeps that wait off a real screenshot.
    func prepare() {
        guard Self.isEnabled(), !isPrepared else { return }
        isPrepared = true
        let languages = MediaSupport.recognitionLanguages(for: L10n.shared.language.rawValue)
        Task.detached(priority: .utility) {
            guard let context = CGContext(data: nil, width: 400, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 120))
            context.textPosition = CGPoint(x: 20, y: 40)
            let word = NSAttributedString(string: "Ready to read", attributes: [.font: NSFont.systemFont(ofSize: 48)])
            CTLineDraw(CTLineCreateWithAttributedString(word), context)
            guard let picture = context.makeImage() else { return }
            _ = ScreenTextService.textBlocks(in: picture, preferredLanguages: languages)
        }
    }

    /// Follows the switch: off also forgets every name and word already read.
    func syncWithPreferences() {
        if Self.isEnabled() { prepare() } else { RecentCaptureService.shared.forgetNames() }
    }

    private func reading() -> Task<ScreenshotSurroundings, Never> {
        let menuBars = ScreenshotSurroundings.currentMenuBars()
        let showsOwn = !UserDefaults.standard.bool(forKey: DefaultsKey.screenshotHideBentoWindows)
        return Task.detached(priority: .userInitiated) {
            ScreenshotSurroundings.read(menuBars: menuBars, showsOwnWindows: showsOwn)
        }
    }

    /// Notes what is on screen before the capture overlay covers it.
    func captureWillBegin() {
        before = Self.isEnabled() ? reading() : nil
    }

    /// Starts reading a new capture. Nil while off, and for a picture whose
    /// surroundings were never noted.
    func begin(_ image: CGImage, id: UUID, area: CGRect) -> Capture? {
        guard Self.isEnabled(), let before else { return nil }
        self.before = nil
        // Read again after: a window can appear while the area is chosen.
        let after = reading()
        let surroundings = Task { [await before.value, await after.value] }
        let capture = Capture(id: id, area: area, surroundings: surroundings,
                              suggestion: suggest(for: image, area: area, surroundings: surroundings))
        Task { @MainActor in
            guard let found = await capture.suggestion.value, Self.isEnabled() else { return }
            RecentCaptureService.shared.update(id: id) {
                $0.title = found.title
                $0.text = found.text
            }
        }
        return capture
    }

    /// A capture reopened from the history keeps the name it already has. One
    /// that is edited first is read again, like any other.
    func remembered(_ entry: RecentCaptureEntry) -> Capture? {
        guard Self.isEnabled(), let title = entry.title else { return nil }
        let found = Suggestion(title: title, app: nil, text: entry.text ?? "")
        // What was around it is gone. A nameless window stands in for it, so an
        // edited one is read again without the menu bar.
        let area = CGRect(x: entry.anchorX ?? 0, y: entry.anchorY ?? 0, width: entry.anchorWidth ?? 0, height: entry.anchorHeight ?? 0)
        let around = ScreenshotSurroundings(windows: [.init(app: "", bundleID: "", titles: [], frame: .zero, layer: 0)],
                                            menuBars: ScreenshotSurroundings.currentMenuBars())
        return Capture(id: entry.id, date: entry.createdAt, area: area, surroundings: Task { [around] }, suggestion: Task { found })
    }

    private func suggest(for image: CGImage, area: CGRect,
                         surroundings: Task<[ScreenshotSurroundings], Never>) -> Task<Suggestion?, Never> {
        let excluded = Set(UserDefaults.standard.stringArray(forKey: DefaultsKey.screenshotAutoNameExcludedApps) ?? [])
        let languages = MediaSupport.recognitionLanguages(for: L10n.shared.language.rawValue)
        let primaryHeight = CGDisplayBounds(CGMainDisplayID()).height
        return Task.detached(priority: .utility) {
            let area = ScreenshotSurroundings.windowServerRect(area, primaryHeight: primaryHeight)
            let around = await surroundings.value
            guard !around.contains(where: { $0.forbidsNaming(of: area, excluding: excluded) }) else { return nil }
            let blocks = ScreenshotTitle.restoringLatin(
                ScreenTextService.textBlocks(in: image, preferredLanguages: languages))
            guard !around.contains(where: { $0.showsPrivateBadge(blocks.map(\.text), in: area) }) else { return nil }
            let content = around.first?.withoutMenuBar(blocks, in: area) ?? blocks
            guard !ScreenshotTitle.showsSecret(blocks) else { return nil }
            return await Self.suggestion(blocks: content, app: around.first?.subject(of: area)?.app)
        }
    }

    /// The heading when there is one, then the Mac's own model, then the line
    /// that says most. Nothing at all for a picture that shows a secret.
    static func suggestion(blocks: [ScreenshotTitle.Block], app: String?,
                           askModel: @escaping @Sendable (String) async -> String? = {
                               await ScreenshotTitleModel.title(for: $0)
                           })
        async -> Suggestion? {
        guard !ScreenshotTitle.showsSecret(blocks) else { return nil }
        let text = ScreenshotTitle.searchable(blocks)
        let pick = ScreenshotTitle.prominent(in: blocks)
        var title = pick?.title
        if let pick, !pick.isHeading, !text.isEmpty,
           // The model can need several seconds to load.
           let answer = (await value(of: Task { await askModel(text) }, within: 10) ?? nil).flatMap(ScreenshotTitle.cleaned),
           ScreenshotTitle.isGrounded(answer, in: text), ScreenshotTitle.plainLines(in: blocks)(answer) {
            title = answer
        }
        return Suggestion(title: title, app: app, text: String(text.prefix(4000)))
    }

    /// Renames a saved file once its name is known. An edited picture is read
    /// again as it was saved, so nothing blurred or cropped away can name it.
    /// One that was refused stays refused: the crop may have cut off the sign.
    func rename(_ saved: SavedScreenshot, from capture: Capture?, edited image: CGImage? = nil) {
        guard let capture, Self.renamesFiles() else { return }
        let suggestion = image.map { suggest(for: $0, area: capture.area, surroundings: capture.surroundings) }
            ?? capture.suggestion
        saved.naming = Task { @MainActor in
            guard let found = await Self.value(of: suggestion, within: Self.patience) ?? nil,
                  await Self.value(of: capture.suggestion, within: Self.patience) ?? nil != nil,
                  let title = found.title, Self.renamesFiles() else {
                // The dated name gives nothing away, so the file can be shown.
                if Self.isEnabled() { RecentCaptureService.shared.update(id: capture.id) { $0.savedPath = saved.url.path } }
                return
            }
            let defaults = UserDefaults.standard
            let name = ScreenshotTitle.fileName(
                title: title,
                app: defaults.bool(forKey: DefaultsKey.screenshotAutoNameIncludesApp) ? found.app : nil,
                date: defaults.bool(forKey: DefaultsKey.screenshotAutoNameIncludesDate) ? capture.date : nil,
                fileExtension: saved.original.pathExtension)
            guard await saved.rename(to: name) else { return }
            if self.renamed.count > 20 { self.renamed.removeAll() }
            self.renamed[capture.id] = saved
            if Self.isEnabled() {
                RecentCaptureService.shared.update(id: capture.id) {
                    $0.title = title
                    $0.savedPath = saved.url.path
                    $0.originalName = saved.original.lastPathComponent
                }
            }
            let shown = saved.url.deletingPathExtension().lastPathComponent
            QuickToolHUD.show(icon: "character.cursor.ibeam", message: shown, actionTitle: self.strings.undo) {
                self.useDatedName(capture.id)
            }
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
                .announcement: String(format: self.strings.renamedFormat, shown),
                .priority: NSAccessibilityPriorityLevel.medium.rawValue,
            ])
        }
    }

    /// Undo, from the notice or later from Recent captures.
    func useDatedName(_ id: UUID) {
        let entry = RecentCaptureService.shared.entries.first { $0.id == id }
        let stored = entry.flatMap { entry in
            entry.savedPath.map { SavedScreenshot(url: URL(fileURLWithPath: $0), original: entry.originalName) }
        }
        guard let saved = renamed[id] ?? stored else { return }
        let name = saved.url.lastPathComponent
        Task { @MainActor in
            guard await saved.restoreName() else {
                QuickToolHUD.show(icon: "folder.badge.questionmark", message: strings.fileMoved)
                return
            }
            ShelfService.shared.renameGeneratedItem(saved.shelfItem, from: name, to: saved.url.lastPathComponent)
            RecentCaptureService.shared.update(id: id) {
                $0.title = nil
                $0.originalName = nil
                $0.savedPath = Self.isEnabled() ? saved.url.path : nil
            }
            QuickToolHUD.show(icon: "arrow.uturn.backward", message: strings.nameRestored)
        }
    }

    /// Shows the saved file, or says that it is gone and stops offering it.
    func showInFinder(_ id: UUID, path: String) {
        let url = URL(fileURLWithPath: path)
        let original = RecentCaptureService.shared.entries.first { $0.id == id }?.originalName
        Task { @MainActor in
            if await Task.detached(operation: {
                FileManager.default.fileExists(atPath: path) && SavedScreenshot.belongs(url, to: original)
            }).value {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } else {
                QuickToolHUD.show(icon: "folder.badge.questionmark", message: strings.fileMoved)
                RecentCaptureService.shared.update(id: id) {
                    $0.savedPath = nil
                    $0.originalName = nil
                }
            }
        }
    }

    /// The task's answer, or nil when it takes too long. The task itself goes
    /// on, because reading text cannot be interrupted.
    static func value<Value: Sendable>(of task: Task<Value, Never>, within seconds: TimeInterval) async -> Value? {
        await withCheckedContinuation { (done: CheckedContinuation<Value?, Never>) in
            let lock = NSLock()
            var isDone = false
            func finish(_ value: Value?) {
                let isFirst = lock.withLock { defer { isDone = true }; return !isDone }
                if isFirst { done.resume(returning: value) }
            }
            Task.detached { finish(await task.value) }
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { finish(nil) }
        }
    }
}

/// Finds recent screenshots by the words in them.
final class ScreenshotLauncherProvider: LauncherProvider {
    let source = CommandBarSource.screenHistory
    let minimumQueryLength = 3
    private(set) var searchableEntries: [CommandBarEntry] = []

    func launcherWillOpen() {
        searchableEntries = ScreenshotNamer.isEnabled() ? Self.rows(for: RecentCaptureService.shared.entries) : []
    }

    func launcherDidClose() { searchableEntries = [] }

    static func rows(for captures: [RecentCaptureEntry]) -> [CommandBarEntry] {
        let text = FeatureStrings.recentCaptures(L10n.shared.language)
        return captures.filter { $0.kind == .screenshot && ($0.title != nil || $0.text?.isEmpty == false) }.map { capture in
            var row = CommandBarEntry(
                id: "recall.capture.\(capture.id.uuidString)", title: capture.title ?? text.screenshot,
                subtitle: text.title,
                keywords: (capture.text ?? "").replacingOccurrences(of: "\n", with: " "),
                icon: .symbol("camera.viewfinder"), countsUsage: false, revealPath: capture.savedPath,
                run: { _ in RecentCaptureService.shared.open(capture) })
            row.launcher = LauncherRowDetail(primaryActionTitle: text.restore,
                                             accessory: LauncherRelativeTime.short(capture.createdAt))
            return row
        }
    }
}
