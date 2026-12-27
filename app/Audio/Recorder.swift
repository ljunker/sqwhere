// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

@preconcurrency import AVFoundation
import Observation

/// Writes what the microphone hears to a file on request.
@MainActor @Observable
public final class Recorder {
    public struct Recording: Identifiable, Hashable, Sendable {
        public let url: URL
        public let duration: Double
        public var id: URL { url }
        public var name: String { url.deletingPathExtension().lastPathComponent }
    }

    public let microphone: Microphone
    public private(set) var isRecording = false { didSet { microphone.isLocked = isRecording } }
    public private(set) var duration = 0.0
    public private(set) var recordings: [Recording] = []
    public var problem: String? { recordingProblem ?? microphone.problem }

    public let folder: URL

    private var recordingProblem: String?
    @ObservationIgnored private let tap: Tap
    @ObservationIgnored private var activity: (any NSObjectProtocol)?

    public init(folder: URL = .musicDirectory.appending(path: "sqwhere")) {
        self.folder = folder
        let tap = Tap()
        self.tap = tap
        microphone = Microphone { tap.receive($0) }
    }

    public func start() async {
        guard !microphone.isOn else { return }
        loadRecordings()
        tap.report = { [weak self] reading in
            Task { @MainActor in self?.show(reading) }
        }
        microphone.onLoss = { [weak self] reason in
            guard let self, isRecording else { return }
            stopRecording()
            recordingProblem = "\(reason) Die Aufnahme bis dahin ist gesichert."
        }
        await microphone.start()
    }

    public func select(_ id: AudioSource.ID?) {
        guard !isRecording else { return }
        recordingProblem = nil
        microphone.select(id)
    }

    public func startRecording() {
        guard !isRecording, microphone.source != nil else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let date = Date.now.formatted(.verbatim(
                "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
                timeZone: .current, calendar: Calendar(identifier: .gregorian)))
            try tap.begin(WavFile(url: folder.appending(path: "Aufnahme \(date).wav"), sampleRate: AudioInput.sampleRate))
        } catch {
            recordingProblem = "Die Aufnahme lässt sich nicht anlegen: \(error.localizedDescription)"
            return
        }
        recordingProblem = nil
        microphone.forgetClipping()
        duration = 0
        isRecording = true
        // A tip is long enough for the Mac to fall asleep.
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                         reason: "Aufnahme läuft")
    }

    public func stopRecording() {
        guard isRecording else { return }
        do {
            try tap.finish()
        } catch {
            recordingProblem = "Die Aufnahme ist vielleicht unvollständig: \(error.localizedDescription)"
        }
        endRecording()
    }

    public func loadRecordings() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        recordings = files.filter { $0.pathExtension.lowercased() == "wav" }
            .compactMap { url in
                guard let file = try? AVAudioFile(forReading: url) else { return nil }
                return Recording(url: url, duration: Double(file.length) / file.fileFormat.sampleRate)
            }
            .sorted { $0.name > $1.name }
    }

    private func endRecording() {
        isRecording = false
        activity.map(ProcessInfo.processInfo.endActivity)
        activity = nil
        loadRecordings()
    }

    private func show(_ reading: Tap.Reading) {
        guard isRecording else { return }
        duration = reading.duration
        if let failure = reading.failure {
            endRecording()
            recordingProblem = "Die Aufnahme ist abgebrochen: \(failure)"
        }
    }
}

/// Takes the sound on the audio queue and writes the file.
final class Tap: @unchecked Sendable {
    struct Reading: Sendable {
        let duration: Double
        let failure: String?
    }

    /// Set this before the first chunk arrives.
    var report: @Sendable (Reading) -> Void = { _ in }

    private let lock = NSLock()
    private var file: WavFile?
    private var samplesSinceReport = 0

    func begin(_ file: WavFile) { lock.withLock { self.file = file } }

    func finish() throws {
        try lock.withLock {
            defer { file = nil }
            try file?.close()
        }
    }

    func receive(_ chunk: AudioChunk) {
        let reading: Reading? = lock.withLock {
            guard let file else { return nil }
            do {
                try file.append(chunk.samples)
            } catch {
                try? file.close()
                self.file = nil
                return Reading(duration: file.duration, failure: error.localizedDescription)
            }
            samplesSinceReport += chunk.samples.count
            guard samplesSinceReport >= AudioInput.sampleRate / 20 else { return nil }
            samplesSinceReport = 0
            return Reading(duration: file.duration, failure: nil)
        }
        if let reading { report(reading) }
    }
}
