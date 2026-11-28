import Foundation
import os

// MARK: - PiP spike: the measurement log (throwaway branch, never merged)
//
// One line per event, tab-separated: local ISO-8601 time with milliseconds, a category, the message.
// Written to Documents/pip-spike.log, which Files shows under On My iPhone → Notchy (the spike turns on
// UIFileSharingEnabled), and which `xcrun devicectl device copy from` pulls to the Mac. Safe to call
// from any thread: every write goes through one serial queue. The file keeps the iPhone's default data
// protection (until first unlock), so it is still written while the phone is locked.

final class SpikeLog: @unchecked Sendable {
    static let shared = SpikeLog()

    let url: URL
    private let queue = DispatchQueue(label: "com.cauarati.NotchyPhone.spike-log")
    private var handle: FileHandle?
    private let formatter: ISO8601DateFormatter
    private let logger = Logger(subsystem: "com.cauarati.NotchyPhone", category: "spike")
    private var recent: [String] = []

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        url = docs.appendingPathComponent("pip-spike.log")
        formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = .current
        queue.sync { open() }
    }

    func log(_ category: String, _ message: String) {
        let date = Date()
        queue.async { [self] in
            let line = "\(formatter.string(from: date))\t\(category)\t\(message)"
            logger.log("\(category, privacy: .public) \(message, privacy: .public)")
            recent.append(line)
            if recent.count > 300 { recent.removeFirst(recent.count - 300) }
            if handle == nil { open() }
            if let data = (line + "\n").data(using: .utf8) {
                do { try handle?.write(contentsOf: data) } catch { handle = nil }
            }
        }
    }

    /// The last lines, newest last, for the spike panel.
    func tail(_ count: Int = 40) -> [String] {
        queue.sync { Array(recent.suffix(count)) }
    }

    func clear() {
        queue.sync {
            try? handle?.close()
            handle = nil
            try? FileManager.default.removeItem(at: url)
            recent.removeAll()
            open()
        }
        log("log", "cleared")
    }

    private func open() {
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        handle = try? FileHandle(forWritingTo: url)
        _ = try? handle?.seekToEnd()
    }
}
