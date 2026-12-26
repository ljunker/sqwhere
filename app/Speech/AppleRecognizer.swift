// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import AVFoundation
import Speech

/// Apple's dictation, on this Mac only, with a language model that prefers calls. It can
/// still hear any other word.
public final class AppleRecognizer: SpeechRecognizer {
    public struct Failure: LocalizedError {
        let reason: String
        public var errorDescription: String? { reason }
    }

    private static let locale = Locale(identifier: "en_US")
    private static let pronunciations = [
        ("acey", ["\"eI", "s", "i"]), ("deucey", ["\"d", "u", "s", "i"]), ("allemande", ["\"{", "l", "@", "m", "{", "n", "d"]),
    ]

    private let configuration: SFSpeechLanguageModel.Configuration

    /// Compiles the language model into the folder. That takes a moment.
    public init(calls: CallList, folder: URL) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = SFCustomLanguageModelData(locale: Self.locale, identifier: "de.larsjunker.sqwhere.calls", version: "1")
        for entry in calls.entries { data.insert(phraseCount: .init(phrase: entry.spoken, count: 100)) }
        for (word, phonemes) in Self.pronunciations { data.insert(term: .init(grapheme: word, phonemes: phonemes)) }
        let training = folder.appending(path: "training.bin")
        try await data.export(to: training)
        configuration = .init(languageModel: folder.appending(path: "model"), vocabulary: folder.appending(path: "vocabulary"))
        try await SFSpeechLanguageModel.prepareCustomLanguageModel(for: training, configuration: configuration)

        // macOS brings its own model for English, but does not install it on every Mac.
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber()]) {
            try await request.downloadAndInstall()
        }
    }

    private func transcriber() -> DictationTranscriber {
        DictationTranscriber(locale: Self.locale, contentHints: [.shortForm, .customizedLanguage(modelConfiguration: configuration)],
                             transcriptionOptions: [], reportingOptions: [.frequentFinalization],
                             attributeOptions: [.audioTimeRange, .transcriptionConfidence])
    }

    public func utterances(in sound: AsyncStream<[Int16]>) -> AsyncThrowingStream<Utterance, any Error> {
        AsyncThrowingStream { results in
            let task = Task { [self] in
                let transcriber = transcriber()
                guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]),
                      format.sampleRate == Double(speechSampleRate), format.commonFormat == .pcmFormatInt16 else {
                    throw Failure(reason: "Apples Erkenner erwartet ein unbekanntes Tonformat.")
                }
                let analyzer = SpeechAnalyzer(modules: [transcriber])
                let received = Counter()
                let input = sound.map { samples in
                    received.add(samples.count)
                    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
                    buffer.frameLength = buffer.frameCapacity
                    buffer.int16ChannelData![0].update(from: samples, count: samples.count)
                    return AnalyzerInput(buffer: buffer)
                }
                async let analysis: Void = {
                    _ = try await analyzer.analyzeSequence(input)
                    try await analyzer.finalizeAndFinishThroughEndOfInput()
                }()
                for try await result in transcriber.results {
                    let words = Self.words(in: result.text)
                    if words.isEmpty { continue }
                    results.yield(Utterance(words: words, heardAt: Double(received.value) / Double(speechSampleRate)))
                }
                try await analysis
            }
            results.onTermination = { _ in task.cancel() }
            Task {
                do {
                    try await task.value
                    results.finish()
                } catch {
                    results.finish(throwing: error)
                }
            }
        }
    }

    private static func words(in text: AttributedString) -> [Utterance.Word] {
        text.runs.flatMap { run in
            let range = run.audioTimeRange
            return CallList.spokenWords(String(text[run.range].characters)).map {
                Utterance.Word(text: $0, start: range?.start.seconds ?? .nan, end: range?.end.seconds ?? .nan,
                               confidence: run.transcriptionConfidence ?? 0)
            }
        }
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func add(_ more: Int) { lock.withLock { count += more } }
        var value: Int { lock.withLock { count } }
    }
}
