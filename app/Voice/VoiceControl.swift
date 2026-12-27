// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Observation
import SqwhereAudio
import SqwhereCore
import SqwhereSpeech

/// Listens to the caller and lets the square dance what it hears.
@MainActor @Observable
public final class VoiceControl {
    public enum State: Equatable, Sendable { case off, loading, listening, failed(String) }

    /// The latest call, whether it was danced or not.
    public struct Heard: Equatable, Sendable {
        public let call: String
        public let confidence: Double
        public var isSure: Bool { confidence >= VoiceControl.leastConfidence }
    }

    public struct Failure: LocalizedError {
        let reason: String
        public init(reason: String) { self.reason = reason }
        public var errorDescription: String? { reason }
    }

    public typealias Ears = (recognizer: any SpeechRecognizer, list: CallList)

    /// Nobody moves for less. In recordings with music, few right calls were below that.
    nonisolated public static let leastConfidence = 0.6

    public let microphone: Microphone
    public private(set) var state = State.off
    public private(set) var heard: Heard?

    @ObservationIgnored private let session: Session
    @ObservationIgnored private let load: @Sendable () throws -> Ears
    @ObservationIgnored private var ears: Ears?
    @ObservationIgnored private let pipe: SoundPipe
    @ObservationIgnored private var listening: Task<Void, Never>?
    @ObservationIgnored private var activity: (any NSObjectProtocol)?

    /// Loading the recognizer takes a moment, so it happens when it is first needed.
    public init(session: Session, load: @escaping @Sendable () throws -> Ears) {
        self.session = session
        self.load = load
        let pipe = SoundPipe()
        self.pipe = pipe
        microphone = Microphone { pipe.receive($0) }
    }

    public var isOn: Bool {
        get { state == .loading || state == .listening }
        set {
            if newValue == isOn { return }
            if newValue { turnOn() } else { turnOff(.off) }
        }
    }

    private func turnOn() {
        state = .loading
        heard = nil
        // The display must stay on while nobody touches the Mac.
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled],
                                                         reason: "Hört dem Caller zu")
        listening = Task {
            do {
                let ears = try await loadedEars()
                if Task.isCancelled { return }
                let sound = pipe.open()
                await microphone.start()
                if Task.isCancelled { return }
                if microphone.isDenied { return turnOff(.off) }
                state = .listening
                try await follow(sound, with: ears)
            } catch {
                if !Task.isCancelled { turnOff(.failed(error.localizedDescription)) }
            }
        }
    }

    private func turnOff(_ state: State) {
        self.state = state
        listening?.cancel()
        listening = nil
        microphone.stop()
        pipe.close()
        activity.map(ProcessInfo.processInfo.endActivity)
        activity = nil
    }

    private func loadedEars() async throws -> Ears {
        if let ears { return ears }
        let ears = try await Task.detached { [load] in try load() }.value
        self.ears = ears
        return ears
    }

    /// Dances everything that is called in this sound, one call after the other.
    func follow(_ sound: AsyncStream<[Int16]>, with ears: Ears) async throws {
        var collector = CallCollector(list: ears.list)
        for try await utterance in ears.recognizer.utterances(in: sound) {
            for call in collector.calls(in: utterance) {
                if Task.isCancelled { return }
                await obey(call)
            }
        }
    }

    private func obey(_ call: HeardCall) async {
        let heard = Heard(call: call.call, confidence: call.confidence)
        self.heard = heard
        guard heard.isSure else { return }
        switch call.kind {
        case .call: await session.call(call.call, isSpoken: true)
        case .command: session.reset()   // "Square your sets" is the only one.
        case .other: break
        }
    }
}

/// Brings the sound from the audio queue to the recognizer.
final class SoundPipe: @unchecked Sendable {
    private let lock = NSLock()
    private var downsampler: (inputRate: Int, Downsampler)?
    private var waiting: [Int16] = []
    private var end: AsyncStream<[Int16]>.Continuation?

    func open() -> AsyncStream<[Int16]> {
        let (stream, continuation) = AsyncStream.makeStream(of: [Int16].self)
        lock.withLock {
            end?.finish()
            end = continuation
            waiting = []
            downsampler = nil
        }
        return stream
    }

    func close() {
        lock.withLock {
            end?.finish()
            end = nil
        }
    }

    func receive(_ chunk: AudioChunk) {
        lock.withLock {
            guard let end else { return }
            // The rate may change when a headset is plugged in.
            if downsampler?.inputRate != chunk.sampleRate {
                downsampler = (chunk.sampleRate, Downsampler(from: chunk.sampleRate, to: speechSampleRate))
            }
            waiting += downsampler!.1.convert(chunk.samples)
            // In pieces of 50 ms, the same as the speech test.
            guard waiting.count >= speechSampleRate / 20 else { return }
            end.yield(waiting)
            waiting = []
        }
    }
}
