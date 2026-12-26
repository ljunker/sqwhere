// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// How all dancers get from one formation to the next.
public struct Motion: Sendable {
    /// For each dancer, poses at equal intervals from the start to the end.
    /// Facing directions are continuous, so they may leave the range 0..<360.
    let tracks: [[Pose]]
    /// The hands each dancer has ready for others, at the same moments.
    let hands: [[Hands]]
    public let beats: Double

    /// Without `hands`, only those who stand still have theirs ready.
    init(tracks: [[Pose]], hands: [[Hands]]? = nil, beats: Double) {
        self.tracks = tracks
        self.hands = hands ?? tracks.map { track in
            Array(repeating: track.allSatisfy { $0 == track[0] } ? .both : [], count: track.count)
        }
        self.beats = beats
    }

    /// `progress` runs from 0 to 1.
    public func poses(at progress: Double) -> [Pose] {
        tracks.map { track in
            let place = min(max(progress, 0), 1) * Double(track.count - 1)
            let index = min(Int(place), track.count - 2)
            let a = track[index], b = track[index + 1], t = place - Double(index)
            return Pose(position: mix(a.position, b.position, t), facing: mix(a.facing, b.facing, t))
        }
    }

    /// The index of the moment closest to `progress`.
    func moment(at progress: Double) -> Int {
        let last = tracks[0].count - 1
        return min(max(Int((progress * Double(last)).rounded()), 0), last)
    }

    /// Who holds hands, for each moment.
    var handholds: [[Handhold]] {
        var finder = HandFinder(), partners: [Int?] = tracks.map { _ in nil }
        return (tracks.first ?? []).indices.map { k in
            for i in tracks.indices {
                let isTrading = hands[i][k].contains(.trading)
                if !isTrading { partners[i] = nil } else if partners[i] == nil { partners[i] = partner(of: i, from: k) }
            }
            return finder.holds(tracks.map { $0[k] }, hands: hands.map { $0[k] }, partners: partners)
        }
    }

    /// Who comes to this dancer's place while they are `trading`.
    private func partner(of dancer: Int, from start: Int) -> Int? {
        let end = hands[dancer][start...].firstIndex { !$0.contains(.trading) } ?? hands[dancer].count - 1
        let place = tracks[dancer][start].position
        return tracks.indices.filter { $0 != dancer }.min {
            tracks[$0][end].position.distance(to: place) < tracks[$1][end].position.distance(to: place)
        }
    }

    /// Everyone glides straight to the new place. For undo and reset.
    public static func glide(from: [Pose], to: [Pose], beats: Double = 1.5) -> Motion {
        let steps = 24
        return Motion(tracks: zip(from, to).map { from, to in
            let rotation = turn(from: from.facing, to: to.facing)
            return (0...steps).map { step in
                let t = smoothstep(0, 1, Double(step) / Double(steps))
                return Pose(position: mix(from.position, to.position, t),
                            facing: from.facing + rotation * t)
            }
        }, beats: beats)
    }

    /// Everyone walks. Sd only knows where dancers start and end, so these
    /// paths are plausible, but not how the call is really danced.
    public static func walk(from: [Pose], to: [Pose]) -> Motion {
        let routes = zip(from, to).map(Route.init)
        var paths = routes.map(\.points)
        passRightShoulders(&paths, isMoving: routes.map(\.isMoving))

        let longest = paths.map { path in
            zip(path, path.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
        }.max() ?? 0
        return Motion(tracks: zip(routes, paths).map { $0.poses(along: $1) },
                      beats: min(max((1.6 * longest + 0.8).rounded(.up), 3), 8))
    }
}

extension Motion {
    /// The smallest distance between any two dancers on their way.
    var closest: Double {
        var closest = Double.infinity
        for i in tracks.indices {
            for j in tracks.indices where j > i {
                for (a, b) in zip(tracks[i], tracks[j]) { closest = min(closest, a.position.distance(to: b.position)) }
            }
        }
        return closest
    }

    /// Whoever comes too close to someone else steps aside a little.
    func keepingApart(_ room: Double) -> Motion {
        var paths = tracks.map { $0.map(\.position) }
        passRightShoulders(&paths, isMoving: paths.map { path in path.contains { $0.distance(to: path[0]) > 0.05 } }, room: room)
        return Motion(tracks: zip(tracks, paths).map { track, path in
            zip(track, path).map { Pose(position: $1, facing: $0.facing) }
        }, hands: hands, beats: beats)
    }

    /// The couples promenade home, counterclockwise with the boys on the inside.
    /// Expects the dancers of a resolved square in the order 1B 1G 2B 2G ...
    static func promenade(from: [Pose], home: [Pose]) -> Motion {
        let boys = stride(from: 0, to: home.count - 1, by: 2)
        guard from.count == home.count, home.count >= 2 else { return walk(from: from, to: home) }

        // How far the boys still have to go, as the average on the circle.
        let ways = boys.map { from[$0].position.angle - home[$0].position.angle }
        let sum = ways.reduce(Point.zero) { $0 + Point(cos($1), sin($1)) }
        var way = sum.length > 1e-6 ? -atan2(sum.y, sum.x) : 0
        if way < 0.1 { way += 2 * .pi }
        // Forming couples takes a part of the way.
        let promenade = max(way - .pi / 4, 0)

        func ring(_ remaining: Double) -> [Pose] {
            home.indices.map { i in
                let couple = home[i - i % 2].position + home[i - i % 2 + 1].position
                let angle = couple.angle - remaining
                let radius = i % 2 == 0 ? 1.6 : 2.6
                return Pose(position: Point(cos(angle), sin(angle)) * radius, facing: -angle * 180 / .pi)
            }
        }
        let start = walk(from: from, to: ring(promenade)), end = walk(from: ring(0), to: home)
        let middle = Motion(tracks: (0...steps).map { ring(promenade * (1 - time($0))) }.transposed,
                            hands: home.map { _ in (0...steps).map { _ in .both } },
                            beats: promenade / (2 * .pi) * 16)
        return start.followed(by: middle).followed(by: end)
    }

    func followed(by next: Motion) -> Motion {
        guard next.beats > 0 else { return self }
        let total = beats + next.beats, count = Int((total * 12).rounded(.up))
        let moments = (0...count).map { step -> (motion: Motion, progress: Double) in
            let beat = total * Double(step) / Double(count)
            return beat < beats ? (self, beat / beats) : (next, (beat - beats) / next.beats)
        }
        let samples = moments.map { $0.motion.poses(at: $0.progress) }
        // Facing directions stay continuous where the two meet.
        return Motion(tracks: samples.transposed.map { track in
            var facing = track[0].facing
            return track.map { pose in
                facing += turn(from: facing, to: pose.facing)
                return Pose(position: pose.position, facing: facing)
            }
        }, hands: tracks.indices.map { i in
            moments.map { $0.motion.hands[i][$0.motion.moment(at: $0.progress)] }
        }, beats: total)
    }
}

private extension Array where Element == [Pose] {
    var transposed: [[Pose]] { (first ?? []).indices.map { i in map { $0[i] } } }
}

private let steps = 96
private func time(_ step: Int) -> Double { Double(step) / Double(steps) }

/// One dancer's way, not yet aware of the others.
private struct Route {
    let from: Pose
    let to: Pose
    let points: [Point]
    let isMoving: Bool
    /// Keeps facing the same way while stepping aside or backing up, or turns in place.
    private let isShuffle: Bool
    /// The way begins or ends against the facing direction, which takes an about-turn.
    private let turnsAtStart: Bool
    private let turnsAtEnd: Bool

    init(_ from: Pose, _ to: Pose) {
        self.from = from
        self.to = to
        let way = to.position - from.position
        let distance = way.length
        isMoving = distance > 0.05

        let startAngle = isMoving ? abs(turn(from: from.facing, to: way.heading)) : 0
        let endAngle = isMoving ? abs(turn(from: way.heading, to: to.facing)) : 0
        let rotation = turn(from: from.facing, to: to.facing)
        turnsAtStart = startAngle > 125
        turnsAtEnd = endAngle > 125
        isShuffle = !isMoving || (abs(rotation) < 1 && distance < 1.1)

        // A Bézier curve that leaves and arrives in the facing direction. The
        // handles approximate a circular arc for the given total turn.
        let leaving = isShuffle || turnsAtStart ? way / max(distance, 1e-9) : Point(facing: from.facing)
        let arriving = isShuffle || turnsAtEnd ? way / max(distance, 1e-9) : Point(facing: to.facing)
        let bend = abs(turn(from: leaving.heading, to: arriving.heading)) * .pi / 180
        let handle = bend < 0.01 ? distance / 3 : min(distance * 2 / 3 * tan(bend / 4) / sin(bend / 2), 1.2)
        let a = from.position, d = to.position
        let b = a + leaving * handle, c = d - arriving * handle
        points = evenlySpaced((0...steps).map { step in
            let t = time(step)
            return mix(mix(mix(a, b, t), mix(b, c, t), t), mix(mix(b, c, t), mix(c, d, t), t), t)
        })
    }

    func poses(along path: [Point]) -> [Pose] {
        guard !isShuffle else {
            let rotation = turn(from: from.facing, to: to.facing)
            return path.enumerated().map { step, point in
                Pose(position: point, facing: from.facing + rotation * smoothstep(0, 1, time(step)))
            }
        }

        // Look where you are going, except near both ends.
        var headings: [Double] = []
        for step in 0...steps {
            let direction = path[min(step + 1, steps)] - path[max(step - 1, 0)]
            let previous = headings.last ?? from.facing
            headings.append(direction.length > 1e-6
                            ? previous + turn(from: previous, to: direction.heading) : previous)
        }
        let end = headings[steps] + turn(from: headings[steps], to: to.facing)
        let startTurn = turnsAtStart ? 0.35 : 0.2, endTurn = turnsAtEnd ? 0.35 : 0.2
        let facings = headings.enumerated().map { step, heading in
            let t = time(step)
            return mix(mix(from.facing, heading, smoothstep(0, startTurn, t)), end, smoothstep(1 - endTurn, 1, t))
        }
        return zip(path, smoothed(smoothed(facings))).map { Pose(position: $0, facing: $1) }
    }
}

/// Nobody spins around in an instant, even where a path has a sharp corner.
/// Leaves both ends as they are.
private func smoothed(_ facings: [Double]) -> [Double] {
    facings.indices.map { step in
        let width = min(step, facings.count - 1 - step, 8)
        return facings[(step - width)...(step + width)].reduce(0, +) / Double(2 * width + 1)
    }
}

/// Moves points along their curve so that dancers walk at an even pace, with a
/// soft start and stop.
private func evenlySpaced(_ curve: [Point]) -> [Point] {
    var lengths = [0.0]
    for (a, b) in zip(curve, curve.dropFirst()) { lengths.append(lengths.last! + a.distance(to: b)) }
    guard let total = lengths.last, total > 1e-9 else { return curve }

    var segment = 0
    return (0...steps).map { step in
        let t = time(step)
        let target = total * mix(t, smoothstep(0, 1, t), 0.6)
        while segment < curve.count - 2 && lengths[segment + 1] < target { segment += 1 }
        let length = lengths[segment + 1] - lengths[segment]
        return mix(curve[segment], curve[segment + 1],
                   length > 0 ? min((target - lengths[segment]) / length, 1) : 0)
    }
}

/// Dancers keep at least this distance, unless they already start or end closer.
let elbowRoom = 0.7

/// Bends paths where two dancers would collide. Dancers who meet pass right
/// shoulders, so each of them moves to the left. All pairs are treated alike,
/// which preserves the symmetry of the square.
private func passRightShoulders(_ paths: inout [[Point]], isMoving: [Bool], room elbowRoom: Double = elbowRoom) {
    let steps = paths[0].count - 1
    func time(_ step: Int) -> Double { Double(step) / Double(steps) }
    let ease = (0...steps).map { smoothstep(0, 0.2, time($0)) * smoothstep(0, 0.2, 1 - time($0)) }

    // Once a pair has settled on a side, it sticks to it.
    var sides: [[Point?]] = Array(repeating: Array(repeating: nil, count: paths.count), count: paths.count)

    // Usually done after a few rounds. Crowded calls such as right and left thru need many.
    for _ in 0..<300 {
        var shifts = paths.map { $0.map { _ in Point.zero } }
        var isClear = true
        for i in paths.indices {
            for j in paths.indices where j > i {
                // Rounded, so that both halves of the square find the same closest step.
                let distances = zip(paths[i], paths[j]).map { ($0.distance(to: $1) * 1e6).rounded() / 1e6 }
                let room = min(elbowRoom, distances[0], distances[steps])
                let step = (1..<steps).min { distances[$0] < distances[$1] }!
                guard distances[step] < room - 0.01 else { continue }
                isClear = false

                let apart = paths[i][step] - paths[j][step]
                let approach = (paths[i][step + 1] - paths[i][step - 1]) - (paths[j][step + 1] - paths[j][step - 1])
                let push: Point
                if approach.length > 0.002 {
                    var side = approach.left / approach.length
                    if let previous = sides[i][j] {
                        if side.dot(previous) < 0 { side = -side }
                    } else if apart.dot(side) < -room / 2 {
                        // Who already passes left shoulders by a good margin keeps doing so.
                        side = -side
                    }
                    sides[i][j] = side
                    push = side * (room - apart.dot(side))
                } else {
                    // Side by side. If they share one spot, each stays on the side he came from.
                    let outward = apart.length > 0.05 ? apart : paths[i][0] - paths[j][0]
                    push = outward * (room / outward.length) - apart
                }

                // Who has nowhere to go still makes a little room.
                let share = isMoving[i] == isMoving[j] ? 0.5 : isMoving[i] ? 0.8 : 0.2
                for k in 1..<steps {
                    let away = (time(k) - time(step)) / 0.18
                    let weight = exp(-away * away) * min(ease[k] / ease[step], 1) * 0.6
                    shifts[i][k] += push * weight * share
                    shifts[j][k] -= push * weight * (1 - share)
                }
            }
        }
        if isClear { return }
        for i in paths.indices {
            for k in 1..<steps { paths[i][k] += shifts[i][k] }
        }
    }
}
