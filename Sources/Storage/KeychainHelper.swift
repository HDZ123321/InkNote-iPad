import Foundation
import Security

/// Lightweight Keychain wrapper for persisting sensitive credentials (e.g., AI API Key)
/// outside plaintext JSON files in Documents/.
enum KeychainHelper {
    struct StatusError: Error, Equatable {
        let status: OSStatus
    }

    private static let service = "com.inknote.ipad.credentials"

    @discardableResult
    static func saveString(_ value: String, account: String) -> Result<Void, StatusError> {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return delete(account: account)
        }
        guard let data = trimmed.data(using: .utf8) else {
            return .failure(StatusError(status: errSecParam))
        }

        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let updateAttrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        var status = SecItemUpdate(baseQuery as CFDictionary, updateAttrs as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(addQuery as CFDictionary, nil)
        } else if status != errSecSuccess {
            // Never delete existing credentials on transient lockscreen/auth errors
            let isTransientAuthError = (status == errSecInteractionNotAllowed || status == errSecAuthFailed || status == errSecUserCanceled)
            if !isTransientAuthError {
                // Recreate item only if update failed due to attribute/ACL mismatch
                SecItemDelete(baseQuery as CFDictionary)
                var addQuery = baseQuery
                addQuery[kSecValueData as String] = data
                addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                status = SecItemAdd(addQuery as CFDictionary, nil)
            }
        }

        if status != errSecSuccess {
            DiagnosticsService.log(.error, level: .error, source: "Keychain", "写入 Keychain(\(account)) 失败 OSStatus=\(status)")
            return .failure(StatusError(status: status))
        }
        return .success(())
    }

    static func loadStringResult(account: String) -> Result<String?, StatusError> {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return .success(nil)
        }
        guard status == errSecSuccess else {
            DiagnosticsService.log(.error, level: .warn, source: "Keychain", "读取 Keychain(\(account)) 异常 OSStatus=\(status)")
            return .failure(StatusError(status: status))
        }
        guard let data = result as? Data, let decoded = String(data: data, encoding: .utf8) else {
            return .success(nil)
        }
        return .success(decoded.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func loadString(account: String) -> String? {
        switch loadStringResult(account: account) {
        case .success(let value): return value
        case .failure: return nil
        }
    }

    @discardableResult
    static func delete(account: String) -> Result<Void, StatusError> {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        if status == errSecSuccess || status == errSecItemNotFound {
            return .success(())
        }
        DiagnosticsService.log(.error, level: .warn, source: "Keychain", "删除 Keychain(\(account)) 失败 OSStatus=\(status)")
        return .failure(StatusError(status: status))
    }
}
