// SPDX-License-Identifier: GPL-3.0-or-later

import ArchiveCompat
import Darwin
import Foundation

enum FileArchive {
    struct Entry: Identifiable, Equatable, Sendable {
        let path: String
        let isDirectory: Bool
        let size: Int64
        var id: String { path }
    }

    enum Format: String, CaseIterable, Identifiable, Sendable {
        case zip, tar, gzip = "tar.gz", xz = "tar.xz", bzip = "tar.bz2"
        var id: String { rawValue }
        var name: String { rawValue.uppercased() }
    }

    static let previewLimit = 2_000
    static let extensions = ["zip", "tar", "tgz", "txz", "tbz", "tbz2", "gz", "xz", "bz2", "7z", "rar"]

    static func supports(_ url: URL) -> Bool {
        extensions.contains(url.pathExtension.lowercased())
    }

    static func preview(_ input: URL, limit: Int = previewLimit) throws -> [Entry] {
        var entries: [Entry] = []
        try read(input) { _, entry, _, _ in
            if entries.count >= limit { return false }
            entries.append(entry)
            return true
        }
        return entries
    }

    static func extract(_ input: URL, to directory: URL) throws -> URL {
        let stage = try staging(in: directory)
        defer { try? FileManager.default.removeItem(at: stage) }
        let quarantine = FileToolAttributes.read("com.apple.quarantine", from: input)
        let root = stage.appendingPathComponent("extracted", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        if let quarantine { try FileToolAttributes.write(quarantine, name: "com.apple.quarantine", to: root) }
        var availableBytes = (try? directory.resourceValues(forKeys: [.volumeAvailableCapacityKey])
            .volumeAvailableCapacity).map(Int64.init)
        try read(input) { archive, entry, components, executable in
            let output = components.reduce(root) { $0.appendingPathComponent($1) }
            let folder = entry.isDirectory ? output : output.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            if entry.isDirectory { return true }
            if let availableBytes, entry.size > availableBytes { throw insufficientSpace() }
            let fd = open(output.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW,
                          executable ? 0o700 : 0o600)
            guard fd >= 0 else { throw FileToolError.posix(output) }
            defer { close(fd) }
            if let quarantine { try FileToolAttributes.write(quarantine, name: "com.apple.quarantine", to: output) }
            try copyContents(archive, to: fd, availableBytes: &availableBytes)
            return true
        }
        try Task.checkCancellation()
        let name = stem(input)
        return try publish(root, in: directory, stem: name, extension: "")
    }

    static func compress(_ inputs: [URL], to directory: URL, format: Format) async throws -> URL {
        guard let first = inputs.first, inputs.allSatisfy(\.isFileURL) else {
            throw FileToolError.message("Select at least one file or folder.")
        }
        let names = inputs.map { $0.lastPathComponent.precomposedStringWithCanonicalMapping.lowercased() }
        guard Set(names).count == names.count else {
            throw FileToolError.message("Rename the selected files with matching names before compressing them together.")
        }
        guard NotchFileToolsSupport.destinationIsOutsideInputs(directory, inputs: inputs) else {
            throw FileToolError.message("Choose an output folder outside the files being compressed.")
        }
        let stage = try staging(in: directory)
        defer { try? FileManager.default.removeItem(at: stage) }
        let archive = stage.appendingPathComponent("archive." + format.rawValue)
        let arguments = ["-caf", archive.path, "--no-mac-metadata"] + inputs.flatMap {
            ["-C", $0.deletingLastPathComponent().path, "./" + $0.lastPathComponent]
        }
        _ = try await FileToolProcess.run("/usr/bin/tar", arguments: arguments)
        try read(archive) { _, _, _, _ in true }
        try Task.checkCancellation()
        return try publish(archive, in: directory,
                           stem: inputs.count == 1 ? stem(first) : "Archive", extension: format.rawValue)
    }

    private static func copyContents(_ archive: OpaquePointer, to descriptor: Int32,
                                     availableBytes: inout Int64?) throws {
        let capacity = 256 * 1024
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 1)
        defer { buffer.deallocate() }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        while true {
            try Task.checkCancellation()
            let count = archive_read_data(archive, buffer, capacity)
            if count == 0 { return }
            guard count > 0 else { throw archiveError(archive) }
            if let available = availableBytes {
                guard count <= available else { throw insufficientSpace() }
                availableBytes = available - Int64(count)
            }
            try file.write(contentsOf: Data(bytesNoCopy: buffer, count: count, deallocator: .none))
        }
    }

    private static func insufficientSpace() -> FileToolError {
        .message("There isn’t enough free space to extract this archive.")
    }

    private static func read(_ url: URL, visit: (OpaquePointer, Entry, [String], Bool) throws -> Bool) throws {
        guard let archive = archive_read_new() else { throw CocoaError(.fileReadUnknown) }
        defer { archive_read_free(archive) }
        archive_read_support_filter_all(archive)
        archive_read_support_format_all(archive)
        guard archive_read_open_filename(archive, url.path, 65_536) == BentoArchiveOK else {
            throw archiveError(archive)
        }
        var paths = Set<String>()
        while true {
            try Task.checkCancellation()
            var raw: OpaquePointer?
            let result = archive_read_next_header(archive, &raw)
            if result == BentoArchiveEOF { break }
            guard result == BentoArchiveOK, let raw else { throw archiveError(archive) }
            guard let name = archive_entry_pathname_utf8(raw) ?? archive_entry_pathname(raw),
                  let path = String(validatingUTF8: name) else {
                throw FileToolError.message("An archive entry has an unreadable name.")
            }
            let type = archive_entry_filetype(raw)
            let isDirectory = type & S_IFMT == S_IFDIR
            guard (isDirectory || type & S_IFMT == S_IFREG),
                  archive_entry_symlink(raw) == nil, archive_entry_hardlink(raw) == nil else {
                throw FileToolError.message("This archive contains a link or special file at “\(path)”.")
            }
            let components = try pathComponents(path)
            // A conventional archive root "." has no file to materialize.
            if components.isEmpty, isDirectory { continue }
            let normalized = components.joined(separator: "/")
            guard !normalized.isEmpty, paths.insert(normalized).inserted else {
                throw FileToolError.message("The archive contains an empty or duplicate path at “\(path)”.")
            }
            let entry = Entry(path: normalized, isDirectory: isDirectory, size: max(0, archive_entry_size(raw)))
            let executable = archive_entry_perm(raw) & 0o100 != 0
            if try !visit(archive, entry, components, executable) { break }
        }
    }

    static func pathComponents(_ path: String) throws -> [String] {
        let pieces = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"),
              !pieces.contains(".."), pieces.first?.contains(":") != true,
              !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw FileToolError.message("The archive contains an unsafe path at “\(path)”.")
        }
        return pieces.filter { $0 != "." }
    }

    static func staging(in directory: URL) throws -> URL {
        let stage = directory.appendingPathComponent(".bento-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        return stage
    }

    static func publish(_ source: URL, in directory: URL, stem: String, extension suffix: String) throws -> URL {
        for index in 1...10_000 {
            let name = index == 1 ? stem : "\(stem) \(index)"
            let output = directory.appendingPathComponent(suffix.isEmpty ? name : "\(name).\(suffix)")
            if renamex_np(source.path, output.path, UInt32(RENAME_EXCL)) == 0 { return output }
            if errno != EEXIST { throw FileToolError.posix(output) }
        }
        throw FileToolError.message("There are too many files with the same name in this folder.")
    }

    private static func stem(_ url: URL) -> String {
        for suffix in ["tar.gz", "tar.xz", "tar.bz2"] where url.lastPathComponent.lowercased().hasSuffix("." + suffix) {
            return String(url.lastPathComponent.dropLast(suffix.count + 1))
        }
        return url.deletingPathExtension().lastPathComponent
    }

    private static func archiveError(_ archive: OpaquePointer) -> Error {
        FileToolError.message(archive_error_string(archive).map { String(cString: $0) } ?? "This archive could not be read.")
    }
}

enum FileToolAttributes {
    static func read(_ name: String, from url: URL) -> Data? {
        let size = getxattr(url.path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard size >= 0, size <= 65_536 else { return nil }
        var data = Data(count: size)
        let count = data.withUnsafeMutableBytes { getxattr(url.path, name, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }
        return count == size ? data : nil
    }

    static func write(_ data: Data, name: String, to url: URL) throws {
        let result = data.withUnsafeBytes { setxattr(url.path, name, $0.baseAddress, data.count, 0, XATTR_NOFOLLOW) }
        guard result == 0 else { throw FileToolError.posix(url) }
    }
}
