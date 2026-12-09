// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// A panel that floats over other apps' windows, such as the Shelf. Its
/// accessibility subrole is cleared so tiling window managers leave it alone.
class OverlayPanel: NSPanel {
    override func accessibilitySubrole() -> NSAccessibility.Subrole? { .unknown }
}
