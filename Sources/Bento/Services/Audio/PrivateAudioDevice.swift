// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

import CoreAudio
import Foundation

/// The private aggregate device a process tap is read through.
enum PrivateAudioDevice {
    /// Every name stands in `MicMuteSupport.ownDeviceNames`, so no device list
    /// ever offers one of these. The device `clock` beneath it keeps the time.
    static func make(name: String, clock: String, tap: String) -> AudioObjectID? {
        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: name,
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceMainSubDeviceKey: clock,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: clock]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: tap,
                kAudioSubTapDriftCompensationKey: true,
            ]],
            kAudioAggregateDeviceTapAutoStartKey: true,
        ]
        var device = AudioObjectID(0)
        guard AudioHardwareCreateAggregateDevice(description as CFDictionary, &device) == noErr else { return nil }
        return device == 0 ? nil : device
    }

    /// Gives back whichever of these there are. Each call can park inside a
    /// broken audio path, so never on a queue anything waits for.
    static func destroy(_ device: AudioObjectID, ioProc: AudioDeviceIOProcID?, tap: AudioObjectID) {
        if device != 0 {
            if let ioProc { AudioDeviceDestroyIOProcID(device, ioProc) }
            AudioHardwareDestroyAggregateDevice(device)
        }
        if tap != 0, #available(macOS 14.4, *) { AudioHardwareDestroyProcessTap(tap) }
    }
}
