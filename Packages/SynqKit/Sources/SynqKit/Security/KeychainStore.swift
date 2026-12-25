import Foundation
import Security

public protocol CredentialStore: Sendable {
    func savePassword(_ password: String, for serverID: UUID) throws
    func loadPassword(for serverID: UUID) throws -> String?
    func deletePassword(for serverID: UUID) throws
}

public enum KeychainError: LocalizedError, Sendable {
    case unexpectedStatus(OSStatus)
    case encodingError

    public var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status):
            if let message = SecCopyErrorMessageString(status, nil) as String? {
                return "Keychain error: \(message) (\(status))"
            }
            return "Keychain error (\(status))"
        case .encodingError:
            return "Failed to encode or decode Keychain data."
        }
    }
}

public final class KeychainStore: CredentialStore, Sendable {
    private let service: String

    public init(service: String = "org.synq.app.credentials") {
        self.service = service
    }

    public func savePassword(_ password: String, for serverID: UUID) throws {
        guard let data = password.data(using: .utf8) else {
            throw KeychainError.encodingError
        }
        let account = serverID.uuidString

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }

        if updateStatus != errSecItemNotFound {
            throw KeychainError.unexpectedStatus(updateStatus)
        }

        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainError.unexpectedStatus(addStatus)
        }
    }

    public func loadPassword(for serverID: UUID) throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: serverID.uuidString,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)

        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainError.unexpectedStatus(status)
        }
        guard let data = item as? Data,
              let password = String(data: data, encoding: .utf8) else {
            throw KeychainError.encodingError
        }
        return password
    }

    public func deletePassword(for serverID: UUID) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: serverID.uuidString
        ]

        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }
}

public actor InMemoryCredentialStore: CredentialStore {
    private var storage: [UUID: String] = [:]

    public init(initial: [UUID: String] = [:]) {
        self.storage = initial
    }

    public nonisolated func savePassword(_ password: String, for serverID: UUID) throws {
        Task { await set(password, for: serverID) }
    }

    public nonisolated func loadPassword(for serverID: UUID) throws -> String? {
        // Synchronous helper is not used in async-only paths; prefer SyncInMemoryCredentialStore for sync tests.
        nil
    }

    public nonisolated func deletePassword(for serverID: UUID) throws {
        Task { await remove(serverID) }
    }

    private func set(_ password: String, for serverID: UUID) {
        storage[serverID] = password
    }

    private func remove(_ serverID: UUID) {
        storage.removeValue(forKey: serverID)
    }
}

public final class SyncInMemoryCredentialStore: CredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [UUID: String]

    public init(initial: [UUID: String] = [:]) {
        self.storage = initial
    }

    public func savePassword(_ password: String, for serverID: UUID) throws {
        lock.withLock { storage[serverID] = password }
    }

    public func loadPassword(for serverID: UUID) throws -> String? {
        lock.withLock { storage[serverID] }
    }

    public func deletePassword(for serverID: UUID) throws {
        lock.withLock { _ = storage.removeValue(forKey: serverID) }
    }
}
