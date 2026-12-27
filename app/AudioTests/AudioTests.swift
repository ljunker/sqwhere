// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import AVFoundation
import Testing
@testable import SqwhereAudio

private let builtIn = AudioSource(id: "mac", name: "MacBook Pro-Mikrofon", isUSB: false)
private let phone = AudioSource(id: "phone", name: "iPhone", isUSB: false)
private let mixer = AudioSource(id: "xenyx", name: "USB Audio CODEC", isUSB: true)
private let headset = AudioSource(id: "headset", name: "USB Headset", isUSB: true)

@Test func prefersTheMixer() {
    func choice(_ sources: [AudioSource], last: String? = nil) -> AudioSource? {
        .preferred(among: sources, lastUsed: last, systemDefault: "mac")
    }
    #expect(choice([phone, builtIn, headset, mixer]) == mixer)
    #expect(choice([builtIn, mixer], last: "mac") == mixer)
    #expect(choice([builtIn, headset, mixer], last: "headset") == headset)
    #expect(choice([phone, builtIn, headset]) == headset)
    #expect(choice([phone, builtIn]) == builtIn)
    #expect(choice([phone, builtIn], last: "phone") == phone)
    #expect(choice([phone, builtIn], last: "xenyx") == builtIn)
    #expect(choice([]) == nil)
}

@Test func mixesChannels() {
    let chunk = AudioChunk(interleaved: [0.5, 0, -1, 0, 0.25, 0.25], channels: 2)
    #expect(chunk.samples == [0.25, -0.5, 0.25])
    #expect(chunk.peaks == [1, 0.25])
}

@Test func judgesLevels() {
    #expect(Level.decibels(0) == Level.silence)
    #expect(Level.decibels(1) == 0)
    #expect(abs(Level.decibels(0.5) + 6.02) < 0.01)
    #expect(Level.verdict(-60) == .silent)
    #expect(Level.verdict(-30) == .quiet)
    #expect(Level.verdict(-9) == .good)
    #expect(Level.verdict(-3) == .loud)
    #expect(Level.verdict(0) == .clipping)
}

@Test func writesReadableFiles() throws {
    let url = URL.temporaryDirectory.appending(path: "\(UUID()).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    let file = try WavFile(url: url, sampleRate: 48_000)
    #expect(throws: (any Error).self) { try WavFile(url: url, sampleRate: 48_000) }

    let second = (0..<48_000).map { Float(sin(Double($0) * 2 * .pi * 440 / 48_000)) * 0.5 }
    try file.append(second)
    // Readable even if the program ends here without closing the file.
    #expect(try AVAudioFile(forReading: url).length == 48_000)
    try file.append([2, -2, .nan])
    try file.close()

    let reader = try AVAudioFile(forReading: url)
    #expect(reader.length == 48_003)
    #expect(reader.fileFormat.channelCount == 1 && reader.fileFormat.sampleRate == 48_000)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: reader.processingFormat, frameCapacity: 48_003))
    try reader.read(into: buffer)
    let samples = try #require(buffer.floatChannelData)[0]
    for i in second.indices { #expect(abs(samples[i] - second[i]) < 1e-4) }
    #expect(samples[48_000] > 0.99 && samples[48_001] < -0.99 && samples[48_002] == 0)
}

@Test func tapWritesOnlyWhileRecording() throws {
    let url = URL.temporaryDirectory.appending(path: "\(UUID()).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    let chunk = AudioChunk(interleaved: [Float](repeating: 0.5, count: 480), channels: 1)
    let tap = Tap()
    tap.receive(chunk)
    try tap.begin(WavFile(url: url, sampleRate: 48_000))
    for _ in 0..<10 { tap.receive(chunk) }
    try tap.finish()
    tap.receive(chunk)
    #expect(try AVAudioFile(forReading: url).length == 4_800)
}

@Test(arguments: [48_000, 44_100]) func convertsForSpeechRecognition(rate: Int) {
    func converted(_ frequency: Double) -> [Double] {
        let downsampler = Downsampler(from: rate, to: 16_000)
        let sound = (0..<rate).map { Float(sin(Double($0) * 2 * .pi * frequency / Double(rate))) * 0.5 }
        return stride(from: 0, to: sound.count, by: 512).flatMap { start in
            downsampler.convert(Array(sound[start..<min(start + 512, sound.count)]))
        }.map { Double($0) / 32768 }
    }
    let audible = converted(440)
    #expect(abs(audible.count - 16_000) < 100)
    // No gaps between the chunks: the tone stays pure.
    let crossings = zip(audible, audible.dropFirst()).count { $0 < 0 && $1 >= 0 }
    #expect(abs(crossings - 440) <= 3)
    #expect(zip(audible, audible.dropFirst()).allSatisfy { abs($1 - $0) < 0.1 })
    // What does not fit into fewer samples must not turn into noise.
    #expect(converted(10_000).dropFirst(100).allSatisfy { abs($0) < 0.01 })
}

#if !os(macOS)
@Test(arguments: [true, false]) func readsWhatTheMicrophoneDelivers(isInterleaved: Bool) throws {
    let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44_100, channels: 2, interleaved: isInterleaved))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 3))
    #expect(AudioChunk(buffer) == nil)
    buffer.frameLength = 3
    let sound = try #require(buffer.floatChannelData)
    for (frame, (left, right)) in [(0.5, 0.5), (1, 0), (-0.25, 0.75)].enumerated() as EnumeratedSequence<[(Float, Float)]> {
        if isInterleaved {
            (sound[0][2 * frame], sound[0][2 * frame + 1]) = (left, right)
        } else {
            (sound[0][frame], sound[1][frame]) = (left, right)
        }
    }
    let chunk = try #require(AudioChunk(buffer))
    #expect(chunk.samples == [0.5, 0.5, 0.25])
    #expect(chunk.peaks == [1, 0.75])
    #expect(chunk.sampleRate == 44_100)
}
#endif
