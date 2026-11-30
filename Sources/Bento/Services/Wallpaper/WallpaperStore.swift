// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

// Sonoma+ Index.plist + kill WallpaperAgent = Show on all Spaces
// (setDesktopImageURL alone only hits the current Space)
//
// Backup policy:
// - One-shot copy of Index.plist before the first apply-all write, kept under
//   the app Application Support folder (cleared with the rest of the app).
// - Feature uninstall deletes that copy. Later applies never overwrite it.
// - No in-app restore path; AppKit current-space apply remains the soft fallback
//   when the store patch cannot run.
enum WallpaperStore {
    static var indexURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                               in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return support
            .appendingPathComponent("com.apple.wallpaper", isDirectory: true)
            .appendingPathComponent("Store", isDirectory: true)
            .appendingPathComponent("Index.plist", isDirectory: false)
    }

    // lives with the app, not in the system wallpaper store
    private static var backupFolder: URL {
        let fallback = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("Library/Application Support/com.sachinmitra.bento",
                                    isDirectory: true)
        return PrivateFileStore.containerURL ?? fallback
    }

    // give 3.5.0's copy its new name
    static func renameEarlierBackupIfNeeded() {
        _ = WallpaperSupport.existingBackup(in: backupFolder)
    }

    @discardableResult
    static func setImageOnAllSpaces(_ imageURL: URL,
                                    generation: WallpaperApplyGeneration, token: UUID) -> Bool {
        let url = imageURL.standardizedFileURL
        guard generation.accepts(token) else { return false }
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        let index = indexURL
        guard FileManager.default.fileExists(atPath: index.path) else { return false }

        let data: Data
        do {
            data = try Data(contentsOf: index)
        } catch {
            return false
        }
        guard generation.accepts(token) else { return false }
        var format = PropertyListSerialization.PropertyListFormat.binary
        guard var root = try? PropertyListSerialization.propertyList(
            from: data, options: [.mutableContainers], format: &format
        ) as? [String: Any]
        else { return false }

        guard WallpaperSupport.patchStoreRoot(&root, imageURL: url) else { return false }
        guard let written = try? PropertyListSerialization.data(
            fromPropertyList: root, format: .binary, options: 0
        ) else { return false }

        let committed = generation.commit(token) {
            guard ensureBackup(of: index) else { return false }
            do {
                try written.write(to: index, options: .atomic)
                return true
            } catch {
                return false
            }
        }
        guard committed, generation.accepts(token) else { return false }
        // agent keeps the old tree until restarted
        _ = Shell.run("/usr/bin/killall", ["WallpaperAgent"])
        return true
    }

    // first pre-feature copy only; never overwrite with a later apply
    private static func ensureBackup(of index: URL) -> Bool {
        let folder = backupFolder
        if WallpaperSupport.existingBackup(in: folder) != nil { return true }
        let backup = folder.appendingPathComponent(WallpaperSupport.backupName, isDirectory: false)
        _ = PrivateFileStore.createDirectory(at: folder)
        do {
            try FileManager.default.copyItem(at: index, to: backup)
        } catch {
            return false
        }
        return FileManager.default.fileExists(atPath: backup.path)
    }

    static func removeBackup() {
        WallpaperSupport.removeBackups(in: backupFolder)
    }
}
