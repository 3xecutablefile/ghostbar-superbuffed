import Foundation

private final class FakePreferences: BackendPreferences {
    var values: [String: String] = [:]
    var secretWrites = 0
    func string(forKey key: String) -> String? { values[key] }
    func set(_ value: Any?, forKey key: String) {
        if key == "backendAPIKey" { secretWrites += 1 }
        values[key] = value as? String
    }
    func removeObject(forKey key: String) { values.removeValue(forKey: key) }
}

private enum FixtureError: Error { case unavailable }

private final class FakeCredentials: BackendCredentialStore {
    var value: String?
    var failRead = false
    var failWrite = false
    var failDelete = false
    var writes = 0
    func read() throws -> String? {
        if failRead { throw FixtureError.unavailable }
        return value
    }
    func write(_ value: String) throws {
        if failWrite { throw FixtureError.unavailable }
        self.value = value
        writes += 1
    }
    func delete() throws {
        if failDelete { throw FixtureError.unavailable }
        value = nil
    }
}

@main
struct BackendCredentialCheck {
    static func require(_ value: Bool, _ message: String) {
        guard value else { fatalError(message) }
    }

    static func expectFailure(_ body: () throws -> Void) {
        do {
            try body()
            fatalError("Expected credential failure")
        } catch FixtureError.unavailable {} catch {
            fatalError("Unexpected error type")
        }
    }

    static func main() throws {
        let preferences = FakePreferences()
        let credentials = FakeCredentials()
        let store = BackendSettingsStore(preferences: preferences, credentials: credentials)
        // Assign before any BackendConfig.current/load/save access. No real stores are used.
        BackendConfig.storage = store

        let fresh = try store.load()
        require(fresh.type == .ollama && fresh.apiKey.isEmpty, "Fresh install should work without a key")

        preferences.values["backendAPIKey"] = "fixture-legacy-secret"
        credentials.failWrite = true
        expectFailure { _ = try store.load() }
        require(preferences.values["backendAPIKey"] != nil && credentials.value == nil,
                "Failed migration discarded the only key")
        credentials.failWrite = false
        let migrated = try store.load()
        require(migrated.apiKey == "fixture-legacy-secret" && credentials.value == migrated.apiKey,
                "Migration did not preserve the credential")
        require(preferences.values["backendAPIKey"] == nil, "Migration left plaintext behind")
        _ = try store.load()
        require(credentials.writes == 1, "Migration was not idempotent")

        preferences.values["backendAPIKey"] = "fixture-stale-secret"
        let existing = try store.load()
        require(existing.apiKey == migrated.apiKey && credentials.writes == 1,
                "Stale defaults overwrote an existing Keychain credential")
        require(preferences.values["backendAPIKey"] == nil, "Stale plaintext was not removed")

        preferences.values["backendAPIKey"] = "fixture-retained-secret"
        credentials.failRead = true
        expectFailure { _ = try BackendConfig.load() }
        require(BackendConfig.current.apiKey.isEmpty && BackendConfig.credentialError != nil,
                "Read failure leaked legacy plaintext or hid the error")
        require(preferences.values["backendAPIKey"] != nil, "Read failure erased legacy data")
        credentials.failRead = false

        let replacement = BackendConfig(type: .openai, url: "https://provider.invalid/v1",
                                        apiKey: "fixture-replacement-secret")
        preferences.values["backendType"] = "ollama"
        preferences.values["backendURL"] = "http://localhost:11434"
        credentials.failWrite = true
        expectFailure { try BackendConfig.save(replacement) }
        require(preferences.values["backendType"] == "ollama" &&
                preferences.values["backendURL"] == "http://localhost:11434" &&
                preferences.values["backendAPIKey"] != nil && credentials.value == migrated.apiKey,
                "Failed save partially changed persisted configuration")
        credentials.failWrite = false
        try BackendConfig.save(replacement)
        require(BackendConfig.credentialError == nil && preferences.values["backendAPIKey"] == nil,
                "Successful retry did not clear legacy data and error")
        let reloaded = try BackendConfig.load()
        require(reloaded.type == replacement.type && reloaded.url == replacement.url &&
                reloaded.apiKey == replacement.apiKey, "Saved configuration did not round-trip")

        let withoutKey = BackendConfig(type: .ollama, url: "http://localhost:11434", apiKey: "")
        credentials.failDelete = true
        expectFailure { try BackendConfig.save(withoutKey) }
        require(credentials.value == replacement.apiKey && preferences.values["backendType"] == "openai",
                "Failed deletion changed the saved backend or credential")
        credentials.failDelete = false
        try BackendConfig.save(withoutKey)
        require(credentials.value == nil && BackendConfig.current.apiKey.isEmpty,
                "Clearing the field did not remove the credential")
        try BackendConfig.save(withoutKey)

        BackendConfig.current = replacement
        require(BackendConfig.current.apiKey == replacement.apiKey, "Compatibility setter failed")
        credentials.failWrite = true
        BackendConfig.current = BackendConfig(type: .anthropic, url: "https://another.invalid", apiKey: "fixture-failed")
        require(BackendConfig.credentialError != nil && preferences.values["backendType"] == "openai",
                "Compatibility setter silently lost a save error or partially saved")
        require(preferences.secretWrites == 0, "New credentials were written to defaults")
        let message = KeychainCredentialError(operation: "save", status: -25293).localizedDescription
        require(!message.contains(replacement.apiKey) && message.contains("-25293"),
                "Credential diagnostics should identify the error without the secret")
        print("Backend credential checks passed (fake preferences and Keychain only).")
    }
}
