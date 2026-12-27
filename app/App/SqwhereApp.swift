// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import SqwhereCore
import SqwhereSpeech
import SqwhereVoice
import SwiftUI

@main
struct SqwhereApp: App {
    @State private var session: Session
    @State private var voice: VoiceControl
    @AppStorage("level") private var level = Level.plus
    @AppStorage("showsPaths") private var showsPaths = true
    @AppStorage("mentalImage") private var isMentalImage = false

    init() {
        let session = Session()
        _session = State(initialValue: session)
        _voice = State(initialValue: VoiceControl(session: session) {
            let list = try CallList.bundled()
            guard let vosk = Bundle.main.url(forResource: "vosk", withExtension: nil) else {
                throw VoiceControl.Failure(reason: "In der App fehlt Vosk. Lade es einmal mit tools/fetch_vosk.sh herunter und baue die App neu.")
            }
            return (try VoskRecognizer(folder: vosk, calls: list), list)
        })
    }

    var body: some Scene {
        Window("sqwhere", id: "main") {
            ContentView(session: session, voice: voice)
                .frame(minWidth: 820, minHeight: 560)
                .onChange(of: showsPaths, initial: true) { session.showsPaths = showsPaths }
                .onChange(of: isMentalImage, initial: true) { session.isMentalImage = isMentalImage }
                .onAppear {
                    session.start(calls: Bundle.main.url(forResource: "sd_calls", withExtension: "dat"),
                                  animations: Bundle.main.url(forResource: "taminations", withExtension: nil), level: level)
                }
        }
        .defaultSize(width: 1100, height: 760)
        .commands {
            CommandGroup(replacing: .undoRedo) {
                Button("Letzten Call zurücknehmen") { session.undo() }
                    .keyboardShortcut("z")
                Button("Neu aufstellen") { session.reset() }
                    .keyboardShortcut("r")
            }
            CommandGroup(after: .undoRedo) {
                Toggle("Zuhören", isOn: Binding(get: { voice.isOn }, set: { voice.isOn = $0 }))
                    .keyboardShortcut("k")
            }
            CommandGroup(before: .toolbar) {
                Toggle("Laufwege zeigen", isOn: $showsPaths)
                    .keyboardShortcut("l")
                Toggle("Mental Image", isOn: $isMentalImage)
                    .keyboardShortcut("i")
                Divider()
            }
        }

        Settings { SettingsView() }
    }
}

struct SettingsView: View {
    @AppStorage("level") private var level = Level.plus

    var body: some View {
        Form {
            Picker("Level", selection: $level) {
                Text("Mainstream").tag(Level.mainstream)
                Text("Plus").tag(Level.plus)
            }
            .pickerStyle(.radioGroup)
            Text("Ein neues Level gilt ab dem nächsten Start der App.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(width: 380)
    }
}
