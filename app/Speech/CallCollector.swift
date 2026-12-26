// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

public struct HeardCall: Sendable {
    public let call: String
    public let start: Double
    public let end: Double
    /// When the recognizer was sure.
    public let heardAt: Double
    /// That of the least certain word.
    public let confidence: Double
}

/// Finds the calls in what is heard, even if the caller pauses in the middle of one:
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
        return matches.filter(\.entry.isCall).map { match in
            let words = words[match.words]
            return HeardCall(call: match.entry.call, start: words.first!.start, end: words.last!.end,
                             heardAt: utterance.heardAt, confidence: words.map(\.confidence).min()!)
        }
    }
}
