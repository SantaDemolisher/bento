// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

struct MonitorVolumeKeyControls: View {
    let strings: BrightnessFeatureStrings
    @AppStorage(DefaultsKey.ddcVolumeStep) private var step = MonitorVolumeKeySettings.defaultStepPercent
    @AppStorage(DefaultsKey.ddcVolumeMinimum) private var minimum = 0
    @AppStorage(DefaultsKey.ddcVolumeMaximum) private var maximum = 100

    var body: some View {
        let settings = MonitorVolumeKeySettings(stepPercent: step, minimumPercent: minimum, maximumPercent: maximum)
        SettingsRow(symbol: "plusminus", title: strings.speakersStep) {
            ChoicePicker(strings.speakersStep, Binding(get: { settings.stepPercent }, set: { step = $0 }),
                         MonitorVolumeKeySettings.stepChoices.map { choice in
                             (choice == MonitorVolumeKeySettings.defaultStepPercent ? strings.speakersStepStandard
                                 : (choice / 100).formatted(.percent), choice)
                         })
                .pickerStyle(.menu)
                .labelsHidden()
        }
        SettingsRow(symbol: "speaker.fill", title: strings.speakersMinimum, caption: strings.speakersMinimumCaption) {
            limit(strings.speakersMinimum, $minimum, settings.minimumPercent, in: 0...(settings.maximumPercent - 1))
        }
        SettingsRow(symbol: "speaker.wave.3.fill", title: strings.speakersMaximum,
                    caption: strings.speakersMaximumCaption) {
            limit(strings.speakersMaximum, $maximum, settings.maximumPercent, in: (settings.minimumPercent + 1)...100)
        }
    }

    private func limit(_ title: String, _ stored: Binding<Int>, _ value: Int, in range: ClosedRange<Int>) -> some View {
        HStack(spacing: 6) {
            // A slider needs somewhere to go: the two limits can meet.
            if range.lowerBound < range.upperBound {
                Slider(value: stored.sanitized { min(max($0, range.lowerBound), range.upperBound) }.double,
                       in: Double(range.lowerBound)...Double(range.upperBound), step: 1)
                    .frame(width: 150)
                    .accessibilityLabel(title)
            }
            Text(Double(value) / 100, format: .percent).monospacedDigit().frame(width: 46, alignment: .trailing)
        }
    }
}
