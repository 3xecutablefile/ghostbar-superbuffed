import Foundation
import Security

enum BackendType: String {
    case ollama     = "ollama"
    case openai     = "openai"
    case anthropic  = "anthropic"
    case openrouter = "openrouter"
}

enum BackendSource: String { case openCode, custom }

// In-memory Settings state. Provider changes never read or write saved credentials.
final class BackendCredentialDraft {
    private var type: BackendType
    private var endpoint: String
    private var hasLoadedKey: Bool
    private(set) var hasChangedProvider = false

    init(config: BackendConfig) {
        type = config.type
        endpoint = Self.normalized(config.url)
        hasLoadedKey = config.source == .custom
    }

    private static func normalized(_ url: String) -> String {
        url.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    // A true result requires the caller to clear the visible key before any new request.
    func changeProvider(type: BackendType, url: String) -> Bool {
        let endpoint = Self.normalized(url)
        guard type != self.type || endpoint != self.endpoint else { return false }
        self.type = type
        self.endpoint = endpoint
        hasChangedProvider = true
        hasLoadedKey = true // A new endpoint starts explicitly empty; never reuse the old stored key.
        return true
    }

    func resolveKey(entered: String, loadSaved: () throws -> String) throws -> String {
        let entered = entered.trimmingCharacters(in: .whitespacesAndNewlines)
        if !entered.isEmpty {
            hasLoadedKey = true
            return entered // An explicit replacement wins even after a failed Keychain read.
        }
        if hasLoadedKey { return "" }
        let saved = try loadSaved() // Failure leaves the unresolved state intact, preventing deletion.
        hasLoadedKey = true
        return saved
    }
}

struct BackendConfig {
    var type:   BackendType
    var url:    String
    var apiKey: String
    var source: BackendSource = .custom
    var manualModel: String = ""

    var selectedModelKey: String { source == .openCode ? "openCodeSelectedModel" : "selectedModel" }

    // Injectable so checks never need the user's preferences or Keychain.
    static var storage = BackendSettingsStore(preferences: UserDefaults.standard,
                                              credentials: KeychainCredentialStore(),
                                              openCodeAvailable: { OpenCodeInstallation.executable() != nil })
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
    private let openCodeAvailable: () -> Bool

    init(preferences: BackendPreferences, credentials: BackendCredentialStore,
         openCodeAvailable: @escaping () -> Bool = { false }) {
        self.preferences = preferences
        self.credentials = credentials
        self.openCodeAvailable = openCodeAvailable
    }

    var nonSecretConfig: BackendConfig {
        lock.lock()
        defer { lock.unlock() }
        let hasCustom = ["backendType", "backendURL", "backendAPIKey"].contains { preferences.string(forKey: $0) != nil }
        let source = BackendSource(rawValue: preferences.string(forKey: "backendSource") ?? "")
            ?? (!hasCustom && openCodeAvailable() ? .openCode : .custom)
        return BackendConfig(
            type: BackendType(rawValue: preferences.string(forKey: "backendType") ?? "") ?? .ollama,
            url: preferences.string(forKey: "backendURL") ?? "http://localhost:11434",
            apiKey: "", source: source,
            manualModel: preferences.string(forKey: "customManualModel") ?? ""
        )
    }

    func load() throws -> BackendConfig {
        lock.lock()
        defer { lock.unlock() }
        let config = nonSecretConfig
        guard config.source == .custom else { return config }
        return try loadCustom()
    }

    func loadCustom() throws -> BackendConfig {
        lock.lock()
        defer { lock.unlock() }
        var config = nonSecretConfig
        config.source = .custom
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
        if config.source == .openCode {
            // Switching to the runtime never reads, replaces, or deletes a custom key.
            preferences.set(config.source.rawValue, forKey: "backendSource")
            return
        }
        // Update the secret first so failed saves leave the selected backend intact.
        if config.apiKey.isEmpty {
            try credentials.delete()
        } else {
            try credentials.write(config.apiKey)
        }
        preferences.removeObject(forKey: "backendAPIKey")
        preferences.set(config.type.rawValue, forKey: "backendType")
        preferences.set(config.url, forKey: "backendURL")
        preferences.set(config.source.rawValue, forKey: "backendSource")
        preferences.set(config.manualModel, forKey: "customManualModel")
    }
}
