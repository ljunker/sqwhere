// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// The animations of Taminations by Brad Christie, see third_party/taminations.
public struct Animations: Sendable {
    /// One way to dance one call, from one formation.
    struct Animation: Sendable {
        let title: String
        let dancers: [Track]
        let beats: Double

        /// Dancers who only trade places among themselves, such as each couple in "boys run".
        /// They can do the same without the others. Whoever stands still is left out.
        var pieces: [Animation] {
            var piece = Array(dancers.indices)   // The number of the piece each dancer belongs to.
            for (i, dancer) in dancers.enumerated() {
                guard let next = dancers.firstIndex(where: { $0.start.position.distance(to: dancer.end.position) < 0.3 }) else { return [] }
                let merged = piece[next]
                for j in piece.indices where piece[j] == merged { piece[j] = piece[i] }
            }
            let members = Dictionary(grouping: dancers.indices, by: { piece[$0] }).sorted { $0.key < $1.key }.map(\.value)
            guard members.count > 1 else { return [] }
            return members.filter { $0.contains { dancers[$0].beats > 0 } }.map { members in
                Animation(title: title, dancers: members.map { dancers[$0] }, beats: members.map { dancers[$0].beats }.max()!)
            }
        }
    }

    /// What one of the dancers does.
    struct Track: Sendable {
        let role: Role
        let start: Pose
        let end: Pose
        let beats: Double
        private let movements: [Movement]

        /// The same in twice the space. Some formations are drawn at half the size to fit on the screen.
        fileprivate var doubled: Track {
            Track(role: role, start: Pose(position: start.position * 2, facing: start.facing),
                  movements: movements.map(\.doubled))
        }

        fileprivate init(role: Role, start: Pose, movements: [Movement]) {
            self.role = role
            self.start = start
            self.movements = movements
            beats = movements.reduce(0) { $0 + $1.beats }
            end = movements.reduce(start) { $1.pose(at: 1, from: $0) }
        }

        /// The hands the dancer has ready at these times, both of them before and after dancing.
        func hands(at times: [Double]) -> [Hands] {
            times.map { time in
                var end = 0.0
                return movements.first { end += $0.beats; return time < end }?.hands ?? .both
            }
        }

        /// Where the dancer is at these times, which are in beats and in ascending order.
        func poses(at times: [Double]) -> [Pose] {
            var poses: [Pose] = [], begin = start, beginTime = 0.0, rest = movements[...]
            for time in times {
                while let movement = rest.first, time >= beginTime + movement.beats {
                    begin = movement.pose(at: 1, from: begin)
                    beginTime += movement.beats
                    rest.removeFirst()
                }
                var pose = rest.first.map { $0.pose(at: (time - beginTime) / $0.beats, from: begin) } ?? begin
                // Facing directions have to stay continuous.
                let previous = poses.last?.facing ?? start.facing
                pose.facing = previous + turn(from: previous, to: pose.facing)
                poses.append(pose)
            }
            return poses
        }
    }

    private var byCall: [String: [Animation]] = [:]
    private var piecesByCall: [String: [Animation]] = [:]

    var count: Int { byCall.values.reduce(0) { $0 + $1.count } }

    /// Animations of the same action, no matter which dancers do it.
    subscript(action: String) -> [Animation] { byCall[action] ?? [] }
    func pieces(of action: String) -> [Animation] { piecesByCall[action] ?? [] }

    /// Reads moves.xml, formations.xml and the calls in the folders next to them.
    public init(folder: URL) throws {
        var moves: [String: [Movement]] = [:]
        for path in try Element(contentsOf: folder.appending(path: "moves.xml")).children(named: "path") {
            moves[path["name"]] = try Movement.list(path, moves)
        }
        var formations: [String: Element] = [:]
        for formation in try Element(contentsOf: folder.appending(path: "formations.xml")).children(named: "formation") {
            formations[formation["name"]] = formation
        }
        for level in ["ms", "plus"] {
            let files = try FileManager.default.contentsOfDirectory(at: folder.appending(path: level),
                                                                    includingPropertiesForKeys: nil)
            // In a fixed order, so that a tie always has the same winner.
            for file in files.sorted(by: { $0.path < $1.path }) where file.pathExtension == "xml" {
                for tam in try Element(contentsOf: file).children(named: "tam") {
                    guard let formation = tam.children(named: "formation").first ?? formations[tam["formation"]] else {
                        throw FormatError(reason: "\(file.lastPathComponent): no formation “\(tam["formation"])”")
                    }
                    if let animation = try Self.animation(tam, formation, moves) {
                        let action = Action.name(tam["title"])
                        byCall[action, default: []].append(animation)
                        piecesByCall[action, default: []] += animation.pieces
                    }
                }
            }
        }
    }

    private static func animation(_ tam: Element, _ formation: Element, _ moves: [String: [Movement]]) throws -> Animation? {
        let dancers = formation.children(named: "dancer"), paths = tam.children(named: "path")
        // Phantoms only appear in teaching examples.
        guard dancers.allSatisfy({ ["boy", "girl"].contains($0["gender"]) }), dancers.count == paths.count else { return nil }

        // Usually, only half of the dancers are given. The others do the same on the opposite side.
        let isBoxTheGnat = Action.name(tam["title"]) == "box the gnat"
        let isWhole = tam["asymmetric"] == "true" || formation["asymmetric"] == "true"
        var tracks: [Track] = []
        for (dancer, path) in zip(dancers, paths) {
            var movements = try Movement.list(path, moves)
            // Taminations gives one of them the left hand here, and nobody holds hands.
            if isBoxTheGnat { for i in movements.indices { movements[i].hands = [.right, .trading] } }
            for turn in isWhole ? [0.0] : [0, 180] {
                let place = Point(try dancer.number("x"), try dancer.number("y")) * (turn == 0 ? 0.5 : -0.5)
                tracks.append(Track(role: dancer["gender"] == "girl" ? .girl : .boy,
                                    start: Pose(position: place, facing: 90 - (try dancer.number("angle")) - turn),
                                    movements: movements))
            }
        }
        guard tracks.count <= 8 else { return nil }
        let distances = tracks.indices.dropFirst().map { tracks[$0].start.position.distance(to: tracks[0].start.position) }
        if let closest = distances.min(), closest < 0.6 { tracks = tracks.map(\.doubled) }
        return Animation(title: tam["title"], dancers: tracks, beats: tracks.map(\.beats).max() ?? 0)
    }
}

struct FormatError: LocalizedError {
    let reason: String
    var errorDescription: String? { reason }
}

/// A piece of a way in the dancer's own view: x points forward, y to the left.
/// One unit is half the distance of two dancers side by side.
private struct Movement {
    var beats: Double
    var hands: Hands
    /// Where the dancer goes.
    var way: Curve
    /// The dancer faces along this curve.
    var facing: Curve

    func pose(at t: Double, from start: Pose) -> Pose {
        let place = way.point(at: t) * 0.5, forward = Point(facing: start.facing)
        return Pose(position: start.position + forward * place.x + forward.left * place.y,
                    facing: start.facing - facing.direction(at: t))
    }

    var doubled: Movement {
        var movement = self
        movement.way.points = way.points.map { $0 * 2 }
        return movement
    }

    static func list(_ path: Element, _ moves: [String: [Movement]]) throws -> [Movement] {
        try path.children.flatMap { element in
            switch element.name {
            case "movement": return [try Movement(element)]
            case "move":
                guard var movements = moves[element["select"]] else {
                    throw FormatError(reason: "no move “\(element["select"])”")
                }
                let beats = try element.number("beats", default: 0)
                let total = movements.reduce(0) { $0 + $1.beats }
                let scale = Point(try element.number("scaleX", default: 1),
                                  try element.number("scaleY", default: 1) * element.number("reflect", default: 1))
                for i in movements.indices {
                    if beats > 0, total > 0 { movements[i].beats *= beats / total }
                    movements[i].way.points = movements[i].way.points.map { $0 * scale }
                    movements[i].facing.points = movements[i].facing.points.map { $0 * scale }
                }
                if scale.y < 0 {
                    for i in movements.indices { movements[i].hands = movements[i].hands.mirrored }
                }
                if !element["hands"].isEmpty {
                    let hands = try element.hands()
                    for i in movements.indices { movements[i].hands = hands }
                }
                let offset = Point(try element.number("offsetX", default: 0), try element.number("offsetY", default: 0))
                if let last = movements.indices.last {
                    movements[last].way.points[2] += offset
                    movements[last].way.points[3] += offset
                }
                return movements
            default: return []
            }
        }
    }

    private init(_ element: Element) throws {
        beats = try element.number("beats")
        hands = try element.hands()
        way = Curve(points: [.zero, Point(try element.number("cx1"), try element.number("cy1")),
                             Point(try element.number("cx2"), try element.number("cy2")),
                             Point(try element.number("x2"), try element.number("y2"))])
        facing = element["cx3"].isEmpty ? way
            : Curve(points: [.zero, Point(try element.number("cx3"), 0),
                             Point(try element.number("cx4"), try element.number("cy4")),
                             Point(try element.number("x4"), try element.number("y4"))])
    }
}

/// A cubic Bézier curve.
private struct Curve {
    var points: [Point]

    func point(at t: Double) -> Point {
        let s = 1 - t
        return points[0] * (s * s * s) + points[1] * (3 * s * s * t) + points[2] * (3 * s * t * t) + points[3] * (t * t * t)
    }

    /// In degrees counterclockwise from the x axis.
    func direction(at t: Double) -> Double {
        let s = 1 - t
        let along = (points[1] - points[0]) * (s * s) + (points[2] - points[1]) * (2 * s * t) + (points[3] - points[2]) * (t * t)
        return along.length < 1e-9 ? 0 : along.angle * 180 / .pi
    }
}

/// Just enough of an XML document.
private final class Element: NSObject, XMLParserDelegate {
    let name: String
    private let attributes: [String: String]
    private(set) var children: [Element] = []
    private var open: [Element] = []

    subscript(attribute: String) -> String { attributes[attribute] ?? "" }
    func children(named name: String) -> [Element] { children.filter { $0.name == name } }

    func number(_ attribute: String, default missing: Double? = nil) throws -> Double {
        if let missing, self[attribute].isEmpty { return missing }
        guard let number = Double(self[attribute]) else {
            throw FormatError(reason: "\(name): \(attribute) is “\(self[attribute])”")
        }
        return number
    }

    func hands() throws -> Hands {
        guard let hands = Hands(name: self["hands"]) else {
            throw FormatError(reason: "\(name): hands is “\(self["hands"])”")
        }
        return hands
    }

    private init(name: String, attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }

    /// The root element.
    convenience init(contentsOf file: URL) throws {
        self.init(name: "", attributes: [:])
        guard let parser = XMLParser(contentsOf: file) else {
            throw FormatError(reason: "\(file.lastPathComponent) is missing")
        }
        open = [self]
        parser.delegate = self
        guard parser.parse(), let root = children.first else {
            throw FormatError(reason: "\(file.lastPathComponent), line \(parser.lineNumber): \(parser.parserError?.localizedDescription ?? "empty")")
        }
        children = root.children
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        let element = Element(name: name, attributes: attributes)
        open.last?.children.append(element)
        open.append(element)
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        open.removeLast()
    }
}
