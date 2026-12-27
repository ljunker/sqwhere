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
            let folder = Bundle.main.url(forResource: "vosk", withExtension: nil)
            #if os(macOS)
            let library = folder?.appending(path: "libvosk.dylib")
            #else
            let library = Bundle.main.privateFrameworksURL?.appending(path: "Vosk.framework/Vosk")
            #endif
            guard let folder, let library, FileManager.default.fileExists(atPath: library.path) else {
                throw VoiceControl.Failure(reason: "In der App fehlt Vosk. Wie es hineinkommt, steht in der README.")
            }
            return (try VoskRecognizer(library: library, model: folder.appending(path: "model"), calls: list), list)
        })
    }

    var body: some Scene {
        #if os(macOS)
        Window("sqwhere", id: "main") { content.frame(minWidth: 820, minHeight: 560) }
            .defaultSize(width: 1100, height: 760)
            .commands { commands }

        Settings { SettingsView().frame(width: 380) }
        #else
        WindowGroup { content.modifier(StaysAwake(isOn: voice.isOn)) }
            .commands { commands }
        #endif
    }

    private var content: some View {
        ContentView(session: session, voice: voice)
            .onChange(of: showsPaths, initial: true) { session.showsPaths = showsPaths }
            .onChange(of: isMentalImage, initial: true) { session.isMentalImage = isMentalImage }
            .onAppear {
                session.start(calls: Bundle.main.url(forResource: "sd_calls", withExtension: "dat"),
                              animations: Bundle.main.url(forResource: "taminations", withExtension: nil), level: level)
            }
    }

    /// The menus, on the iPad only the shortcuts of a connected keyboard.
    @CommandsBuilder private var commands: some Commands {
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
}

#if !os(macOS)
/// Keeps the display on while the app listens and nobody touches it.
private struct StaysAwake: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View {
        content.onChange(of: isOn, initial: true) { UIApplication.shared.isIdleTimerDisabled = isOn }
    }
}
#endif

struct SettingsView: View {
    @AppStorage("level") private var level = Level.plus

    var body: some View {
        #if os(macOS)
        Form { content }
            .padding(24)
        #else
        VStack(alignment: .leading, spacing: 6) { content }
        #endif
    }

    @ViewBuilder private var content: some View {
        Picker("Level", selection: $level) {
            Text("Mainstream").tag(Level.mainstream)
            Text("Plus").tag(Level.plus)
        }
        #if os(macOS)
        .pickerStyle(.radioGroup)
        #else
        .pickerStyle(.segmented)
        #endif
        Text("Ein neues Level gilt ab dem nächsten Start.")
            .font(.callout)
            .foregroundStyle(.secondary)
    }
}
