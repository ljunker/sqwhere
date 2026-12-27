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

private let vosk = URL(filePath: #filePath).appending(path: "../../../build/vosk").standardizedFileURL

/// Reads English text aloud, as 16 bit samples for the recognizer.
private func speak(_ text: String) throws -> AsyncStream<[Int16]> {
    let url = URL.temporaryDirectory.appending(path: "\(UUID()).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    let say = try Process.run(URL(filePath: "/usr/bin/say"),
                              arguments: ["-v", "Samantha", "-o", url.path, "--data-format=LEF32@48000", text])
    say.waitUntilExit()
    let file = try AVAudioFile(forReading: url)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
    try file.read(into: buffer)
    var samples = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    samples += [Float](repeating: 0, count: AudioInput.sampleRate)

    // The same way as from the microphone.
    let pipe = SoundPipe(), sound = pipe.open()
    for start in stride(from: 0, to: samples.count, by: 512) {
        pipe.receive(AudioChunk(interleaved: Array(samples[start..<min(start + 512, samples.count)]), channels: 1))
    }
    pipe.close()
    return sound
}

/// Everything that needs Sd is in one test, because a process can only have one engine.
@MainActor @Test func dancesWhatIsCalled() async throws {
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

    guard FileManager.default.fileExists(atPath: vosk.path) else { return }   // See tools/fetch_vosk.sh
    let recognizer = try VoskRecognizer(folder: vosk, calls: list)
    try await voice.follow(speak("heads square through four. [[slnc 600]] step to a wave. [[slnc 600]] scoot back. [[slnc 600]] extend, to a right and left grand."),
                           with: (recognizer, list))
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
