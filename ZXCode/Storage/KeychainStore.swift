import Foundation
import Security

public enum KeychainStoreError: LocalizedError {
    case encodingFailed
    case osStatus(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return "Failed to encode secret as UTF-8."
        case .osStatus(let status):
            if status == errSecMissingEntitlement {
                return "Keychain entitlement unavailable in this unsigned build environment (OSStatus -34018)."
            }
            if let message = SecCopyErrorMessageString(status, nil) as String? {
                return "Keychain error (\(status)): \(message)"
            }
            return "Keychain error (OSStatus \(status))."
        }
    }
}

public protocol SecretStoreBackend: Sendable {
    func save(data: Data, account: String, service: String) throws
    func load(account: String, service: String) throws -> Data?
    func delete(account: String, service: String) throws
}

public struct SystemKeychainBackend: SecretStoreBackend {
    public init() {}

    public func save(data: Data, account: String, service: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let existingStatus = SecItemCopyMatching(query as CFDictionary, nil)
        if existingStatus == errSecSuccess {
            let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            guard status == errSecSuccess else { throw KeychainStoreError.osStatus(status) }
        } else {
            var addQuery = query
            for (k, v) in attributes { addQuery[k] = v }
            let status = SecItemAdd(addQuery as CFDictionary, nil)
            guard status == errSecSuccess else { throw KeychainStoreError.osStatus(status) }
        }
    }

    public func load(account: String, service: String) throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainStoreError.osStatus(status) }
        return result as? Data
    }

    public func delete(account: String, service: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            throw KeychainStoreError.osStatus(status)
        }
    }
}

public final class InMemorySecretBackend: SecretStoreBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: Data] = [:]

    public init() {}

    public func save(data: Data, account: String, service: String) throws {
        lock.lock()
        defer { lock.unlock() }
        storage["\(service)::\(account)"] = data
    }

    public func load(account: String, service: String) throws -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return storage["\(service)::\(account)"]
    }

    public func delete(account: String, service: String) throws {
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: "\(service)::\(account)")
    }
}

public final class KeychainStore: @unchecked Sendable {
    public static let shared = KeychainStore()

    private let service: String
    private let backend: SecretStoreBackend

    public init(service: String = "com.zxcode.ide.secrets", backend: SecretStoreBackend = SystemKeychainBackend()) {
        self.service = service
        self.backend = backend
    }

    public func setSecret(_ value: String, forKey key: String) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try deleteSecret(forKey: key)
            return
        }
        guard let data = trimmed.data(using: .utf8) else {
            throw KeychainStoreError.encodingFailed
        }
        try backend.save(data: data, account: key, service: service)
    }

    public func getSecret(forKey key: String) -> String? {
        guard let data = try? backend.load(account: key, service: service) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    public func deleteSecret(forKey key: String) throws {
        try backend.delete(account: key, service: service)
    }
}

public enum LogSanitizer {
    public static func redact(_ text: String, secrets: [String]) -> String {
        var sanitized = text
        for secret in secrets where secret.count >= 4 {
            sanitized = sanitized.replacingOccurrences(of: secret, with: "[REDACTED]")
        }
        // Also redact common API key patterns defensively
        let patterns = [
            "sk-[A-Za-z0-9_-]{12,}",
            "AIza[A-Za-z0-9_-]{16,}",
            "sk-ant-[A-Za-z0-9_-]{12,}",
            "sk-or-v1-[A-Za-z0-9_-]{12,}"
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(sanitized.startIndex..<sanitized.endIndex, in: sanitized)
                sanitized = regex.stringByReplacingMatches(in: sanitized, range: range, withTemplate: "[REDACTED_KEY]")
            }
        }
        return sanitized
    }
}
