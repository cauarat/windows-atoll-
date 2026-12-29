//
//  VoiceAudio.swift
//  Notchy
//
//  A received voice message in a form this Mac plays from end to end.
//
//  WhatsApp records Opus in an Ogg file, and `AVAudioPlayer` only half plays
//  one: it stops about two seconds short, starts over on every jump, and some
//  files it does not play at all. Reading the same file from its first frame
//  to its last is exact. So that is done once, into plain PCM, and the player
//  gets that: whole, right after a jump, at any speed.
//
//  A browser records the same Opus in WebM, which macOS does not open. Its
//  packets are moved into Ogg first, untouched. Anything else is handed back
//  as it came.
//
//  Windows and Linux need none of this: the webview plays both.
//

import AVFoundation
import Foundation

enum VoiceAudio {
    /// What to play and what to write down, for the bytes a service sent. The
    /// same bytes when they need nothing, or when they could not be read.
    static func playable(_ data: Data) async -> Data {
        await Task.detached(priority: .userInitiated) { decoded(data) ?? data }.value
    }

    /// The clip as a WAV file, or nil for one that is neither Ogg nor WebM, or
    /// that does not decode.
    static func decoded(_ data: Data) -> Data? {
        guard let ogg = data.starts(with: Array("OggS".utf8)) ? data : oggFromWebM(data) else { return nil }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Notchy Voice " + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("clip.ogg")
        let result = folder.appendingPathComponent("clip.wav")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try ogg.write(to: source)
            guard try writePCM(from: source, to: result) > 0 else { return nil }
            // Mapped: the pages stay readable once the file is gone, and a long
            // clip does not have to sit in memory.
            return try Data(contentsOf: result, options: .alwaysMapped)
        } catch {
            return nil
        }
    }

    /// Straight through, never from the middle: a position set on an Ogg file
    /// lands somewhere else. Returns how many frames there were.
    private static func writePCM(from source: URL, to result: URL) throws -> AVAudioFramePosition {
        let clip = try AVAudioFile(forReading: source, commonFormat: .pcmFormatInt16, interleaved: true)
        let format = clip.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000) else { return 0 }
        // The WAV's length is written into its header when it is let go of.
        let wav = try AVAudioFile(forWriting: result, settings: format.settings,
                                  commonFormat: .pcmFormatInt16, interleaved: true)
        var frames: AVAudioFramePosition = 0
        while true {
            buffer.frameLength = 0
            // The end of the file is an error here, not an empty read; and a
            // clip that breaks off half way is still worth hearing.
            try? clip.read(into: buffer)
            guard buffer.frameLength > 0 else { return frames }
            try wav.write(from: buffer)
            frames += AVAudioFramePosition(buffer.frameLength)
        }
    }

    // MARK: - WebM

    /// The Opus of a WebM recording in an Ogg file, or nil when there is none.
    static func oggFromWebM(_ data: Data) -> Data? {
        guard data.starts(with: [0x1A, 0x45, 0xDF, 0xA3]) else { return nil }
        let bytes = [UInt8](data)
        var at = 0
        var head: [UInt8]?
        var packets: [ArraySlice<UInt8>] = []

        /// An EBML number: how long it is stands in its leading zeros. Nil past
        /// the end; `Int.max` for "size unknown", which a live recorder writes.
        func number(keepingMarker: Bool) -> Int? {
            guard at < bytes.count, bytes[at] != 0 else { return nil }
            let length = bytes[at].leadingZeroBitCount + 1
            guard at + length <= bytes.count else { return nil }
            var value = keepingMarker ? Int(bytes[at]) : Int(bytes[at]) & ((1 << (8 - length)) - 1)
            var unknown = value == (1 << (8 - length)) - 1
            for byte in bytes[at + 1..<at + length] {
                value = value << 8 | Int(byte)
                unknown = unknown && byte == 0xFF
            }
            at += length
            return unknown && !keepingMarker ? Int.max : value
        }

        // What holds something wanted is stepped into, the rest over.
        let holders: Set<Int> = [0x18538067, 0x1654AE6B, 0xAE, 0x1F43B675, 0xA0]
        while let id = number(keepingMarker: true), let size = number(keepingMarker: false) {
            if holders.contains(id) { continue }
            guard size <= bytes.count - at else { break }
            let content = bytes[at..<at + size]
            at += size
            switch id {
            case 0x63A2 where content.starts(with: Array("OpusHead".utf8)):
                head = Array(content)
            case 0xA3, 0xA1:
                // Track, two bytes of time, flags; then the packet. Laced
                // blocks hold several, and no recorder makes them for voice.
                guard content.count > 4, content[content.startIndex + 3] & 0x06 == 0 else { return nil }
                packets.append(content.dropFirst(4))
            default:
                break
            }
        }
        guard let head, !packets.isEmpty else { return nil }

        var ogg = Data()
        var sequence: UInt32 = 0
        func page(_ packet: some Collection<UInt8>, granule: Int, flags: UInt8 = 0) {
            ogg.append(contentsOf: oggPage(packet, granule: granule, sequence: sequence, flags: flags))
            sequence += 1
        }
        page(head, granule: 0, flags: 0x02)
        page(Array("OpusTags".utf8) + [6, 0, 0, 0] + Array("Notchy".utf8) + [0, 0, 0, 0], granule: 0)
        var granule = 0
        for (index, packet) in packets.enumerated() {
            granule += samples(in: packet)
            page(packet, granule: granule, flags: index == packets.count - 1 ? 0x04 : 0)
        }
        return ogg
    }

    /// How long an Opus packet lasts, at 48 kHz: its first byte says (RFC 6716, 3.1).
    private static func samples(in packet: ArraySlice<UInt8>) -> Int {
        guard let first = packet.first else { return 0 }
        let config = Int(first >> 3)
        let frame: Int
        switch config {
        case ..<12: frame = [480, 960, 1920, 2880][config & 3]
        case ..<16: frame = [480, 960][config & 1]
        default:    frame = [120, 240, 480, 960][config & 3]
        }
        switch first & 3 {
        case 0:  return frame
        case 3:  return frame * Int((packet.dropFirst().first ?? 0) & 0x3F)
        default: return frame * 2
        }
    }

    /// One page holding one packet (RFC 3533, 6).
    private static func oggPage(_ packet: some Collection<UInt8>, granule: Int,
                                sequence: UInt32, flags: UInt8) -> [UInt8] {
        func little<T: FixedWidthInteger>(_ value: T) -> [UInt8] {
            withUnsafeBytes(of: value.littleEndian, Array.init)
        }
        let lacing = [UInt8](repeating: 255, count: packet.count / 255) + [UInt8(packet.count % 255)]
        var page = Array("OggS".utf8) + [0, flags] + little(Int64(granule)) + little(UInt32(1))
            + little(sequence) + [0, 0, 0, 0, UInt8(lacing.count)] + lacing + packet
        var crc: UInt32 = 0
        for byte in page {
            crc ^= UInt32(byte) << 24
            for _ in 0..<8 { crc = crc & 0x8000_0000 != 0 ? crc << 1 ^ 0x04C1_1DB7 : crc << 1 }
        }
        page.replaceSubrange(22..<26, with: little(crc))
        return page
    }
}
