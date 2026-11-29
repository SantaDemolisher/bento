// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

#if VORSSAINT_DEVELOPMENT
import SwiftUI

extension SnapshotCatalog {
    /// Bento: onboarding — every step of the first-run walkthrough, at the
    /// window's size, plus the purpose step drawn tall enough to see whole.
    @MainActor static var onboarding: [Entry] {
        let extras = OnboardingStartingPoint.defaultFeatures
            .union(OnboardingStartingPoint.batteryFans.features)
            .union(OnboardingOptIn.features)
        return [
            Entry("onboarding-welcome", width: 540, height: 600) {
                AnyView(OnboardingView(previewStep: .welcome))
            },
            Entry("onboarding-purpose", width: 540, height: 600) {
                AnyView(OnboardingView(previewStep: .purpose))
            },
            Entry("onboarding-purpose-full", width: 540, height: 1240) {
                AnyView(OnboardingView(previewStep: .purpose, height: 1240))
            },
            Entry("onboarding-purpose-extras", width: 540, height: 1500) {
                AnyView(OnboardingView(previewStep: .purpose, features: extras,
                                       shortcut: .commandSpace, height: 1500))
            },
            Entry("onboarding-purpose-none", width: 540, height: 1100) {
                AnyView(OnboardingView(previewStep: .purpose, features: [], height: 1100))
            },
            Entry("onboarding-purpose-exact", width: 540, height: 1900) {
                AnyView(OnboardingView(previewStep: .purpose, features: extras,
                                       showsExactList: true, height: 1900))
            },
            Entry("onboarding-permissions", width: 540, height: 600) {
                AnyView(OnboardingView(previewStep: .permissions))
            },
            Entry("onboarding-done", width: 540, height: 600) {
                AnyView(OnboardingView(previewStep: .done))
            },
        ]
    }
}
#endif
