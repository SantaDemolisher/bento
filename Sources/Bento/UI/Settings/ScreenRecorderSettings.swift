// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// Settings for the screen recorder: how a recording starts, what it captures
/// and where the file lands. Everything a person rarely touches sits behind
/// one disclosure, so the page reads at a glance.
struct ScreenRecordingCaptureSettings: View {
    @ObservedObject private var service = ScreenRecorderService.shared
    @AppStorage(DefaultsKey.recorderCountdown) private var countdown = 3
    @AppStorage(DefaultsKey.recorderQuality) private var quality = RecorderSupport.Quality.balanced.rawValue
    @AppStorage(DefaultsKey.recorderFrameRate) private var frameRate = 60
    @AppStorage(DefaultsKey.recorderGIFFrameRate) private var gifFrameRate = 12
    @AppStorage(DefaultsKey.recorderMicrophone) private var microphone = false
    @State private var showsMoreOptions = false
    private let text = FeatureStrings.recorder

    var body: some View {
        let isRecording = service.isRecording
        Section(text.pageTitle) {
            Button { service.toggle() } label: {
                Label(isRecording ? text.stopButton : text.startButton,
                      systemImage: isRecording ? "stop.circle" : "record.circle")
            }
            Text(isRecording ? RecorderSupport.elapsedLabel(seconds: service.elapsedSeconds) : text.panelCaption)
                .captionStyle()
                .monospacedDigit()
            NeededPermission(.screenRecording, in: .row)
            NeededPermission(.accessibility, in: .row)
        }
        .settingsFormSectionAnchor(.screenRecorder)

        Section {
            ChoicePicker("Countdown", $countdown, ScreenshotSupport.allowedDelays.map {
                ($0 == 0 ? "Off" : String(format: text.countdownSecondsFormat, $0), $0)
            })
            .pickerStyle(.segmented)
            SettingsToggle(text.systemAudioToggle, DefaultsKey.recorderSystemAudio,
                           caption: text.systemAudioCaption, together: true)
            VStack(alignment: .leading, spacing: 4) {
                SettingsToggle(text.microphoneToggle, DefaultsKey.recorderMicrophone,
                               caption: text.microphoneCaption, changed: {
                                   let permissions = Permissions.shared
                                   if microphone, permissions.microphone == .undetermined {
                                       permissions.requestMicrophone()
                                   }
                               })
                NeededPermission(.microphone, when: microphone, in: .row)
            }
            SettingsToggle(text.openEditorToggle, DefaultsKey.recorderOpenEditor,
                           caption: text.openEditorCaption, together: true)
            SettingsToggle("Add zooms automatically", DefaultsKey.recorderAutomaticZoom,
                           caption: text.automaticZoomCaption, together: true)
        }

        Section {
            SaveFolderRow(text.folderLabel, choose: text.folderChoose, key: DefaultsKey.recorderSaveFolder)
            DisclosureHeaderRow(isExpanded: $showsMoreOptions) {
                Text(text.moreOptions)
                Spacer()
            }
            if showsMoreOptions {
                Group {
                    VStack(alignment: .leading, spacing: 4) {
                        ChoicePicker(text.qualityLabel, $quality, [
                            (text.qualitySmall, RecorderSupport.Quality.small.rawValue),
                            (text.qualityBalanced, RecorderSupport.Quality.balanced.rawValue),
                            (text.qualityHigh, RecorderSupport.Quality.high.rawValue),
                        ])
                        Caption("Balanced fits most uses. High keeps every detail and makes bigger files.")
                    }
                    ChoicePicker(text.frameRateLabel, $frameRate, rates(RecorderSupport.frameRates))
                        .pickerStyle(.segmented)
                    ChoicePicker("GIF smoothness", $gifFrameRate, rates(RecorderSupport.gifFrameRates))
                        .pickerStyle(.segmented)
                }
                .disclosureIndent()
            }
        }
    }

    private func rates(_ rates: [Int]) -> [(label: String, value: Int)] {
        rates.map { (String(format: text.frameRateFormat, $0), $0) }
    }
}
