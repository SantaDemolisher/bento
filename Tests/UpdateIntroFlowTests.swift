// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Run the production onboarding completion writes with isolated preferences.
enum UpdateIntroFlowTests {
    enum AppInfo { static let version = "3.5.1" }
    enum UserDefaults { static var standard: Foundation.UserDefaults! }
    class Fixture {}

    static func run(_ suite: TestSuite) {
        let domain = "com.sachinmitra.bento.tests.update-intros.\(UUID().uuidString)"
        UserDefaults.standard = Foundation.UserDefaults(suiteName: domain)!
        defer {
            UserDefaults.standard.removePersistentDomain(forName: domain)
            UserDefaults.standard = nil
        }

        let defaults = UserDefaults.standard!
        defaults.set("3.5.0", forKey: DefaultsKey.lastUpdateIntroVersion)
        defaults.set(BrightnessUpdatePromptInfo.pending, forKey: DefaultsKey.brightnessUpdatePromptState)
        Host().markOnboardingComplete()
        suite.expect(defaults.bool(forKey: DefaultsKey.hasOnboarded)
                     && defaults.integer(forKey: DefaultsKey.featuresOnboardingVersion) == OnboardingInfo.currentFeatureSet
                     && defaults.string(forKey: DefaultsKey.lastUpdateIntroVersion) == AppInfo.version
                     && defaults.string(forKey: DefaultsKey.brightnessUpdatePromptState) == BrightnessUpdatePromptInfo.handled,
                     "completing onboarding replaces an older backup's update marker and handles brightness setup")
    }
}
