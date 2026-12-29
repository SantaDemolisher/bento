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
    /// Its copy on the Shelf, which gets the first name back with the file.
    var shelfItem: UUID?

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

    init(url: URL, original name: String? = nil, consumedNumber: Int? = nil) {
        original = name.map { url.deletingLastPathComponent().appendingPathComponent($0) } ?? url
        current = url
        self.consumedNumber = consumedNumber
        if name == nil { Self.files.async { self.identity = Identity(url) } }
    }

    var url: URL { lock.withLock { current } }

    /// Gives the file a new name in its folder, adding a number if that name
    /// is taken. Leaves it alone when it is gone, changed or open elsewhere.
    func rename(to name: String, isInUse: @escaping (URL) -> Bool = SavedScreenshot.isOpenElsewhere) async -> Bool {
        await withCheckedContinuation { done in
            Self.files.async { done.resume(returning: self.move(to: name, isInUse: isInUse)) }
        }
    }

    /// Puts the first name back, unless the person has named the file since.
    func restoreName() async -> Bool {
        await rename(to: original.lastPathComponent, isInUse: { _ in false })
    }

    /// The name Bento gave the file, written on the file itself. It tells a
    /// name the person chose from one they never saw.
    static func givenName(of url: URL) -> String? { mark(on: url)?.first.map(String.init) }

    /// Whether the file can be the capture first saved under that name. A
    /// later capture can have been given the same name in its place.
    static func belongs(_ url: URL, to original: String?) -> Bool {
        guard let original, let mark = mark(on: url) else { return true }
        return mark.last.map(String.init) == original
    }

    /// The given name and the first one, divided by the one character no
    /// file name has.
    private static func mark(on url: URL) -> [Substring]? {
        var bytes = [UInt8](repeating: 0, count: 1024)
        let length = getxattr(url.path, CleanerSupport.givenNameAttribute, &bytes, bytes.count, 0, XATTR_NOFOLLOW)
        return length > 0 ? String(decoding: bytes.prefix(length), as: UTF8.self).split(separator: "/") : nil
    }

    func discard() {
        lock.withLock { discarded = true }
        Self.files.async {
            // Another file may have the name by now. That one isn't Bento's to throw away.
            let url = self.url
            guard let saved = self.identity, let now = Identity(url),
                  (now.device, now.file) == (saved.device, saved.file) else { return }
            try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
    }

    private func move(to name: String, isInUse: (URL) -> Bool) -> Bool {
        let (source, isGone) = lock.withLock { (current, discarded) }
        let isSame = identity != nil && Identity(source) == identity
        let isRestoring = name == original.lastPathComponent && Self.givenName(of: source) == source.lastPathComponent
            && Self.belongs(source, to: name)
        guard !isGone, isSame || isRestoring, !isInUse(source) else { return false }
        let folder = source.deletingLastPathComponent()
        // A name taken between the check and the move is refused by the move,
        // which never replaces a file.
        var taken: Set<String> = []
        for _ in 0..<5 {
            let free = ScreenshotSupport.uniqueFileName(name) {
                let candidate = folder.appendingPathComponent($0)
                // The file itself is not in its own way.
                if let other = Identity(candidate), other == Identity(source) { return false }
                return taken.contains($0) || FileManager.default.fileExists(atPath: candidate.path)
            }
            let target = folder.appendingPathComponent(free)
            if renamex_np(source.path, target.path, UInt32(RENAME_EXCL)) == 0
                || (errno == ENOTSUP && (try? FileManager.default.moveItem(at: source, to: target)) != nil) {
                lock.withLock { current = target }
                let given = Array("\(free)/\(original.lastPathComponent)".utf8)
                if name == original.lastPathComponent {
                    removexattr(target.path, CleanerSupport.givenNameAttribute, XATTR_NOFOLLOW)
                } else {
                    setxattr(target.path, CleanerSupport.givenNameAttribute, given, given.count, 0, XATTR_NOFOLLOW)
                }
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
