// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

@preconcurrency import AVFoundation
import Observation

/// Shows the level of one source all the time and writes it to a file on request.
@MainActor @Observable
public final class Recorder {
    public struct Recording: Identifiable, Hashable, Sendable {
        public let url: URL
        public let duration: Double
        public var id: URL { url }
        public var name: String { url.deletingPathExtension().lastPathComponent }
    }

    public private(set) var sources: [AudioSource] = []
    public private(set) var source: AudioSource?
    public private(set) var isDenied = false
    public private(set) var problem: String?
    /// One value per channel, in decibels.
    public private(set) var levels: [Double] = []
    /// The loudest moment of the last three seconds.
    public private(set) var recentPeak = Level.silence
    public private(set) var hasClipped = false
    public private(set) var isRecording = false
    public private(set) var duration = 0.0
    public private(set) var recordings: [Recording] = []

    public let folder: URL

    @ObservationIgnored private var input: AudioInput?
    @ObservationIgnored private let tap = Tap()
    @ObservationIgnored private var peaks: [(time: Double, level: Double)] = []
    @ObservationIgnored private var activity: (any NSObjectProtocol)?
    @ObservationIgnored private let defaults = UserDefaults.standard

    public init(folder: URL = .musicDirectory.appending(path: "sqwhere")) {
        self.folder = folder
    }

    public func start() async {
        guard input == nil else { return }
        loadRecordings()
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            isDenied = true
            return
        }
        tap.report = { [weak self] reading in
            Task { @MainActor in self?.show(reading) }
        }
        input = AudioInput { [tap] in tap.receive($0) }
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateSources() }
            }
        }
        NotificationCenter.default.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: nil,
                                               queue: .main) { [weak self] notification in
            let error = notification.userInfo?[AVCaptureSessionErrorKey] as? Error
            let reason = error?.localizedDescription ?? "Unbekannter Fehler"
            MainActor.assumeIsolated {
                // Unplugging causes this error as well, but has a better explanation.
                self?.updateSources()
                if self?.source != nil { self?.lose(because: "Der Toneingang ist ausgefallen: \(reason)") }
            }
        }
        updateSources()
    }

    public func select(_ id: AudioSource.ID?) {
        guard !isRecording, let source = sources.first(where: { $0.id == id }), source != self.source else { return }
        defaults.set(source.id, forKey: "source")
        problem = nil
        listen(to: source)
    }

    public func startRecording() {
        guard !isRecording, source != nil else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let date = Date.now.formatted(.verbatim(
                "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
                timeZone: .current, calendar: Calendar(identifier: .gregorian)))
            try tap.begin(WavFile(url: folder.appending(path: "Aufnahme \(date).wav"), sampleRate: AudioInput.sampleRate))
        } catch {
            problem = "Die Aufnahme lässt sich nicht anlegen: \(error.localizedDescription)"
            return
        }
        problem = nil
        hasClipped = false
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
            problem = "Die Aufnahme ist vielleicht unvollständig: \(error.localizedDescription)"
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

    private func updateSources() {
        let known = Set(sources.map(\.id))
        sources = AudioInput.sources()
        if let source, !sources.contains(source) {
            // Never switch to another microphone unasked: the recording would look fine and be useless.
            lose(because: "„\(source.name)“ ist nicht mehr angeschlossen.")
            return
        }
        let hasNewMixer = sources.contains { $0.isUSB && !known.contains($0.id) }
        guard !isRecording, known.isEmpty || hasNewMixer else { return }
        let choice = AudioSource.preferred(among: sources, lastUsed: defaults.string(forKey: "source"),
                                           systemDefault: AudioInput.systemDefault)
        if let choice, choice != source { listen(to: choice) }
    }

    private func lose(because reason: String) {
        let wasRecording = isRecording
        stopRecording()
        input?.stop()
        source = nil
        resetLevels()
        problem = wasRecording ? "\(reason) Die Aufnahme bis dahin ist gesichert." : reason
    }

    private func listen(to source: AudioSource) {
        self.source = source
        resetLevels()
        Task {
            do {
                try await input?.start(source)
            } catch {
                if self.source == source { lose(because: error.localizedDescription) }
            }
        }
    }

    private func resetLevels() {
        levels = []
        peaks = []
        recentPeak = Level.silence
        hasClipped = false
    }

    private func show(_ reading: Tap.Reading) {
        guard source != nil else { return }
        levels = reading.peaks.map(Level.decibels)
        let now = ProcessInfo.processInfo.systemUptime
        peaks.append((now, levels.max() ?? Level.silence))
        peaks.removeAll { $0.time < now - 3 }
        recentPeak = peaks.map(\.level).max() ?? Level.silence
        if Level.verdict(levels.max() ?? Level.silence) == .clipping { hasClipped = true }
        guard isRecording else { return }
        if let duration = reading.duration { self.duration = duration }
        if let failure = reading.failure {
            endRecording()
            problem = "Die Aufnahme ist abgebrochen: \(failure)"
        }
    }
}

/// Takes the sound on the audio queue: writes the file and sums up the level for the window.
final class Tap: @unchecked Sendable {
    struct Reading: Sendable {
        let peaks: [Float]
        let duration: Double?
        let failure: String?
    }

    /// Set this before the first chunk arrives.
    var report: @Sendable (Reading) -> Void = { _ in }

    private let lock = NSLock()
    private var file: WavFile?
    private var peaks: [Float] = []
    private var sampleCount = 0

    func begin(_ file: WavFile) { lock.withLock { self.file = file } }

    func finish() throws {
        try lock.withLock {
            defer { file = nil }
            try file?.close()
        }
    }

    func receive(_ chunk: AudioChunk) {
        let reading: Reading? = lock.withLock {
            var failure: String?
            do {
                try file?.append(chunk.samples)
            } catch {
                failure = error.localizedDescription
                try? file?.close()
                file = nil
            }
            if peaks.count != chunk.peaks.count { peaks = chunk.peaks }
            for i in peaks.indices { peaks[i] = max(peaks[i], chunk.peaks[i]) }
            sampleCount += chunk.samples.count
            // Twenty times a second is enough for the eye.
            guard failure != nil || sampleCount >= AudioInput.sampleRate / 20 else { return nil }
            defer { peaks = []; sampleCount = 0 }
            return Reading(peaks: peaks, duration: file?.duration, failure: failure)
        }
        if let reading { report(reading) }
    }
}
