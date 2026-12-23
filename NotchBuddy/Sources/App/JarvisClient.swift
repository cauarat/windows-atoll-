#if !APPSTORE

import Foundation

/// The questions Notchy asks Jarvis, which runs on this machine.
///
/// No `Origin` and no credentials: Jarvis takes a request without one as coming
/// from the machine itself, and nothing here signs in to anything.
struct JarvisClient: Sendable {
    enum Failure: Error { case unreachable, refused(Int) }

    let base: URL

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.httpShouldSetCookies = false
        c.timeoutIntervalForResource = 600
        return URLSession(configuration: c)
    }()

    func get(_ path: String, timeout: TimeInterval = 25) async throws -> Data { try await send(path, body: nil, timeout: timeout) }

    /// Jarvis's mark for everything the notices are made of. Given the last one,
    /// he answers when something changed, or in 25 seconds with the same mark.
    /// Nil: he is away, or is one from before this question.
    func pulse(since mark: String? = nil) async -> String? {
        let last = mark?.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
        guard let data = try? await send("/api/pulso" + (last.map { "?desde=\($0)" } ?? ""), body: nil, timeout: mark == nil ? 5 : 40),
              let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let now = o["marca"] as? String, !now.isEmpty else { return nil }
        return now
    }

    func post(_ path: String, _ body: Data, timeout: TimeInterval = 60) async throws -> Data {
        try await send(path, body: body, timeout: timeout)
    }

    private func send(_ path: String, body: Data?, timeout: TimeInterval) async throws -> Data {
        // Every question goes through here, so none leaves a computer without him.
        guard JarvisPermit.here, let url = URL(string: path, relativeTo: base) else { throw Failure.unreachable }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let answer: (Data, URLResponse)
        do { answer = try await Self.session.data(for: request) } catch { throw Failure.unreachable }
        let status = (answer.1 as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Failure.refused(status) }
        return answer.0
    }
}

/// What one of Jarvis's tools answered: a sentence, and a card of fields.
@MainActor
struct JarvisReply {
    let speech: String
    let card: [String: Any]
    /// Its number, for work he does in the background.
    let id: Int?

    init(_ data: Data) {
        let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        speech = root["speech"] as? String ?? root["error"] as? String ?? ""
        card = root["card"] as? [String: Any] ?? (root["error"] != nil ? ["erro": "erro"] : [:])
        id = root["id"] as? Int
    }

    var failed: Bool { (card["erro"] as? String).map { !$0.isEmpty } ?? (card["erro"] as? Bool ?? false) }
    /// Jarvis's own sentence, whichever of its two places it is in.
    var says: String { (card["mensagem"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? speech }

    func text(_ key: String) -> String { card[key] as? String ?? "" }
}

#endif
