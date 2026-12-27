// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Vosk with a fixed list of calls. It cannot hear any other words.
public final class VoskRecognizer: SpeechRecognizer, @unchecked Sendable {
    public struct Failure: LocalizedError {
        let reason: String
        public var errorDescription: String? { reason }
    }

    /// Words that the model does not know, and others that sound the same.
    static let respelled = ["acey": "acy", "deucey": "doocy", "allemande": "aleman"]

    private let library: Library
    private let model: OpaquePointer
    private let grammar: String
    /// Words from the call list that will never be heard.
    public let unknownWords: [String]

    /// The folder contains libvosk.dylib and the model, see tools/fetch_vosk.sh.
    public convenience init(folder: URL, calls: CallList) throws {
        try self.init(library: folder.appending(path: "libvosk.dylib"), model: folder.appending(path: "model"), calls: calls)
    }

    public init(library: URL, model modelFolder: URL, calls: CallList) throws {
        let library = try Library(path: library.path)
        self.library = library
        library.setLogLevel(-1)
        guard let model = library.newModel(modelFolder.path) else {
            throw Failure(reason: "Das Vosk-Modell in \(modelFolder.path) lässt sich nicht laden.")
        }
        self.model = model
        let phrases = calls.entries.map {
            $0.spoken.split(separator: " ").map { Self.respelled[String($0)] ?? String($0) }
        }
        let unknownWords = Set(phrases.joined()).filter { library.findWord(model, $0) < 0 }.sorted()
        self.unknownWords = unknownWords
        let known = phrases.filter { Set($0).isDisjoint(with: unknownWords) }.map { $0.joined(separator: " ") }
        // [unk] is where Vosk puts everything else.
        grammar = String(decoding: try JSONEncoder().encode(known + ["[unk]"]), as: UTF8.self)
    }

    deinit { library.freeModel(model) }

    public func utterances(in sound: AsyncStream<[Int16]>) -> AsyncThrowingStream<Utterance, any Error> {
        AsyncThrowingStream { results in
            let task = Task { [self] in
                guard let recognizer = library.newRecognizer(model, Float(speechSampleRate), grammar) else {
                    throw Failure(reason: "Vosk nimmt die Call-Liste nicht an.")
                }
                defer { library.freeRecognizer(recognizer) }
                library.setWords(recognizer, 1)
                var sampleCount = 0
                func report(_ json: UnsafePointer<CChar>?) throws {
                    guard let json else { return }
                    let words = try JSONDecoder().decode(Answer.self, from: Data(String(cString: json).utf8)).result ?? []
                    if words.isEmpty { return }
                    results.yield(Utterance(words: words.map(\.word), heardAt: Double(sampleCount) / Double(speechSampleRate)))
                }
                for await samples in sound where !samples.isEmpty {
                    sampleCount += samples.count
                    if library.accept(recognizer, samples, Int32(samples.count)) == 1 {
                        try report(library.result(recognizer))
                    }
                    try Task.checkCancellation()
                }
                try report(library.finalResult(recognizer))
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

    private struct Answer: Decodable {
        struct Part: Decodable {
            let word: Utterance.Word

            enum Key: CodingKey { case word, start, end, conf }
            init(from decoder: any Decoder) throws {
                let values = try decoder.container(keyedBy: Key.self)
                let text = try values.decode(String.self, forKey: .word)
                word = Utterance.Word(text: respelled.first { $0.value == text }?.key ?? text,
                                      start: try values.decode(Double.self, forKey: .start),
                                      end: try values.decode(Double.self, forKey: .end),
                                      confidence: try values.decode(Double.self, forKey: .conf))
            }
        }
        let result: [Part]?
    }

    /// Loaded at run time, so that the project builds without Vosk.
    private struct Library: @unchecked Sendable {
        let setLogLevel: @convention(c) (Int32) -> Void
        let newModel: @convention(c) (UnsafePointer<CChar>) -> OpaquePointer?
        let freeModel: @convention(c) (OpaquePointer) -> Void
        let findWord: @convention(c) (OpaquePointer, UnsafePointer<CChar>) -> Int32
        let newRecognizer: @convention(c) (OpaquePointer, Float, UnsafePointer<CChar>) -> OpaquePointer?
        let freeRecognizer: @convention(c) (OpaquePointer) -> Void
        let setWords: @convention(c) (OpaquePointer, Int32) -> Void
        let accept: @convention(c) (OpaquePointer, UnsafePointer<Int16>, Int32) -> Int32
        let result: @convention(c) (OpaquePointer) -> UnsafePointer<CChar>?
        let finalResult: @convention(c) (OpaquePointer) -> UnsafePointer<CChar>?

        init(path: String) throws {
            guard let handle = dlopen(path, RTLD_NOW) else {
                throw Failure(reason: "Vosk fehlt. Lade es einmal mit tools/fetch_vosk.sh herunter.")
            }
            func function<T>(_ name: String) throws -> T {
                guard let address = dlsym(handle, name) else { throw Failure(reason: "In der Vosk-Bibliothek fehlt \(name).") }
                return unsafeBitCast(address, to: T.self)
            }
            setLogLevel = try function("vosk_set_log_level")
            newModel = try function("vosk_model_new")
            freeModel = try function("vosk_model_free")
            findWord = try function("vosk_model_find_word")
            newRecognizer = try function("vosk_recognizer_new_grm")
            freeRecognizer = try function("vosk_recognizer_free")
            setWords = try function("vosk_recognizer_set_words")
            accept = try function("vosk_recognizer_accept_waveform_s")
            result = try function("vosk_recognizer_result")
            finalResult = try function("vosk_recognizer_final_result")
        }
    }
}
