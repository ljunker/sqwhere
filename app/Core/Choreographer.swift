// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Finds the animation for a call. Sd is always right: an animation is only used
/// if it takes everyone from where he is to where Sd wants him.
public struct Choreographer: Sendable {
    private let animations: Animations

    public init(animations: Animations) { self.animations = animations }

    /// The dancers are in the order 1B 1G 2B 2G ... Returns nil if no animation fits.
    public func motion(for call: String, from: [Pose], to: [Pose]) -> Motion? {
        ways(Action.steps(of: call)[...], from: from, to: to)
    }

    /// "Left allemande" or "right and left grand", and then a promenade home.
    public func wayHome(for call: String, from: [Pose], home: [Pose]) -> Motion {
        let name = Action.name(call), boys = stride(from: 0, to: from.count, by: 2)
        for (motion, end) in dance([name], from: from, to: nil) {
            // The formation alone does not tell who is the corner. She is in the couple on the left.
            let whom = name == "left allemande" ? { (boy: Int) in (boy + 7) % 8 } : { (boy: Int) in boy + 1 }
            let first = (0...6).map { motion.poses(at: min(Double($0) / 2 / motion.beats, 1)) }
            guard boys.allSatisfy({ boy in
                let distances = first.map { $0[boy].position.distance(to: $0[whom(boy)].position) }
                return distances[4] < 1.3 || distances.min()! < 1.05
            }) else { continue }
            return motion.followed(by: .promenade(from: end, home: home))
        }
        return .promenade(from: from, home: home)
    }

    private func ways(_ steps: ArraySlice<[String]>, from: [Pose], to: [Pose]) -> Motion? {
        guard let actions = steps.first else { return nil }
        let rest = steps.dropFirst()
        if rest.isEmpty, actions.allSatisfy(Action.isSimple) { return .walk(from: from, to: to) }
        if rest.isEmpty { return dance(actions, from: from, to: to).first?.motion }

        // Sd does not tell what is in between, so try what the animations suggest.
        for (motion, middle) in dance(actions, from: from, to: nil) {
            if let next = ways(rest, from: middle, to: to) { return motion.followed(by: next) }
        }
        return nil
    }

    // MARK: One step

    /// Some of the dancers in the roles of an animation.
    private struct Group {
        let animation: Animations.Animation
        /// Who takes the role of each of its dancers.
        let dancers: [Int]
        /// How the animation is turned, in degrees clockwise.
        let rotation: Double
        let cost: Double
        var members: UInt16 { dancers.reduce(0) { $0 | 1 << $1 } }
    }

    private func dance(_ actions: [String], from: [Pose], to: [Pose]?) -> [(motion: Motion, end: [Pose])] {
        guard from.count <= 8, from.count == to?.count ?? from.count else { return [] }

        func set(_ condition: (Int) -> Bool) -> UInt16 { from.indices.reduce(0) { condition($1) ? $0 | 1 << $1 : $0 } }
        let everyone = set { _ in true }
        var needs = [everyone]
        if let to {
            // If nobody seems to move, everyone comes back, as in "do-sa-do".
            let moving = set { from[$0] != to[$0] }, walking = set { !Self.isTrifle(from[$0], to[$0]) }
            needs = [moving == 0 ? everyone : moving]
            if walking != 0, walking != moving { needs.append(walking) }
        }
        // Pieces do not know what the others do, so whole animations are better if they fit well.
        let all = groups(actions.flatMap { animations[$0] }, from: from, to: to, penalty: 0)
            + groups(actions.flatMap { animations.pieces(of: $0) }, from: from, to: to, penalty: 0.1)
        for needed in needs {
            let ways = cover(needed, with: all).compactMap { cost, groups -> (cost: Double, motion: Motion, end: [Pose])? in
                let (motion, end) = Self.motion(groups, from: from, to: to)
                let closest = motion.closest
                let apart = closest < Self.elbowRoom ? motion.keepingApart(Self.elbowRoom) : motion
                guard apart.closest > 0.3 else { return nil }
                return (cost + 6 * max(Self.elbowRoom - closest, 0), apart, end)
            }
            if !ways.isEmpty { return ways.sorted { $0.cost < $1.cost }.map { ($0.motion, $0.end) } }
        }
        return []
    }

    /// Real dancers come closer than this, but on the screen, they would cover each other.
    private static let elbowRoom = 0.5

    /// The best way for every set of dancers.
    private func groups(_ animations: [Animations.Animation], from: [Pose], to: [Pose]?, penalty: Double) -> [Group] {
        var groups: [UInt16: Group] = [:]
        for animation in animations {
            for group in Self.groups(animation, from: from, to: to) where group.cost < groups[group.members]?.cost ?? .infinity {
                groups[group.members] = group
            }
        }
        return groups.sorted { $0.key < $1.key }.map { _, group in
            Group(animation: group.animation, dancers: group.dancers, rotation: group.rotation, cost: group.cost + penalty)
        }
    }

    /// Ways to split the dancers into groups, the best ones first.
    private func cover(_ needed: UInt16, with groups: [Group]) -> [(cost: Double, groups: [Group])] {
        let choices = groups.filter { $0.cost < Self.maximumCost * Double($0.dancers.count) }
        var found: [(cost: Double, groups: [Group])] = []
        func cover(_ covered: UInt16, _ chosen: [Group], _ cost: Double) {
            let open = needed & ~covered
            guard open != 0 else { return found.append((cost, chosen)) }
            let next: UInt16 = open & (~open + 1)
            for group in choices where group.members & next != 0 && group.members & covered == 0 {
                cover(covered | group.members, chosen + [group], cost + group.cost)
            }
        }
        cover(0, [], 0)
        return Array(found.sorted { $0.cost < $1.cost }.prefix(8))
    }

    /// Turning on the spot or making a little room needs no animation.
    private static func isTrifle(_ from: Pose, _ to: Pose) -> Bool {
        let distance = from.position.distance(to: to.position)
        return distance < 0.05 || (distance < 1.1 && abs(turn(from: from.facing, to: to.facing)) < 1)
    }

    private static let tolerance = 1.6
    /// For each dancer, at the beginning and at the end together.
    private static let maximumCost = 1.3

    private static func groups(_ animation: Animations.Animation, from: [Pose], to: [Pose]?) -> [Group] {
        let tracks = animation.dancers
        guard let first = tracks.first, tracks.count <= from.count else { return [] }
        var found: [Group] = []
        for lead in from.indices {
            let rotation = from[lead].facing - first.start.facing
            let starts = tracks.map { $0.start.position.turned(by: rotation) }
            let ends = tracks.map { $0.end.position.turned(by: rotation) }
            var dancers: [Int] = []

            func fits(_ dancer: Int, _ role: Int) -> Bool {
                guard !dancers.contains(dancer),
                      abs(turn(from: tracks[role].start.facing + rotation, to: from[dancer].facing)) < 20 else { return false }
                if let to, abs(turn(from: tracks[role].end.facing + rotation, to: to[dancer].facing)) > 20 { return false }
                return dancers.indices.allSatisfy { other in
                    let start = from[dancer].position - from[dancers[other]].position
                    guard start.distance(to: starts[role] - starts[other]) < tolerance else { return false }
                    guard let to else { return true }
                    let end = to[dancer].position - to[dancers[other]].position
                    return end.distance(to: ends[role] - ends[other]) < tolerance
                }
            }
            func assign(_ role: Int) {
                guard role < tracks.count else {
                    var cost = spread(dancers, from, starts)
                    if let to { cost += spread(dancers, to, ends) }
                    cost += 0.05 * Double(zip(dancers, tracks).count { ($0 % 2 == 0) != ($1.role == .boy) })
                    // Rounded, so that both halves of the square prefer the same.
                    cost = (cost * 1e6).rounded() / 1e6
                    return found.append(Group(animation: animation, dancers: dancers, rotation: rotation, cost: cost))
                }
                for dancer in role == 0 ? [lead] : Array(from.indices) where fits(dancer, role) {
                    dancers.append(dancer)
                    assign(role + 1)
                    dancers.removeLast()
                }
            }
            assign(0)
        }
        return found
    }

    /// How far the dancers are from the animation's places, after moving it to them.
    private static func spread(_ dancers: [Int], _ poses: [Pose], _ places: [Point]) -> Double {
        let gaps = zip(dancers, places).map { poses[$0].position - $1 }
        let center = gaps.reduce(.zero, +) / Double(gaps.count)
        return gaps.reduce(0) { $0 + $1.distance(to: center) }
    }

    private static func motion(_ groups: [Group], from: [Pose], to: [Pose]?) -> (motion: Motion, end: [Pose]) {
        let beats = max(groups.map(\.animation.beats).max() ?? 0, 1)
        let count = Int((beats * 12).rounded(.up))
        let times = (0...count).map { beats * Double($0) / Double(count) }
        var ends = to ?? from
        var tracks = from.indices.map { i in
            // Whoever is in no group.
            let rotation = turn(from: from[i].facing, to: ends[i].facing)
            return times.map { time in
                let t = smoothstep(0, 1, time / beats)
                return Pose(position: mix(from[i].position, ends[i].position, t), facing: from[i].facing + rotation * t)
            }
        }
        // Whoever has nothing to do is ready to take hands.
        var hands = tracks.map { track in
            Array(repeating: track.last! == track[0] ? Hands.both : [], count: times.count)
        }
        for group in groups {
            let roles = group.animation.dancers
            let turned = roles.map { $0.poses(at: times).map { Pose(position: $0.position.turned(by: group.rotation), facing: $0.facing + group.rotation) } }
            func center(_ poses: [Pose], _ index: Int) -> Point {
                zip(group.dancers, turned).reduce(.zero) { $0 + poses[$1.0].position - $1.1[index].position } / Double(roles.count)
            }
            let startCenter = center(from, 0)
            let endCenter = to.map { center($0, count) } ?? startCenter
            for (role, dancer) in group.dancers.enumerated() {
                let way = turned[role]
                hands[dancer] = roles[role].hands(at: times)
                if to == nil {
                    ends[dancer] = Pose(position: way[count].position + endCenter, facing: way[count].facing)
                }
                // The formations differ a little from Sd's. Whoever walks makes up for it at the
                // beginning and at the end.
                let startGap = from[dancer].position - way[0].position - startCenter
                let endGap = ends[dancer].position - way[count].position - endCenter
                let startTurn = turn(from: way[0].facing, to: from[dancer].facing)
                let endTurn = turn(from: way[count].facing, to: ends[dancer].facing)
                let own = roles[role].beats > 0 ? roles[role].beats : beats
                let ease = min(2.5, own / 2)
                let begin = from[dancer].facing - way[0].facing - startTurn   // Whole turns.
                tracks[dancer] = times.indices.map { k in
                    let time = times[k]
                    let early = 1 - smoothstep(0, ease, time), late = smoothstep(own - ease, own, time)
                    return Pose(position: way[k].position + mix(startCenter, endCenter, smoothstep(0, 1, time / beats))
                                    + startGap * early + endGap * late,
                                facing: way[k].facing + begin + startTurn * early + endTurn * late)
                }
            }
        }
        return (Motion(tracks: tracks, hands: hands, beats: beats), ends)
    }
}

private extension Point {
    /// In degrees clockwise.
    func turned(by degrees: Double) -> Point {
        let c = cos(degrees * .pi / 180), s = sin(degrees * .pi / 180)
        return Point(x * c + y * s, y * c - x * s)
    }
}
