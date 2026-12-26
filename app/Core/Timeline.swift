// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// What the dancers do and when. Calls may arrive while the square is still
/// dancing; they are lined up. Times are in seconds on any common clock.
public struct Timeline: Sendable {
    struct Step: Sendable {
        let motion: Motion
        let title: String
        let start: Double
        let end: Double
        let handholds: [[Handhold]]
        /// Who held hands before.
        let handholdsBefore: [Handhold]
    }

    private(set) var steps: [Step] = []
    /// Where everyone stands once all steps are danced.
    public private(set) var destination: [Pose] {
        didSet { handholdsAtRest = HandFinder.atRest(destination) }
    }
    private var handholdsAtRest: [Handhold]

    public init(standing: [Pose]) {
        destination = standing
        handholdsAtRest = HandFinder.atRest(standing)
    }

    public var end: Double { steps.last?.end ?? -.infinity }

    /// Adds a call, danced on the shortest way unless there is a `motion` for it. The
    /// longer the queue, the faster the square dances it.
    public mutating func dance(to poses: [Pose], title: String, motion: Motion? = nil,
                               now: Double, secondsPerBeat: Double) {
        steps.removeAll { $0.end <= now }
        let hurry = min(1 + 0.25 * Double(steps.count), 2)
        append(motion ?? .walk(from: destination, to: poses), title, start: max(now, end), secondsPerBeat: secondsPerBeat / hurry)
        destination = poses
    }

    /// Takes back the latest call: drops it if nobody has started it yet,
    /// otherwise brings everyone from where they are now to `poses`.
    public mutating func takeBack(to poses: [Pose], now: Double, secondsPerBeat: Double) {
        if steps.count > 1, steps[steps.count - 1].start > now {
            steps.removeLast()
            destination = poses
        } else {
            glide(to: poses, now: now, secondsPerBeat: secondsPerBeat)
        }
    }

    /// Drops everything and brings everyone directly to `poses`.
    public mutating func glide(to poses: [Pose], now: Double, secondsPerBeat: Double) {
        let current = self.poses(at: now)
        steps = []
        append(.glide(from: current, to: poses), "", start: now, secondsPerBeat: secondsPerBeat)
        destination = poses
    }

    /// Drops everything. Whoever looks now sees everyone at `poses`.
    public mutating func jump(to poses: [Pose]) {
        steps = []
        destination = poses
    }

    private mutating func append(_ motion: Motion, _ title: String, start: Double, secondsPerBeat: Double) {
        steps.append(Step(motion: motion, title: title, start: start,
                          end: start + motion.beats * secondsPerBeat,
                          handholds: motion.handholds,
                          handholdsBefore: HandFinder.atRest(motion.poses(at: 0))))
    }

    public func poses(at now: Double) -> [Pose] {
        guard let step = step(at: now) else { return destination }
        return step.motion.poses(at: (now - step.start) / (step.end - step.start))
    }

    /// Who holds hands, and how firmly: they join and part smoothly, from 0 to 1.
    public func handholds(at now: Double) -> [(hold: Handhold, strength: Double)] {
        guard step(at: now) != nil else { return handholdsAtRest.map { ($0, 1) } }
        let samples = 9
        var counts: [Handhold: Int] = [:]
        for sample in 0..<samples {
            let offset = Self.fade * (2 * Double(sample) / Double(samples - 1) - 1)
            for hold in currentHandholds(at: now + offset) { counts[hold, default: 0] += 1 }
        }
        return counts.map { ($0.key, Double($0.value) / Double(samples)) }
    }

    /// Joining or parting takes twice this time, in seconds.
    private static let fade = 0.1

    private func currentHandholds(at time: Double) -> [Handhold] {
        // Everyone is at rest a little longer, so that nothing jumps at the start and at the end.
        guard let first = steps.first, time < end - Self.fade, let step = step(at: time) else { return handholdsAtRest }
        if time <= first.start + Self.fade { return first.handholdsBefore }
        return step.handholds[step.motion.moment(at: (time - step.start) / (step.end - step.start))]
    }

    /// The call being danced, empty if there is none.
    public func title(at now: Double) -> String { step(at: now)?.title ?? "" }

    private func step(at now: Double) -> Step? { steps.first { now < $0.end } }
}
