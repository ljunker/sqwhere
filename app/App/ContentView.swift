// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import SqwhereAudio
import SqwhereCore
import SqwhereVoice
import SwiftUI
#if !os(macOS)
import GameController
#endif

struct ContentView: View {
    @Bindable var session: Session
    let voice: VoiceControl

    var body: some View {
        if let reason = session.fatalError {
            ContentUnavailableView("Sd läuft nicht", systemImage: "exclamationmark.triangle",
                                   description: Text("\(reason)\n\nBitte starte die App neu."))
        } else {
            #if os(macOS)
            HStack(spacing: 0) {
                SquareView(session: session)
                Divider()
                CallerPanel(session: session, voice: voice)
                    .frame(width: 320)
            }
            #else
            GeometryReader { screen in
                // An iPad held upright has more room below the square than beside it, but
                // not while its keyboard is on the screen.
                let isUpright = screen.size.height > screen.size.width
                let layout = isUpright ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
                layout {
                    SquareView(session: session)
                    Divider()
                    CallerPanel(session: session, voice: voice, isWide: isUpright)
                        .frame(width: isUpright ? nil : 360, height: isUpright ? 420 : nil)
                }
            }
            #endif
        }
    }
}

/// Everything the caller needs and the audience does not.
struct CallerPanel: View {
    @Bindable var session: Session
    let voice: VoiceControl
    /// Two columns instead of one.
    var isWide = false
    @AppStorage("showsPaths") private var showsPaths = true
    @AppStorage("mentalImage") private var isMentalImage = false
    @State private var input = ""
    @State private var cursor: TextSelection?
    @State private var selection: Int?
    @FocusState private var isTyping: Bool

    var body: some View {
        let layout = isWide ? AnyLayout(HStackLayout(alignment: .top, spacing: 24)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
        layout {
            VStack(alignment: .leading, spacing: 14) { calls }
            if !isWide { Divider() }
            VStack(alignment: .leading, spacing: 14) { controls }
        }
        .padding(16)
        .onAppear { isTyping = Self.hasKeyboard }
    }

    /// Without a keyboard, typing would cover half of the iPad.
    private static var hasKeyboard: Bool {
        #if os(macOS)
        true
        #else
        GCKeyboard.coalesced != nil
        #endif
    }

    @ViewBuilder private var calls: some View {
        VoicePanel(voice: voice)
        Divider()
        TextField("Calls eingeben", text: $input, selection: $cursor)
            .textFieldStyle(.roundedBorder)
            .font(.title3)
            .autocorrectionDisabled()
            #if !os(macOS)
            .textInputAutocapitalization(.never)
            .submitLabel(.go)
            #endif
            .focused($isTyping)
            .onSubmit(submit)
            .onChange(of: input) {
                selection = nil
                session.suggest(for: input)
            }
            .onKeyPress(.downArrow) { select(+1) }
            .onKeyPress(.upArrow) { select(-1) }
            .onKeyPress(.tab) {
                guard !session.suggestions.isEmpty else { return .ignored }
                fill(session.suggestions[selection ?? 0])
                return .handled
            }

        if let notice = session.visibleNotice {
            Label(notice.text, systemImage: notice.kind == .problem ? "xmark.octagon.fill" : "info.circle")
                .foregroundStyle(notice.kind == .problem ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }

        if session.suggestions.isEmpty { history } else { suggestions }
    }

    @ViewBuilder private var controls: some View {
        LabeledContent("Formation", value: session.formation.isEmpty ? "ohne Namen" : session.formation)
        LabeledContent("Abschluss", value: resolveText)
        HStack {
            Slider(value: $session.beatsPerMinute, in: 90...150) { Text("Tempo") }
            Text("\(Int(session.beatsPerMinute.rounded())) BPM")
                .monospacedDigit()
                .fixedSize()
                .frame(minWidth: 64, alignment: .trailing)
        }
        .disabled(!showsPaths)
        #if os(macOS)
        HStack {
            pathsToggle
            Spacer()
            imageToggle
        }
        #else
        pathsToggle
        imageToggle
        #endif
        HStack {
            Button("Zurück", systemImage: "arrow.uturn.backward") { session.undo() }
                .disabled(session.history.isEmpty)
                .help("Letzten Call zurücknehmen (⌘Z)")
            Button("Neu aufstellen", systemImage: "square.grid.2x2") { session.reset() }
                .disabled(session.history.isEmpty)
                .help("Zurück in die Grundaufstellung (⌘R)")
        }
        #if !os(macOS)
        .buttonStyle(.bordered)
        .lineLimit(1)
        #endif
        #if !os(macOS)
        SettingsView()
        #endif
    }

    private var pathsToggle: some View {
        Toggle("Laufwege", isOn: $showsPaths)
            .help("Aus: sofort die Endstellung zeigen (⌘L)")
    }

    private var imageToggle: some View {
        Toggle("Mental Image", isOn: $isMentalImage)
            .help("Nur Boy 1 ist zu erkennen (⌘I)")
    }

    /// Fingers need more room than a mouse pointer.
    private static var rowPadding: CGFloat {
        #if os(macOS)
        3
        #else
        9
        #endif
    }

    private var resolveText: String {
        if session.isHome { return "zu Hause" }
        if isMentalImage { return "verdeckt" }
        return session.getout.isEmpty ? "noch keiner" : session.getout
    }

    private var suggestions: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(session.suggestions.enumerated()), id: \.offset) { index, call in
                        Button { choose(call) } label: {
                            Text(call)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, Self.rowPadding)
                                .padding(.horizontal, 8)
                                .background(index == selection ? Color.accentColor.opacity(0.25) : .clear,
                                            in: .rect(cornerRadius: 5))
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .onChange(of: selection) { if let selection { proxy.scrollTo(selection) } }
        }
        .frame(maxHeight: .infinity)
    }

    private var history: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(session.history.enumerated()), id: \.offset) { index, call in
                        HStack(alignment: .firstTextBaseline) {
                            Text("\(index + 1)")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 24, alignment: .trailing)
                            Text(call)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: session.history.count) { proxy.scrollTo(session.history.count - 1) }
        }
        .frame(maxHeight: .infinity)
    }

    private func select(_ step: Int) -> KeyPress.Result {
        guard !session.suggestions.isEmpty else { return .ignored }
        let next = (selection ?? -1) + step
        selection = next < 0 ? nil : min(next, session.suggestions.count - 1)
        return .handled
    }

    private func submit() {
        if let selection, session.suggestions.indices.contains(selection) {
            choose(session.suggestions[selection])
        } else if !input.trimmingCharacters(in: .whitespaces).isEmpty {
            dance(input)
        }
    }

    /// Suggestions such as "square thru <N>" still need something from the caller.
    private func choose(_ call: String) {
        if call.contains("<") { fill(call) } else { dance(call) }
    }

    private func fill(_ call: String) {
        isTyping = true
        guard let start = call.firstIndex(of: "<"), let end = call[start...].firstIndex(of: ">"),
              call[end...].contains(",") else {
            input = String(call.prefix { $0 != "<" })
            return
        }
        // More follows, so let the caller type over the gap.
        input = call
        cursor = TextSelection(range: start..<call.index(after: end))
    }

    private func dance(_ call: String) {
        Task {
            input = await session.call(call)
            isTyping = Self.hasKeyboard
        }
    }
}
