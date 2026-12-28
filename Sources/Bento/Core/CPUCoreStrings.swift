// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

struct CPUCoreFeatureStrings {
    let title = "Logical CPU cores"
    let coreFormat = "Core %d"
    let hint = "Each bar is one logical core. Its fill height shows utilization, not remaining performance."
    let superCores = "Super"
    let performanceCores = "Performance"
    let efficiencyCores = "Efficiency"
    let apps = "Apps using CPU"
    /// Settings switch for the per-core bars under CPU.
    let perCore = "Per core"
}

extension FeatureStrings {
    static func cpuCores(_ language: AppLanguage) -> CPUCoreFeatureStrings { .enUS }
}

extension CPUCoreFeatureStrings {
    static let enUS = CPUCoreFeatureStrings()
}
