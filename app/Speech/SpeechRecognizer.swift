// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

/// A few words, usually up to a pause. Times are in seconds since the beginning of the sound.
public struct Utterance: Sendable {
    public struct Word: Sendable {
        public let text: String
        public let start: Double
        public let end: Double
        /// From 0 to 1.
        public let confidence: Double

        public init(text: String, start: Double, end: Double, confidence: Double) {
            self.text = text
            self.start = start
            self.end = end
            self.confidence = confidence
        }
    }

    public let words: [Word]
    /// How much of the sound the recognizer had received when it was sure.
    public let heardAt: Double

    public init(words: [Word], heardAt: Double) {
        self.words = words
        self.heardAt = heardAt
    }
}

/// Turns sound into words that occur in calls.
public protocol SpeechRecognizer: Sendable {
    /// Expects one channel with `speechSampleRate` samples per second, in small pieces.
    func utterances(in sound: AsyncStream<[Int16]>) -> AsyncThrowingStream<Utterance, any Error>
}

public let speechSampleRate = 16_000
