// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import Foundation

extension Int64 {
    /// A number of bytes the way the Finder writes it, such as "412 MB".
    var fileSize: String { ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}

extension URL {
    /// The folder this sits in, with the home folder shortened to "~".
    var enclosingFolderFromHome: String {
        (deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }
}
