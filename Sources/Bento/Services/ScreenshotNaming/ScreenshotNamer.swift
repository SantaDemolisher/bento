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
        let text: String
    }

    /// What travels with one capture: what was on screen, and its name in the making.
    final class Capture {
        let id: UUID
        let date = Date()
        let area: CGRect
        fileprivate let surroundings: Task<[ScreenshotSurroundings], Never>
        fileprivate(set) var suggestion: Task<Suggestion?, Never>

        fileprivate init(id: UUID, area: CGRect, surroundings: Task<[ScreenshotSurroundings], Never>,
                         suggestion: Task<Suggestion?, Never>) {
            self.id = id
            self.area = area
            self.surroundings = surroundings
            self.suggestion = suggestion
        }
    }

    /// A name that comes later than this would surprise whoever is using the file.
    static let patience: TimeInterval = 15

    private var isPrepared = false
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

    /// Notes what is on screen before the capture overlay covers it.
    func captureWillBegin() {
        before = Self.isEnabled() ? Task.detached(priority: .userInitiated) { ScreenshotSurroundings.read() } : nil
    }

    /// Starts reading a new capture. Nil while off, and for a picture whose
    /// surroundings were never noted.
    func begin(_ image: CGImage, id: UUID, area: CGRect) -> Capture? {
        guard Self.isEnabled(), let before else { return nil }
        self.before = nil
        // Read again after: a window can appear while the area is chosen.
        let after = Task.detached(priority: .userInitiated) { ScreenshotSurroundings.read() }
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
            return await Self.suggestion(blocks: blocks, app: around.first?.subject(of: area)?.app)
        }
    }

    /// The heading when there is one, then the Mac's own model, then the line
    /// that says most.
    static func suggestion(blocks: [ScreenshotTitle.Block], app: String?,
                           askModel: @escaping @Sendable (String) async -> String? = {
                               await ScreenshotTitleModel.title(for: $0)
                           })
        async -> Suggestion {
        let text = blocks.map { ScreenshotTitle.redacted($0.text) }.filter { !$0.isEmpty }.joined(separator: "\n")
        let pick = ScreenshotTitle.prominent(in: blocks)
        var title = pick?.title
        if let pick, !pick.isHeading,
           // The model can need several seconds to load.
           let answer = (await value(of: Task { await askModel(text) }, within: 10) ?? nil).flatMap(ScreenshotTitle.cleaned),
           ScreenshotTitle.isGrounded(answer, in: text) {
            title = answer
        }
        return Suggestion(title: title, app: app, text: String(text.prefix(4000)))
    }

    /// Renames a saved file once its name is known. An edited picture is read
    /// again as it was saved, so nothing blurred or cropped away can name it.
    func rename(_ saved: SavedScreenshot, from capture: Capture?, edited image: CGImage? = nil) {
        guard let capture, Self.renamesFiles() else { return }
        let suggestion = image.map { suggest(for: $0, area: capture.area, surroundings: capture.surroundings) }
            ?? capture.suggestion
        saved.naming = Task { @MainActor in
            guard let found = await Self.value(of: suggestion, within: Self.patience) ?? nil,
                  let title = found.title, Self.renamesFiles() else { return }
            let defaults = UserDefaults.standard
            let name = ScreenshotTitle.fileName(
                title: title,
                app: defaults.bool(forKey: DefaultsKey.screenshotAutoNameIncludesApp) ? found.app : nil,
                date: defaults.bool(forKey: DefaultsKey.screenshotAutoNameIncludesDate) ? capture.date : nil,
                fileExtension: saved.original.pathExtension)
            guard await saved.rename(to: name) else { return }
            RecentCaptureService.shared.update(id: capture.id) { $0.savedPath = saved.url.path }
            QuickToolHUD.show(icon: "character.cursor.ibeam", message: saved.url.deletingPathExtension().lastPathComponent,
                              actionTitle: self.strings.undo) { self.undo(saved, capture: capture) }
        }
    }

    private func undo(_ saved: SavedScreenshot, capture: Capture) {
        Task { @MainActor in
            guard await saved.restoreName() else {
                NSSound.beep()
                return
            }
            RecentCaptureService.shared.update(id: capture.id) {
                $0.title = nil
                $0.savedPath = saved.url.path
            }
            QuickToolHUD.show(icon: "arrow.uturn.backward", message: strings.nameRestored)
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
