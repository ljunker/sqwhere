// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import SqwhereSpeech

final class BundleMarker {}

func bundledList() throws -> CallList {
    let url = try #require(Bundle(for: BundleMarker.self).url(forResource: "calls", withExtension: "txt"))
    return try CallList(String(contentsOf: url, encoding: .utf8))
}

private func calls(_ text: String, in list: CallList) -> [String] {
    list.calls(in: CallList.spokenWords(text)).map(\.entry.call)
}

@Test func expandsTheList() throws {
    let list = try CallList("""
        # Comment
        who = boys|girls
        ({who}|) run
        {who} (trade|fold) now
        back => u turn back
        [commands]
        stop
        [other]
        thank you
        run
        """)
    #expect(list.entries.map(\.spoken) == ["boys run", "girls run", "run", "boys trade now", "boys fold now",
                                           "girls trade now", "girls fold now", "back", "stop", "thank you"])
    #expect(list.entries.filter { $0.kind == .other }.map(\.spoken) == ["thank you"])
    #expect(list.entries.filter { $0.kind == .command }.map(\.spoken) == ["stop"])
    #expect(list.entries.first { $0.spoken == "back" }?.call == "u turn back")
    for broken in ["{nobody} run", "(boys run", "boys) run", "{who"] {
        #expect(throws: CallList.Problem.self) { try CallList(broken) }
    }
}

@Test func findsCallsInSpeech() throws {
    let list = try bundledList()
    #expect(calls("Heads Square Thru 4, swing thru; boys run", in: list)
            == ["heads square through four", "swing through", "boys run"])
    #expect(calls("ok now everybody swing through and then uh the boys run", in: list) == ["swing through", "boys run"])
    #expect(calls("touch 1/4 cast off 3/4 1/2 tag", in: list) == ["touch a quarter", "cast off three quarters", "half tag"])
    #expect(calls("recycle and roll", in: list) == ["recycle and roll"])
    #expect(calls("tag the line, face right, step thru", in: list) == ["tag the line", "face right", "step through"])
    for ending in ["right and left grand", "to a right and left grand", "to around left grand"] {
        #expect(calls("extend \(ending)", in: list) == ["extend", "right and left grand"])
    }
    // Half a call is no call.
    #expect(calls("square through", in: list) == [])
    #expect(calls("", in: list) == [])
}

@Test func comparesWithTheCalled() {
    func heard(_ call: String, at end: Double = 0) -> HeardCall {
        HeardCall(call: call, start: end - 1, end: end, heardAt: end + 0.4, confidence: 1)
    }
    let result = Comparison(called: ["swing through", "boys run", "ferris wheel", "zoom"],
                            heard: [heard("swing through", at: 1), heard("extend"), heard("men run", at: 3), heard("peel off")])
    #expect(result.calledCount == 4)
    #expect(result.rightCount == 2)
    #expect(result.wrongCount == 2)
    #expect(result.missedCount == 1)
    #expect(result.delays.allSatisfy { abs($0 - 0.4) < 1e-9 } && result.delays.count == 2)
    #expect(Comparison(called: [], heard: []).rows.isEmpty)
}

@Test func joinsCallsAcrossPauses() throws {
    func said(_ text: String, at start: Double) -> Utterance {
        let words = text.split(separator: " ").enumerated().map { index, word in
            Utterance.Word(text: String(word), start: start + Double(index) * 0.2, end: start + Double(index) * 0.2 + 0.2,
                           confidence: 1)
        }
        return Utterance(words: words, heardAt: (words.last?.end ?? start) + 0.4)
    }
    var collector = CallCollector(list: try bundledList())
    #expect(collector.calls(in: said("swing through heads", at: 0)).map(\.call) == ["swing through"])
    let joined = collector.calls(in: said("square through four", at: 1.2))
    #expect(joined.map(\.call) == ["heads square through four"])
    #expect(joined.first?.start == 0.4)
    // Commands and the way home count as well, but not what is only told apart.
    let others = collector.calls(in: said("square your sets thank you everybody allemande left", at: 3))
    #expect(others.map(\.call) == ["square your sets", "left allemande"])
    #expect(others.map(\.kind) == [.command, .call])
    // After a long pause, it is a new call.
    #expect(collector.calls(in: said("boys", at: 8)).isEmpty)
    #expect(collector.calls(in: said("trade", at: 11)).map(\.call) == ["trade"])
}
