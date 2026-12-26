// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// What to dance, apart from who does it: Sd's "GIRLS run" and Taminations'
/// "Ends Run" are the same action. Which animation fits is up to the formation.
enum Action {
    /// The actions of a call, one after the other: "swing thru TWICE" is two of them,
    /// and "HEADS star thru WHILE THE SIDES half sashay" offers a choice for each dancer.
    static func steps(of call: String) -> [[String]] {
        let parts = call.lowercased().components(separatedBy: " while the ")
        guard parts.count == 1 else { return [parts.map { name($0) }] }

        var text = parts[0].replacing(/\(and adjust\)|[()\[\],]/, with: " ").replacing(/\s+/, with: " ")
        var count = 1
        for (word, times) in [(" twice", 2), (" 3 times", 3), (" 4 times", 4)] where text.trimmed.hasSuffix(word) {
            text = String(text.trimmed.dropLast(word.count))
            count = times
        }
        let steps = text.trimmed.replacing(#/ and (roll|spread)$/#, with: { "|" + $0.output.1 })
            .replacing(#/\bexplode and /#, with: "explode|").split(separator: "|")
        let names = steps.map { step in
            let name = name(String(step))
            return [name] + (alternatives[name] ?? [])
        }
        return Array(repeating: names, count: count).flatMap { $0 }
    }

    /// Sd uses some calls for more formations than Taminations does.
    private static let alternatives = [
        "separate around 1 to a line": ["around 1 to a line"], "separate around 2 to a line": ["around 2 to a line"],
        "trade": ["partner trade"], "pass thru": ["step thru"], "square thru 1": ["right pull by", "pass thru"],
    ]

    /// Everyone turns on the spot or steps aside. There is nothing to animate.
    static func isSimple(_ name: String) -> Bool { ["roll", "spread", "nothing"].contains(name) }

    static func name(_ title: String) -> String {
        var text = " " + title.lowercased() + " "
        for (pattern, replacement) in spellings { text = text.replacing(pattern, with: replacement) }
        while let who = text.prefixMatch(of: Self.who), who.range.upperBound < text.endIndex {
            text = " " + text[who.range.upperBound...]
        }
        return text.trimmed
    }

    nonisolated(unsafe) private static let who =
        #/ (?:heads?|sides?|boys|girls|men|women|ladies|ends?|centers?|very|outsides?|outer|pairs|leaders|trailers|those facing|points|everyone|all|4 couples|single file|4(?= (?!couple))|6|8(?! chain)|wave|line(?! of)|do your part) /#

    nonisolated(unsafe) private static let spellings: [(Regex<Substring>, String)] = [
        (#/\(from.*?\)/#, " "),
        (#/[-,.;()\[\]]/#, " "),
        (#/ and /#, " "),
        (#/\s+/#, " "),
        (#/ three quarters /#, " 3/4 "),
        (#/(?: a| one)? quarter /#, " 1/4 "),
        (#/(?: a| one)? half /#, " 1/2 "),
        (#/ one /#, " 1 "), (#/ two /#, " 2 "), (#/ three /#, " 3 "), (#/ four /#, " 4 "),
        (#/ five /#, " 5 "), (#/ six /#, " 6 "), (#/ seven /#, " 7 "), (#/ eight /#, " 8 "),
        (#/ flutter wheel /#, " flutterwheel "),
        (#/ do sa do /#, " dosado "),
        (#/ roll away /#, " rollaway "),
        (#/(?: u)? turn back | backtrack /#, " u turn back "),
        (#/ grand left /#, " left grand "),
        (#/ (?:all 8|box|column|couples|split|outer 6) circulate /#, " circulate "),
        (#/ 3\/4 tag the line /#, " 3/4 tag "),
        (#/ sweep 1\/4 (?:left|right) /#, " sweep 1/4 "),
        (#/ next couple go /#, " next go "),
        (#/ keep walking /#, " "),
        (#/ split the outside couple separate go around /#, " split the outsides around "),
        (#/ allemande left /#, " left allemande "),
    ]
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespaces) }
}
