import CryptoKit
import Foundation
import Network
import Security

// One build of Notchy, as far as its phone link and the Keychain are concerned. Driven by
// scripts/test-phone-link-keychain.sh, which signs copies of it the way Notchy is signed and runs them
// one after the other against a throwaway keychain, never the login one: each command prints what
// happened, and the script holds that to what should have.
//
// User interaction is off. A step macOS would ask the user about is refused instead, which is the user
// saying no, and nothing ever pops up on the screen of whoever runs the suite.

/// The service the items live under, and the old key items' tag: the app's own names, in this keychain.
let service = "com.cauarati.Notchy"

nonisolated(unsafe) var lines: [String] = []

func fail(_ what: String) -> Never {
    print("FAIL \(what)")
    exit(1)
}

/// The default keychain must be the throwaway one the script made: nothing here may reach the login one.
/// The calls that tell are deprecated, with no replacement for a file-based keychain (PhoneLinkKeychainLock).
protocol ThrowawayKeychain { static func require() }
enum Throwaway: ThrowawayKeychain {
    @available(macOS, deprecated: 10.10)
    static func require() {
        guard let wanted = ProcessInfo.processInfo.environment["NOTCHY_TEST_KEYCHAIN"] else { fail("NOTCHY_TEST_KEYCHAIN is not set") }
        var keychain: SecKeychain?
        var length: UInt32 = 4096
        var path = [CChar](repeating: 0, count: Int(length))
        guard SecKeychainCopyDefault(&keychain) == errSecSuccess,
              SecKeychainGetPath(keychain, &length, &path) == errSecSuccess,
              String(cString: path) == wanted else { fail("the default keychain is not the throwaway one") }
        SecKeychainSetUserInteractionAllowed(false)
    }
}

/// What an older Notchy left behind: a permanent key pair under its tag, the certificate and the token as
/// passwords of their own.
func keepTheOldWay() {
    let key: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits as String: 256,
                              kSecAttrIsPermanent as String: true, kSecAttrLabel as String: PhoneLinkKeychainStore.label,
                              kSecAttrApplicationTag as String: Data(PhoneLinkKeychainStore.oldKeyTag.utf8),
                              kSecUseDataProtectionKeychain as String: false]
    guard SecKeyCreateRandomKey(key as CFDictionary, nil) != nil else { fail("the old key was not made") }
    for account in [PhoneLinkIdentity.certKey, PhoneLinkIdentity.tokenKey] {
        let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                   kSecAttrAccount as String: account, kSecValueData as String: Data("old".utf8)]
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { fail("the old \(account) was not made: \(status)") }
    }
}

/// Every item of the link there is, by name: passwords, then key items under the old tag.
func items() -> [String] {
    var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecMatchLimit as String: kSecMatchLimitAll, kSecReturnAttributes as String: true,
                                kSecUseDataProtectionKeychain as String: false]
    var found: CFTypeRef?
    _ = SecItemCopyMatching(query as CFDictionary, &found)
    var names = (found as? [[String: Any]] ?? []).compactMap { $0[kSecAttrAccount as String] as? String }.sorted()
    query = [kSecClass as String: kSecClassKey, kSecAttrApplicationTag as String: Data(PhoneLinkKeychainStore.oldKeyTag.utf8),
             kSecMatchLimit as String: kSecMatchLimitAll, kSecReturnAttributes as String: true,
             kSecUseDataProtectionKeychain as String: false]
    var keys: CFTypeRef?
    _ = SecItemCopyMatching(query as CFDictionary, &keys)
    names += (keys as? [[String: Any]] ?? []).map { _ in "key" }
    return names
}

/// The certificate phones pinned, served over TLS from the identity the app made and checked as a phone does.
func serveTLS(_ secrets: PhoneLinkSecrets, then done: @escaping @Sendable (String) -> Void) {
    let options = NWProtocolTLS.Options()
    guard let local = sec_identity_create(secrets.secIdentity) else { fail("sec_identity_create") }
    sec_protocol_options_set_local_identity(options.securityProtocolOptions, local)
    guard let listener = try? NWListener(using: NWParameters(tls: options, tcp: .init()), on: .any) else { fail("no listener") }
    let pinned = secrets.identity.fingerprint
    listener.newConnectionHandler = { $0.start(queue: .main) }
    listener.stateUpdateHandler = { state in
        guard case .ready = state, let port = listener.port else { return }
        let client = NWProtocolTLS.Options()
        sec_protocol_options_set_verify_block(client.securityProtocolOptions, { _, trust, complete in
            let chain = SecTrustCopyCertificateChain(sec_trust_copy_ref(trust).takeRetainedValue()) as? [SecCertificate]
            let der = chain?.first.map { SecCertificateCopyData($0) as Data } ?? Data()
            complete(PhoneLinkProtocol.sha256Hex(der) == pinned)
        }, .main)
        let connection = NWConnection(host: "127.0.0.1", port: port, using: NWParameters(tls: client, tcp: .init()))
        connection.stateUpdateHandler = { state in
            if case .ready = state { done("TLS ok") }
            if case .waiting(let error) = state { done("TLS refused: \(error)") }
            if case .failed(let error) = state { done("TLS refused: \(error)") }
        }
        connection.start(queue: .main)
    }
    listener.start(queue: .main)
}

@main
enum PhoneLinkKeychainTests {
    static func main() {
        (Throwaway.self as ThrowawayKeychain.Type).require()
        let store = PhoneLinkKeychainStore(service: service) { lines.append($0) }
        switch CommandLine.arguments.dropFirst().first {
        case "items":
            print(items().joined(separator: " "))
        case "old":
            keepTheOldWay()
            print("ok")
        case "open":
            report(PhoneLinkSecrets.open(store: store) { lines.append($0) })
            lines.forEach { print("LOG \($0)") }
        case "damage":
            // Another key than the certificate's, where its own was.
            guard case .success = PhoneLinkSecrets.open(store: store, log: { _ in }) else { fail("did not open") }
            guard store.set(PhoneLinkIdentity.privateKeyKey, PhoneLinkProtocol.hex(P256.Signing.PrivateKey().rawRepresentation)) else { fail("not damaged") }
            print("ok")
        case "pair-again":
            guard case .success(let secrets) = PhoneLinkSecrets.open(store: store, log: { _ in }) else { fail("did not open") }
            guard let token = PhoneLinkIdentity.newToken(store: store) else { fail("no new token") }
            print("token \(PhoneLinkProtocol.sha256Hex(Data(token.utf8)).prefix(8)) was \(PhoneLinkProtocol.sha256Hex(Data(secrets.token.utf8)).prefix(8))")
        case "tls":
            guard case .success(let secrets) = PhoneLinkSecrets.open(store: store, log: { _ in }) else { fail("did not open") }
            serveTLS(secrets) { print($0); exit($0 == "TLS ok" ? 0 : 1) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { fail("TLS timed out") }
            dispatchMain()
        default:
            fail("no such command")
        }
    }

    static func report(_ result: Result<PhoneLinkSecrets, PhoneLinkSecrets.Failure>) {
        switch result {
        case .success(let s):
            let secrets = [s.token, PhoneLinkProtocol.hex(s.identity.privateKey.rawRepresentation),
                           PhoneLinkProtocol.hex(s.identity.certificateDER)]
            if lines.contains(where: { line in secrets.contains { line.contains($0) } }) { print("LEAK") }
            print("OK \(s.identity.fingerprint.prefix(16)) \(PhoneLinkProtocol.sha256Hex(Data(s.token.utf8)).prefix(8)) replaced=\(s.replaced)")
        case .failure(let reason):
            print("FAILED \(reason)")
        }
    }
}
