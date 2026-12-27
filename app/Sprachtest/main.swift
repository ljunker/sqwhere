// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import AVFoundation
import Foundation
import SqwhereSpeech

let usage = """
Aufruf: sprachtest [--vosk | --apple] [--echtzeit] [--wörter] [--vosk-ordner PFAD] AUFNAHME.wav ...

Lässt die Spracherkenner Aufnahmen anhören und zeigt, welche Calls sie verstehen.
Liegt neben der Aufnahme eine Textdatei mit demselben Namen und den gerufenen Calls
der Reihe nach, zählt das Programm die Treffer.

  --vosk, --apple   nur einen der beiden Erkenner nehmen
  --echtzeit        den Ton so schnell liefern wie beim Callen. Nur so ist die
                    Verzögerung von Apples Erkenner zu messen.
  --wörter          auch zeigen, was Wort für Wort ankam
  --vosk-ordner     wo Vosk liegt, sonst build/vosk
"""

func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data((reason + "\n").utf8))
    exit(1)
}

/// Delivers a recording in pieces of 50 ms, as the mixer would.
final class Player: @unchecked Sendable {   // Only one task asks for the next piece.
    private let file: AVAudioFile
    private let converter: AVAudioConverter
    private let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(speechSampleRate), channels: 1, interleaved: false)!
    private let inRealTime: Bool
    private var begin: ContinuousClock.Instant?
    private var delivered = 0
    private var isAtEnd = false

    init(_ url: URL, inRealTime: Bool) throws {
        file = try AVAudioFile(forReading: url)
        self.inRealTime = inRealTime
        guard let converter = AVAudioConverter(from: file.processingFormat, to: format) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        converter.downmix = true
        self.converter = converter
    }

    var sound: AsyncStream<[Int16]> { AsyncStream { await self.next() } }

    private func next() async -> [Int16]? {
        if isAtEnd { return nil }
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(speechSampleRate / 20))!
        let status = converter.convert(to: buffer, error: nil) { [file] count, status in
            let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count)!
            try? file.read(into: input, frameCount: count)
            status.pointee = input.frameLength > 0 ? .haveData : .endOfStream
            return input
        }
        isAtEnd = status != .haveData
        delivered += Int(buffer.frameLength)
        if inRealTime {
            begin = begin ?? .now
            try? await Task.sleep(until: begin! + .seconds(Double(delivered) / Double(speechSampleRate)))
        }
        return Array(UnsafeBufferPointer(start: buffer.int16ChannelData![0], count: Int(buffer.frameLength)))
    }
}

/// The calls from the text file, or nil if there is none.
func readCalled(for recording: URL, list: CallList) -> [String]? {
    let url = recording.deletingPathExtension().appendingPathExtension("txt")
    guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
    var called: [String] = []
    for (number, line) in text.components(separatedBy: .newlines).enumerated() where !line.hasPrefix("#") {
        let words = CallList.spokenWords(line)
        let matches = list.calls(in: words)
        let known = matches.reduce(into: Set<Int>()) { $0.formUnion($1.words) }
        let rest = words.indices.filter { !known.contains($0) }.map { words[$0] }
        if !rest.isEmpty {
            print("  \(url.lastPathComponent), Zeile \(number + 1): „\(rest.joined(separator: " "))“ steht nicht in der Call-Liste und zählt nicht mit.")
        }
        called += matches.filter(\.entry.isCall).map(\.entry.call)
    }
    return called
}

func time(_ seconds: Double) -> String {
    seconds.isFinite ? String(format: "%2d:%04.1f", Int(seconds) / 60, seconds.truncatingRemainder(dividingBy: 60)) : "   ?  "
}

func percent(_ part: Int, of whole: Int) -> String { String(format: "%.1f %%", Double(part) / Double(max(whole, 1)) * 100) }

func report(_ comparison: Comparison) {
    for row in comparison.rows {
        switch row {
        case .right(_, let heard): print("  \(time(heard.start))    \(heard.call)")
        case .wrong(let called, let heard): print("  \(time(heard.start))  ✗ \(called)  →  verstanden: \(heard.call) (\(Int(heard.confidence * 100)) %)")
        case .missed(let called): print("            – \(called)  →  nicht verstanden")
        case .invented(let heard): print("  \(time(heard.start))  ✗ nichts  →  verstanden: \(heard.call) (\(Int(heard.confidence * 100)) %)")
        }
    }
}

func summarize(_ name: String, _ comparisons: [Comparison], showsDelay: Bool) {
    let called = comparisons.map(\.calledCount).reduce(0, +), right = comparisons.map(\.rightCount).reduce(0, +)
    let missed = comparisons.map(\.missedCount).reduce(0, +), wrong = comparisons.map(\.wrongCount).reduce(0, +)
    let delays = comparisons.flatMap(\.delays).sorted()
    print("\n\(name): \(called) Calls")
    print("  richtig           \(right)  (\(percent(right, of: called)), Ziel mindestens 90 %)")
    print("  nicht verstanden  \(missed)  (\(percent(missed, of: called)))")
    print("  falsch            \(wrong)  (\(percent(wrong, of: called)), Ziel unter 1 %)")
    if showsDelay, !delays.isEmpty {
        print(String(format: "  Verzögerung       %.2f s in der Mitte, %.2f s bei den langsamsten 10 %% (Ziel höchstens 0,5 s)",
                     delays[delays.count / 2], delays[min(delays.count * 9 / 10, delays.count - 1)]))
    }
}

var arguments = Array(CommandLine.arguments.dropFirst())
var usesVosk = true, usesApple = true, isRealTime = false, showsWords = false
var voskFolder = URL(filePath: "build/vosk")
var recordings: [URL] = []
while !arguments.isEmpty {
    switch arguments.removeFirst() {
    case "--vosk": usesApple = false
    case "--apple": usesVosk = false
    case "--echtzeit": isRealTime = true
    case "--wörter": showsWords = true
    case "--vosk-ordner":
        guard !arguments.isEmpty else { fail(usage) }
        voskFolder = URL(filePath: arguments.removeFirst())
    case let option where option.hasPrefix("-"): fail(usage)
    case let path: recordings.append(URL(filePath: path))
    }
}
guard !recordings.isEmpty, usesVosk || usesApple else { fail(usage) }
for recording in recordings where (try? AVAudioFile(forReading: recording)) == nil {
    fail("\(recording.path) fehlt oder ist keine Tonaufnahme.")
}

do {
    let list = try CallList.bundled()
    var recognizers: [(name: String, recognizer: any SpeechRecognizer)] = []
    if usesVosk {
        let vosk = try VoskRecognizer(folder: voskFolder, calls: list)
        if !vosk.unknownWords.isEmpty { print("Vosk kennt diese Wörter nicht: \(vosk.unknownWords.joined(separator: ", "))") }
        recognizers.append(("Vosk", vosk))
    }
    if usesApple {
        recognizers.append(("Apple", try await AppleRecognizer(calls: list, folder: .cachesDirectory.appending(path: "sqwhere-sprachtest"))))
    }

    for (name, recognizer) in recognizers {
        var comparisons: [Comparison] = []
        for recording in recordings {
            print("\n\(name), \(recording.lastPathComponent)")
            var heard: [HeardCall] = [], collector = CallCollector(list: list)
            for try await utterance in recognizer.utterances(in: try Player(recording, inRealTime: isRealTime).sound) {
                heard += collector.calls(in: utterance).filter { $0.kind == .call }
                if showsWords {
                    let words = utterance.words.map { "\($0.text) \(Int($0.confidence * 100))" }
                    print("  \(time(utterance.words[0].start))  | \(words.joined(separator: "  "))")
                }
            }
            if let called = readCalled(for: recording, list: list) {
                comparisons.append(Comparison(called: called, heard: heard))
                report(comparisons.last!)
            } else {
                for call in heard { print("  \(time(call.start))    \(call.call)  (\(Int(call.confidence * 100)) %)") }
            }
        }
        // Vosk decides while the sound comes in, so its delay does not depend on the speed.
        if !comparisons.isEmpty { summarize(name, comparisons, showsDelay: isRealTime || name == "Vosk") }
    }
} catch {
    fail("Fehler: \(error.localizedDescription)")
}
