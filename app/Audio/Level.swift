// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// How loud something is, in decibels below the loudest possible sample.
public enum Level {
    public static let silence = -60.0
    /// Where the loudest calls should end up.
    public static let target = -12.0 ... -6.0

    public static func decibels(_ peak: Float) -> Double {
        peak > 0 ? max(20 * log10(Double(peak)), silence) : silence
    }

    public enum Verdict: Equatable, Sendable {
        case silent, quiet, good, loud, clipping
    }

    /// Judges the loudest moment of the last seconds.
    public static func verdict(_ decibels: Double) -> Verdict {
        switch decibels {
        case ..<(-45): .silent
        case ..<(-20): .quiet
        case ...target.upperBound: .good
        case ..<(-0.1): .loud
        default: .clipping
        }
    }
}
