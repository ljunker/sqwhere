// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

@preconcurrency import AVFoundation
import Observation

/// Listens to one source, chooses it and shows its level.
@MainActor @Observable
public final class Microphone {
    public private(set) var isOn = false
    public private(set) var sources: [AudioSource] = []
    public private(set) var source: AudioSource?
    public private(set) var isDenied = false
    public private(set) var problem: String?
    /// One value per channel, in decibels.
    public private(set) var levels: [Double] = []
    /// The loudest moment of the last three seconds.
    public private(set) var recentPeak = Level.silence
    public private(set) var hasClipped = false

    /// While this is set, the source stays the same.
    @ObservationIgnored var isLocked = false
    /// Called with the reason before a source is given up.
    @ObservationIgnored var onLoss: (String) -> Void = { _ in }

    @ObservationIgnored private var input: AudioInput?
    @ObservationIgnored private let onSound: @Sendable (AudioChunk) -> Void
    @ObservationIgnored private var peaks: [(time: Double, level: Double)] = []
    @ObservationIgnored private let defaults = UserDefaults.standard

    /// The sound arrives on a background queue, one chunk after the other.
    public init(onSound: @escaping @Sendable (AudioChunk) -> Void) { self.onSound = onSound }

    /// Asks for permission if necessary and listens to the source that fits best.
    public func start() async {
        guard !isOn else { return }
        isOn = true
        problem = nil
        isDenied = !(await AVCaptureDevice.requestAccess(for: .audio))
        if isDenied { isOn = false }
        guard isOn else { return }
        if input == nil { prepare() }
        sources = []
        updateSources()
    }

    public func stop() {
        guard isOn else { return }
        isOn = false
        input?.stop()
        source = nil
        problem = nil
        resetLevels()
    }

    public func select(_ id: AudioSource.ID?) {
        guard isOn, !isLocked, let source = sources.first(where: { $0.id == id }), source != self.source else { return }
        defaults.set(source.id, forKey: "source")
        listen(to: source)
    }

    func forgetClipping() { hasClipped = false }

    private func prepare() {
        let meter = Meter { [weak self] peaks in
            Task { @MainActor in self?.show(peaks) }
        }
        input = AudioInput { [onSound] chunk in
            onSound(chunk)
            meter.receive(chunk)
        }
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
    }

    private func updateSources() {
        guard isOn else { return }
        let known = Set(sources.map(\.id))
        sources = AudioInput.sources()
        if let source, !sources.contains(source) {
            // Never switch to another microphone unasked: everything would look fine and be useless.
            lose(because: "„\(source.name)“ ist nicht mehr angeschlossen.")
            return
        }
        let hasNewMixer = sources.contains { $0.isUSB && !known.contains($0.id) }
        guard !isLocked, known.isEmpty || hasNewMixer else { return }
        let choice = AudioSource.preferred(among: sources, lastUsed: defaults.string(forKey: "source"),
                                           systemDefault: AudioInput.systemDefault)
        if let choice, choice != source { listen(to: choice) }
    }

    private func lose(because reason: String) {
        onLoss(reason)
        input?.stop()
        source = nil
        resetLevels()
        problem = reason
    }

    private func listen(to source: AudioSource) {
        self.source = source
        problem = nil
        resetLevels()
        Task {
            do {
                try await input?.start(source)
                if !isOn { input?.stop() }   // Switched off in the meantime.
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

    private func show(_ newPeaks: [Float]) {
        guard source != nil else { return }
        levels = newPeaks.map(Level.decibels)
        let now = ProcessInfo.processInfo.systemUptime
        peaks.append((now, levels.max() ?? Level.silence))
        peaks.removeAll { $0.time < now - 3 }
        recentPeak = peaks.map(\.level).max() ?? Level.silence
        if Level.verdict(levels.max() ?? Level.silence) == .clipping { hasClipped = true }
    }
}

/// Sums up the level twenty times a second, which is enough for the eye.
final class Meter: @unchecked Sendable {   // Only the audio queue uses it.
    private let report: @Sendable ([Float]) -> Void
    private var peaks: [Float] = []
    private var sampleCount = 0

    init(report: @escaping @Sendable ([Float]) -> Void) { self.report = report }

    func receive(_ chunk: AudioChunk) {
        if peaks.count != chunk.peaks.count { peaks = chunk.peaks }
        for i in peaks.indices { peaks[i] = max(peaks[i], chunk.peaks[i]) }
        sampleCount += chunk.samples.count
        guard sampleCount >= AudioInput.sampleRate / 20 else { return }
        report(peaks)
        peaks = []
        sampleCount = 0
    }
}
