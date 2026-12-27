// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import SqwhereCore
import Testing
@testable import SqwhereSpeech

@Test func engineKnowsTheCalls() async throws {
    let bundle = Bundle(for: BundleMarker.self)
    let engine = try SquareEngine(calls: #require(bundle.url(forResource: "sd_calls", withExtension: "dat")), level: .plus)
    for entry in try bundledList().entries where entry.isCall {
        #expect(await engine.split(entry.call).status == .ok, "\(entry.call)")
    }
}
