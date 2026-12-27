// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Everything the speech recognition listens for. See calls.txt.
public struct CallList: Sendable {
    public enum Kind: Hashable, Sendable {
        /// The engine knows it.
        case call
        /// The caller wants something from the app.
        case command
        /// Only here to be told apart from calls.
        case other
    }

    public struct Entry: Hashable, Sendable {
        /// What the caller says, in lower case and without digits.
        public let spoken: String
        /// The same for the engine.
        public let call: String
        public let kind: Kind
        public var isCall: Bool { kind == .call }
    }

    public struct Problem: LocalizedError {
        let line: String
        public var errorDescription: String? { "Die Call-Liste enthält eine Zeile, die nicht zu lesen ist: \(line)" }
    }

    public let entries: [Entry]
    private let bySpoken: [[Substring]: Entry]
    private let longest: Int

    public init(_ text: String) throws {
        var definitions: [String: String] = [:]
        var entries: [Entry] = []
        var kind = Kind.call
        for line in text.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line == "[commands]" { kind = .command; continue }
            if line == "[other]" { kind = .other; continue }
            if let definition = line.wholeMatch(of: /(\w+) = (.+)/) {
                definitions[String(definition.1)] = String(definition.2)
                continue
            }
            let sides = line.components(separatedBy: " => ")
            for spoken in try Self.expand(sides[0], definitions) where !spoken.isEmpty {
                entries.append(Entry(spoken: spoken, call: sides.count == 2 ? sides[1] : spoken, kind: kind))
            }
        }
        var seen = Set<String>()
        self.entries = entries.filter { seen.insert($0.spoken).inserted }
        bySpoken = Dictionary(uniqueKeysWithValues: self.entries.map { ($0.spoken.split(separator: " "), $0) })
        longest = bySpoken.keys.map(\.count).max() ?? 0
    }

    /// Resolves (a|b) and {who}. Placeholders may stand inside of brackets.
    private static func expand(_ line: String, _ definitions: [String: String]) throws -> [String] {
        var isInside = false, pattern = "", name: String?
        for character in line {
            switch character {
            case "{": name = ""
            case "}":
                guard let known = name.flatMap({ definitions[$0] }) else { throw Problem(line: line) }
                pattern += isInside ? known : "(\(known))"
                name = nil
            case _ where name != nil: name!.append(character)
            default:
                if character == "(" { isInside = true }
                if character == ")" {
                    guard isInside else { throw Problem(line: line) }
                    isInside = false
                }
                pattern.append(character)
            }
        }
        guard name == nil, !isInside else { throw Problem(line: line) }

        var results = [""]
        for part in pattern.split(separator: "(", omittingEmptySubsequences: false).enumerated() {
            if part.offset == 0 { results = results.map { $0 + part.element }; continue }
            let pieces = part.element.split(separator: ")", omittingEmptySubsequences: false)
            guard pieces.count == 2 else { throw Problem(line: line) }
            let choices = pieces[0].split(separator: "|", omittingEmptySubsequences: false)
            results = results.flatMap { start in choices.map { start + $0 + pieces[1] } }
        }
        return results.map { $0.split(separator: " ").joined(separator: " ") }
    }

    public struct Match: Sendable {
        public let entry: Entry
        /// Which of the words these are.
        public let words: Range<Int>
    }

    /// Finds the calls in a row of words and skips everything in between. Covers as many
    /// words as possible, and with as few calls as possible: "swing through" is not "through".
    public func calls(in words: [String]) -> [Match] {
        let words = words.map { Substring($0) }
        // The best way to explain the words from here to the end.
        var best: [(covered: Int, count: Int, match: Match?)] = Array(repeating: (0, 0, nil), count: words.count + 1)
        for start in words.indices.reversed() {
            best[start] = (best[start + 1].covered, best[start + 1].count, nil)
            for length in stride(from: 1, through: min(longest, words.count - start), by: 1) {
                guard let entry = bySpoken[Array(words[start..<start + length])] else { continue }
                let rest = best[start + length]
                let covered = rest.covered + length, count = rest.count + 1
                if (covered, -count) > (best[start].covered, -best[start].count) {
                    best[start] = (covered, count, Match(entry: entry, words: start..<start + length))
                }
            }
        }
        var matches: [Match] = [], position = 0
        while position < words.count {
            guard let match = best[position].match else { position += 1; continue }
            matches.append(match)
            position = match.words.upperBound
        }
        return matches
    }

    /// Turns written calls such as "Heads Square Thru 4, touch 1/4" into spoken words.
    public static func spokenWords(_ text: String) -> [String] {
        var text = " " + text.lowercased() + " "
        for (written, spoken) in [("3/4", " three quarters "), ("1/4", " a quarter "), ("1/2", " half "),
                                  ("&", " and "), ("’", "'"), ("flutterwheel", "flutter wheel")] {
            text = text.replacingOccurrences(of: written, with: spoken)
        }
        text = String(text.map { $0.isLetter || $0.isNumber || $0 == "'" ? $0 : " " })
        let numbers = ["1": "one", "2": "two", "3": "three", "4": "four", "5": "five", "6": "six", "7": "seven",
                       "8": "eight", "thru": "through", "dosado": "do sa do", "uturn": "u turn", "centres": "centers"]
        return text.split(separator: " ").flatMap { (numbers[String($0)] ?? String($0)).split(separator: " ") }.map(String.init)
    }

    /// The same for all ways to say a call: "men run" and "boys run".
    public static func comparable(_ call: String) -> String {
        var text = " \(call) "
        for (said, meant) in [(" men ", " boys "), (" ladies ", " girls "), (" an ocean wave ", " a wave "),
                              (" one quarter ", " a quarter "), (" three quarter ", " three quarters "),
                              (" everybody ", " "), (" single hinge ", " hinge "), (" all eight circulate ", " circulate "),
                              (" half square through ", " square through two "),
                              (" square through three quarters ", " square through three "),
                              (" tag the line ", " tag ")] {
            text = text.replacingOccurrences(of: said, with: meant)
        }
        return text.trimmingCharacters(in: .whitespaces)
    }
}

public extension CallList {
    /// The list next to the program or in the app.
    static func bundled() throws -> CallList {
        guard let url = Bundle.main.url(forResource: "calls", withExtension: "txt") else { throw CocoaError(.fileNoSuchFile) }
        return try CallList(String(contentsOf: url, encoding: .utf8))
    }
}
