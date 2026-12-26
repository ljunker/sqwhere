// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

public enum Hand: Sendable, Hashable {
    case left, right
}

/// Two dancers holding hands. They are numbered as in `Timeline.poses(at:)`.
public struct Handhold: Sendable, Hashable {
    public let first: Int
    public let firstHand: Hand
    public let second: Int
    public let secondHand: Hand
}

/// The hands a dancer has ready for others.
struct Hands: OptionSet, Sendable {
    let rawValue: UInt8

    static let left = Hands(rawValue: 1), right = Hands(rawValue: 2), both: Hands = [.left, .right]
    /// Keeps holding on to the same dancer.
    static let grip = Hands(rawValue: 4)
    /// Holds nobody but the dancer to trade places with, and also reaches forward.
    static let trading = Hands(rawValue: 8)

    init(rawValue: UInt8) { self.rawValue = rawValue }
    init(_ hand: Hand) { self = hand == .left ? .left : .right }

    /// The names in the files of Taminations.
    init?(name: String) {
        switch name {
        case "none", "nohands": self = []
        case "left": self = .left
        case "right": self = .right
        case "both": self = .both
        case "gripleft": self = [.left, .grip]
        case "gripright": self = [.right, .grip]
        case "gripboth": self = [.both, .grip]
        default: return nil
        }
    }

    var mirrored: Hands {
        var hands = intersection([.grip, .trading])
        if contains(.left) { hands.insert(.right) }
        if contains(.right) { hands.insert(.left) }
        return hands
    }
}

/// Finds out who holds hands, by the rules of Taminations: whoever is close enough
/// and roughly at the side of a free hand.
struct HandFinder {
    /// Whom each dancer grips with the left and with the right hand.
    private var grips: [[Hand: Int]] = []
    private var partners: [Int?] = []

    /// Dancers at rest join hands with everyone beside them.
    static func atRest(_ poses: [Pose]) -> [Handhold] {
        var finder = HandFinder()
        return finder.holds(poses, hands: poses.map { _ in .both })
    }

    /// To be called for one moment after the other, because of the grips. `partners` are
    /// needed for `trading` hands.
    mutating func holds(_ poses: [Pose], hands: [Hands], partners: [Int?]? = nil) -> [Handhold] {
        self.partners = partners ?? poses.map { _ in nil }
        if grips.count != poses.count { grips = poses.map { _ in [:] } }
        for i in poses.indices {
            grips[i] = grips[i].filter { hands[i].isSuperset(of: [.grip, Hands($0.key)]) }
        }

        var choices: [(cost: Double, hold: Handhold)] = []
        for i in poses.indices {
            for j in poses.indices where j > i {
                let way = poses[j].position - poses[i].position, distance = way.length
                guard distance < Self.reach, distance > 1e-6 else { continue }
                for firstHand in [Hand.right, .left] {
                    guard let first = cost(i, firstHand, to: j, way, distance, poses, hands) else { continue }
                    for secondHand in [Hand.right, .left] {
                        guard let second = cost(j, secondHand, to: i, -way, distance, poses, hands),
                              first + second <= (reachesForward(hands[i]) && reachesForward(hands[j]) ? 2 : 1.2) else { continue }
                        choices.append((first + second, Handhold(first: i, firstHand: firstHand, second: j, secondHand: secondHand)))
                    }
                }
            }
        }

        var used = poses.map { _ in Hands() }, holds: [Handhold] = []
        for (_, hold) in choices.sorted(by: { $0.cost < $1.cost }) {
            let first = Hands(hold.firstHand), second = Hands(hold.secondHand)
            guard !used[hold.first].contains(first), !used[hold.second].contains(second) else { continue }
            // Nobody reaches through someone else.
            let middle = (poses[hold.first].position + poses[hold.second].position) / 2
            guard !poses.indices.contains(where: {
                $0 != hold.first && $0 != hold.second && poses[$0].position.distance(to: middle) < 0.25
            }) else { continue }

            used[hold.first].insert(first)
            used[hold.second].insert(second)
            if hands[hold.first].contains(.grip) { grips[hold.first][hold.firstHand] = hold.second }
            if hands[hold.second].contains(.grip) { grips[hold.second][hold.secondHand] = hold.first }
            holds.append(hold)
        }
        return holds
    }

    /// Whoever holds on with both hands circles. In a ring of four, the neighbors are half in
    /// front, which is too much for Taminations.
    private func reachesForward(_ hands: Hands) -> Bool {
        hands.contains(.trading) || hands.isSuperset(of: [.both, .grip])
    }

    /// Longer arms look odd, even if someone holds on.
    private static let reach = 1.5

    /// How well a dancer reaches another one with this hand, nil if not at all.
    private func cost(_ dancer: Int, _ hand: Hand, to other: Int, _ way: Point, _ distance: Double,
                      _ poses: [Pose], _ hands: [Hands]) -> Double? {
        guard hands[dancer].contains(Hands(hand)) else { return nil }
        if hands[dancer].contains(.trading) { return partners[dancer] == other && distance < 1.3 ? 0 : nil }
        if let gripped = grips[dancer][hand] { return gripped == other ? 0 : nil }
        let far = distance > 1 ? (distance - 1) * 4 + 0.2 : distance * 0.2
        guard far < 1 else { return nil }
        let side = poses[dancer].facing + (hand == .right ? 90 : -90)
        let angle = abs(turn(from: side, to: way.heading)) * .pi / 180
        let cost = far + 0.8 * min(angle, .pi / 6) + max(angle - .pi / 6, 0)
        // Rounded, so that both halves of the square prefer the same.
        return cost < 1 ? (cost * 1e6).rounded() / 1e6 : nil
    }
}
