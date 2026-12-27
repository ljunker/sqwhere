// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// One bar per channel. The green part of the scale is where loud calls should end.
public struct LevelMeter: View {
    private let levels: [Double]
    private let recentPeak: Double

    public init(_ microphone: Microphone) {
        levels = microphone.levels
        recentPeak = microphone.recentPeak
    }

    public var body: some View {
        VStack(spacing: 4) {
            ForEach(Array((levels.isEmpty ? [Level.silence] : levels).enumerated()), id: \.offset) { index, level in
                HStack {
                    if levels.count == 2 {
                        Text(index == 0 ? "L" : "R")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(width: 12)
                    }
                    bar(level)
                }
            }
            HStack {
                Text("Ziel: laute Calls im grünen Bereich")
                Spacer()
                Text(recentPeak > Level.silence ? "\(Int(recentPeak.rounded())) dB" : "–").monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pegel")
        .accessibilityValue("\(Int(recentPeak.rounded())) Dezibel")
    }

    private func bar(_ level: Double) -> some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Rectangle().fill(.quaternary)
                Rectangle().fill(.green.opacity(0.3))
                    .frame(width: width * (position(Level.target.upperBound) - position(Level.target.lowerBound)))
                    .offset(x: width * position(Level.target.lowerBound))
                Rectangle().fill(level > Level.target.upperBound ? .red : .green)
                    .frame(width: width * position(level))
                Rectangle().fill(.primary)
                    .frame(width: 2)
                    .offset(x: min(width * position(recentPeak), width - 2))
            }
            .clipShape(.rect(cornerRadius: 4))
        }
        .frame(height: 18)
    }

    private func position(_ level: Double) -> Double { min(max(1 - level / Level.silence, 0), 1) }
}
