// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import SqwhereCore

private final class BundleMarker {}

/// Everything that needs Sd is in one test, because a process can only have one engine.
@MainActor @Test func dancesKnownSequences() async throws {
    let bundle = Bundle(for: BundleMarker.self)
    let session = Session()
    let folder = try #require(bundle.url(forResource: "taminations", withExtension: nil))
    session.start(calls: bundle.url(forResource: "sd_calls", withExtension: "dat"), animations: folder, level: .mainstream)
    let choreographer = Choreographer(animations: try Animations(folder: folder))

    // Failures move nobody.
    #expect(await session.call("heads square") == "heads square")
    #expect(session.fatalError == nil)
    #expect(session.suggestions.contains("heads square thru <N>"))
    #expect(await session.call("ferris wheel") == "ferris wheel")
    #expect(session.notice?.kind == .problem)
    #expect(session.dancers.count == 8)
    #expect(session.history.isEmpty)
    let home = session.timeline.destination

    let text = try String(contentsOf: #require(bundle.url(forResource: "sequences", withExtension: "txt")),
                          encoding: .utf8)
    let lines = text.components(separatedBy: "\n").filter { !$0.hasPrefix("#") }
    var completed = 0, animated = 0, computed: [String] = [], tightest = (distance: Double.infinity, call: "")
    for sequence in lines.split(separator: "") {
        var count = 0
        for call in sequence {
            let from = session.timeline.destination
            guard await session.call(call).isEmpty else { break }   // Some calls are Plus.
            count += 1
            #expect(session.history.count == count)

            let to = session.timeline.destination
            let animation = choreographer.motion(for: session.history.last ?? "", from: from, to: to)
            if animation == nil { computed.append(call) } else { animated += 1 }
            let motion = animation ?? .walk(from: from, to: to)
            for track in motion.tracks {
                for (a, b) in zip(track, track.dropFirst()) {
                    #expect(abs(b.facing - a.facing) < 30, "\(call)")
                }
            }
            for step in 0...50 {
                let poses = motion.poses(at: Double(step) / 50)
                for i in poses.indices {
                    #expect(poses[i].position.x.isFinite && poses[i].facing.isFinite)
                    // The other half of the square does the same, turned by 180 degrees.
                    let opposite = poses[(i + 4) % 8].position
                    #expect((poses[i].position + opposite).length < 1e-3, "\(call) \(animation == nil)")
                    for j in poses.indices where j > i {
                        let distance = poses[i].position.distance(to: poses[j].position)
                        if distance < tightest.distance { tightest = (distance, call) }
                    }
                }
            }
        }
        if count == sequence.count {
            completed += 1
            #expect(!session.getout.isEmpty)
        }
        session.reset()
        #expect(await session.call("nonsense") == "nonsense")   // Waits for the reset.
    }
    #expect(await session.call("heads pass the ocean") == "")
    session.undo()
    #expect(await session.call("nonsense") == "nonsense")
    #expect(session.history.isEmpty)
    #expect(session.timeline.destination == home)

    // Several calls at once. What does not work is left, together with the rest.
    #expect(await session.call("heads square thru 4 swing thru, boys run") == "")
    #expect(session.history.count == 3)
    #expect(await session.call("ferris wheel, recycle, boys run") == "recycle, boys run")
    #expect(session.history.count == 4)
    #expect(session.notice?.kind == .problem)
    // The caller sees why, although the text field changes.
    session.suggest(for: "recycle, boys run")
    #expect(session.notice?.kind == .problem)
    #expect(await session.call("centers pass thru, sweeep 1/4") == "centers pass thru, sweeep 1/4")
    #expect(session.history.count == 4)
    #expect(session.notice?.text.contains("„sweeep 1/4“") == true)
    session.undo()
    #expect(await session.call("nonsense") == "nonsense")
    #expect(session.history.count == 3)

    // The way home. After it, a new sequence begins.
    session.reset()
    #expect(await session.call("heads square thru, right and left grand") == "right and left grand")
    #expect(session.notice?.kind == .problem && !session.isHome)
    #expect(await session.call("left allemande, right and left grand, promenade home") == "")
    #expect(session.history.count == 4 && session.isHome)
    #expect(session.timeline.destination == home)
    let arrival = session.timeline.end
    session.undo()
    session.undo()
    #expect(await session.call("nonsense") == "nonsense")
    #expect(session.history.count == 2 && session.isHome && session.timeline.end == arrival)
    session.undo()
    #expect(await session.call("nonsense") == "nonsense")
    #expect(session.history.count == 1 && !session.isHome && session.timeline.destination != home)
    #expect(await session.call("left allemande, sides square thru, swing thru") == "")
    #expect(session.history == ["SIDES square thru 4", "swing thru"])

    // Without paths, everyone is there at once, also after several calls and undo.
    session.reset()
    session.showsPaths = false
    #expect(await session.call("heads square thru, swing thru") == "")
    #expect(!session.isDancing)
    #expect(session.timeline.poses(at: Session.now) == session.timeline.destination)
    session.undo()
    #expect(await session.call("nonsense") == "nonsense")
    #expect(session.history.count == 1 && !session.isDancing)
    // Switching paths off ends a dance.
    session.showsPaths = true
    #expect(await session.call("swing thru") == "")
    #expect(session.isDancing)
    #expect(session.timeline.poses(at: Session.now) != session.timeline.destination)
    session.showsPaths = false
    #expect(!session.isDancing)
    #expect(session.timeline.poses(at: Session.now) == session.timeline.destination)

    // A mental image names nobody.
    #expect(await session.call("star thru") == "star thru")
    session.isMentalImage = true
    #expect(session.dancers.filter(session.isRecognizable).map(\.couple) == [1])
    #expect(session.visibleNotice?.text.contains("for example") == false)
    session.isMentalImage = false

    #expect(completed >= 3)
    #expect(tightest.distance > 0.45, "\(tightest)")
    #expect(animated > 9 * computed.count, "\(computed)")
    print("completed \(completed) sequences, tightest \(tightest), \(animated) animated, computed: \(computed)")
}
