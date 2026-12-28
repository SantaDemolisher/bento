// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Darwin
import Foundation

/// One saved screenshot and where it is now. The preview's Trash, the Shelf
/// and Undo all ask here, so none of them holds a name from before a rename.
final class SavedScreenshot: @unchecked Sendable {
    let original: URL
    /// The "%#" number the save used, to give back if the file is discarded.
    let consumedNumber: Int?
    /// Runs while the file may still get its name.
    var naming: Task<Void, Never>?

    private let lock = NSLock()
    private var current: URL
    private var discarded = false
    private var identity: Identity?
    /// Renames and the Trash take turns here, off the main thread.
    private static let files = DispatchQueue(label: "com.sachinmitra.bento.saved-screenshots", qos: .userInitiated)

    /// Which file it is and when it was last written. A moved, replaced or
    /// edited file no longer matches.
    private struct Identity: Equatable {
        let device: dev_t, file: ino_t, seconds: Int, nanoseconds: Int

        init?(_ url: URL) {
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
            device = info.st_dev
            file = info.st_ino
            seconds = info.st_mtimespec.tv_sec
            nanoseconds = info.st_mtimespec.tv_nsec
        }
    }

    init(url: URL, consumedNumber: Int? = nil) {
        original = url
        current = url
        self.consumedNumber = consumedNumber
        Self.files.async { self.identity = Identity(url) }
    }

    var url: URL { lock.withLock { current } }

    /// Gives the file a new name in its folder, adding a number if that name
    /// is taken. Leaves it alone when it is gone, changed or open elsewhere.
    func rename(to name: String, isInUse: @escaping (URL) -> Bool = SavedScreenshot.isOpenElsewhere) async -> Bool {
        await withCheckedContinuation { done in
            Self.files.async { done.resume(returning: self.move(to: name, isInUse: isInUse)) }
        }
    }

    /// Puts the first name back.
    func restoreName() async -> Bool {
        await rename(to: original.lastPathComponent, isInUse: { _ in false })
    }

    func discard() {
        lock.withLock { discarded = true }
        Self.files.async {
            try? FileManager.default.trashItem(at: self.url, resultingItemURL: nil)
        }
    }

    private func move(to name: String, isInUse: (URL) -> Bool) -> Bool {
        let (source, isGone) = lock.withLock { (current, discarded) }
        guard !isGone, identity != nil, Identity(source) == identity, !isInUse(source) else { return false }
        let folder = source.deletingLastPathComponent()
        // A name taken between the check and the move is refused by the move,
        // which never replaces a file.
        var taken: Set<String> = []
        for _ in 0..<5 {
            let free = ScreenshotSupport.uniqueFileName(name) {
                taken.contains($0) || FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path)
            }
            let target = folder.appendingPathComponent(free)
            if renamex_np(source.path, target.path, UInt32(RENAME_EXCL)) == 0
                || (errno == ENOTSUP && (try? FileManager.default.moveItem(at: source, to: target)) != nil) {
                lock.withLock { current = target }
                return true
            }
            guard errno == EEXIST else { return false }
            taken.insert(free)
        }
        return false
    }

    /// Whether another app has the file open, as during an upload. The system's
    /// own indexing and thumbnails open every new file and do not mind.
    static func isOpenElsewhere(_ url: URL) -> Bool {
        var pids = [pid_t](repeating: 0, count: 256)
        let bytes = proc_listpidspath(UInt32(PROC_ALL_PIDS), 0, url.path, UInt32(PROC_LISTPIDSPATH_EXCLUDE_EVTONLY),
                                      &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard bytes > 0 else { return false }
        return pids.prefix(Int(bytes) / MemoryLayout<pid_t>.size).contains { pid in
            guard pid > 0, pid != getpid() else { return false }
            var path = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
            guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return true }
            let program = String(cString: path)
            return program.contains("/Finder.app/")
                || !["/System/Library/", "/usr/libexec/", "/usr/sbin/"].contains(where: program.hasPrefix)
        }
    }
}
