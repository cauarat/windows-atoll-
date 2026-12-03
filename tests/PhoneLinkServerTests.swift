import Foundation
import Network
import Security

// The Mac's end of a phone's connection, over real TLS on loopback: the app's own PhoneLinkConnection, behind a
// listener of this test's on a port the system picks. Nothing is announced, the link's own port is not used, and
// the Keychain is not touched: the identity is made in memory, as the app makes it. Compiled by
// scripts/test-phone-link-server.sh.
//
// What it holds: whatever way a connection ends, the Mac keeps nothing of it. A phone whose pairing was replaced
// tries again and again with the code it has, and a phone looking for the Mac opens a connection that says nothing
// at all. Each of those used to leave a socket in CLOSE_WAIT for good, and Notchy may open 256 files.

nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String, _ seen: @autoclosure () -> String = "") {
    print(ok ? "  ok    \(what)" : "  FAIL  \(what) \(seen())")
    if !ok { failures += 1 }
}

/// Looked at by the main thread and set on the network's queues.
final class Shared<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    init(_ value: T) { self.value = value }
    var now: T {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); value = newValue; lock.unlock() }
    }
}

/// Waits until it is so, for `seconds` at most, and says whether it is.
func eventually(within seconds: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        if condition() { return true }
        usleep(10_000)
    }
    return condition()
}

final class MemoryStore: PhoneLinkSecretStore, @unchecked Sendable {
    var values: [String: String] = [:]
    func get(_ key: String) -> String? { values[key] }
    func set(_ key: String, _ value: String) -> Bool { values[key] = value; return true }
}

final class Nobody: PhoneLinkHost, @unchecked Sendable {
    func decide(requestId: String, allow: Bool) {}
    func answer(requestId: String, picks: [[String]]) {}
}

final class Off: PhoneLinkFeatures, @unchecked Sendable {
    func details() -> Bool { false }
    func answers() -> Bool { false }
    func usage() -> Bool { false }
    func diffs() -> Bool { false }
    func chat() -> Bool { false }
    func nowPlaying() -> Bool { false }
    func inbox() -> Bool { false }
    func replies() -> Bool { false }
    func agenda() -> Bool { false }
}

/// The Mac: what PhoneLinkServer does with a connection it accepts, without its port and its announcement.
final class Mac: @unchecked Sendable {
    let fingerprint: String
    let token: String
    let port = Shared<UInt16>(0)
    /// Connections that reached the Mac, whatever became of them.
    let accepted = Shared(0)
    /// As the hub counts them, which is what Settings shows.
    let phones = Shared(0)
    let admission = PhoneLinkAdmission()
    private let queue = DispatchQueue(label: "test.mac")
    private let server: PhoneLinkServer
    private let listener: NWListener
    private var connections: [ObjectIdentifier: PhoneLinkConnection] = [:]

    init() throws {
        let store = MemoryStore()
        guard let identity = PhoneLinkIdentity.loadOrCreate(store: store), let secIdentity = identity.secIdentity(),
              let local = sec_identity_create(secIdentity), let token = PhoneLinkIdentity.newToken(store: store) else {
            throw NSError(domain: "no identity", code: 1)
        }
        fingerprint = identity.fingerprint
        self.token = token
        let phones = phones
        server = PhoneLinkServer(hub: PhoneLinkHub(host: Nobody()) { phones.now = $0 }, features: Off(), name: "Test Mac", token: token)

        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, local)
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        let parameters = NWParameters(tls: tls, tcp: .init())
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [self] nw in
            defer { accepted.now += 1 }
            guard let ticket = admission.admit("127.0.0.1") else { nw.cancel(); return }
            let connection = PhoneLinkConnection(nw: nw, ticket: ticket, server: server, queue: queue)
            let id = ObjectIdentifier(connection)
            connections[id] = connection
            connection.onEnd = { [self] in queue.async { self.connections[id] = nil } }
            connection.start()
        }
        let port = port, listener = listener
        listener.stateUpdateHandler = { if case .ready = $0 { port.now = listener.port?.rawValue ?? 0 } }
        listener.start(queue: queue)
    }

    /// No connection holds one of the link's slots.
    var isFree: Bool { admission.counts == (0, 0) }

    /// This process' sockets whose own end is the Mac's port: the listener, and what is left of the connections.
    /// The lowest number that is free is the next one given, so the first few thousand are all there can be here.
    var sockets: Int {
        (0..<min(getdtablesize(), 4096)).count { fd in
            var address = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let named = withUnsafeMutablePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
            }
            return named == 0 && address.sin_family == sa_family_t(AF_INET) && UInt16(bigEndian: address.sin_port) == port.now
        }
    }
}

/// A phone, as the iPhone's client connects: it takes the one certificate its pairing named, then says hello.
final class Phone: @unchecked Sendable {
    /// What became of it: "welcome", "error auth", "refused" (the certificate, or the Mac said nothing).
    let outcome = Shared("")
    private let connection: NWConnection

    init(port: UInt16, trusts fingerprint: String, token: String) {
        let tls = NWProtocolTLS.Options(), queue = DispatchQueue(label: "test.phone"), outcome = outcome
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, complete in
            let chain = SecTrustCopyCertificateChain(sec_trust_copy_ref(trust).takeRetainedValue()) as? [SecCertificate]
            let der = chain?.first.map { SecCertificateCopyData($0) as Data } ?? Data()
            complete(PhoneLinkProtocol.sha256Hex(der) == fingerprint)
        }, queue)
        let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: NWParameters(tls: tls, tcp: .init()))
        self.connection = connection
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                let hello = PhoneLinkProtocol.json(["type": "hello", "v": PhoneLinkProtocol.version, "token": token,
                                                    "device": "Test phone", "caps": [String]()])
                connection.send(content: Data((hello + "\n").utf8), completion: .contentProcessed { _ in })
                connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, _, _ in
                    let line = String(decoding: data ?? Data(), as: UTF8.self)
                    outcome.now = line.contains("\"welcome\"") ? "welcome" : line.contains("\"auth\"") ? "error auth" : "refused"
                }
            case .waiting, .failed:
                outcome.now = "refused"
                connection.cancel()
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    /// Its outcome, once there is one.
    func wait() -> String {
        _ = eventually { outcome.now != "" }
        return outcome.now
    }

    func leave() { connection.cancel() }
}

/// What a phone that looks for the Mac does with each address Bonjour gives it: a plain connection, and not a word.
/// It stays until the Mac has it. Closed sooner, whether the Mac ever hears of it is a matter of luck.
func probe(_ mac: Mac) -> Bool {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    defer { close(fd) }
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = mac.port.now.bigEndian
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    let already = mac.accepted.now
    let connected = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    } == 0
    return connected && eventually { mac.accepted.now > already }
}

@main
enum PhoneLinkServerTests {
    static func main() throws {
        print("phone link server tests")
        let mac = try Mac()
        guard eventually({ mac.port.now != 0 }) else { print("  FAIL  no listener"); exit(1) }
        let port = mac.port.now, before = mac.sockets

        // ── A phone that comes and goes ───────────────────────────────────────
        let first = Phone(port: port, trusts: mac.fingerprint, token: mac.token)
        check(first.wait() == "welcome", "a phone with the Mac's code gets in")
        check(eventually { mac.phones.now == 1 }, "…and is counted")
        check(mac.sockets == before + 1, "…it is one socket of the Mac's, so what this test counts is there to see")
        first.leave()
        check(eventually { mac.phones.now == 0 && mac.isFree }, "it leaves, and is counted out")
        check(eventually { mac.sockets == before }, "…and its socket is closed")

        // ── A phone whose pairing was replaced ────────────────────────────────
        // The certificate is another than the one it pinned, at every try.
        let old = String(mac.fingerprint.map { $0 == "0" ? "1" : "0" })
        var outcomes = Set<String>()
        for _ in 0..<6 {
            let phone = Phone(port: port, trusts: old, token: mac.token)
            outcomes.insert(phone.wait())
            _ = eventually { mac.isFree }
        }
        check(outcomes == ["refused"], "a phone with an old code never gets in, however often it tries")
        check(mac.phones.now == 0, "…and is never counted: \"scan the code again\" stays in Settings")
        check(eventually { mac.sockets == before }, "…and leaves no socket behind", "(\(mac.sockets - before) too many)")

        // ── A phone that looks for the Mac ────────────────────────────────────
        var connected = true, gaveBack = true
        for _ in 0..<6 {
            connected = probe(mac) && connected
            gaveBack = eventually(within: 12) { mac.isFree } && gaveBack
        }
        check(connected, "a connection that says nothing reaches the Mac")
        check(gaveBack, "…and gives its slot back")
        check(eventually { mac.sockets == before }, "…and leaves no socket behind", "(\(mac.sockets - before) too many)")

        // ── A phone that was unpaired ─────────────────────────────────────────
        let unpaired = Phone(port: port, trusts: mac.fingerprint, token: String(mac.token.reversed()))
        check(unpaired.wait() == "error auth", "a phone with an old token is told so")
        check(eventually { mac.isFree && mac.sockets == before }, "…and leaves no socket behind", "(\(mac.sockets - before) too many)")

        // ── After all that ────────────────────────────────────────────────────
        let last = Phone(port: port, trusts: mac.fingerprint, token: mac.token)
        check(last.wait() == "welcome", "a phone with the Mac's code still gets in")
        last.leave()

        if failures > 0 { print("\(failures) FAILED"); exit(1) }
        print("phone link server tests: all passed")
    }
}
