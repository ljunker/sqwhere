// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

@preconcurrency import AVFoundation

/// A microphone, or a mixer that is connected by USB.
public struct AudioSource: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let isUSB: Bool

    public init(id: String, name: String, isUSB: Bool) {
        self.id = id
        self.name = name
        self.isUSB = isUSB
    }

    /// The mixer wins even over a microphone that was chosen last time, so that nobody
    /// records the room by accident.
    public static func preferred(among sources: [AudioSource], lastUsed: String?, systemDefault: String?) -> AudioSource? {
        let last = sources.first { $0.id == lastUsed }
        if let last, last.isUSB { return last }
        return sources.first { $0.isUSB && $0.name.contains("USB Audio CODEC") }   // Behringer
            ?? sources.first { $0.isUSB }
            ?? last
            ?? sources.first { $0.id == systemDefault }
            ?? sources.first
    }
}

/// A few milliseconds of sound.
public struct AudioChunk: Sendable {
    /// All channels mixed into one, from -1 to 1.
    public let samples: [Float]
    /// Samples per second. Always `AudioInput.sampleRate` on the Mac, up to the hardware on the iPad.
    public let sampleRate: Int
    /// The loudest sample of every channel, before mixing.
    public let peaks: [Float]

    public init(interleaved: [Float], channels: Int, sampleRate: Int = AudioInput.sampleRate) {
        precondition(channels > 0)
        var samples = [Float](repeating: 0, count: interleaved.count / channels)
        var peaks = [Float](repeating: 0, count: channels)
        for frame in samples.indices {
            var sum: Float = 0
            for channel in 0..<channels {
                let sample = interleaved[frame * channels + channel]
                sum += sample
                peaks[channel] = max(peaks[channel], abs(sample))
            }
            samples[frame] = sum / Float(channels)
        }
        self.samples = samples
        self.sampleRate = sampleRate
        self.peaks = peaks
    }
}

#if os(macOS)
/// Listens to one source at a time. The Mac's sound output, and with it the music, is not touched.
public final class AudioInput: NSObject, @unchecked Sendable {
    public static let sampleRate = 48_000
    /// Posted when the sound breaks off, with the error under `AVCaptureSessionErrorKey`.
    static let didFail = AVCaptureSession.runtimeErrorNotification

    public struct Failure: LocalizedError {
        let reason: String
        public var errorDescription: String? { reason }
    }

    private let session = AVCaptureSession()
    private let output = AVCaptureAudioDataOutput()
    /// Starting and stopping takes a moment and must not block the window.
    private let control = DispatchQueue(label: "sqwhere.audio.control")
    private let delivery = DispatchQueue(label: "sqwhere.audio.delivery", qos: .userInitiated)
    private let handler: @Sendable (AudioChunk) -> Void

    /// The handler is called on a background queue, one chunk after the other.
    public init(handler: @escaping @Sendable (AudioChunk) -> Void) {
        self.handler = handler
        super.init()
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: Self.sampleRate,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        output.setSampleBufferDelegate(self, queue: delivery)
        session.addOutput(output)
    }

    public static func sources() -> [AudioSource] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified)
            .devices.map {
                AudioSource(id: $0.uniqueID, name: $0.localizedName.trimmingCharacters(in: .whitespaces),
                            isUSB: $0.transportType == Int32(bitPattern: kAudioDeviceTransportTypeUSB))
            }
    }

    public static var systemDefault: String? { AVCaptureDevice.default(for: .audio)?.uniqueID }

    public func start(_ source: AudioSource) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            control.async { [self] in done.resume(with: Result { try open(source) }) }
        }
    }

    public func stop() {
        control.async { [session] in session.stopRunning() }
    }

    private func open(_ source: AudioSource) throws {
        guard let device = AVCaptureDevice(uniqueID: source.id) else {
            throw Failure(reason: "„\(source.name)“ ist nicht mehr angeschlossen.")
        }
        let input = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        session.inputs.forEach(session.removeInput)
        let fits = session.canAddInput(input)
        if fits { session.addInput(input) }
        session.commitConfiguration()
        guard fits else { throw Failure(reason: "„\(source.name)“ lässt sich nicht als Eingang nutzen.") }
        session.startRunning()
        guard session.isRunning else { throw Failure(reason: "„\(source.name)“ liefert keinen Ton.") }
    }
}

extension AudioInput: AVCaptureAudioDataOutputSampleBufferDelegate {
    public func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer,
                              from connection: AVCaptureConnection) {
        guard let format = buffer.formatDescription?.audioStreamBasicDescription,
              let data = buffer.dataBuffer, format.mChannelsPerFrame > 0 else { return }
        var interleaved = [Float](repeating: 0, count: data.dataLength / MemoryLayout<Float>.size)
        let status = interleaved.withUnsafeMutableBytes { bytes in
            bytes.isEmpty ? kCMBlockBufferNoErr
                : CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: bytes.count, destination: bytes.baseAddress!)
        }
        guard status == kCMBlockBufferNoErr, !interleaved.isEmpty else { return }
        handler(AudioChunk(interleaved: interleaved, channels: Int(format.mChannelsPerFrame)))
    }
}
#endif
