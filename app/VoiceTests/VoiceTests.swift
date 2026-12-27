// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import AVFoundation
import SqwhereCore
import SqwhereSpeech
import Testing
@testable import SqwhereAudio
@testable import SqwhereVoice

private final class BundleMarker {}

/// Hears what it is told to, whatever the sound.
private struct Script: SpeechRecognizer {
    let lines: [(text: String, confidence: Double)]

    func utterances(in sound: AsyncStream<[Int16]>) -> AsyncThrowingStream<Utterance, any Error> {
        AsyncThrowingStream { results in
            for (index, line) in lines.enumerated() {
                let start = Double(index) * 5
                results.yield(Utterance(words: line.text.split(separator: " ").map {
                    .init(text: String($0), start: start, end: start + 1, confidence: line.confidence)
                }, heardAt: start + 1.5))
            }
            results.finish()
        }
    }
}

private let build = URL(filePath: #filePath).appending(path: "../../../build").standardizedFileURL
private let model = build.appending(path: "vosk/model")
#if os(macOS)
private let library = build.appending(path: "vosk/libvosk.dylib")
#else
private let library = build.appending(path: "vosk-ios/iphonesimulator/Vosk")
#endif

/// Tells when a sentence is complete.
private final class SpeechEnd: NSObject, AVSpeechSynthesizerDelegate {
    let (stream, more) = AsyncStream.makeStream(of: AudioChunk.self)

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { more.finish() }
}

/// Reads English sentences aloud with a pause after each, as 16 bit samples for the recognizer.
@MainActor private func speak(_ sentences: String...) async throws -> AsyncStream<[Int16]> {
    let voice = try #require(AVSpeechSynthesisVoice(language: "en-US"))
    // The same way as from the microphone.
    let pipe = SoundPipe(), sound = pipe.open()
    let synthesizer = AVSpeechSynthesizer()
    for sentence in sentences {
        let utterance = AVSpeechUtterance(string: sentence)
        utterance.voice = voice
        let end = SpeechEnd(), more = end.more
        synthesizer.delegate = end
        synthesizer.write(utterance) { buffer in
            guard let buffer = buffer as? AVAudioPCMBuffer else { return }
            let count = Int(buffer.frameLength), rate = Int(buffer.format.sampleRate)
            if let samples = buffer.floatChannelData?[0] {
                more.yield(AudioChunk(interleaved: (0..<count).map { samples[$0] }, channels: 1, sampleRate: rate))
            } else if let samples = buffer.int16ChannelData?[0] {
                more.yield(AudioChunk(interleaved: (0..<count).map { Float(samples[$0]) / 32768 }, channels: 1, sampleRate: rate))
            }
        }
        var rate = AudioInput.sampleRate
        for await chunk in end.stream {
            rate = chunk.sampleRate
            pipe.receive(chunk)
        }
        pipe.receive(AudioChunk(interleaved: [Float](repeating: 0, count: rate), channels: 1, sampleRate: rate))
    }
    pipe.close()
    withExtendedLifetime(synthesizer) {}   // It falls silent as soon as it is released.
    return sound
}

/// Everything that needs Sd is in one test, because a process can only have one engine.
@MainActor @Test(.timeLimit(.minutes(1))) func dancesWhatIsCalled() async throws {
    let bundle = Bundle(for: BundleMarker.self)
    let session = Session()
    session.start(calls: bundle.url(forResource: "sd_calls", withExtension: "dat"),
                  animations: bundle.url(forResource: "taminations", withExtension: nil), level: .plus)
    let list = try CallList(String(contentsOf: #require(bundle.url(forResource: "calls", withExtension: "txt")), encoding: .utf8))
    let voice = VoiceControl(session: session) { (Script(lines: []), list) }
    func hear(_ lines: (String, Double)...) async throws {
        try await voice.follow(AsyncStream { $0.finish() }, with: (Script(lines: lines.map { ($0.0, $0.1) }), list))
    }

    // Typed text and its suggestions stay as they are.
    #expect(await session.call("heads square") == "heads square")
    let suggestions = session.suggestions
    #expect(!suggestions.isEmpty)
    try await hear(("heads square through four", 1), ("swing through", 0.4), ("thank you", 1))
    #expect(session.history == ["HEADS square thru 4"])
    #expect(session.suggestions == suggestions)
    #expect(voice.heard == .init(call: "swing through", confidence: 0.4))
    #expect(voice.heard?.isSure == false)

    // What does not work moves nobody.
    try await hear(("ferris wheel", 1))
    #expect(session.history.count == 1)
    #expect(session.notice?.kind == .problem)

    try await hear(("everybody allemande left", 1))
    #expect(session.isHome)

    try await hear(("heads square through four swing through", 1), ("square your sets", 0.5))
    #expect(session.history.count == 2)
    try await hear(("square your sets", 1))
    await session.call("")   // Waits until the square is set up again.
    #expect(session.history.isEmpty)

    // See tools/fetch_vosk.sh and tools/build_vosk_ios.sh
    guard [library, model].allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else { return }
    let recognizer = try VoskRecognizer(library: library, model: model, calls: list)
    let sound = try await speak("heads square through four.", "step to a wave.", "scoot back.", "extend, to a right and left grand.")
    try await voice.follow(sound, with: (recognizer, list))
    #expect(session.isHome)
    #expect(session.history.count == 5)
}

@MainActor @Test func reportsWhatIsMissing() async throws {
    let voice = VoiceControl(session: Session()) { throw VoiceControl.Failure(reason: "Vosk fehlt") }
    voice.isOn = true
    #expect(voice.state == .loading)
    while voice.state == .loading { try await Task.sleep(for: .milliseconds(5)) }
    #expect(voice.state == .failed("Vosk fehlt"))
    #expect(!voice.isOn && !voice.microphone.isOn)
}
