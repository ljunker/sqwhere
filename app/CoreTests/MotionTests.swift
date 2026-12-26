// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import SqwhereCore

private func pose(_ x: Double, _ y: Double, _ facing: Double) -> Pose {
    Pose(position: Point(x, y), facing: facing)
}

private func sameDirection(_ a: Double, _ b: Double) -> Bool { abs(turn(from: a, to: b)) < 1e-6 }

@Suite struct MotionTests {
    @Test func startsAndEndsExactly() {
        let from = [pose(0, 0, 0), pose(1, 0, 180), pose(3, 3, 90)]
        let to = [pose(1, 0, 180), pose(0, 0, 0), pose(3, 1, 270)]
        for motion in [Motion.walk(from: from, to: to), .glide(from: from, to: to)] {
            for (expected, actual) in zip(from + to, motion.poses(at: 0) + motion.poses(at: 1)) {
                #expect(expected.position.distance(to: actual.position) < 1e-9)
                #expect(sameDirection(expected.facing, actual.facing))
            }
        }
    }

    @Test func passThruPassesRightShoulders() {
        // The first dancer walks away from the caller, so his right shoulder is at positive x.
        let middle = Motion.walk(from: [pose(0, 0, 0), pose(0, 1, 180)],
                                 to: [pose(0, 1, 0), pose(0, 0, 180)]).poses(at: 0.5)
        #expect(middle[0].position.x < 0)
        #expect(middle[1].position.x > 0)
        #expect(middle[0].position.distance(to: middle[1].position) >= elbowRoom - 0.02)
    }

    @Test func runGoesForwardAroundTheOther() {
        let motion = Motion.walk(from: [pose(0, 0, 0), pose(1, 0, 180)], to: [pose(1, 0, 180), pose(0, 0, 180)])
        #expect(motion.poses(at: 0.5)[0].position.y > 0.4)
        // Halfway round, the runner looks across.
        #expect(abs(turn(from: motion.poses(at: 0.5)[0].facing, to: 90)) < 25)
    }

    @Test func walksAroundWhoStandsStill() {
        let motion = Motion.walk(from: [pose(0, 0, 0), pose(0, 2, 90)], to: [pose(0, 4, 0), pose(0, 2, 90)])
        for step in 0...20 {
            let poses = motion.poses(at: Double(step) / 20)
            #expect(poses[1].position.distance(to: Point(0, 2)) < 0.2)
            #expect(poses[1].facing == 90)
            #expect(poses[0].position.distance(to: poses[1].position) >= elbowRoom - 0.02)
        }
    }

    @Test func promenadesHomeCounterclockwise() {
        let home = [pose(-0.5, -2.5, 0), pose(0.5, -2.5, 0), pose(2.5, -0.5, 270), pose(2.5, 0.5, 270),
                    pose(0.5, 2.5, 180), pose(-0.5, 2.5, 180), pose(-2.5, 0.5, 90), pose(-2.5, -0.5, 90)]
        // After "heads square thru 4", ready for a left allemande.
        let from = [pose(-0.5, 0.5, 270), pose(-0.5, -0.5, 270), pose(1.5, -0.5, 270), pose(1.5, 0.5, 270),
                    pose(0.5, -0.5, 90), pose(0.5, 0.5, 90), pose(-1.5, 0.5, 90), pose(-1.5, -0.5, 90)]
        for start in [from, home] {
            let motion = Motion.promenade(from: start, home: home)
            for (expected, actual) in zip(start + home, motion.poses(at: 0) + motion.poses(at: 1)) {
                #expect(expected.position.distance(to: actual.position) < 1e-9)
                #expect(sameDirection(expected.facing, actual.facing))
            }
            let count = Int(motion.beats * 12)
            let samples = (0...count).map { motion.poses(at: Double($0) / Double(count)) }
            for (a, b) in zip(samples, samples.dropFirst()) {
                for i in a.indices {
                    #expect(a[i].position.distance(to: b[i].position) < 0.35)
                    #expect(abs(b[i].facing - a[i].facing) < 45)
                    for j in a.indices where j > i { #expect(a[i].position.distance(to: a[j].position) > 0.6) }
                }
            }
        }
        // Starting at home, couple 1 is on the right side after a quarter of the way.
        let quarter = Motion.promenade(from: home, home: home).poses(at: 0.3)
        #expect(quarter[0].position.x > 0.8 && quarter[1].position.x > quarter[0].position.x)
    }

    @Test func smallSideStepKeepsFacing() {
        for place in [Point(1, 0), Point(0.5, 0.5), Point(0, -1)] {
            let motion = Motion.walk(from: [pose(0, 0, 0)], to: [Pose(position: place, facing: 0)])
            #expect(motion.poses(at: 0.5)[0].facing == 0)
        }
    }
}

@Suite struct TimelineTests {
    let home = [pose(0, 0, 0)], first = [pose(0, 2, 0)], second = [pose(0, 4, 0)]

    @Test func callsAreLinedUpAndHurried() {
        var timeline = Timeline(standing: home)
        #expect(timeline.poses(at: 5) == home)
        timeline.dance(to: first, title: "a", now: 10, secondsPerBeat: 0.5)
        let firstEnd = timeline.end
        timeline.dance(to: second, title: "b", now: 10.1, secondsPerBeat: 0.5)
        #expect(timeline.title(at: 10.2) == "a")
        #expect(timeline.title(at: firstEnd + 0.01) == "b")
        #expect(timeline.end - firstEnd < firstEnd - 10)
        #expect(timeline.poses(at: timeline.end) == second)
        #expect(timeline.title(at: timeline.end) == "")
    }

    @Test func undoDropsACallNobodyHasStarted() {
        var timeline = Timeline(standing: home)
        timeline.dance(to: first, title: "a", now: 0, secondsPerBeat: 0.5)
        let end = timeline.end
        timeline.dance(to: second, title: "b", now: 0.1, secondsPerBeat: 0.5)
        timeline.takeBack(to: first, now: 0.2, secondsPerBeat: 0.5)
        #expect(timeline.end == end)
        #expect(timeline.poses(at: 100) == first)
    }

    @Test func undoReturnsFromTheCurrentPlace() {
        var timeline = Timeline(standing: home)
        timeline.dance(to: first, title: "a", now: 0, secondsPerBeat: 0.5)
        let before = timeline.poses(at: 0.7)[0].position
        timeline.takeBack(to: home, now: 0.7, secondsPerBeat: 0.5)
        #expect(timeline.poses(at: 0.7)[0].position.distance(to: before) < 1e-9)
        #expect(timeline.poses(at: 100) == home)
    }
}
