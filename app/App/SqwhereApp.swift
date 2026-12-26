// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import SqwhereCore
import SwiftUI

@main
struct SqwhereApp: App {
    @State private var session = Session()
    @AppStorage("level") private var level = Level.plus
    @AppStorage("showsPaths") private var showsPaths = true
    @AppStorage("mentalImage") private var isMentalImage = false

    var body: some Scene {
        Window("sqwhere", id: "main") {
            ContentView(session: session)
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
