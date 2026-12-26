// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import SqwhereEngine

public enum Level: String, Sendable, CaseIterable {
    case mainstream, plus
}

/// A copy of the engine's answer. See engine.h for the details.
public struct EngineResult: Sendable {
    public enum Status: Sendable {
        case ok, unknownCall, incompleteCall, illegalCall, nothingToUndo, failed
    }

    public let status: Status
    public let message: String
    /// All eight, or none if Sd has no coordinates for the formation.
    public let dancers: [Dancer]
    public let callCount: Int
    public let lastCall: String
    public let formation: String
    public let getout: String
    public let warnings: [String]
    public let candidates: [String]

    /// "Left allemande" and the like have brought everyone home.
    public var isHome: Bool { callCount > 0 && formation == "squared set" }
}

public struct EngineError: LocalizedError {
    let reason: String
    public var errorDescription: String? { reason }
}

/// Sd itself. There can be only one per process, see engine.h.
public actor SquareEngine {
    private let engine: OpaquePointer

    public init(calls: URL, level: Level) throws {
        var error = [CChar](repeating: 0, count: 500)
        guard let engine = sq_engine_create(calls.path, level == .plus ? SQ_LEVEL_PLUS : SQ_LEVEL_MAINSTREAM,
                                            &error, Int32(error.count)) else {
            throw EngineError(reason: error.withUnsafeBufferPointer { String(cString: $0.baseAddress!) })
        }
        self.engine = engine
    }

    isolated deinit { sq_engine_destroy(engine) }

    public func state() -> EngineResult { EngineResult(sq_engine_state(engine).pointee) }
    public func call(_ text: String) -> EngineResult { EngineResult(sq_engine_call(engine, text).pointee) }
    /// The calls in a longer text as candidates. Dances nothing.
    public func split(_ text: String) -> EngineResult { EngineResult(sq_engine_split(engine, text).pointee) }
    public func undo() -> EngineResult { EngineResult(sq_engine_undo(engine).pointee) }
    public func reset() -> EngineResult { EngineResult(sq_engine_reset(engine).pointee) }
    public func completions(of prefix: String) -> [String] {
        EngineResult(sq_engine_complete(engine, prefix).pointee).candidates
    }
}

private extension EngineResult {
    init(_ result: sq_result) {
        status = switch result.status {
        case SQ_OK: .ok
        case SQ_UNKNOWN_CALL: .unknownCall
        case SQ_INCOMPLETE_CALL: .incompleteCall
        case SQ_ILLEGAL_CALL: .illegalCall
        case SQ_NOTHING_TO_UNDO: .nothingToUndo
        default: .failed
        }
        message = String(cString: result.message)
        var dancers = withUnsafeBytes(of: result.dancers) { bytes in
            bytes.bindMemory(to: sq_dancer.self).prefix(Int(result.dancer_count)).map { dancer in
                Dancer(couple: Int(dancer.couple), role: dancer.role == SQ_GIRL ? .girl : .boy,
                       pose: Pose(position: Point(dancer.x, dancer.y), facing: dancer.facing))
            }
        }
        for (i, pose) in dancers.map(\.pose).withRoomBetweenLines.enumerated() { dancers[i].pose = pose }
        self.dancers = dancers
        callCount = Int(result.call_count)
        lastCall = String(cString: result.last_call)
        formation = String(cString: result.formation)
        getout = String(cString: result.getout)
        warnings = (0..<Int(result.warning_count)).map { String(cString: result.warnings[$0]!) }
        candidates = (0..<Int(result.candidate_count)).map { String(cString: result.candidates[$0]!) }
    }
}
