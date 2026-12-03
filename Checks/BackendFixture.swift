import Foundation

private final class FixtureBackendPreferences: BackendPreferences {
    var values: [String: String] = ["backendType": "openai", "backendURL": "https://attachment-check.invalid/v1"]
    func string(forKey key: String) -> String? { values[key] }
    func set(_ value: Any?, forKey key: String) { values[key] = value as? String }
    func removeObject(forKey key: String) { values.removeValue(forKey: key) }
}

private final class FixtureBackendCredentials: BackendCredentialStore {
    var value: String?
    func read() throws -> String? { value }
    func write(_ value: String) throws { self.value = value }
    func delete() throws { value = nil }
}

func isolateBackendConfiguration() {
    BackendConfig.storage = BackendSettingsStore(preferences: FixtureBackendPreferences(), credentials: FixtureBackendCredentials())
}
