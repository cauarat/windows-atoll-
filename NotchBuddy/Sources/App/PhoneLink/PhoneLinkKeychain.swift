import CryptoKit
import Foundation
import Security

// MARK: - Phone link: its secrets in the Mac's Keychain
//
// One item holds everything the link keeps: the pairing token, the certificate and its private key. A
// generic password, this device only, never synced, made in the default keychain.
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
//
// A new item, then the old one removed, never replaced in place: replacing fails exactly when it
// matters. An item another build made may refuse to be deleted (errSecInvalidOwnerEdit), which makes
// adding it again a duplicate, and updating it succeeds and leaves a value neither build can read.
// Every item has a random name, and the one in use is remembered outside the Keychain
// (`PhoneLinkItemPointer`). Picking "the newest" would let any program of this user decide what Notchy
// reads, just by adding an item under its service.
//
// The item in use stays where it is. The default keychain can be another for a while (`security
// default-keychain -s`, which build scripts run), and looking only there would cost the pairing, and once
// more when it changes back. So the link uses the keychain that has its item (`holder`), also for what it
// writes next. That must not stop it either: another keychain than the default one can be one whose
// password nobody has. What it does not give back is made anew in the default one, and what it does not
// take goes there too.

/// Which item is in use, by its name. Not a secret: the name says nothing about what is in it. The app
/// keeps it in UserDefaults, the tests in a file.
protocol PhoneLinkItemPointer: AnyObject {
    var account: String? { get set }
}

/// The link's secrets, as the one Keychain item. `open` reads it; `get` then answers from memory.
final class PhoneLinkKeychainStore: PhoneLinkSecretStore {
    enum Opening: Equatable {
        case opened
        /// No item is in use: the link is new to this Mac, or an older Notchy kept its secrets its own way.
        case nothing
        /// The one in use is in no keychain: somebody removed it.
        case gone
        /// The Keychain does not give it back, or it is not what Notchy wrote.
        case refused(OSStatus)
        /// The default keychain is locked, with the item in it: that says nothing about the item, so nothing is
        /// replaced.
        case locked
    }

    /// The item an older Notchy made for the certificate, and the tag of its key items.
    static let oldCertificateAccount = PhoneLinkIdentity.certKey
    static let oldKeyTag = "com.cauarati.Notchy.phonelink"
    static let label = "Notchy phone link"
    /// Every item of this store is called this and something random.
    static let prefix = "phone-link."

    private let service: String
    private let pointer: PhoneLinkItemPointer
    private let log: (String) -> Void
    private var values: [String: String] = [:]
    /// The keychain that has the item in use. nil: none has, and the default one is used.
    private var holder: SecKeychain?
    /// The last write's status: why a `set` returned false.
    private(set) var writeStatus: OSStatus = errSecSuccess

    /// `log` gets every Keychain call with its OSStatus, never a secret.
    init(service: String, pointer: PhoneLinkItemPointer, log: @escaping (String) -> Void) {
        self.service = service
        self.pointer = pointer
        self.log = log
    }

    // MARK: Reading

    func open() -> Opening {
        values = [:]
        holder = nil
        guard let account = pointer.account else { return .nothing }
        holder = findHolder(of: account)
        let (data, status) = read(account)
        note("read \(account)", status)
        switch status {
        case errSecSuccess: break
        case errSecItemNotFound: return .gone
        default: return notGiven(status)
        }
        guard let data, let stored = try? JSONDecoder().decode([String: String].self, from: data) else {
            note("decode \(account)", errSecDecode)
            return notGiven(errSecDecode)
        }
        values = stored
        return .opened
    }

    /// The item is there and does not come back. In the default keychain a lock is the likely reason, and the
    /// user can undo that. In any other, the link goes on with the default one.
    private func notGiven(_ status: OSStatus) -> Opening {
        if let holder, let standard = PhoneLinkKeychains.standard().keychain, !CFEqual(holder, standard) {
            self.holder = nil
            return .refused(status)
        }
        return isLocked ? .locked : .refused(status)
    }

    func get(_ key: String) -> String? { values[key] }

    /// Forgets what was read, without touching the Keychain: the link is off, or what was read is damaged.
    func forget() { values = [:] }

    /// The keychain the link uses right now, and why there is none.
    private var keychain: (keychain: SecKeychain?, status: OSStatus) {
        if let holder { return (holder, errSecSuccess) }
        return PhoneLinkKeychains.standard()
    }

    /// Whether the keychain the link uses is locked.
    var isLocked: Bool { keychain.keychain.map(PhoneLinkKeychains.isLocked) ?? false }

    /// The keychain that has this item: the default one, else the first on the search list. Attributes only,
    /// so this never asks, also of a locked keychain.
    private func findHolder(of account: String) -> SecKeychain? {
        let standard = PhoneLinkKeychains.standard().keychain
        let found = ([standard].compactMap { $0 } + PhoneLinkKeychains.searchList()).first { keychain in
            var query = item(account)
            query[kSecMatchSearchList as String] = [keychain]
            query[kSecReturnAttributes as String] = true
            return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
        }
        if let found, let standard, !CFEqual(found, standard) { log("Keychain: \(account) is in another keychain than the default one") }
        return found
    }

    private func read(_ account: String) -> (Data?, OSStatus) {
        var query = item(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        return (found as? Data, status)
    }

    // MARK: Writing

    /// Stored before it is used: false, and nothing changed, when the Keychain does not keep it.
    func set(_ key: String, _ value: String) -> Bool {
        var next = values
        next[key] = value
        guard write(next) else { return false }
        values = next
        return true
    }

    /// Where the pairing is. If that keychain no longer takes an item (it was deleted, say), the default one.
    private func write(_ next: [String: String]) -> Bool {
        guard let data = try? JSONEncoder().encode(next) else { return false }
        if let holder, add(data, to: holder) { return true }
        let (standard, found) = PhoneLinkKeychains.standard()
        guard let standard else {
            writeStatus = found
            note("find the default keychain", found)
            return false
        }
        if let holder, CFEqual(holder, standard) { return false }
        return add(data, to: standard)
    }

    /// A new item first, read back the way `open` will read it, then the pointer, and only then the others in
    /// that keychain removed, as far as macOS allows. Cut short anywhere, the item the pointer names is one
    /// that exists.
    private func add(_ data: Data, to keychain: SecKeychain) -> Bool {
        let before = holder
        holder = keychain
        let account = Self.prefix + PhoneLinkProtocol.hex((0..<8).map { _ in UInt8.random(in: 0...255) })
        var new = item(account)
        new[kSecMatchSearchList as String] = nil
        new[kSecUseKeychain as String] = keychain
        new[kSecValueData as String] = data
        new[kSecAttrLabel as String] = Self.label
        new[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        new[kSecAttrSynchronizable as String] = false
        writeStatus = SecItemAdd(new as CFDictionary, nil)
        note("add \(account)", writeStatus)
        guard writeStatus == errSecSuccess else {
            holder = before
            return false
        }

        let (back, readStatus) = read(account)
        note("read \(account) back", readStatus)
        guard back == data else {
            writeStatus = readStatus == errSecSuccess ? errSecDecode : readStatus
            remove(account)
            holder = before
            return false
        }
        pointer.account = account
        for other in accounts() where other != account { remove(other) }
        return true
    }

    private func remove(_ account: String) {
        note("remove \(account)", SecItemDelete(item(account) as CFDictionary))
    }

    // MARK: What an older Notchy kept

    /// Attributes only: this never asks the user anything.
    func hasOldItems() -> Bool {
        var password = anywhere(Self.oldCertificateAccount)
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
            note("remove \(account)", SecItemDelete(anywhere(account) as CFDictionary))
        }
    }

    /// An older Notchy's items are wherever its default keychain was, so these are looked for on the search list.
    private var oldKeys: [String: Any] {
        [kSecClass as String: kSecClassKey, kSecAttrApplicationTag as String: Data(Self.oldKeyTag.utf8),
         kSecUseDataProtectionKeychain as String: false]
    }

    private func anywhere(_ account: String) -> [String: Any] {
        var query = item(account)
        query[kSecMatchSearchList as String] = nil
        return query
    }

    // MARK: Items

    /// The accounts of this store's items. Attributes only: this never asks.
    private func accounts() -> [String] {
        var query = item(nil)
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        query[kSecReturnAttributes as String] = true
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status != errSecSuccess && status != errSecItemNotFound { note("list", status) }
        return (found as? [[String: Any]] ?? []).compactMap { $0[kSecAttrAccount as String] as? String }
            .filter { $0.hasPrefix(Self.prefix) }
    }

    /// A query for one item of this store (all of them without an account) in the keychain the link uses:
    /// where it is added is where it is read and removed, whatever the search list is. A replaced search
    /// list (`security list-keychains -s`, which CI snippets run) would otherwise hide the item from the
    /// link, which then makes another at every start.
    private func item(_ account: String?) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecUseDataProtectionKeychain as String: false]
        if let keychain = keychain.keychain { query[kSecMatchSearchList as String] = [keychain] }
        if let account { query[kSecAttrAccount as String] = account }
        return query
    }

    private func note(_ step: String, _ status: OSStatus) {
        let meaning = status == errSecSuccess ? "" : " (\(SecCopyErrorMessageString(status, nil) as String? ?? "?"))"
        log("Keychain: \(step): \(status)\(meaning)")
    }
}

// MARK: The keychains themselves

/// The calls that name a keychain are deprecated and have no replacement for a file-based one; going
/// through a protocol keeps the deprecation to this one place.
private protocol PhoneLinkKeychainCalls {
    static func standard() -> (keychain: SecKeychain?, status: OSStatus)
    static func searchList() -> [SecKeychain]
    static func isLocked(_ keychain: SecKeychain) -> Bool
}

private enum PhoneLinkKeychainSystemCalls: PhoneLinkKeychainCalls {
    @available(macOS, deprecated: 10.10)
    static func standard() -> (keychain: SecKeychain?, status: OSStatus) {
        var keychain: SecKeychain?
        let status = SecKeychainCopyDefault(&keychain)
        return (keychain, status)
    }

    @available(macOS, deprecated: 10.10)
    static func searchList() -> [SecKeychain] {
        var list: CFArray?
        guard SecKeychainCopySearchList(&list) == errSecSuccess else { return [] }
        return list as? [SecKeychain] ?? []
    }

    @available(macOS, deprecated: 10.10)
    static func isLocked(_ keychain: SecKeychain) -> Bool {
        var status: SecKeychainStatus = 0
        return SecKeychainGetStatus(keychain, &status) == errSecSuccess && status & SecKeychainStatus(kSecUnlockStateStatus) == 0
    }
}

enum PhoneLinkKeychains {
    private static var calls: PhoneLinkKeychainCalls.Type { PhoneLinkKeychainSystemCalls.self }

    /// The default keychain, where a new item goes.
    static func standard() -> (keychain: SecKeychain?, status: OSStatus) { calls.standard() }
    static func searchList() -> [SecKeychain] { calls.searchList() }
    static func isLocked(_ keychain: SecKeychain) -> Bool { calls.isLocked(keychain) }
}

// MARK: The identity, for TLS

extension PhoneLinkIdentity {
    /// Whether the certificate is this key's, and not another's.
    var isKeyCertified: Bool {
        guard let certificate = SecCertificateCreateWithData(nil, certificateDER as CFData),
              let key = SecCertificateCopyKey(certificate) else { return false }
        return SecKeyCopyExternalRepresentation(key, nil) as Data? == privateKey.publicKey.x963Representation
    }

    /// The certificate and its key as Network.framework takes them, made in memory: none of it is an item
    /// in a keychain. nil when the key is not the certificate's. That is checked here rather than left to
    /// `SecIdentityCreate`, which does not compare them on every macOS this app runs on.
    func secIdentity() -> SecIdentity? {
        let attributes: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
                                         kSecAttrKeyClass as String: kSecAttrKeyClassPrivate]
        guard isKeyCertified,
              let key = SecKeyCreateWithData(privateKey.x963Representation as CFData, attributes as CFDictionary, nil),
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
        // A keychain that is locked with nothing in use yet is only found out by the write.
        func refused() -> Failure { store.isLocked ? .locked : .refused(store.writeStatus) }

        var pair: (PhoneLinkIdentity, SecIdentity)?
        for _ in 0..<2 where pair == nil {
            guard let identity = PhoneLinkIdentity.loadOrCreate(store: store) else { return .failure(refused()) }
            if let secIdentity = identity.secIdentity() {
                pair = (identity, secIdentity)
            } else {
                // Stored, and yet the key is not the certificate's: both are made again.
                log("the stored certificate and key make no identity: making new ones")
                store.forget()
            }
        }
        guard let (identity, secIdentity) = pair else { return .failure(.noIdentity) }
        guard let token = PhoneLinkIdentity.token(store: store) else { return .failure(refused()) }
        if opening == .nothing { store.removeOldItems() }

        let changed = store.get(PhoneLinkIdentity.certKey) != before.certificate || token != before.token
        if changed {
            log(known ? "made a new pairing code: phones paired before have to scan it again" : "made the pairing code")
        }
        return .success(PhoneLinkSecrets(identity: identity, secIdentity: secIdentity, token: token, replaced: known && changed))
    }
}
