// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import SqwhereAudio
import SwiftUI

@main
struct RecorderApp: App {
    @NSApplicationDelegateAdaptor private var delegate: Delegate

    var body: some Scene {
        Window("sqwhere Aufnahme", id: "main") {
            RecorderView(recorder: delegate.recorder)
                .frame(minWidth: 460, minHeight: 480)
                .task { await delegate.recorder.start() }
        }
        .defaultSize(width: 520, height: 600)
    }

    @MainActor final class Delegate: NSObject, NSApplicationDelegate {
        let recorder = Recorder()

        func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
        func applicationWillTerminate(_ notification: Notification) { recorder.stopRecording() }
    }
}
