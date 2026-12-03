import Foundation
import LocalAuthentication
import Security

/// The iPhone's keychain. Two items, both only on this phone (never in iCloud or backups):
/// - the **device key** (phase 3): made once, sent as X-Device-Key with every request; the owner approves this key.
/// - the **session token**: readable only after Face ID or the passcode (`userPresence`), and only while the phone
///   has a passcode (iOS deletes it if the passcode is removed). Same rules as phase 5's `src-tauri/src/phone.rs`.
enum Keychain {
    private static let tokenService = "app.physiopulse.session"
    private static let keyService = "app.physiopulse.device"
    private static let account = "staff"

    enum Failure: Error { case cancelled, notFound, noPasscode, other(OSStatus) }

    // ───────── device key ─────────

    /// This iPhone's device key: read, or made now (32 random bytes, 64 hex characters) and kept.
    static func deviceKey() -> String {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keyService,
                                kSecAttrAccount as String: account, kSecReturnData as String: true]
        var out: CFTypeRef?
        if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data,
           let k = String(data: d, encoding: .utf8), k.count == 64 {
            return k
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let key = bytes.map { String(format: "%02x", $0) }.joined()
        let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keyService,
                                  kSecAttrAccount as String: account, kSecValueData as String: Data(key.utf8),
                                  kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keyService] as CFDictionary)
        SecItemAdd(add as CFDictionary, nil)
        return key
    }

    // ───────── session token ─────────

    /// Keeps the token so that reading it needs Face ID or the passcode.
    static func saveToken(_ token: String) throws {
        deleteToken()
        var err: Unmanaged<CFError>?
        guard let ac = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .userPresence, &err) else {
            throw Failure.noPasscode
        }
        let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: tokenService,
                                  kSecAttrAccount as String: account, kSecValueData as String: Data(token.utf8),
                                  kSecAttrAccessControl as String: ac]
        let s = SecItemAdd(add as CFDictionary, nil)
        if s == errSecSuccess { return }
        // No passcode on the phone: the item can't be made (and the app must not keep the token any other way).
        if s == errSecAuthFailed || s == -25293 || s == errSecNotAvailable { throw Failure.noPasscode }
        throw Failure.other(s)
    }

    /// Face ID (or the passcode) with `reason`, then the token. Runs the keychain read off the main thread.
    static func readToken(reason: String) async throws -> String {
        let ctx = LAContext()
        ctx.localizedCancelTitle = L("Cancelar", "Cancel")
        do {
            _ = try await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch let e as LAError {
            switch e.code {
            case .passcodeNotSet: throw Failure.noPasscode
            default: throw Failure.cancelled
            }
        }
        return try await Task.detached(priority: .userInitiated) { () throws -> String in
            let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Keychain.tokenService,
                                    kSecAttrAccount as String: Keychain.account, kSecReturnData as String: true,
                                    kSecUseAuthenticationContext as String: ctx]
            var out: CFTypeRef?
            let s = SecItemCopyMatching(q as CFDictionary, &out)
            switch s {
            case errSecSuccess:
                guard let d = out as? Data, let t = String(data: d, encoding: .utf8) else { throw Failure.notFound }
                return t
            case errSecItemNotFound: throw Failure.notFound
            case errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed: throw Failure.cancelled
            default: throw Failure.other(s)
            }
        }.value
    }

    static func deleteToken() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: tokenService] as CFDictionary)
    }
}
