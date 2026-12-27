// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

/// Holds what was heard against what was called.
public struct Comparison: Sendable {
    public enum Row: Sendable {
        case right(String, HeardCall)
        case wrong(String, HeardCall)
        case missed(String)
        /// Nobody called this.
        case invented(HeardCall)
    }

    public let rows: [Row]

    /// Finds the assignment with the fewest differences, and among those the one with the
    /// most right calls. The order counts, not the time.
    public init(called: [String], heard: [HeardCall]) {
        let expected = called.map(CallList.comparable), actual = heard.map { CallList.comparable($0.call) }
        let difference = 1_000_000, match = -1
        // What the best assignment costs from here to the end.
        var cost = Array(repeating: Array(repeating: 0, count: heard.count + 1), count: called.count + 1)
        for i in stride(from: called.count, through: 0, by: -1) {
            for j in stride(from: heard.count, through: 0, by: -1) {
                if i == called.count { cost[i][j] = (heard.count - j) * difference; continue }
                if j == heard.count { cost[i][j] = (called.count - i) * difference; continue }
                cost[i][j] = min(cost[i + 1][j + 1] + (expected[i] == actual[j] ? match : difference),
                                 cost[i + 1][j] + difference, cost[i][j + 1] + difference)
            }
        }
        var rows: [Row] = [], i = 0, j = 0
        while i < called.count || j < heard.count {
            if i < called.count, j < heard.count, expected[i] == actual[j], cost[i][j] == cost[i + 1][j + 1] + match {
                rows.append(.right(called[i], heard[j])); i += 1; j += 1
            } else if i < called.count, j < heard.count, cost[i][j] == cost[i + 1][j + 1] + difference {
                rows.append(.wrong(called[i], heard[j])); i += 1; j += 1
            } else if i < called.count, cost[i][j] == cost[i + 1][j] + difference {
                rows.append(.missed(called[i])); i += 1
            } else {
                rows.append(.invented(heard[j])); j += 1
            }
        }
        self.rows = rows
    }

    public var calledCount: Int { rows.count { if case .invented = $0 { false } else { true } } }
    public var rightCount: Int { rows.count { if case .right = $0 { true } else { false } } }
    public var missedCount: Int { rows.count { if case .missed = $0 { true } else { false } } }
    /// These would send the dancers the wrong way.
    public var wrongCount: Int {
        rows.count { row in
            switch row {
            case .wrong, .invented: true
            case .right, .missed: false
            }
        }
    }
    /// From the end of a call until the recognizer was sure, in seconds.
    public var delays: [Double] {
        rows.compactMap { if case .right(_, let heard) = $0 { heard.heardAt - heard.end } else { nil } }
            .filter(\.isFinite).sorted()
    }
}
