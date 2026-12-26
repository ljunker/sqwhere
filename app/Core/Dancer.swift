// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

public enum Role: Sendable, Hashable {
    case boy, girl
}

/// A place on the floor, seen from above. The caller stands at the bottom edge
/// (negative y). One unit is the distance between two dancers side by side.
public typealias Point = SIMD2<Double>

public struct Pose: Sendable, Hashable {
    public var position: Point
    /// Degrees clockwise; 0 faces away from the caller.
    public var facing: Double

    public init(position: Point, facing: Double) {
        self.position = position
        self.facing = facing
    }
}

extension Pose {
    /// Where the arm begins, for a dancer of this width.
    public func shoulder(_ hand: Hand, width: Double) -> Point {
        position + Point(facing: facing).left * (hand == .left ? width / 2 : -width / 2)
    }
}

public struct Dancer: Sendable, Hashable {
    public var couple: Int
    public var role: Role
    public var pose: Pose

    public init(couple: Int, role: Role, pose: Pose) {
        self.couple = couple
        self.role = role
        self.pose = pose
    }
}

extension Point {
    var length: Double { (x * x + y * y).squareRoot() }
    /// Counterclockwise from the positive x axis, in radians.
    var angle: Double { atan2(y, x) }
    /// A quarter turn counterclockwise.
    var left: Point { Point(-y, x) }

    func dot(_ other: Point) -> Double { x * other.x + y * other.y }
    func distance(to other: Point) -> Double { (self - other).length }

    /// The unit vector for a facing direction.
    init(facing degrees: Double) {
        self.init(sin(degrees * .pi / 180), cos(degrees * .pi / 180))
    }

    /// The facing direction of this vector.
    var heading: Double { atan2(x, y) * 180 / .pi }
}

/// The shortest turn from one facing direction to another, in degrees clockwise.
/// An about-turn goes to the left.
func turn(from: Double, to: Double) -> Double {
    var delta = (to - from).truncatingRemainder(dividingBy: 360)
    if delta > 179.5 { delta -= 360 }
    if delta <= -180.5 { delta += 360 }
    return delta
}

func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
func mix(_ a: Point, _ b: Point, _ t: Double) -> Point { a + (b - a) * t }

/// Rises smoothly from 0 at `low` to 1 at `high`.
func smoothstep(_ low: Double, _ high: Double, _ x: Double) -> Double {
    let t = min(max((x - low) / (high - low), 0), 1)
    return t * t * (3 - 2 * t)
}

extension [Pose] {
    /// Sd puts lines and waves back to back as close as dancers side by side. Real
    /// dancers, and those of Taminations, need twice the room to turn.
    var withRoomBetweenLines: [Pose] {
        for (across, along) in [(\Point.x, \Point.y), (\Point.y, \Point.x)] {
            let isTwoLines = count == 8 && allSatisfy { pose in
                abs(abs(pose.position[keyPath: across]) - 0.5) < 0.01
                    && abs(Point(facing: pose.facing)[keyPath: along]) < 0.01
                    && [0.5, 1.5].contains { abs(abs(pose.position[keyPath: along]) - $0) < 0.01 }
            }
            guard isTwoLines else { continue }
            return map { pose in
                var pose = pose
                pose.position[keyPath: across] *= 2
                return pose
            }
        }
        return self
    }
}
