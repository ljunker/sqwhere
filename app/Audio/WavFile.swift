// Copyright (C) 2026 Lars Junker
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Writes a WAV file with one channel and 16 bits. The header is corrected every second,
/// so that a crash or an empty battery costs no more than that.
final class WavFile {
    let url: URL
    private(set) var sampleCount = 0
    private let sampleRate: Int
    private let handle: FileHandle
    private var samplesInHeader = 0

    var duration: Double { Double(sampleCount) / Double(sampleRate) }

    /// Fails if the file already exists.
    init(url: URL, sampleRate: Int) throws {
        self.url = url
        self.sampleRate = sampleRate
        try Self.header(sampleCount: 0, sampleRate: sampleRate).write(to: url, options: .withoutOverwriting)
        handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
    }

    func append(_ samples: [Float]) throws {
        let integers = samples.map { Int16(($0.isFinite ? min(max($0, -1), 1) : 0) * 32767).littleEndian }
        try handle.write(contentsOf: integers.withUnsafeBytes { Data($0) })
        sampleCount += samples.count
        if sampleCount - samplesInHeader >= sampleRate { try updateHeader() }
    }

    func close() throws {
        defer { try? handle.close() }
        try updateHeader()
    }

    private func updateHeader() throws {
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: Self.header(sampleCount: sampleCount, sampleRate: sampleRate))
        try handle.seekToEnd()
        samplesInHeader = sampleCount
    }

    private static func header(sampleCount: Int, sampleRate: Int) -> Data {
        let size = sampleCount * 2
        var data = Data()
        func add(_ text: String) { data.append(contentsOf: text.utf8) }
        func add(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func add(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        add("RIFF"); add(UInt32(clamping: size + 36)); add("WAVE")
        add("fmt "); add(UInt32(16))
        add(UInt16(1)); add(UInt16(1))                               // PCM, one channel
        add(UInt32(sampleRate)); add(UInt32(sampleRate * 2))         // Bytes per second
        add(UInt16(2)); add(UInt16(16))                              // Bytes per sample, bits
        add("data"); add(UInt32(clamping: size))
        return data
    }
}
