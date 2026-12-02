import CryptoKit
import Foundation
import Security

// MARK: - Phone link: its secrets in the Mac's Keychain
//
// One item of the login keychain holds everything the link keeps: the pairing token, the certificate
// and its private key. A generic password, this device only, never synced.
//
// One item, because macOS asks once per item and build. Besides its list of applications, an item
// belongs to a partition: the Team ID of the app that made it, or, for an app without one, that exact
// build's cdhash. Notchy's certificate ("Notchy Code Signing") has no Team ID, so every build, and so
// every update, is a stranger to what the build before it stored. A password item asks the user about
// that, and Always Allow lets the new build in: the phones stay paired.
//
// Never a key item, because those do not all ask. The link's key used to be generated inside the
// keychain, and the item of its public half is open to anyone, with no dialog attached: the next build
// was turned away (errSecAuthFailed) without the user hearing of it, at every start. So the key is data
// in the one item, and the identity TLS wants is made in memory (`PhoneLinkIdentity.secIdentity`).
//
// Whatever the Keychain answers about the old secrets, the link starts (`PhoneLinkSecrets.open`): what
// it will not give back is made anew, and Settings says that phones have to scan the code again.

/// The link's secrets, as the one Keychain item. `open` reads it; `get` then answers from memory.
final class PhoneLinkKeychainStore: PhoneLinkSecretStore {
    enum Opening: Equatable {
        case opened
        /// No item: the link is new to this Mac, or an older Notchy kept its secrets its own way.
        case nothing
        /// There is one, and the Keychain does not give it back (or it is not what Notchy wrote).
        case refused(OSStatus)
        /// The whole keychain is locked: that says nothing about the item, so nothing is replaced.
        case locked
    }

    /// The item an older Notchy made for the certificate, and the tag of its key items.
    static let oldCertificateAccount = PhoneLinkIdentity.certKey
    static let oldKeyTag = "com.cauarati.Notchy.phonelink"
    static let label = "Notchy phone link"

    private let service: String
    private let log: (String) -> Void
    private var values: [String: String] = [:]
    /// The last write's status: why a `set` returned false.
    private(set) var writeStatus: OSStatus = errSecSuccess

    /// `log` gets every Keychain call with its OSStatus, never a secret.
    init(service: String, log: @escaping (String) -> Void) {
        self.service = service
        self.log = log
    }

    // MARK: Reading

    func open() -> Opening {
        values = [:]
        guard let newest = accounts().last else { return .nothing }
        var query = item(newest)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        note("read \(newest)", status)
        if status == errSecItemNotFound { return .nothing }
        guard status == errSecSuccess else { return PhoneLinkKeychainLock.isLocked ? .locked : .refused(status) }
        guard let data = found as? Data, let stored = try? JSONDecoder().decode([String: String].self, from: data) else {
            note("decode \(newest)", errSecDecode)
            return .refused(errSecDecode)
        }
        values = stored
        return .opened
    }

    func get(_ key: String) -> String? { values[key] }

    /// Forgets what was read, without touching the Keychain: the link is off, or what was read is damaged.
    func forget() { values = [:] }

    // MARK: Writing

    /// Stored before it is used: false, and nothing changed, when the Keychain does not keep it.
    func set(_ key: String, _ value: String) -> Bool {
        var next = values
        next[key] = value
        guard write(next) else { return false }
        values = next
        return true
    }

    /// A new item first, under a number of its own; only then are the older ones removed, as far as macOS
    /// allows. Replacing one in place fails exactly when it matters: an item another build made may refuse
    /// to be deleted (errSecInvalidOwnerEdit), which makes adding it again a duplicate, and updating it
    /// succeeds and leaves a value neither build can read. The highest number is the one that counts.
    private func write(_ next: [String: String]) -> Bool {
        guard let data = try? JSONEncoder().encode(next) else { return false }
        let older = accounts()
        let last = older.last.flatMap(Self.number) ?? 0
        // A number is only taken if something made it since the list was read: the next one is free.
        for number in (last + 1)...(last + 9) {
            let account = Self.account(number)
            var new = item(account)
            new[kSecValueData as String] = data
            new[kSecAttrLabel as String] = Self.label
            new[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            new[kSecAttrSynchronizable as String] = false
            writeStatus = SecItemAdd(new as CFDictionary, nil)
            note("add \(account)", writeStatus)
            if writeStatus != errSecDuplicateItem { break }
        }
        guard writeStatus == errSecSuccess else { return false }
        for account in older { note("remove \(account)", SecItemDelete(item(account) as CFDictionary)) }
        return true
    }

    // MARK: What an older Notchy kept

    /// Attributes only: this never asks the user anything.
    func hasOldItems() -> Bool {
        var password = item(Self.oldCertificateAccount)
        password[kSecReturnAttributes as String] = true
        let status = SecItemCopyMatching(password as CFDictionary, nil)
        let keyStatus = SecItemCopyMatching(oldKeys as CFDictionary, nil)
        note("look for the certificate an older Notchy kept", status)
        note("look for the key an older Notchy kept", keyStatus)
        return status == errSecSuccess || keyStatus == errSecSuccess
    }

    /// Called once the new item is in place. What macOS does not let this build remove stays, unused.
    func removeOldItems() {
        // One key item goes at a time, and there are two: the private key and its public half.
        for _ in 0..<8 {
            let status = SecItemDelete(oldKeys as CFDictionary)
            note("remove a key an older Notchy kept", status)
            if status != errSecSuccess { break }
        }
        for account in [Self.oldCertificateAccount, PhoneLinkIdentity.tokenKey] {
            note("remove \(account)", SecItemDelete(item(account) as CFDictionary))
        }
    }

    private var oldKeys: [String: Any] {
        [kSecClass as String: kSecClassKey, kSecAttrApplicationTag as String: Data(Self.oldKeyTag.utf8),
         kSecUseDataProtectionKeychain as String: false]
    }

    // MARK: Items

    /// Far more than one item per write will ever reach, and far from where counting on overflows: any
    /// program of this user can add an item named like ours, and a name must not be able to crash Notchy.
    static let highest = 1_000_000_000

    static func account(_ number: Int) -> String { "phone-link.\(number)" }

    /// nil for a name that is not one this makes: what another program put there is not read or counted.
    static func number(_ account: String) -> Int? {
        guard account.hasPrefix("phone-link."), let number = Int(account.dropFirst("phone-link.".count)),
              (1...highest).contains(number), account == Self.account(number) else { return nil }
        return number
    }

    /// The accounts of the link's items, oldest first. Attributes only: this never asks.
    private func accounts() -> [String] {
        var query = item(nil)
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        query[kSecReturnAttributes as String] = true
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status != errSecSuccess && status != errSecItemNotFound { note("list", status) }
        let all = (found as? [[String: Any]] ?? []).compactMap { $0[kSecAttrAccount as String] as? String }
        return all.filter { Self.number($0) != nil }.sorted { Self.number($0)! < Self.number($1)! }
    }

    private func item(_ account: String?) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecUseDataProtectionKeychain as String: false]
        if let account { query[kSecAttrAccount as String] = account }
        return query
    }

    private func note(_ step: String, _ status: OSStatus) {
        let meaning = status == errSecSuccess ? "" : " (\(SecCopyErrorMessageString(status, nil) as String? ?? "?"))"
        log("Keychain: \(step): \(status)\(meaning)")
    }
}

/// Whether the default keychain is locked. The calls that answer this are deprecated and have no
/// replacement for the login keychain; going through a protocol keeps the deprecation to this one place.
private protocol PhoneLinkKeychainStatus { static var isLocked: Bool { get } }

private enum PhoneLinkKeychainProbe: PhoneLinkKeychainStatus {
    @available(macOS, deprecated: 10.10)
    static var isLocked: Bool {
        var status: SecKeychainStatus = 0
        return SecKeychainGetStatus(nil, &status) == errSecSuccess && status & SecKeychainStatus(kSecUnlockStateStatus) == 0
    }
}

enum PhoneLinkKeychainLock {
    static var isLocked: Bool { (PhoneLinkKeychainProbe.self as PhoneLinkKeychainStatus.Type).isLocked }
}

// MARK: The identity, for TLS

extension PhoneLinkIdentity {
    /// The certificate and its key as Network.framework takes them, made in memory: none of it is an item
    /// in a keychain. nil when the key is not the certificate's.
    func secIdentity() -> SecIdentity? {
        let attributes: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
                                         kSecAttrKeyClass as String: kSecAttrKeyClassPrivate]
        guard let key = SecKeyCreateWithData(privateKey.x963Representation as CFData, attributes as CFDictionary, nil),
              let certificate = SecCertificateCreateWithData(nil, certificateDER as CFData) else { return nil }
        return SecIdentityCreate(nil, certificate, key)
    }
}

// MARK: Opening

/// What the link needs to start: read from the Keychain, or made anew where that did not work.
struct PhoneLinkSecrets {
    let identity: PhoneLinkIdentity
    let secIdentity: SecIdentity
    let token: String
    /// Phones paired before cannot connect with these: they have to scan the code again.
    let replaced: Bool

    enum Failure: Error, Equatable {
        case locked
        /// The Keychain does not keep new secrets either, with what it answered.
        case refused(OSStatus)
        case noIdentity
    }

    static func open(store: PhoneLinkKeychainStore, log: (String) -> Void) -> Result<PhoneLinkSecrets, Failure> {
        let opening = store.open()
        if opening == .locked { return .failure(.locked) }
        let known = opening != .nothing || store.hasOldItems()
        let before = (certificate: store.get(PhoneLinkIdentity.certKey), token: store.get(PhoneLinkIdentity.tokenKey))

        var pair: (PhoneLinkIdentity, SecIdentity)?
        for _ in 0..<2 where pair == nil {
            guard let identity = PhoneLinkIdentity.loadOrCreate(store: store) else { return .failure(.refused(store.writeStatus)) }
            if let secIdentity = identity.secIdentity() {
                pair = (identity, secIdentity)
            } else {
                // Stored, and yet the key is not the certificate's: both are made again.
                log("the stored certificate and key make no identity: making new ones")
                store.forget()
            }
        }
        guard let (identity, secIdentity) = pair else { return .failure(.noIdentity) }
        guard let token = PhoneLinkIdentity.token(store: store) else { return .failure(.refused(store.writeStatus)) }
        if opening == .nothing { store.removeOldItems() }

        let changed = store.get(PhoneLinkIdentity.certKey) != before.certificate || token != before.token
        if changed {
            log(known ? "made a new pairing code: phones paired before have to scan it again" : "made the pairing code")
        }
        return .success(PhoneLinkSecrets(identity: identity, secIdentity: secIdentity, token: token, replaced: known && changed))
    }
}
