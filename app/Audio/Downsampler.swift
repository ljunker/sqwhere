// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

@preconcurrency import AVFoundation

/// Turns the sound of the microphone into what a speech recognizer expects: fewer samples per
/// second, 16 bits. Takes one chunk after the other and remembers what is needed in between.
public final class Downsampler {
    private let converter: AVAudioConverter
    private let ratio: Double

    public init(from inputRate: Int = AudioInput.sampleRate, to outputRate: Int) {
        let from = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(inputRate), channels: 1, interleaved: false)!
        let to = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(outputRate), channels: 1, interleaved: false)!
        converter = AVAudioConverter(from: from, to: to)!
        // Otherwise, tones too high for the new rate come back as lower ones.
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        ratio = to.sampleRate / from.sampleRate
    }

    public func convert(_ samples: [Float]) -> [Int16] {
        guard !samples.isEmpty,
              let input = AVAudioPCMBuffer(pcmFormat: converter.inputFormat, frameCapacity: AVAudioFrameCount(samples.count)),
              let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat,
                                            frameCapacity: AVAudioFrameCount(Double(samples.count) * ratio) + 64) else { return [] }
        input.frameLength = input.frameCapacity
        samples.withUnsafeBufferPointer { input.floatChannelData![0].update(from: $0.baseAddress!, count: $0.count) }
        nonisolated(unsafe) var next: AVAudioPCMBuffer? = input
        converter.convert(to: output, error: nil) { _, status in
            defer { next = nil }
            status.pointee = next == nil ? .noDataNow : .haveData
            return next
        }
        return Array(UnsafeBufferPointer(start: output.int16ChannelData![0], count: Int(output.frameLength)))
    }
}
