// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import SqwhereAudio
import SqwhereVoice
import SwiftUI

/// Switches the microphone on and shows what it hears.
struct VoicePanel: View {
    let voice: VoiceControl

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Toggle(isOn: Binding(get: { voice.isOn }, set: { voice.isOn = $0 })) {
                    Label("Zuhören", systemImage: voice.isOn ? "mic.fill" : "mic")
                }
                .toggleStyle(.button)
                #if !os(macOS)
                .buttonStyle(.bordered)
                #endif
                .help("Calls vom Mikrofon oder Mischpult tanzen (⌘K)")
                if voice.state == .loading { ProgressView().controlSize(.small) }
                Spacer()
                #if os(macOS)
                if voice.state == .listening { sourcePicker }
                #endif
            }
            if voice.state == .listening {
                LevelMeter(voice.microphone)
                lastCall
            }
            if case .failed(let reason) = voice.state { problem(reason) }
            if let reason = voice.microphone.problem { problem(reason) }
            if voice.microphone.isDenied {
                #if os(macOS)
                problem("Erlaube sqwhere das Mikrofon in den Systemeinstellungen und starte die App neu. Das Mischpult zählt für macOS auch als Mikrofon.")
                Link("Systemeinstellungen öffnen",
                     destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                #else
                problem("Erlaube sqwhere das Mikrofon in den Einstellungen.")
                Link("Einstellungen öffnen", destination: URL(string: UIApplication.openSettingsURLString)!)
                #endif
            }
        }
    }

    private var sourcePicker: some View {
        Picker("Eingang", selection: Binding(get: { voice.microphone.source?.id }, set: { voice.microphone.select($0) })) {
            if voice.microphone.source == nil { Text("Bitte wählen").tag(String?.none) }
            ForEach(voice.microphone.sources) { Text($0.name).tag(Optional($0.id)) }
        }
        .labelsHidden()
        .frame(maxWidth: 170)
    }

    @ViewBuilder private var lastCall: some View {
        if let heard = voice.heard {
            let percent = "\(Int((heard.confidence * 100).rounded())) %"
            if heard.isSure {
                Label("\(heard.call) (\(percent))", systemImage: "ear").foregroundStyle(.secondary)
            } else {
                Label("Nicht getanzt, weil unsicher: \(heard.call) (\(percent))", systemImage: "questionmark.circle")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Label("Noch nichts gehört", systemImage: "ear").foregroundStyle(.secondary)
        }
    }

    private func problem(_ text: String) -> some View {
        Label(text, systemImage: "xmark.octagon.fill")
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
    }
}
