import CryptoKit
import Foundation
import Security

// Checks the Mac side of the phone link against the vectors of the Windows/Linux server
// (windows/src-tauri/src/phone_link/: pairing.rs, discovery.rs, admission.rs, hub.rs, server.rs) and
// the Android client (ProtocolTest.kt): the bytes the Mac produces must be the bytes the phone expects.
// Compiled by scripts/test-phone-link.sh with the pure files of NotchBuddy/Sources/App/PhoneLink/.

nonisolated(unsafe) var failures = 0
func check(_ condition: @autoclosure () -> Bool, _ what: String, line: Int = #line) {
    if !condition() { failures += 1; print("FAIL line \(line): \(what)") }
}

final class MemStore: PhoneLinkSecretStore, @unchecked Sendable {
    var values: [String: String] = [:]
    var refuse = false
    func get(_ key: String) -> String? { values[key] }
    func set(_ key: String, _ value: String) -> Bool {
        if refuse { return false }
        values[key] = value
        return true
    }
}

final class Recorder: PhoneLinkHost, @unchecked Sendable {
    var decisions: [(String, Bool)] = []
    var answers: [(String, [[String]])] = []
    func decide(requestId: String, allow: Bool) { decisions.append((requestId, allow)) }
    func answer(requestId: String, picks: [[String]]) { answers.append((requestId, picks)) }
    var media: [(String, Double?)] = []
    var reads: [String] = []
    var replies: [(String, String)] = []
    /// Replies are answered by hand when this is on, with `answerReply`.
    var holdsReplies = false
    var held: [@Sendable (String?) -> Void] = []
    func media(action: String, time: Double?) { media.append((action, time)) }
    func markRead(id: String) { reads.append(id) }
    func reply(messageId: String, text: String, reply: @escaping @Sendable (String?) -> Void) {
        replies.append((messageId, text))
        if holdsReplies { held.append(reply) } else { reply(nil) }
    }
    func answerReply(_ reason: String?) { held.removeFirst()(reason) }
}

/// A fake phone: collects the lines the hub sends it.
final class Phone: @unchecked Sendable {
    var lines: [String] = []
    var closed: (String, String)?
    var full = false
    func send(_ out: PhoneLinkOut) -> Bool {
        if full { return false }
        switch out {
        case .line(let l): lines.append(l)
        case .close(let c, let m): closed = (c, m)
        }
        return true
    }
    func types() -> [String] {
        lines.compactMap { l in
            ((try? JSONSerialization.jsonObject(with: Data(l.utf8))) as? [String: Any])?["type"] as? String
        }
    }
    func last(_ type: String) -> [String: Any]? {
        for l in lines.reversed() {
            if let o = (try? JSONSerialization.jsonObject(with: Data(l.utf8))) as? [String: Any], o["type"] as? String == type { return o }
        }
        return nil
    }
}

@main
enum PhoneLinkTests {
    static func main() {
        let P = PhoneLinkProtocol.self
        fingerprints(P); pairing(P); discovery(P); local(P); text(P)
        framing(); incoming(); admission(); identity(); hub(); questions(); caps(); usage()
        servicePills(); islandCards(); islandCommands(); replyOnce(); messageTexts()
        if failures > 0 { print("\(failures) FAILED"); exit(1) }
        print("PhoneLink tests: all passed")
    }

    // MARK: Vectors shared with Rust and Kotlin

    static func fingerprints(_ P: PhoneLinkProtocol.Type) {
        // Vector computed independently (Node, Python) and used by android ProtocolTest.kt.
        check(P.fingerprint(pillId: "agent_codex", sessionId: "sess-1", tool: "Bash", command: "rm -rf build", inputKey: "k1")
              == "0b2944f472c9dda6c1d369e7c161730641be8e67174c8eb67c887a2fe0ccd30d", "fingerprint vector")
        let base = P.fingerprint(pillId: "p", sessionId: "s", tool: "t", command: "c", inputKey: "i")
        check(base != P.fingerprint(pillId: "p", sessionId: "s", tool: "t", command: "c2", inputKey: "i"), "command matters")
        check(base != P.fingerprint(pillId: "p", sessionId: "s2", tool: "t", command: "c", inputKey: "i"), "session matters")
        check(P.fingerprint(pillId: "a", sessionId: "bc", tool: "t", command: "c", inputKey: "i")
              != P.fingerprint(pillId: "ab", sessionId: "c", tool: "t", command: "c", inputKey: "i"), "field boundaries matter")
        check(P.sha256Hex(Data()) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", "sha256 of nothing")
    }

    static func pairing(_ P: PhoneLinkProtocol.Type) {
        let link = P.pairingLink(host: "192.168.1.20", port: 47830, fingerprint: String(repeating: "ab", count: 32),
                                 token: "tok_en-1234567890abcd", name: "Léa's PC & co")
        check(link == "notchy://pair?v=1&host=192.168.1.20&port=47830&fp=\(String(repeating: "ab", count: 32))&token=tok_en-1234567890abcd&name=L%C3%A9a%27s%20PC%20%26%20co",
              "pairing link vector (pairing.rs)")
        check(P.isToken(String(repeating: "a", count: 16)), "16 chars")
        check(P.isToken(String(repeating: "A-_9", count: 32)), "128 chars of the alphabet")
        check(!P.isToken(String(repeating: "a", count: 15)), "15 chars")
        check(!P.isToken(String(repeating: "a", count: 129)), "129 chars")
        check(!P.isToken("aaaaaaaaaaaaaaa!"), "bad char")
        check(!P.isToken("aaaaaaaaaaaaaaa "), "space")
        check(!P.isToken(""), "empty")
        let a = P.randomToken(), b = P.randomToken()
        check(P.isToken(a) && P.isToken(b) && a != b && a.count == 32, "random tokens are valid and differ")
        // The longest realistic link stays under what the phone accepts (2 048 characters).
        let long = P.pairingLink(host: "2001:db8:aaaa:bbbb:cccc:dddd:eeee:ffff", port: 47830, fingerprint: String(repeating: "ab", count: 32),
                                 token: String(repeating: "t", count: 128), name: String(repeating: "é", count: 48))
        check(long.count < 2048, "long link \(long.count)")
    }

    static func discovery(_ P: PhoneLinkProtocol.Type) {
        let fp = "AB12CD34EF56AB78901234567890ABCDEF1234567890ABCDEF1234567890ABCD"
        check(P.fingerprintId(fp) == "ab12cd34ef56ab78", "id is 16 lowercase hex")
        check(P.fingerprintId(fp.lowercased()) == "ab12cd34ef56ab78", "lowercase input")
        check(P.fingerprintId("zz12cd34ef56ab78901234") == nil, "not hex")
        check(P.fingerprintId("abcd") == nil && P.fingerprintId("") == nil, "too short")
        check(P.txtRecord(fingerprint: fp) == ["v": "1", "fp": "ab12cd34ef56ab78"], "TXT: v and fp, nothing else")
        check(P.txtRecord(fingerprint: "not a fingerprint") == nil, "no TXT without a fingerprint")
        check(P.serviceType == "_notchy._tcp", "service type")
        check(P.instanceName("Rhytam's Mac") == "Rhytam's Mac", "instance is the name")
        check(P.instanceName("   ") == "Notchy", "empty name")
        check(P.instanceName(String(repeating: "x", count: 100)).count == 48, "name cut at 48")
    }

    static func local(_ P: PhoneLinkProtocol.Type) {
        for ok in ["192.168.1.20", "10.0.0.5", "172.16.3.4", "172.31.255.255", "127.0.0.1", "169.254.7.7", "::1", "fd12:3456::1", "fe80::1", "::ffff:192.168.0.9"] {
            check(P.isLocal(address: ok), "\(ok) is local")
        }
        for no in ["8.8.8.8", "172.32.0.1", "100.64.0.1", "2001:db8::1", "::ffff:8.8.8.8", "0.0.0.0", "nonsense"] {
            check(!P.isLocal(address: no), "\(no) is not local")
        }
    }

    static func text(_ P: PhoneLinkProtocol.Type) {
        check(P.projectName("/Users/someone/private/proj") == "proj", "only the folder name")
        check(P.projectName("C:\\Users\\x\\proj\\") == "proj", "windows path")
        check(P.projectName("/") == nil && P.projectName("..") == nil && P.projectName("") == nil, "nothing usable")
        check(P.isColor("#2DD4BF") && P.isColor("#abcdef") && !P.isColor("2DD4BF") && !P.isColor("#2DD4B") && !P.isColor("#GGGGGG"), "colours")
        check(P.clip("héllo", 2) == "hé", "clip on a character")
        check(P.cleanSteps(["", " ", "a", String(repeating: "x", count: 300)]).map(\.count) == [1, 200], "steps")
        check(P.cleanSteps((0..<30).map { "s\($0)" }).count == 20, "at most 20 steps")
        check(P.constantEq("abc", "abc") && !P.constantEq("abc", "abd") && !P.constantEq("abc", "ab"), "constant-time equality")
    }

    // MARK: Framing

    static func framing() {
        var r = PhoneLinkLineReader()
        check(r.feed(Data("{\"a\":1}\n{\"b\"".utf8))?.count == 1, "one complete line")
        check(r.feed(Data(":2}\r\n\n".utf8))?.count == 1, "the rest, CRLF dropped, empty line skipped")
        // A line of exactly 64 KiB is accepted, one byte more is a protocol error.
        var exact = PhoneLinkLineReader()
        let ok = exact.feed(Data(String(repeating: "a", count: PhoneLinkProtocol.maxLine).utf8 + [0x0A]))
        check(ok?.count == 1, "64 KiB line accepted")
        var over = PhoneLinkLineReader()
        check(over.feed(Data(String(repeating: "a", count: PhoneLinkProtocol.maxLine + 1).utf8 + [0x0A])) == nil, "64 KiB + 1 refused")
        var endless = PhoneLinkLineReader()
        check(endless.feed(Data(String(repeating: "a", count: PhoneLinkProtocol.maxLine + 10).utf8)) == nil, "no newline within the limit")
        var split = PhoneLinkLineReader()
        check(split.feed(Data(String(repeating: "a", count: 40_000).utf8))?.isEmpty == true, "half a big line waits")
        check(split.feed(Data((String(repeating: "a", count: 20_000) + "\n").utf8))?.count == 1, "and completes")
    }

    static func incoming() {
        func parse(_ s: String) -> PhoneLinkIncoming? { PhoneLinkIncoming.parse(Data(s.utf8)) }
        check(parse("{\"type\":\"hello\",\"v\":1,\"token\":\"tok\",\"device\":\"Pixel\",\"caps\":[\"details\",\"chat\"]}")
              == .hello(token: "tok", version: 1, device: "Pixel", caps: ["details", "chat"]), "hello")
        check(parse("{\"type\":\"hello\"}") == .hello(token: "", version: nil, device: "", caps: []), "bare hello")
        check(parse("{\"type\":\"ping\"}") == .ping && parse("{\"type\":\"bye\"}") == .bye, "ping, bye")
        check(parse("{\"type\":\"decision\",\"fingerprint\":\"f\",\"decision\":\"allow\"}") == .decision(fingerprint: "f", decision: "allow"), "decision")
        check(parse("{\"type\":\"answer\",\"fingerprint\":\"f\",\"picks\":[[\"a\"],[\"b\",\"c\"]]}") == .answer(fingerprint: "f", picks: [["a"], ["b", "c"]]), "answer")
        check(parse("{\"type\":\"answer\",\"fingerprint\":\"f\",\"picks\":[]}") == .other(type: "answer"), "empty picks")
        check(parse("{\"type\":\"answer\",\"fingerprint\":\"f\",\"picks\":[[1]]}") == .other(type: "answer"), "picks must be strings")
        check(parse("{\"type\":\"answer\",\"fingerprint\":\"f\",\"picks\":[[\"a\"],[\"a\"],[\"a\"],[\"a\"],[\"a\"]]}") == .other(type: "answer"), "at most 4 questions")
        check(parse("{\"type\":\"chatSend\"}") == .other(type: "chatSend"), "unknown types are ignored, not errors")
        check(parse("not json") == nil && parse("[1]") == nil, "not an object")
    }

    // MARK: Admission (admission.rs)

    static func admission() {
        typealias A = PhoneLinkAdmission
        let a = A()
        let t1 = a.admit("192.168.1.50")
        let t2 = a.admit("192.168.1.50")
        check(t1 != nil && t2 != nil, "two silent connections from one address")
        check(a.admit("192.168.1.50") == nil, "the third from one address")
        check(a.admit("192.168.1.51") != nil, "another address is not affected")
        t1?.release()
        check(a.admit("192.168.1.50") != nil, "a closed connection frees its place")

        // Strangers share a pool smaller than the whole.
        let b = A()
        var held: [A.Ticket] = []
        for n in 0..<(A.maxUnauthStrangers / A.maxUnauthPerAddress) {
            for _ in 0..<A.maxUnauthPerAddress { if let t = b.admit("10.0.0.\(n + 1)") { held.append(t) } }
        }
        check(held.count == A.maxUnauthStrangers, "stranger pool is \(A.maxUnauthStrangers)")
        check(b.admit("10.0.0.99") == nil, "the stranger pool is full")
        check(held.count < A.maxConnections, "slots are left for known phones")

        // A flood from many addresses cannot lock out the paired phone.
        let c = A()
        c.admit("192.168.1.20")?.authenticated()
        check(c.knows("192.168.1.20"), "authenticated address remembered")
        var flood: [A.Ticket] = []
        for n in 0..<50 { if let t = c.admit("192.168.1.\(100 + n)") { flood.append(t) } }
        check(flood.count == A.maxUnauthStrangers, "the flood is capped")
        let phone = c.admit("192.168.1.20")
        check(phone != nil, "the paired phone still gets in")
        phone?.authenticated()
        let again = c.admit("192.168.1.20")
        check(again != nil, "and can reconnect during the flood")
        again?.authenticated()
        check(c.counts.1 == A.maxUnauthStrangers && c.counts.0 <= A.maxConnections, "counts")

        // A flood from one address leaves every other address alone.
        let d = A()
        var one: [A.Ticket] = []
        for _ in 0..<20 { if let t = d.admit("192.168.1.66") { one.append(t) } }
        check(d.admit("192.168.1.20") != nil, "a newcomer still connects")

        // Authenticating is counted once and frees the unauthenticated place.
        let e = A()
        let t = e.admit("192.168.1.20")!
        t.authenticated(); t.authenticated()
        check(e.counts.0 == 1 && e.counts.1 == 0, "authenticated once")
        let u1 = e.admit("192.168.1.20"), u2 = e.admit("192.168.1.20")
        check(u1 != nil && u2 != nil, "authenticated connection no longer counts against the per-address limit")

        // The total never goes over eight, even for known phones.
        let f = A()
        var all: [A.Ticket] = []
        for n in 0..<A.maxConnections { let x = f.admit("192.168.1.\(10 + n)")!; x.authenticated(); all.append(x) }
        check(f.admit("192.168.1.10") == nil, "no ninth connection")

        // Places come back when tickets are released or dropped, whatever their state.
        let g = A()
        do {
            let x = g.admit("192.168.1.20")!
            _ = g.admit("192.168.1.21")
            x.authenticated()
        }
        check(g.counts.0 == 0 && g.counts.1 == 0, "dropped tickets give their places back")

        // The wait is shorter when the pool is filling up.
        let h = A()
        check(h.admit("192.168.1.1")!.wait == A.patient, "an empty server is patient")
        var more: [A.Ticket] = []
        for n in 0..<2 { more.append(h.admit("192.168.2.\(n)")!) }
        check(h.admit("192.168.3.1")!.wait == A.hurried, "hurried when strangers fill up")

        // At most eight addresses are remembered.
        let i = A()
        for n in 0..<(A.knownAddresses + 3) { i.admit("192.168.5.\(n)")?.authenticated() }
        check(!i.knows("192.168.5.0") && i.knows("192.168.5.\(A.knownAddresses + 2)"), "the oldest is forgotten")
    }

    // MARK: Identity (pairing.rs)

    static func identity() {
        let store = MemStore()
        guard let first = PhoneLinkIdentity.loadOrCreate(store: store) else { check(false, "identity created"); return }
        let again = PhoneLinkIdentity.loadOrCreate(store: store)
        check(again?.certificateDER == first.certificateDER && again?.fingerprint == first.fingerprint, "the certificate is made once and kept")
        check(first.fingerprint.count == 64 && first.fingerprint == PhoneLinkProtocol.sha256Hex(first.certificateDER), "fingerprint is the SHA-256 of the DER")
        // The system's own parser accepts it, and it carries the key we signed with.
        if let cert = SecCertificateCreateWithData(nil, first.certificateDER as CFData) {
            check((SecCertificateCopySubjectSummary(cert) as String?) == "Notchy phone link", "subject")
            var trust: SecTrust?
            check(SecTrustCreateWithCertificates(cert, SecPolicyCreateBasicX509(), &trust) == errSecSuccess, "usable as a trust object")
        } else {
            check(false, "Security parses the certificate")
        }
        // The signature verifies with the certificate's own public key.
        let parsed = parseCertificate(Array(first.certificateDER))
        check(parsed != nil, "DER structure")
        if let (tbs, signature) = parsed,
           let sig = try? P256.Signing.ECDSASignature(derRepresentation: Data(signature)) {
            check(first.privateKey.publicKey.isValidSignature(sig, for: Data(tbs)), "self-signature verifies")
        } else {
            check(false, "signature parsed")
        }
        // A damaged key means a new identity, not a crash; the new one is what is kept.
        store.values[PhoneLinkIdentity.privateKeyKey] = "zz-not-hex"
        let next = PhoneLinkIdentity.loadOrCreate(store: store)
        check(next != nil && next?.fingerprint != first.fingerprint, "damaged key: new identity")
        check(PhoneLinkIdentity.loadOrCreate(store: store)?.fingerprint == next?.fingerprint, "and kept")
        // A store that refuses writes: no identity, nothing half-saved.
        let locked = MemStore(); locked.refuse = true
        check(PhoneLinkIdentity.loadOrCreate(store: locked) == nil, "no identity without secure storage")
        check(locked.values.isEmpty, "nothing kept")
        // Tokens.
        let t = PhoneLinkIdentity.token(store: store)!
        check(PhoneLinkProtocol.isToken(t) && PhoneLinkIdentity.token(store: store) == t, "token kept")
        let n = PhoneLinkIdentity.newToken(store: store)!
        check(n != t && PhoneLinkIdentity.token(store: store) == n, "new token replaces it")
        store.values[PhoneLinkIdentity.tokenKey] = "short"
        check(PhoneLinkProtocol.isToken(PhoneLinkIdentity.token(store: store)!), "a damaged token is replaced")
        // Nothing but the store is written: the secrets are exactly what the store holds.
        check(store.values[PhoneLinkIdentity.privateKeyKey]?.count == 64, "raw key kept in the store only")
    }

    /// (to-be-signed bytes, signature DER) of a certificate, or nil if it is not Certificate ::= SEQUENCE { tbs, alg, sig }.
    static func parseCertificate(_ der: [UInt8]) -> ([UInt8], [UInt8])? {
        func read(_ b: [UInt8], _ at: Int) -> (tag: UInt8, start: Int, end: Int)? {
            guard at + 2 <= b.count else { return nil }
            var len = Int(b[at + 1]); var start = at + 2
            if len & 0x80 != 0 {
                let n = len & 0x7F
                guard n > 0, n <= 4, at + 2 + n <= b.count else { return nil }
                len = 0
                for k in 0..<n { len = len << 8 | Int(b[at + 2 + k]) }
                start = at + 2 + n
            }
            guard start + len <= b.count else { return nil }
            return (b[at], start, start + len)
        }
        guard let outer = read(der, 0), outer.tag == 0x30, outer.end == der.count,
              let tbs = read(der, outer.start), tbs.tag == 0x30,
              let alg = read(der, tbs.end), alg.tag == 0x30,
              let sig = read(der, alg.end), sig.tag == 0x03, sig.end == outer.end else { return nil }
        return (Array(der[outer.start..<tbs.end]), Array(der[(sig.start + 1)..<sig.end]))
    }

    // MARK: Hub (hub.rs)

    static func approval(_ id: String, _ command: String = "npm run build") -> PhoneApprovalIn {
        PhoneApprovalIn(requestId: id, sessionId: "s1", pillId: "integration_claude", tool: "Bash", command: command)
    }

    static func fp(_ id: String, _ command: String = "npm run build") -> String {
        PhoneLinkProtocol.fingerprint(pillId: "integration_claude", sessionId: "s1", tool: "Bash", command: command, inputKey: id)
    }

    static func hub() {
        let host = Recorder()
        let hub = PhoneLinkHub(host: host)
        let phone = Phone()
        hub.subscribe(caps: PhoneLinkCaps(), now: 1000, send: phone.send)
        check(phone.types() == ["sessions"], "a new phone first gets the sessions")
        hub.publish(sessions: [], approval: approval("req-1"), now: 1000)
        let line = phone.last("approval")
        check(line?["fingerprint"] as? String == fp("req-1"), "approval fingerprint")
        check(line?["command"] as? String == "npm run build" && line?["tool"] as? String == "Bash" && line?["truncated"] as? Bool == false, "approval fields")

        // A decision for another request changes nothing.
        check(hub.decide(fingerprint: fp("req-1", "other"), decision: "allow", now: 2000) == .noMatch, "another command")
        check(host.decisions.isEmpty, "host untouched")
        check(hub.decide(fingerprint: fp("req-1"), decision: "maybe", now: 2000) == .invalid, "neither allow nor deny")
        check(hub.decide(fingerprint: fp("req-1"), decision: "allow", now: 2000) == .applied, "applied")
        check(host.decisions.count == 1 && host.decisions[0].0 == "req-1" && host.decisions[0].1, "host answered once")
        check(phone.last("approvalResolved")?["fingerprint"] as? String == fp("req-1"), "everyone is told")
        check(hub.decide(fingerprint: fp("req-1"), decision: "allow", now: 2100) == .noMatch, "decide once")
        check(host.decisions.count == 1, "still once")

        // Same command asked twice: different requests, a late decision for the first cannot answer the second.
        hub.publish(sessions: [], approval: approval("req-2"), now: 3000)
        check(hub.decide(fingerprint: fp("req-1"), decision: "allow", now: 3001) == .noMatch, "stale request id")
        check(fp("req-1") != fp("req-2"), "same command, different fingerprints")

        // 115 s.
        hub.publish(sessions: [], approval: approval("req-3"), now: 10_000)
        check(hub.decide(fingerprint: fp("req-3"), decision: "deny", now: 10_000 + 116_000) == .late, "too late")
        check(host.decisions.count == 1, "a late decision never reaches the agent")
        hub.publish(sessions: [], approval: approval("req-4"), now: 20_000)
        check(hub.decide(fingerprint: fp("req-4"), decision: "deny", now: 20_000 + 115_000) == .applied, "exactly 115 s is still fine")
        check(host.decisions.last?.1 == false, "denied")

        // A request that waited past the TTL is dismissed when a phone connects.
        hub.publish(sessions: [], approval: approval("req-5"), now: 30_000)
        let late = Phone()
        hub.subscribe(caps: PhoneLinkCaps(), now: 30_000 + 200_000, send: late.send)
        check(!late.types().contains("approval"), "an expired request is not offered")
        check(hub.decide(fingerprint: fp("req-5"), decision: "allow", now: 30_000 + 200_001) == .noMatch, "and is gone")

        // A command over 500 characters: cut, flagged, deny only.
        let big = String(repeating: "é", count: 600)
        hub.publish(sessions: [], approval: approval("req-6", big), now: 40_000)
        let cut = phone.last("approval")
        check((cut?["command"] as? String)?.count == 500 && cut?["truncated"] as? Bool == true, "cut and flagged")
        let cutPrint = PhoneLinkProtocol.fingerprint(pillId: "integration_claude", sessionId: "s1", tool: "Bash", command: String(big.prefix(500)), inputKey: "req-6")
        check(cut?["fingerprint"] as? String == cutPrint, "fingerprint over the text as sent")
        let before = host.decisions.count
        check(hub.decide(fingerprint: cutPrint, decision: "allow", now: 40_100) == .tooLong, "allow refused")
        check(host.decisions.count == before, "agent untouched")
        check(hub.decide(fingerprint: cutPrint, decision: "deny", now: 40_200) == .applied, "deny works")

        // The island moves on: the old request is retracted.
        hub.publish(sessions: [], approval: approval("req-7"), now: 50_000)
        hub.publish(sessions: [], approval: nil, now: 50_100)
        check(phone.last("approvalResolved")?["fingerprint"] as? String == fp("req-7"), "answered at the desk: retracted")
        check(hub.decide(fingerprint: fp("req-7"), decision: "allow", now: 50_200) == .noMatch, "nothing to decide")

        // Sessions: v1 fields only, unchanged pictures are not resent, unknown states are idle.
        let h2 = PhoneLinkHub(host: Recorder())
        let p2 = Phone()
        h2.subscribe(caps: PhoneLinkCaps(), now: 0, send: p2.send)
        let s = PhoneSessionIn(pillId: "integration_claude", agent: "Claude Code", state: "working", statusText: "Editing", stepIndex: 2, stepCount: 6,
                                 steps: ["Read · README.md"], finalLine: "Done", project: "/Users/x/private/proj", color: "#2DD4BF")
        h2.publish(sessions: [s, PhoneSessionIn(pillId: "agent_gemini", agent: "Gemini CLI", state: "banana")], approval: nil, now: 5)
        let sessions = (p2.last("sessions")?["sessions"] as? [[String: Any]]) ?? []
        check(sessions.count == 2, "two sessions")
        check(Set(sessions[0].keys) == ["pillId", "agent", "state", "statusText", "stepIndex", "stepCount", "updatedAt"], "exactly the v1 fields")
        check(sessions[1]["state"] as? String == "idle", "unknown state is idle")
        let count = p2.lines.count
        h2.publish(sessions: [s, PhoneSessionIn(pillId: "agent_gemini", agent: "Gemini CLI", state: "banana")], approval: nil, now: 9)
        check(p2.lines.count == count, "an unchanged picture sends nothing")
        var s2 = s; s2.statusText = "Testing"
        h2.publish(sessions: [s2], approval: nil, now: 12)
        let changed = ((p2.last("sessions")?["sessions"] as? [[String: Any]]) ?? [])
        check(changed.count == 1 && changed[0]["updatedAt"] as? Int == 12, "a change is stamped")
        h2.publish(sessions: (0..<30).map { PhoneSessionIn(pillId: "p\($0)", agent: "a") }, approval: nil, now: 13)
        check(((p2.last("sessions")?["sessions"] as? [[String: Any]]) ?? []).count == 16, "at most 16 sessions")

        // A phone that cannot keep up is dropped, and the others are not affected.
        let slow = Phone(), fast = Phone()
        let h3 = PhoneLinkHub(host: Recorder())
        h3.subscribe(caps: PhoneLinkCaps(), now: 0, send: slow.send)
        h3.subscribe(caps: PhoneLinkCaps(), now: 0, send: fast.send)
        slow.full = true
        h3.publish(sessions: [s], approval: nil, now: 1)
        check(h3.clients == 1 && fast.types().last == "sessions", "slow phone dropped")

        // Turning off: every phone is told and closed.
        h3.kickAll(code: "closed", message: "the phone link was turned off")
        check(fast.closed?.0 == "closed" && h3.clients == 0, "kicked")
    }

    // MARK: Questions

    static func question(_ id: String) -> PhoneQuestionIn {
        PhoneQuestionIn(requestId: id, sessionId: "s1", pillId: "integration_claude", questions: [
            PhoneQuestionItemIn(question: "Which?", options: [PhoneOptionIn(label: "A", description: "first"), PhoneOptionIn(label: "B")]),
            PhoneQuestionItemIn(question: "Which ones?", options: [PhoneOptionIn(label: "X"), PhoneOptionIn(label: "Y"), PhoneOptionIn(label: "Z")], multiSelect: true),
        ])
    }

    static func qfp(_ id: String) -> String {
        PhoneLinkProtocol.fingerprint(pillId: "integration_claude", sessionId: "s1", tool: "AskUserQuestion", command: "Which?\nWhich ones?", inputKey: id)
    }

    static func questions() {
        let host = Recorder()
        let hub = PhoneLinkHub(host: host)
        let with = Phone(), without = Phone()
        hub.subscribe(caps: PhoneLinkCaps(answers: true), now: 0, send: with.send)
        hub.subscribe(caps: PhoneLinkCaps(), now: 0, send: without.send)
        hub.publishQuestion(question("q1"), now: 1000)
        let line = with.last("question")
        check(line?["fingerprint"] as? String == qfp("q1"), "question fingerprint")
        check(!without.types().contains("question"), "a phone without the capability never hears of a question")
        // A phone that connects late still gets it.
        let late = Phone()
        hub.subscribe(caps: PhoneLinkCaps(answers: true), now: 2000, send: late.send)
        check(late.types().contains("question"), "late phone gets the question")

        // Wrong answers change nothing and the question stays open.
        check(hub.answer(fingerprint: qfp("q1"), picks: [["A"]], now: 3000) == .invalid, "one list per question")
        check(hub.answer(fingerprint: qfp("q1"), picks: [["a"], ["X"]], now: 3000) == .invalid, "labels are case-sensitive")
        check(hub.answer(fingerprint: qfp("q1"), picks: [["A", "B"], ["X"]], now: 3000) == .invalid, "one label for a single choice")
        check(hub.answer(fingerprint: qfp("q1"), picks: [["A"], []], now: 3000) == .invalid, "at least one for multiple")
        check(hub.answer(fingerprint: qfp("q1"), picks: [["A"], ["X", "X"]], now: 3000) == .invalid, "distinct labels")
        check(hub.answer(fingerprint: qfp("q1"), picks: [["A"], ["Q"]], now: 3000) == .invalid, "unknown label")
        check(host.answers.isEmpty, "the agent heard nothing")
        check(hub.answer(fingerprint: "nope", picks: [["A"], ["X"]], now: 3000) == .noMatch, "another question")
        check(hub.answer(fingerprint: qfp("q1"), picks: [["B"], ["X", "Z"]], now: 3000) == .applied, "valid answer")
        check(host.answers.count == 1 && host.answers[0].0 == "q1" && host.answers[0].1 == [["B"], ["X", "Z"]], "host got the picks")
        check(with.last("approvalResolved")?["fingerprint"] as? String == qfp("q1"), "the question is closed")
        check(hub.answer(fingerprint: qfp("q1"), picks: [["B"], ["X"]], now: 3100) == .noMatch, "answered once")

        // Too late.
        hub.publishQuestion(question("q2"), now: 10_000)
        check(hub.answer(fingerprint: qfp("q2"), picks: [["A"], ["X"]], now: 10_000 + 116_000) == .late, "late answer")
        check(host.answers.count == 1, "never applied")

        // Questions that do not fit are not offered (they stay on the Mac).
        func offered(_ items: [PhoneQuestionItemIn]) -> Bool { PhoneLinkHub.fitsTheLimits(items) }
        let one = PhoneOptionIn(label: "A")
        check(!offered([]), "no question")
        check(!offered([PhoneQuestionItemIn(question: "q", options: [])]), "no option")
        check(!offered([PhoneQuestionItemIn(question: "q", options: [one, one])]), "two options with the same label")
        check(!offered([PhoneQuestionItemIn(question: String(repeating: "x", count: 501), options: [one])]), "question over 500")
        check(offered([PhoneQuestionItemIn(question: String(repeating: "x", count: 500), options: [one])]), "question of 500")
        check(!offered([PhoneQuestionItemIn(question: "q", options: [PhoneOptionIn(label: String(repeating: "x", count: 121))])]), "label over 120")
        check(!offered([PhoneQuestionItemIn(question: "q", options: [PhoneOptionIn(label: "a", description: String(repeating: "x", count: 301))])]), "description over 300")
        check(!offered((0..<5).map { _ in PhoneQuestionItemIn(question: "q", options: [one]) }), "more than 4 questions")
        check(!offered([PhoneQuestionItemIn(question: "q", options: (0..<9).map { PhoneOptionIn(label: "o\($0)") })]), "more than 8 options")
        let h2 = PhoneLinkHub(host: Recorder())
        let p = Phone()
        h2.subscribe(caps: PhoneLinkCaps(answers: true), now: 0, send: p.send)
        h2.publishQuestion(PhoneQuestionIn(requestId: "q", sessionId: "s", pillId: "p", questions: []), now: 0)
        check(!p.types().contains("question"), "an unfit question is never sent")
    }

    // MARK: Capabilities, details, usage

    static func caps() {
        check(PhoneLinkCaps(details: true, answers: true, usage: true).offered == ["details", "answers", "usage"], "caps order as the Rust server")
        check(PhoneLinkCaps().offered.isEmpty, "no caps, no field")

        let hub = PhoneLinkHub(host: Recorder())
        let v1 = Phone(), rich = Phone()
        hub.subscribe(caps: PhoneLinkCaps(), now: 0, send: v1.send)
        hub.subscribe(caps: PhoneLinkCaps(details: true), now: 0, send: rich.send)
        let s = PhoneSessionIn(pillId: "integration_claude", agent: "Claude Code", state: "working",
                                 steps: ["Read", "Edit"], finalLine: "Fixed", project: "/home/someone/private/proj", color: "#2DD4BF")
        hub.publish(sessions: [s], approval: nil, now: 1)
        let plain = ((v1.last("sessions")?["sessions"] as? [[String: Any]]) ?? [[:]])[0]
        let detailed = ((rich.last("sessions")?["sessions"] as? [[String: Any]]) ?? [[:]])[0]
        check(plain["steps"] == nil && plain["project"] == nil && plain["finalLine"] == nil && plain["color"] == nil, "v1 phone gets no details")
        check(detailed["steps"] as? [String] == ["Read", "Edit"] && detailed["finalLine"] as? String == "Fixed"
              && detailed["project"] as? String == "proj" && detailed["color"] as? String == "#2DD4BF", "details: folder name only")
        check(!rich.lines.joined().contains("someone"), "no path leaves")

        // A full load of details still fits one line.
        let many = (0..<16).map { n in
            PhoneSessionIn(pillId: "agent_\(n)", agent: "Agent", state: "working",
                             steps: (0..<20).map { _ in String(repeating: "x", count: 200) }, finalLine: String(repeating: "y", count: 200))
        }
        let big = PhoneLinkHub(host: Recorder())
        let bp = Phone()
        big.subscribe(caps: PhoneLinkCaps(details: true), now: 0, send: bp.send)
        big.publish(sessions: many, approval: nil, now: 1)
        check((bp.lines.last?.utf8.count ?? Int.max) <= PhoneLinkProtocol.detailsLineBudget, "under the 56 KiB budget")
        check(bp.lines.last?.utf8.count ?? Int.max < PhoneLinkProtocol.maxLine, "and under the 64 KiB limit")
    }

    static func usage() {
        let hub = PhoneLinkHub(host: Recorder())
        let with = Phone(), without = Phone()
        hub.subscribe(caps: PhoneLinkCaps(usage: true), now: 0, send: with.send)
        hub.subscribe(caps: PhoneLinkCaps(), now: 0, send: without.send)
        let u = PhoneUsageIn(claude: PhoneUsagePlanIn(fiveHour: PhoneUsageWindowIn(usedPct: 41.6, resetsAt: 1_900_000_000_000),
                                                         sevenDay: PhoneUsageWindowIn(usedPct: 130, resetsAt: 1_900_500_000_000),
                                                         plan: "max 5x!", updatedAt: 1_899_999_990_000),
                               codex: PhoneUsagePlanIn(sevenDay: PhoneUsageWindowIn(usedPct: 100, resetsAt: 1_900_500_000_000), plan: "plus", resetCredits: 250))
        hub.publishUsage(u)
        let line = with.last("usage")
        let claude = line?["claude"] as? [String: Any]
        check((claude?["fiveHour"] as? [String: Any])?["pct"] as? Int == 42, "rounded percent")
        check((claude?["sevenDay"] as? [String: Any])?["pct"] as? Int == 100, "clamped to 100")
        check(claude?["plan"] as? String == "max 5x", "plan name sanitised")
        check((line?["codex"] as? [String: Any])?["resetCredits"] as? Int == 99, "reset credits clamped")
        check(!without.types().contains("usage"), "a phone without the capability hears nothing")
        let count = with.lines.count
        hub.publishUsage(u)
        check(with.lines.count == count, "an identical usage is sent once")
        // Nothing usable left: a bare usage tells the phone to remove its panel.
        hub.publishUsage(PhoneUsageIn(claude: PhoneUsagePlanIn(), codex: nil))
        check(with.lines.last == "{\"type\":\"usage\"}", "bare usage")
        // A late phone gets the last usage.
        hub.publishUsage(u)
        let late = Phone()
        hub.subscribe(caps: PhoneLinkCaps(usage: true), now: 0, send: late.send)
        check(late.types().contains("usage"), "late phone gets usage")
    }

    // MARK: The service pills (PhoneLinkServices.swift)

    static func servicePills() {
        let mattermost = PhonePillIn(id: "integration_mattermost", name: "Mattermost", color: "#1B6FF3", state: "question", link: .connected,
                                     character: ["accessory": "beret", "eye": "sleepy", "shape": "fluffy",
                                                 "festive": "beanie.-.snowyPines.-", "token": "secret"])
        let ato = PhonePillIn(id: "integration_ato", name: "Ato", color: "#1B2FEB", presence: .offline, link: .connecting)
        let music = PhonePillIn(id: "integration_music", name: "Now Playing", color: "#FA2D48", presence: .asleep, character: ["shape": "heart"])

        let hub = PhoneLinkHub(host: Recorder())
        let both = Phone(), player = Phone(), reader = Phone(), calendar = Phone(), plain = Phone()
        hub.subscribe(caps: PhoneLinkCaps(nowPlaying: true, inbox: true), now: 0, send: both.send)
        hub.subscribe(caps: PhoneLinkCaps(nowPlaying: true), now: 0, send: player.send)
        hub.subscribe(caps: PhoneLinkCaps(inbox: true), now: 0, send: reader.send)
        hub.subscribe(caps: PhoneLinkCaps(agenda: true), now: 0, send: calendar.send)
        hub.subscribe(caps: PhoneLinkCaps(details: true, character: true), now: 0, send: plain.send)
        hub.publishPills([music, mattermost, ato, ato])

        func told(_ phone: Phone) -> [[String: Any]] { phone.last("pills")?["pills"] as? [[String: Any]] ?? [] }
        func ids(_ phone: Phone) -> [String] { told(phone).compactMap { $0["id"] as? String } }
        check(ids(both) == ["integration_music", "integration_mattermost", "integration_ato"], "the island's order, each pill once")
        check(ids(player) == ["integration_music"], "a phone offered only the player hears of no other service")
        check(ids(reader) == ["integration_mattermost", "integration_ato"], "a phone offered only the messages hears of no player")
        check(!calendar.types().contains("pills") && !plain.types().contains("pills"), "no player and no messages, no pills")

        // Each Mochi as the island has it: its own character and colour, awake or not, its service answering or not.
        let m = told(reader)[0], a = told(reader)[1], s = told(player)[0]
        check(m["name"] as? String == "Mattermost" && m["color"] as? String == "#1B6FF3" && m["state"] as? String == "question", "name, colour, state")
        check(m["character"] as? [String: String] == ["accessory": "beret", "eye": "sleepy", "shape": "fluffy", "festive": "beanie.-.snowyPines.-"],
              "what it wears, and nothing else")
        check(m["presence"] as? String == "awake" && m["link"] as? String == "connected", "awake and connected")
        check(a["presence"] as? String == "offline" && a["link"] as? String == "connecting" && a["character"] == nil, "Ato offline, still trying")
        check(s["presence"] as? String == "asleep" && s["link"] == nil, "the player's Mochi sleeps, and has no service behind it")

        // Unchanged is not resent; one Mochi waking up is.
        let count = both.lines.count
        hub.publishPills([music, mattermost, ato])
        check(both.lines.count == count, "the same pills are sent once")
        var awake = ato; awake.presence = .awake; awake.link = .connected
        hub.publishPills([music, mattermost, awake])
        check(both.lines.count == count + 1 && told(both)[2]["presence"] as? String == "awake", "a Mochi that wakes up is sent")

        // A message waiting on Mattermost changes nothing a player-only phone is told, and so sends it nothing: the same
        // line again would say when messages arrive, switch or no switch.
        hub.publishHome(PhoneHomeIn(focus: "integration_music", showsPlayer: false, source: nil))
        let quiet = player.lines.count, read = reader.lines.count
        var idle = mattermost; idle.state = "idle"
        hub.publishPills([music, idle, awake])
        hub.publishHome(PhoneHomeIn(focus: "integration_music", showsPlayer: false, source: "mattermost"))
        check(player.lines.count == quiet, "a phone without the messages does not notice one")
        check(reader.lines.count == read + 2, "a phone with them hears of the pill and of Home")

        // Nonsense never leaves: an unknown state is idle, a colour that is none is grey, a nameless pill is dropped.
        let odd = PhoneLinkServices.cleanPills([PhonePillIn(id: "integration_new", name: "New\nthing", color: "red", state: "banana"),
                                                PhonePillIn(id: "x", name: " ", color: "#FFFFFF"), PhonePillIn(id: "", name: "y", color: "#FFFFFF")])
        check(odd.count == 1 && odd[0].name == "New thing" && odd[0].state == "idle" && odd[0].color == PillPresenceRules.offlineGrey, "cleaned")

        // Home follows the same switches: the focus and the source of a service a phone is not told of stay on the Mac.
        hub.publishHome(PhoneHomeIn(focus: "integration_mattermost", showsPlayer: false, source: "mattermost"))
        check(reader.last("home")?["focus"] as? String == "integration_mattermost" && reader.last("home")?["source"] as? String == "mattermost",
              "Home's message, to a phone that reads messages")
        check(player.last("home")?["focus"] == nil && player.last("home")?["source"] == nil, "and nothing of it to one that only plays")
        check(calendar.last("home")?["focus"] == nil && calendar.last("home")?["source"] == nil, "nor to one that only has the Agenda")
        check(!plain.types().contains("home"), "a phone without the cards hears nothing of Home")
        // A song takes Home: the player to the phone that has it, the message behind it to the phone that only reads.
        let before = reader.lines.count
        hub.publishHome(PhoneHomeIn(focus: "integration_mattermost", showsPlayer: true, source: "mattermost"))
        check(both.last("home")?["showsPlayer"] as? Bool == true && both.last("home")?["source"] as? String == "mattermost", "the player on Home")
        check(reader.lines.count == before, "a phone without the player keeps its message, and cannot tell that a song came on")
        hub.publishHome(PhoneHomeIn(focus: "integration_music", showsPlayer: true, source: nil))
        check(player.last("home")?["showsPlayer"] as? Bool == true && player.last("home")?["focus"] as? String == "integration_music", "the player in focus")
        check(reader.last("home")?["showsPlayer"] as? Bool == false && reader.last("home")?["focus"] == nil, "which a phone that only reads messages cannot draw")
        hub.publishHome(PhoneHomeIn(focus: "agent_codex", showsPlayer: false, source: "telegram"))
        check(calendar.last("home")?["focus"] as? String == "agent_codex" && reader.last("home")?["source"] == nil,
              "an agent in focus is in the sessions anyway, and only message sources are sources")

        // A phone that connects late: who they are comes before what they say.
        hub.publishInbox(PhoneInboxIn(messages: []))
        let late = Phone()
        hub.subscribe(caps: PhoneLinkCaps(inbox: true), now: 0, send: late.send)
        check(late.types() == ["sessions", "pills", "home", "inbox"], "pills, then Home, then the messages")
    }

    // MARK: The island's other cards (PhoneLinkServices.swift)

    static func islandCards() {
        let S = PhoneLinkServices.self
        check(PhoneLinkCaps(chat: true, nowPlaying: true, inbox: true, replies: true, agenda: true).offered
              == ["chat", "nowPlaying", "inbox", "replies", "agenda"], "Notchy's caps come after the Rust ones")
        check(PhoneLinkCaps(inbox: true).home && !PhoneLinkCaps(details: true, chat: true).home, "home rides with the cards")

        // Now playing: only to phones with the cap; a playing track is one line, a seek is another.
        let hub = PhoneLinkHub(host: Recorder())
        let with = Phone(), without = Phone()
        hub.subscribe(caps: PhoneLinkCaps(nowPlaying: true), now: 0, send: with.send)
        hub.subscribe(caps: PhoneLinkCaps(details: true), now: 0, send: without.send)
        let song = PhoneNowPlayingIn(app: "com.spotify.client", appName: "Spotify", title: "Marimush\nlive", artist: "Someone",
                                     playing: true, position: 10, duration: 200, at: 1_000_000)
        hub.publishNowPlaying(song)
        let np = with.last("nowPlaying")
        check(np?["title"] as? String == "Marimush live", "title on one line")
        check(np?["playing"] as? Bool == true && np?["position"] as? Double == 10 && np?["at"] as? Int == 1_000_000, "position anchored")
        check(!without.types().contains("nowPlaying"), "no cap, no player")
        var later = song; later.position = 15; later.at = 1_005_000
        hub.publishNowPlaying(later)
        check(with.types().filter { $0 == "nowPlaying" }.count == 1, "playing on is not resent")
        var seeked = later; seeked.position = 120
        hub.publishNowPlaying(seeked)
        check(with.types().filter { $0 == "nowPlaying" }.count == 2, "a seek is resent")
        var paused = seeked; paused.playing = false
        hub.publishNowPlaying(paused)
        check(with.last("nowPlaying")?["playing"] as? Bool == false, "pause is sent")
        hub.publishNowPlaying(nil)
        check(with.lines.last == "{\"type\":\"nowPlaying\"}", "nothing loaded: a bare line")
        hub.publishNowPlaying(nil)
        check(with.lines.last == "{\"type\":\"nowPlaying\"}" && with.types().filter { $0 == "nowPlaying" }.count == 4, "and only once")

        // Artwork: once per cover, never too large, before the player line a late phone gets.
        let jpeg = Data(repeating: 0xFF, count: 2000)
        hub.publishArtwork(jpeg)
        hub.publishArtwork(jpeg)
        check(with.types().filter { $0 == "artwork" }.count == 1, "a cover is sent once")
        check(with.last("artwork")?["id"] as? String == S.artworkId(jpeg), "the id is the cover's hash")
        hub.publishArtwork(Data(repeating: 1, count: S.maxArtworkBytes + 1))
        check(with.types().filter { $0 == "artwork" }.count == 1, "an oversized cover is not sent")
        hub.publishNowPlaying(song)
        let late = Phone()
        hub.subscribe(caps: PhoneLinkCaps(nowPlaying: true), now: 0, send: late.send)
        check(late.types() == ["sessions", "artwork", "nowPlaying"], "a late phone gets the cover, then the player")

        // Inbox: the newest of each source always included, texts cut, the line under its budget.
        let ihub = PhoneLinkHub(host: Recorder())
        let reader = Phone(), deaf = Phone()
        ihub.subscribe(caps: PhoneLinkCaps(inbox: true), now: 0, send: reader.send)
        ihub.subscribe(caps: PhoneLinkCaps(nowPlaying: true), now: 0, send: deaf.send)
        var messages = (0..<60).map { n in
            PhoneMessageIn(id: "mm\(n)", source: "mattermost", kind: "channel", sender: "Ana", channel: "geral",
                           text: String(repeating: "texto ", count: 400), at: UInt64(2_000_000 + n), read: n % 2 == 0, canReply: true)
        }
        messages.append(PhoneMessageIn(id: "ato-1", source: "ato", kind: "directMessage", sender: "Cliente\u{0007}",
                                       text: "Olá\nTudo bem?", at: 1_000, read: false, photo: true, canReply: true))
        messages.append(PhoneMessageIn(id: "", source: "ato", kind: "x", sender: "", text: "", at: 5, read: false, canReply: false))
        messages.append(PhoneMessageIn(id: "z", source: "slack", kind: "generic", sender: "", text: "", at: 6, read: false, canReply: false))
        ihub.publishInbox(PhoneInboxIn(messages: messages))
        let inbox = reader.last("inbox")
        let list = inbox?["messages"] as? [[String: Any]] ?? []
        check(list.filter { $0["source"] as? String == "mattermost" }.count == S.maxMessagesPerSource, "newest 15 per source")
        check(list.first?["id"] as? String == "mm59", "newest first")
        let ato = list.first { $0["source"] as? String == "ato" }
        check(ato?["text"] as? String == "Olá\nTudo bem?" && ato?["sender"] as? String == "Cliente" && ato?["photo"] as? Bool == true,
              "an old Ato message is kept, line breaks kept, control characters dropped")
        check(!list.contains { ($0["id"] as? String) == "" || $0["source"] as? String == "slack" }, "invalid messages dropped")
        check((inbox?["unread"] as? [String: Int]) == ["ato": 1, "mattermost": 30],
              "unread counted per source, over everything the island holds and not only the 15 in the line")
        check((reader.lines.last?.utf8.count ?? .max) <= S.inboxLineBudget, "inbox under its budget")
        check(!deaf.types().contains("inbox"), "no cap, no messages")
        let n = reader.lines.count
        ihub.publishInbox(PhoneInboxIn(messages: messages))
        check(reader.lines.count == n, "the same inbox is sent once")

        // Agenda and home.
        let ahub = PhoneLinkHub(host: Recorder())
        let cal = Phone()
        ahub.subscribe(caps: PhoneLinkCaps(agenda: true), now: 0, send: cal.send)
        ahub.publishAgenda(PhoneAgendaIn(status: "ready", meetings: [
            PhoneMeetingIn(id: "b", department: "backoffice", stage: "s2", start: 3_000, end: 4_000, title: "Academia B"),
            PhoneMeetingIn(id: "a", department: "onboarding", stage: "s1", start: 1_000, end: 2_000, title: "Academia A",
                           publicId: "GM3941", attempt: 2),
            PhoneMeetingIn(id: "bad", department: "onboarding", stage: "s1", start: 5_000, end: 1_000, title: "Backwards"),
        ], updatedAt: 9))
        let meetings = cal.last("agenda")?["meetings"] as? [[String: Any]] ?? []
        check(meetings.map { $0["id"] as? String } == ["a", "b"], "sorted by start, impossible ones dropped")
        check(meetings.first?["publicId"] as? String == "GM3941" && meetings.first?["attempt"] as? Int == 2, "case code and attempt")
        ahub.publishAgenda(nil)
        check(cal.last("agenda")?["status"] as? String == "off", "Agenda off")
        let plain = Phone()
        ahub.subscribe(caps: PhoneLinkCaps(details: true), now: 0, send: plain.send)
        check(plain.types() == ["sessions"], "a phone without the cards hears nothing of them")
    }

    static func islandCommands() {
        check(PhoneLinkIncoming.parse(Data(#"{"type":"media","action":"seek","time":42.5}"#.utf8)) == .media(action: "seek", time: 42.5), "media parses")
        check(PhoneLinkIncoming.parse(Data(#"{"type":"media"}"#.utf8)) == .other(type: "media"), "media without an action")
        check(PhoneLinkIncoming.parse(Data(#"{"type":"markRead","id":"abc"}"#.utf8)) == .markRead(id: "abc"), "markRead parses")
        check(PhoneLinkIncoming.parse(Data(#"{"type":"reply","id":"m1","replyId":"r-1","text":"oi"}"#.utf8))
              == .reply(id: "m1", replyId: "r-1", text: "oi"), "reply parses")
        check(PhoneLinkIncoming.parse(Data(#"{"type":"reply","id":"m1","replyId":"bad id","text":"oi"}"#.utf8)) == .other(type: "reply"),
              "a reply id is the chat's shape")

        let host = Recorder()
        let hub = PhoneLinkHub(host: host)
        hub.media(action: "toggle", time: nil)
        hub.media(action: "seek", time: -5)
        hub.media(action: "skip", time: 9999)
        hub.media(action: "seek", time: nil)
        hub.media(action: "shutdown", time: nil)
        check(host.media.map(\.0) == ["toggle", "seek", "skip"], "only known actions, with a time where one is needed")
        check(host.media[1].1 == 0 && host.media[2].1 == 600, "times clamped")
        hub.markRead(id: "ok")
        hub.markRead(id: "bad\nid")
        check(host.reads == ["ok"], "a message id has no control characters")
        check(PhoneLinkServices.replyErrorLine(replyId: "r", reason: "nonsense").contains("\"failed\""), "unknown reasons become failed")
    }

    /// The answer to a reply got lost with the link, and the phone asks again: the message goes out once.
    static func replyOnce() {
        final class Heard: @unchecked Sendable { var answers: [String?] = [] }
        let host = Recorder(), heard = Heard()
        let hub = PhoneLinkHub(host: host)
        let hear: @Sendable (String?) -> Void = { heard.answers.append($0) }

        hub.reply(replyId: "r1", messageId: "m1", text: "On it", answer: hear)
        hub.reply(replyId: "r1", messageId: "m1", text: "On it", answer: hear)
        check(host.replies.count == 1 && heard.answers == [nil, nil], "asked twice under one id: sent once, answered twice")
        hub.reply(replyId: "r1", messageId: "m1", text: "On it!", answer: hear)
        hub.reply(replyId: "r1", messageId: "m2", text: "On it", answer: hear)
        hub.reply(replyId: "r2", messageId: "m1", text: "On it", answer: hear)
        check(host.replies.count == 4, "another text, another message or another id is another reply")

        // Asked again while the first is still on its way: it waits for that one.
        host.holdsReplies = true
        heard.answers = []
        hub.reply(replyId: "r3", messageId: "m1", text: "Slow", answer: hear)
        hub.reply(replyId: "r3", messageId: "m1", text: "Slow", answer: hear)
        check(host.replies.count == 5 && heard.answers.isEmpty, "the second waits for the first")
        host.answerReply(nil)
        check(heard.answers == [nil, nil], "and hears what it hears")

        // One that failed did not go out, so asking again sends it.
        heard.answers = []
        hub.reply(replyId: "r4", messageId: "m1", text: "Again", answer: hear)
        host.answerReply("failed")
        hub.reply(replyId: "r4", messageId: "m1", text: "Again", answer: hear)
        host.answerReply(nil)
        check(host.replies.count == 7 && heard.answers == ["failed", nil], "a failed reply can be tried again under its id")

        // It remembers the latest, and never forgets one on its way.
        host.holdsReplies = false
        for n in 0..<(PhoneLinkServices.keptReplies + 5) { hub.reply(replyId: "many\(n)", messageId: "m", text: "t", answer: hear) }
        let sent = host.replies.count
        hub.reply(replyId: "many\(PhoneLinkServices.keptReplies + 4)", messageId: "m", text: "t", answer: hear)
        check(host.replies.count == sent, "a recent one is remembered")
        hub.reply(replyId: "r1", messageId: "m1", text: "On it", answer: hear)
        check(host.replies.count == sent + 1, "an old one is not, for ever")
    }

    /// A text reaches the phone as it was written, up to a limit, and says when it was cut.
    static func messageTexts() {
        let S = PhoneLinkServices.self
        func sent(_ text: String, sender: String = "Ana") -> [String: Any] {
            let line = S.inboxLine(PhoneInboxIn(messages: [PhoneMessageIn(id: "m", source: "ato", kind: "directMessage", sender: sender, text: text,
                                                                          at: 1, read: false, canReply: true)]))
            let o = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
            return (o?["messages"] as? [[String: Any]])?.first ?? [:]
        }
        check(sent("All of it")["text"] as? String == "All of it" && sent("All of it")["truncated"] == nil, "a short text is whole, and says nothing")
        let long = sent(String(repeating: "abcde ", count: 1000))
        check((long["text"] as? String)?.count ?? 0 <= S.maxMessageChars && (long["text"] as? String)?.count ?? 0 > S.maxMessageChars - 2
              && long["truncated"] as? Bool == true, "a long one is cut, and says so")
        check(sent(String(repeating: "x", count: S.maxMessageChars))["truncated"] == nil, "exactly the limit is whole")
        let emoji = "🤷‍♀️ 👨‍👩‍👧 ❤️‍🔥"
        check(sent(emoji, sender: emoji)["text"] as? String == emoji && sent(emoji, sender: emoji)["sender"] as? String == emoji, "an emoji made of three stays one")
        check(sent("  \n a\u{0007}b\u{202E}c\nd  ")["text"] as? String == "abc\nd", "control characters and turned text go, line breaks stay")

        // Forty long posts: the line fits, every text is shorter, and every one of them says so.
        let many = (0..<40).map { PhoneMessageIn(id: "m\($0)", source: ["ato", "mattermost", "whatsapp"][$0 % 3], kind: "channel", sender: "Ana",
                                                 text: String(repeating: "é", count: 4000), at: UInt64($0), read: false, canReply: true) }
        let line = S.inboxLine(PhoneInboxIn(messages: many))
        let list = ((try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any])?["messages"] as? [[String: Any]] ?? []
        check(line.utf8.count <= S.inboxLineBudget && list.count == 40 && list.allSatisfy { $0["truncated"] as? Bool == true }, "forty long posts fit one line")
    }
}
