// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

public struct HeardCall: Sendable {
    public let call: String
    public let kind: CallList.Kind
    public let start: Double
    public let end: Double
    /// When the recognizer was sure.
    public let heardAt: Double
    /// That of the least certain word.
    public let confidence: Double

    public init(call: String, kind: CallList.Kind = .call, start: Double, end: Double, heardAt: Double, confidence: Double) {
        self.call = call
        self.kind = kind
        self.start = start
        self.end = end
        self.heardAt = heardAt
        self.confidence = confidence
    }
}

/// Finds the calls and commands in what is heard, even if the caller pauses in the middle of one:
/// "heads ... square through four".
public struct CallCollector {
    /// A longer pause ends every call.
    static let longestPause = 1.0

    private let list: CallList
    /// Words after the last call. They may be the beginning of the next one.
    private var rest: [Utterance.Word] = []

    public init(list: CallList) { self.list = list }

    public mutating func calls(in utterance: Utterance) -> [HeardCall] {
        guard let first = utterance.words.first else { return [] }
        if let last = rest.last, !(first.start - last.end <= Self.longestPause) { rest = [] }
        let words = rest + utterance.words
        let matches = list.calls(in: words.map(\.text))
        rest = Array(words[(matches.last?.words.upperBound ?? 0)...])
        return matches.filter { $0.entry.kind != .other }.map { match in
            let words = words[match.words]
            return HeardCall(call: match.entry.call, kind: match.entry.kind, start: words.first!.start, end: words.last!.end,
                             heardAt: utterance.heardAt, confidence: words.map(\.confidence).min()!)
        }
    }
}
