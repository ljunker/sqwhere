// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import AVFoundation
import SqwhereAudio
import SwiftUI

struct RecorderView: View {
    let recorder: Recorder
    @State private var player = Player()

    var body: some View {
        if recorder.isDenied {
            ContentUnavailableView {
                Label("Kein Zugriff auf den Ton", systemImage: "mic.slash")
            } description: {
                Text("Erlaube „sqwhere Aufnahme“ das Mikrofon in den Systemeinstellungen und starte das Programm neu. Das Mischpult zählt für macOS auch als Mikrofon.")
            } actions: {
                Link("Systemeinstellungen öffnen",
                     destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
            }
        } else {
            VStack(alignment: .leading, spacing: 16) {
                sourcePicker
                LevelMeter(levels: recorder.levels, recentPeak: recorder.recentPeak)
                advice
                recordButton
                if let problem = recorder.problem ?? player.problem {
                    Label(problem, systemImage: "xmark.octagon.fill")
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                recordings
            }
            .padding(20)
        }
    }

    private var sourcePicker: some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker("Eingang", selection: Binding(get: { recorder.source?.id }, set: { recorder.select($0) })) {
                if recorder.source == nil { Text("Bitte wählen").tag(String?.none) }
                ForEach(recorder.sources) { Text($0.name).tag(Optional($0.id)) }
            }
            .disabled(recorder.isRecording)
            if let source = recorder.source, !source.isUSB {
                Label("Das ist kein USB-Gerät. Das Xenyx heißt hier meist „USB Audio CODEC“.",
                      systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var advice: some View {
        HStack {
            switch Level.verdict(recorder.recentPeak) {
            case .silent: Label("Kein Signal", systemImage: "speaker.slash").foregroundStyle(.secondary)
            case .quiet: Label("Zu leise, etwas aufdrehen", systemImage: "arrow.up").foregroundStyle(.orange)
            case .good: Label("Pegel ist gut", systemImage: "checkmark").foregroundStyle(.green)
            case .loud: Label("Etwas laut, leicht zurückdrehen", systemImage: "arrow.down").foregroundStyle(.orange)
            case .clipping: Label("Übersteuert, zurückdrehen", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            }
            Spacer()
            if recorder.isRecording && recorder.hasClipped {
                Text("Aufnahme war schon übersteuert").foregroundStyle(.red)
            }
        }
        .font(.callout)
    }

    private var recordButton: some View {
        HStack(spacing: 16) {
            Button {
                if recorder.isRecording {
                    recorder.stopRecording()
                } else {
                    // Playback would end up in the recording, or worse, in the hall.
                    player.stop()
                    recorder.startRecording()
                }
            } label: {
                Label(recorder.isRecording ? "Stopp" : "Aufnehmen",
                      systemImage: recorder.isRecording ? "stop.fill" : "record.circle")
                    .frame(minWidth: 130)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.extraLarge)
            .keyboardShortcut("r")
            .disabled(recorder.source == nil)
            .help("Aufnahme starten und beenden (⌘R)")

            if recorder.isRecording {
                Text(Self.time(recorder.duration))
                    .font(.title)
                    .monospacedDigit()
            }
        }
    }

    private var recordings: some View {
        VStack(alignment: .leading) {
            HStack {
                Text("Aufnahmen").font(.headline)
                Spacer()
                Button("Ordner öffnen", systemImage: "folder") { NSWorkspace.shared.open(recorder.folder) }
                    .disabled(recorder.recordings.isEmpty)
            }
            List(recorder.recordings) { recording in
                HStack {
                    let isPlaying = player.current == recording.url
                    Button(isPlaying ? "Anhalten" : "Abspielen", systemImage: isPlaying ? "stop.fill" : "play.fill") {
                        if isPlaying { player.stop() } else { player.play(recording.url) }
                    }
                    .labelStyle(.iconOnly)
                    .disabled(recorder.isRecording)
                    Text(recording.name)
                    Spacer()
                    Text(Self.time(recording.duration))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .contextMenu {
                    Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([recording.url]) }
                }
            }
            .overlay {
                if recorder.recordings.isEmpty { Text("Noch keine").foregroundStyle(.secondary) }
            }
        }
    }

    private static func time(_ seconds: Double) -> String {
        Duration.seconds(seconds.rounded(.down)).formatted(.time(pattern: seconds < 3600 ? .minuteSecond : .hourMinuteSecond))
    }
}

/// One bar per channel. The green part of the scale is where loud calls should end.
struct LevelMeter: View {
    let levels: [Double]
    let recentPeak: Double

    var body: some View {
        VStack(spacing: 4) {
            ForEach(Array((levels.isEmpty ? [Level.silence] : levels).enumerated()), id: \.offset) { index, level in
                HStack {
                    if levels.count == 2 {
                        Text(index == 0 ? "L" : "R")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(width: 12)
                    }
                    bar(level)
                }
            }
            HStack {
                Text("Ziel: laute Calls im grünen Bereich")
                Spacer()
                Text(recentPeak > Level.silence ? "\(Int(recentPeak.rounded())) dB" : "–").monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pegel")
        .accessibilityValue("\(Int(recentPeak.rounded())) Dezibel")
    }

    private func bar(_ level: Double) -> some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Rectangle().fill(.quaternary)
                Rectangle().fill(.green.opacity(0.3))
                    .frame(width: width * (position(Level.target.upperBound) - position(Level.target.lowerBound)))
                    .offset(x: width * position(Level.target.lowerBound))
                Rectangle().fill(level > Level.target.upperBound ? .red : .green)
                    .frame(width: width * position(level))
                Rectangle().fill(.primary)
                    .frame(width: 2)
                    .offset(x: min(width * position(recentPeak), width - 2))
            }
            .clipShape(.rect(cornerRadius: 4))
        }
        .frame(height: 18)
    }

    private func position(_ level: Double) -> Double { min(max(1 - level / Level.silence, 0), 1) }
}

@MainActor @Observable
final class Player: NSObject, AVAudioPlayerDelegate {
    private(set) var current: URL?
    private(set) var problem: String?
    @ObservationIgnored private var player: AVAudioPlayer?

    func play(_ url: URL) {
        stop()
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = self
            player.play()
            self.player = player
            current = url
        } catch {
            problem = "Die Aufnahme lässt sich nicht abspielen: \(error.localizedDescription)"
        }
    }

    func stop() {
        player?.stop()
        player = nil
        current = nil
        problem = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finished = ObjectIdentifier(player)
        Task { @MainActor in
            if let current = self.player, ObjectIdentifier(current) == finished { stop() }
        }
    }
}
