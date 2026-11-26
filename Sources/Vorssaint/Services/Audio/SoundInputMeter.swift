// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AVFoundation
import Combine

/// An explicit, temporary AVCapture session. It has no speaker path and it
/// delivers only throttled meter levels to the panel.
final class SoundInputMeter: NSObject, ObservableObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    enum State: Equatable { case idle, starting, measuring, denied, unavailable }

    @Published private(set) var state: State = .idle
    @Published private(set) var level: Double = 0

    private let queue = DispatchQueue(label: "com.sachinmitra.bento.audioinput.meter", qos: .userInitiated)
    private var generation = UUID()
    private var capture: (session: AVCaptureSession, generation: UUID)?
    private var lastSample: TimeInterval = 0

    func start(uid: String) {
        stop()
        let requested = generation
        state = .starting
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            open(uid: uid, generation: requested)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] allowed in
                DispatchQueue.main.async {
                    guard let self, self.generation == requested else { return }
                    if allowed { self.open(uid: uid, generation: requested) }
                    else { self.state = .denied }
                }
            }
        default:
            state = .denied
        }
    }

    func stop() {
        generation = UUID()
        if level != 0 { level = 0 }
        if state != .idle { state = .idle }
        queue.async { [self] in
            capture?.session.stopRunning()
            capture = nil
        }
    }

    private func open(uid: String, generation: UUID) {
        queue.async { [self] in
            let session = AVCaptureSession()
            let output = AVCaptureAudioDataOutput()
            guard let device = AVCaptureDevice(uniqueID: uid), device.hasMediaType(.audio),
                  let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input), session.canAddOutput(output) else {
                publish(.unavailable, for: generation)
                return
            }
            session.addInput(input)
            session.addOutput(output)
            output.setSampleBufferDelegate(self, queue: queue)
            capture = (session, generation)
            lastSample = 0
            session.startRunning()
            publish(session.isRunning ? .measuring : .unavailable, for: generation)
            if !session.isRunning { capture = nil }
        }
    }

    private func publish(_ state: State, for generation: UUID) {
        DispatchQueue.main.async {
            guard self.generation == generation else { return }
            self.state = state
        }
    }

    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let capture, capture.session.outputs.contains(where: { $0 === output }) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastSample >= 1.0 / 16 else { return }
        lastSample = now
        let power = connection.audioChannels.map(\.averagePowerLevel).filter(\.isFinite).max() ?? -60
        let next = Double(min(1, max(0, (power + 60) / 60)))
        let generation = capture.generation
        DispatchQueue.main.async {
            guard self.generation == generation, abs(self.level - next) >= 0.01 else { return }
            self.level = next
        }
    }
}
