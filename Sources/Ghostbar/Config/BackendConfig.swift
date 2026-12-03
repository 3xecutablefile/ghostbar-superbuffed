import Foundation
import Security

enum BackendType: String {
    case ollama     = "ollama"
    case openai     = "openai"
    case anthropic  = "anthropic"
    case openrouter = "openrouter"
}

struct BackendConfig {
    var type:   BackendType
    var url:    String
    var apiKey: String

    // Injectable so checks never need the user's preferences or Keychain.
    static var storage = BackendSettingsStore(preferences: UserDefaults.standard,
                                              credentials: KeychainCredentialStore())
    static private(set) var credentialError: Error?

    static func load() throws -> BackendConfig {
        do {
            let config = try storage.load()
            credentialError = nil
            return config
        } catch {
            credentialError = error
            throw error
        }
    }

    static func save(_ config: BackendConfig) throws {
        do {
            try storage.save(config)
            credentialError = nil
        } catch {
            credentialError = error
            throw error
        }
    }

    static var current: BackendConfig {
        get {
            // Never fall back to plaintext when Keychain access fails.
            (try? load()) ?? storage.nonSecretConfig
        }
        set {
            // Compatibility for existing callers. Settings must use throwing save(_:).
            // Failure preserves the old configuration and is available in credentialError.
            try? save(newValue)
        }
    }
}

protocol BackendPreferences {
    func string(forKey defaultName: String) -> String?
    func set(_ value: Any?, forKey defaultName: String)
    func removeObject(forKey defaultName: String)
}

extension UserDefaults: BackendPreferences {}

protocol BackendCredentialStore {
    func read() throws -> String?
    func write(_ value: String) throws
    func delete() throws
}

struct KeychainCredentialError: LocalizedError {
    let operation: String
    let status: OSStatus

    var errorDescription: String? {
        // Deliberately omit credential values, endpoints, and arbitrary underlying text.
        "Could not \(operation) the API key in macOS Keychain (status \(status)). Unlock your login Keychain and try again."
    }
}

struct KeychainCredentialStore: BackendCredentialStore {
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.local.ghostbar.backend",
         kSecAttrAccount as String: "provider-api-key"]
    }

    func read() throws -> String? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw KeychainCredentialError(operation: "read", status: status)
        }
        guard let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
            throw KeychainCredentialError(operation: "read", status: errSecDecode)
        }
        return value
    }

    func write(_ value: String) throws {
        let attributes = [kSecValueData as String: Data(value.utf8)]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = Data(value.utf8)
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
            if status == errSecDuplicateItem {
                status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            }
        }
        guard status == errSecSuccess else {
            throw KeychainCredentialError(operation: "save", status: status)
        }
    }

    func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainCredentialError(operation: "remove", status: status)
        }
    }
}

final class BackendSettingsStore {
    private let preferences: BackendPreferences
    private let credentials: BackendCredentialStore
    private let lock = NSRecursiveLock()

    init(preferences: BackendPreferences, credentials: BackendCredentialStore) {
        self.preferences = preferences
        self.credentials = credentials
    }

    var nonSecretConfig: BackendConfig {
        lock.lock()
        defer { lock.unlock() }
        return BackendConfig(
            type: BackendType(rawValue: preferences.string(forKey: "backendType") ?? "") ?? .ollama,
            url: preferences.string(forKey: "backendURL") ?? "http://localhost:11434",
            apiKey: ""
        )
    }

    func load() throws -> BackendConfig {
        lock.lock()
        defer { lock.unlock() }
        var config = nonSecretConfig
        let stored = try credentials.read()
        let legacy = preferences.string(forKey: "backendAPIKey")
        if let stored {
            // A successfully read Keychain value takes precedence over stale defaults.
            config.apiKey = stored
        } else if let legacy, !legacy.isEmpty {
            // Preserve the only existing copy until the Keychain write succeeds.
            try credentials.write(legacy)
            config.apiKey = legacy
        }
        if legacy != nil { preferences.removeObject(forKey: "backendAPIKey") }
        return config
    }

    func save(_ config: BackendConfig) throws {
        lock.lock()
        defer { lock.unlock() }
        // Update the secret first so failed saves leave the selected backend intact.
        if config.apiKey.isEmpty {
            try credentials.delete()
        } else {
            try credentials.write(config.apiKey)
        }
        preferences.removeObject(forKey: "backendAPIKey")
        preferences.set(config.type.rawValue, forKey: "backendType")
        preferences.set(config.url, forKey: "backendURL")
    }
}
