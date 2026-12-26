// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import SqwhereCore

private final class BundleMarker {}

/// Four poses, and the same on the opposite side.
private func square(_ poses: (Double, Double, Double)...) -> [Pose] {
    [1.0, -1].flatMap { side in
        poses.map { Pose(position: Point($0.0, $0.1) * side, facing: $0.2 + (side < 0 ? 180 : 0)) }
    }
}

@Suite struct ChoreographerTests {
    let animations: Animations
    let choreographer: Choreographer

    let home = square((-0.5, -1.5, 0), (0.5, -1.5, 0), (1.5, -0.5, 270), (1.5, 0.5, 270))
    let zeroBox = square((-0.5, -0.5, 270), (0.5, -0.5, 90), (1.5, -0.5, 270), (1.5, 0.5, 270))

    init() throws {
        let folder = Bundle(for: BundleMarker.self).url(forResource: "taminations", withExtension: nil)
        animations = try Animations(folder: #require(folder))
        choreographer = Choreographer(animations: animations)
    }

    @Test func readsEverything() {
        #expect(animations.count > 1500)
        #expect(!animations["swing thru"].isEmpty)
        #expect(!animations["run"].isEmpty && !animations.pieces(of: "run").isEmpty)
    }

    @Test func namesOfBothSidesMeet() {
        for (sd, taminations) in [("GIRLS run", "Ends Run"), ("cast off 3/4", "Cast Off Three Quarters"),
                                  ("CENTERS LEFT square thru 3", "Left Square Thru 3"), ("1/2 tag", "Half Tag"),
                                  ("couples circulate", "All 8 Circulate"), ("eight chain 3", "Eight Chain Three"),
                                  ("REVERSE flutter wheel", "Reverse Flutterwheel"), ("U-turn back", "Boys Turn Back"),
                                  ("right and left grand", "Right and Left Grand"), ("sweep 1/4", "Sweep a Quarter Left")] {
            #expect(Action.steps(of: sd).first?.first == Action.name(taminations), "\(sd)")
        }
        #expect(Action.name("left swing thru") != Action.name("swing thru"))
        #expect(Action.steps(of: "(BOYS swing thru) TWICE") == [["swing thru"], ["swing thru"]])
        #expect(Action.steps(of: "GIRLS trade and roll").last == ["roll"])
        #expect(Action.steps(of: "HEADS star thru WHILE THE SIDES half sashay") == [["star thru", "1/2 sashay"]])
    }

    @Test func squareThruIsDancedInFull() throws {
        let motion = try #require(choreographer.motion(for: "HEADS square thru 4", from: home, to: zeroBox))
        #expect(motion.beats >= 8)
        #expect(motion.closest > 0.45)
        for (expected, actual) in zip(home + zeroBox, motion.poses(at: 0) + motion.poses(at: 1)) {
            #expect(expected.position.distance(to: actual.position) < 1e-6)
            #expect(abs(turn(from: expected.facing, to: actual.facing)) < 1e-6)
        }
        // Boy 1 goes over to the right and comes back, girl 1 goes over to the far side. The sides wait.
        let way = (0...20).map { motion.poses(at: Double($0) / 20) }
        #expect(way.contains { $0[0].position.x > 0.6 } && way.contains { $0[1].position.y > 0.6 })
        #expect(way.allSatisfy { $0[2].position.distance(to: home[2].position) < 0.1 })
    }

    @Test func sdIsAlwaysRight() {
        // The same call, but the result does not fit.
        #expect(choreographer.motion(for: "HEADS star thru", from: home, to: zeroBox) == nil)
        #expect(choreographer.motion(for: "no such call", from: home, to: zeroBox) == nil)
    }

    @Test func allemandeIsWithTheCorner() {
        let motion = choreographer.wayHome(for: "left allemande", from: zeroBox, home: home)
        #expect(motion.beats > Motion.promenade(from: zeroBox, home: home).beats)
        let turning = motion.poses(at: 2 / motion.beats)
        for boy in stride(from: 0, to: 8, by: 2) {
            #expect(turning[boy].position.distance(to: turning[(boy + 7) % 8].position) < 1.3)
        }
        for (expected, actual) in zip(home, motion.poses(at: 1)) {
            #expect(expected.position.distance(to: actual.position) < 1e-6)
        }
    }

    @Test func linesGetRoomToTurn() {
        let lines = square((-1.5, -0.5, 0), (-0.5, -0.5, 180), (0.5, -0.5, 0), (1.5, -0.5, 180))
        #expect(lines.withRoomBetweenLines.map(\.position.y) == lines.map { $0.position.y * 2 })
        #expect(lines.withRoomBetweenLines.map(\.position.x) == lines.map(\.position.x))
        for others in [home, zeroBox] { #expect(others.withRoomBetweenLines == others) }
    }

    // MARK: Hands

    private func pairs(_ holds: [Handhold]) -> Set<Set<Int>> { Set(holds.map { [$0.first, $0.second] }) }

    @Test func everyoneBesideJoinsHandsAtRest() {
        #expect(pairs(HandFinder.atRest(home)) == [[0, 1], [2, 3], [4, 5], [6, 7]])
        // Two right-hand waves: right hands at the ends, left hands in the center.
        let waves = square((-1.5, -1, 0), (-0.5, -1, 180), (0.5, -1, 0), (1.5, -1, 180))
        let holds = HandFinder.atRest(waves)
        #expect(pairs(holds) == [[0, 1], [1, 2], [2, 3], [4, 5], [5, 6], [6, 7]])
        #expect(holds.allSatisfy { $0.firstHand == $0.secondHand })
        #expect(holds.first { $0.first == 0 }?.firstHand == .right && holds.first { $0.first == 1 }?.firstHand == .left)
    }

    @Test func swingThruTurnsRightThenLeft() throws {
        let from = square((-1.5, -1, 0), (-0.5, -1, 180), (0.5, -1, 0), (1.5, -1, 180))
        // The ends and centers turn by the right, then the new centers by the left.
        var after = from
        for wave in [0, 4] {
            let side = wave == 0 ? 1.0 : -1.0
            func pose(_ x: Double, _ facing: Double) -> Pose {
                Pose(position: Point(x, -1) * side, facing: facing + (wave == 0 ? 0 : 180))
            }
            after[wave] = pose(0.5, 0)
            after[wave + 1] = pose(-1.5, 0)
            after[wave + 2] = pose(1.5, 180)
            after[wave + 3] = pose(-0.5, 180)
        }
        let motion = try #require(choreographer.motion(for: "swing thru", from: from, to: after))
        func hands(at progress: Double) -> Set<Handhold> { Set(motion.handholds[motion.moment(at: progress)]) }
        #expect(hands(at: 0.25).contains(Handhold(first: 0, firstHand: .right, second: 1, secondHand: .right)))
        #expect(hands(at: 0.25).contains(Handhold(first: 2, firstHand: .right, second: 3, secondHand: .right)))
        #expect(hands(at: 0.75).contains(Handhold(first: 0, firstHand: .left, second: 3, secondHand: .left)))
    }

    @Test func boxTheGnatIsByTheRight() throws {
        let from = square((-0.5, -0.5, 270), (-1.5, -0.5, 90), (1.5, -0.5, 270), (0.5, -0.5, 90))
        var to = from
        for (a, b) in [(0, 1), (2, 3), (4, 5), (6, 7)] {
            to[a] = Pose(position: from[b].position, facing: from[b].facing)
            to[b] = Pose(position: from[a].position, facing: from[a].facing)
        }
        let motion = try #require(choreographer.motion(for: "box the gnat", from: from, to: to))
        for holds in motion.handholds.dropLast() {
            #expect(pairs(holds) == [[0, 1], [2, 3], [4, 5], [6, 7]])
            #expect(holds.allSatisfy { $0.firstHand == .right && $0.secondHand == .right })
        }
    }

    @Test func handsJoinAndPartSmoothly() throws {
        let motion = try #require(choreographer.motion(for: "HEADS square thru 4", from: home, to: zeroBox))
        var timeline = Timeline(standing: home)
        timeline.dance(to: zeroBox, title: "", motion: motion, now: 10, secondsPerBeat: 0.5)
        func strengths(_ time: Double) -> [Handhold: Double] {
            Dictionary(uniqueKeysWithValues: timeline.handholds(at: time).map { ($0.hold, $0.strength) })
        }
        #expect(strengths(10) == Dictionary(uniqueKeysWithValues: HandFinder.atRest(home).map { ($0, 1) }))
        #expect(strengths(timeline.end) == Dictionary(uniqueKeysWithValues: HandFinder.atRest(zeroBox).map { ($0, 1) }))
        var previous = strengths(10)
        for time in stride(from: 10, through: timeline.end + 0.1, by: 1.0 / 60) {
            let now = strengths(time)
            for hold in Set(previous.keys).union(now.keys) {
                #expect(abs(previous[hold, default: 0] - now[hold, default: 0]) < 0.25)
            }
            previous = now
        }
    }
}
