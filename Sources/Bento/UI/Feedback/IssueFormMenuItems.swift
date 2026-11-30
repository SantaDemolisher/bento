// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import SwiftUI

/// The choices behind every feedback menu. The heading comes first, so people
/// know where a choice leads, and that it is public, before they pick one.
struct IssueFormMenuItems: View {
    let strings: FeedbackStrings

    var body: some View {
        Section(strings.publicNote) {
            Button(strings.commandBug) { appDelegate()?.openIssueForm(.bug) }
            Button(strings.commandFeature) { appDelegate()?.openIssueForm(.feature) }
        }
    }
}
