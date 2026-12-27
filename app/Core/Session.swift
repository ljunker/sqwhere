// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Observation

/// One caller and one square: takes calls and keeps everything the window shows.
@MainActor @Observable
public final class Session {
    public struct Notice: Equatable {
        public enum Kind { case problem, hint }
        public let kind: Kind
        public let text: String
    }

    public private(set) var dancers: [Dancer] = []
    public private(set) var timeline = Timeline(standing: [])
    public private(set) var isDancing = false
    public private(set) var history: [String] = []
    public private(set) var formation = ""
    public private(set) var getout = ""
    /// The square has been resolved and danced home.
    public private(set) var isHome = false
    public private(set) var notice: Notice?
    public private(set) var suggestions: [String] = []
    /// Why there is no engine. Nothing works then.
    public private(set) var fatalError: String?
    public var beatsPerMinute = 126.0
    /// Without paths, everyone is at once where the call ends.
    public var showsPaths = true {
        didSet { if !showsPaths { standStill(at: timeline.destination) } }
    }
    /// For callers who practice keeping track of the square: only boy 1 can be
    /// recognized, and nothing gives away who the others are.
    public var isMentalImage = false

    @ObservationIgnored private var engine: SquareEngine?
    @ObservationIgnored private var choreographer: Choreographer?
    @ObservationIgnored private var leftover: String?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var lookup: Task<Void, Never>?
    @ObservationIgnored private var waitForEnd: Task<Void, Never>?

    public init() {}

    public static var now: Double { Date.timeIntervalSinceReferenceDate }

    public func start(calls: URL?, animations: URL?, level: Level) {
        enqueue { [self] in
            guard engine == nil, fatalError == nil else { return }
            do {
                guard let calls else { throw EngineError(reason: "sd_calls.dat fehlt in der App") }
                guard let animations else { throw EngineError(reason: "Die Animationen fehlen in der App") }
                async let choreographer = Task.detached {
                    Choreographer(animations: try Animations(folder: animations))
                }.value
                let engine = try await Task.detached { try SquareEngine(calls: calls, level: level) }.value
                self.choreographer = try await choreographer
                self.engine = engine
                let home = await engine.state()
                dancers = home.dancers
                timeline = Timeline(standing: home.dancers.map(\.pose))
                show(home)
            } catch {
                fatalError = error.localizedDescription
            }
        }
    }

    /// Dances one or more calls and returns the ones that are left, because the
    /// first of them does not work. If a call is not understood, nobody moves.
    /// Spoken calls leave alone what is being typed.
    @discardableResult
    public func call(_ text: String, isSpoken: Bool = false) async -> String {
        if !isSpoken {
            lookup?.cancel()
            leftover = text
        }
        var remaining = text
        await enqueue { [self] in
            guard let engine else { return }
            let found = await engine.split(text)
            // A text that is not understood may still have a better explanation as a single call.
            var calls = found.status == .ok ? found.candidates : [text]
            var hints: [String] = []
            while let call = calls.first {
                let result = await engine.call(call)
                guard result.status == .ok else {
                    let isUnknown = found.status != .ok && result.status == .unknownCall
                    notice = isUnknown ? Self.problem(found, call: found.message)
                        : Self.problem(result, call: call)
                    if !isSpoken { suggestions = isUnknown ? found.candidates : result.candidates }
                    failIfDead(result)
                    break
                }
                calls.removeFirst()
                // Once everyone is home, the next call begins a new sequence.
                let isNewSequence = result.callCount <= history.count
                if isNewSequence { history.removeAll() }
                history.append(result.lastCall)
                if !isSpoken { suggestions = [] }
                show(result)
                hints += notice.map { [$0.text] } ?? []
                notice = hints.isEmpty ? nil : Notice(kind: .hint, text: hints.joined(separator: "\n"))
                let poses = result.dancers.map(\.pose)
                // "Right and left grand, promenade home" changes nothing after "left allemande".
                let staysHome = result.isHome && result.callCount > 1 && poses == timeline.destination
                if poses.isEmpty || staysHome { continue }
                if showsPaths {
                    let motion = await motion(to: poses, for: result)
                    timeline.dance(to: poses, title: result.lastCall, motion: motion,
                                   now: Self.now, secondsPerBeat: 60 / beatsPerMinute)
                    watchTheDancers()
                }
                if !showsPaths {   // Also if switched off in the meantime.
                    standStill(at: poses)
                }
            }
            remaining = calls.joined(separator: ", ")
            if !isSpoken { leftover = remaining }
        }.value
        return remaining
    }

    private func motion(to poses: [Pose], for result: EngineResult) async -> Motion? {
        guard let choreographer else { return nil }
        let from = timeline.destination
        return await Task.detached {
            result.isHome ? choreographer.wayHome(for: result.lastCall, from: from, home: poses)
                : choreographer.motion(for: result.lastCall, from: from, to: poses)
        }.value
    }

    public func undo() { takeBack { await $0.undo() } }
    public func reset() { takeBack { await $0.reset() } }

    /// Looks up calls that begin with this text.
    public func suggest(for text: String) {
        // What call(_:) has left is already explained.
        let isLeftover = text == leftover
        leftover = nil
        if isLeftover { return }

        lookup?.cancel()
        notice = nil
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else {
            suggestions = []
            return
        }
        lookup = Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, let engine else { return }
            let found = await engine.completions(of: text)
            if !Task.isCancelled { suggestions = found }
        }
    }

    private func takeBack(_ action: @escaping @Sendable (SquareEngine) async -> EngineResult) {
        lookup?.cancel()
        enqueue { [self] in
            guard let engine else { return }
            let result = await action(engine)
            suggestions = []
            guard result.status == .ok else {
                notice = Self.problem(result, call: "")
                failIfDead(result)
                return
            }
            let isSingleStep = history.count - result.callCount == 1
            history.removeLast(max(history.count - result.callCount, 0))
            show(result)
            guard !result.dancers.isEmpty else { return }
            let poses = result.dancers.map(\.pose)
            // Only words are taken back, everyone is still on the way home.
            if result.isHome && poses == timeline.destination { return }
            guard showsPaths else { return standStill(at: poses) }
            if isSingleStep {
                timeline.takeBack(to: poses, now: Self.now, secondsPerBeat: 60 / beatsPerMinute)
            } else {
                timeline.glide(to: poses, now: Self.now, secondsPerBeat: 60 / beatsPerMinute)
            }
            watchTheDancers()
        }
    }

    /// Requests are handled strictly one after the other.
    @discardableResult
    private func enqueue(_ action: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = work
        let task = Task {
            await previous?.value
            await action()
        }
        work = task
        return task
    }

    private func show(_ result: EngineResult) {
        formation = result.formation
        getout = result.getout
        isHome = result.isHome
        var hints = result.warnings
        if result.dancers.isEmpty {
            hints.append("Sd kennt für diese Aufstellung keine Positionen. Das Bild zeigt noch die vorige.")
        }
        notice = hints.isEmpty ? nil : Notice(kind: .hint, text: hints.joined(separator: "\n"))
    }

    private func standStill(at poses: [Pose]) {
        waitForEnd?.cancel()
        isDancing = false
        timeline.jump(to: poses)
    }

    /// The notice without examples such as "(2B, for example)" in a mental image.
    public var visibleNotice: Notice? {
        guard isMentalImage, let notice else { return notice }
        return Notice(kind: notice.kind, text: notice.text.replacing(/\ \([1-4][BG], for example\)/, with: ""))
    }

    public func isRecognizable(_ dancer: Dancer) -> Bool {
        !isMentalImage || (dancer.couple == 1 && dancer.role == .boy)
    }

    private func watchTheDancers() {
        isDancing = true
        waitForEnd?.cancel()
        waitForEnd = Task {
            // A little longer, so that the last picture shows the final formation.
            try? await Task.sleep(for: .seconds(max(timeline.end - Self.now, 0) + 0.1))
            if !Task.isCancelled { isDancing = false }
        }
    }

    private func failIfDead(_ result: EngineResult) {
        if result.status == .failed { fatalError = result.message }
    }

    private static func problem(_ result: EngineResult, call: String) -> Notice {
        let text = switch result.status {
        case .ok: ""
        case .unknownCall: "„\(call)“ kenne ich nicht."
        case .incompleteCall: "„\(call)“ ist noch nicht vollständig."
        case .illegalCall: "„\(call)“ geht hier nicht.\n\(result.message)"
        case .nothingToUndo: "Der Square steht schon in der Grundaufstellung."
        case .failed: "Sd ist ausgefallen: \(result.message)"
        }
        return Notice(kind: .problem, text: text)
    }
}
