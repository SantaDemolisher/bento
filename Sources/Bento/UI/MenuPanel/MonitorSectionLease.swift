// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import SwiftUI

/// Holds the monitor readings a section shows for as long as that section is
/// on screen. The panel also reports its active tab, but through one shared
/// slot that a late `onDisappear` (metric detail → tabs, a notch copy of the
/// panel closing) can reset to nothing while the tab stays up, leaving
/// Network on "Measuring…" and Disk on "No mounted disks". A lease belongs to
/// one view instance, so it cannot be cleared by another.
private struct MonitorSectionLease: ViewModifier {
    let needs: SystemMonitorPanelNeeds
    @State private var token = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { SystemMonitor.shared.retainSectionNeeds(needs, token: token) }
            .onChange(of: needs) { _, next in SystemMonitor.shared.retainSectionNeeds(next, token: token) }
            .onDisappear { SystemMonitor.shared.releaseSectionNeeds(token: token) }
    }
}

extension View {
    /// Keeps the system monitor sampling `needs` while this view is shown.
    func holdsMonitorNeeds(_ needs: SystemMonitorPanelNeeds) -> some View {
        modifier(MonitorSectionLease(needs: needs))
    }
}
