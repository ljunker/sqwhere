// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

#if !os(macOS)
import AVFoundation
import UIKit

/// The iPad's own microphone, or the headset that iPadOS prefers to it.
public final class AudioInput: @unchecked Sendable {
    /// The usual rate. Every chunk tells its own.
    public static let sampleRate = 48_000
    /// Posted when the sound breaks off, with the error under `AVCaptureSessionErrorKey`.
    static let didFail = Notification.Name("sqwhere.audio.didFail")

    struct Failure: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }

    private let engine = AVAudioEngine()
    /// Starting and stopping takes a moment and must not block the window.
    private let control = DispatchQueue(label: "sqwhere.audio.control")
    private let handler: @Sendable (AudioChunk) -> Void
    private var isWanted = false   // Only used on the control queue.

    /// The handler is called on a background queue, one chunk after the other.
    public init(handler: @escaping @Sendable (AudioChunk) -> Void) {
        self.handler = handler
        let center = NotificationCenter.default
        // The engine stops when a headset is plugged in, during a call, and in the background.
        for name in [.AVAudioEngineConfigurationChange, AVAudioSession.resumptionRecommendationNotification,
                     UIApplication.didBecomeActiveNotification] {
            center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in self?.resume() }
        }
    }

    public static func sources() -> [AudioSource] { [AudioSource(id: "microphone", name: "Mikrofon", isUSB: false)] }

    public static var systemDefault: String? { nil }

    public func start(_ source: AudioSource) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            control.async { [self] in
                isWanted = true
                done.resume(with: Result { try run() })
            }
        }
    }

    public func stop() {
        control.async { [self] in
            isWanted = false
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func resume() {
        control.async { [self] in
            guard isWanted, !engine.isRunning else { return }
            do { try run() } catch {
                NotificationCenter.default.post(name: Self.didFail, object: nil, userInfo: [AVCaptureSessionErrorKey: error])
            }
        }
    }

    private func run() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record)
        try session.setActive(true)
        let microphone = engine.inputNode
        microphone.removeTap(onBus: 0)
        guard microphone.outputFormat(forBus: 0).sampleRate > 0 else { throw Failure(reason: "Das Mikrofon liefert keinen Ton.") }
        // A tenth of a second is the shortest that is allowed.
        let bufferSize = AVAudioFrameCount(microphone.outputFormat(forBus: 0).sampleRate / 10)
        try microphone.installAudioTap(onBus: 0, bufferSize: bufferSize, format: nil) { [handler] buffer, _ in
            if let chunk = AudioChunk(AVAudioPCMBuffer(copying: buffer)) { handler(chunk) }
        }
        engine.prepare()
        try engine.start()
    }
}

extension AudioChunk {
    init?(_ buffer: AVAudioPCMBuffer) {
        let channels = Int(buffer.format.channelCount), frames = Int(buffer.frameLength)
        guard let sound = buffer.floatChannelData, channels > 0, frames > 0 else { return nil }
        let interleaved = buffer.format.isInterleaved
            ? Array(UnsafeBufferPointer(start: sound[0], count: frames * channels))
            : (0..<frames * channels).map { sound[$0 % channels][$0 / channels] }
        self.init(interleaved: interleaved, channels: channels, sampleRate: Int(buffer.format.sampleRate))
    }
}
#endif
