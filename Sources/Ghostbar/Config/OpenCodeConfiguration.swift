import Foundation

enum OpenCodeInstallation {
    static func executable(environment: [String: String] = ProcessInfo.processInfo.environment,
                           home: String = NSHomeDirectory()) -> URL? {
        let paths = [home + "/.opencode/bin/opencode", "/opt/homebrew/bin/opencode", "/usr/local/bin/opencode"]
            + (environment["PATH"] ?? "").split(separator: ":").map { String($0) + "/opencode" }
        return paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }).map { URL(fileURLWithPath: $0) }
    }
}

struct OpenCodeError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum OpenCodeConfiguration {
    // OpenCode v2 /openapi.json: Permission.Ruleset. Apply on the session, above agent rules.
    static let deniedPermissions: [[String: String]] = [["action": "*", "resource": "*", "effect": "deny"]]

    static func childEnvironment(_ inherited: [String: String],
                                 relativeTo directory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)) -> [String: String] {
        // Provider config and its env-substitution values belong to both discovery and inference.
        // Only inherited harness/session/server routing is removed for our private processes.
        let routingKeys: Set<String> = ["OPENCODE_CLIENT", "OPENCODE_TERMINAL", "OPENCODE_PERMISSION",
                                        "OPENCODE_EDITOR_SSE_PORT", "OPENCODE_SSH_ASKPASS_PORT"]
        let routingPrefixes = ["OPENCODE_SERVER_", "OPENCODE_SESSION_", "OPENCODE_SERVICE_"]
        var environment = inherited.filter { key, _ in
            !routingKeys.contains(key) && !routingPrefixes.contains(where: key.hasPrefix)
        }
        // Resolve caller-relative override paths before switching to an empty working directory.
        // Config contents and all credential values are passed through, never parsed or logged.
        for key in ["OPENCODE_CONFIG", "OPENCODE_CONFIG_DIR"] {
            guard let value = environment[key], !value.isEmpty else { continue }
            let expanded = (value as NSString).expandingTildeInPath
            environment[key] = expanded.hasPrefix("/") ? expanded : directory.appendingPathComponent(expanded).standardizedFileURL.path
        }
        return environment
    }

    static func makeWorkingDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ghostbar-opencode-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return directory
    }

    static func modelReference(_ identity: String) throws -> [String: String] {
        guard identity.utf8.count <= 1024, !identity.contains(where: { $0.isWhitespace || $0.isNewline }),
              let slash = identity.firstIndex(of: "/"), slash != identity.startIndex else {
            throw OpenCodeError("Select an OpenCode model in provider/model format.")
        }
        let provider = String(identity[..<slash])
        let remainder = String(identity[identity.index(after: slash)...]).split(separator: "#", omittingEmptySubsequences: false)
        guard !provider.contains("#"), (1...2).contains(remainder.count), remainder.allSatisfy({ !$0.isEmpty }) else {
            throw OpenCodeError("Invalid OpenCode model identity.")
        }
        var result = ["providerID": provider, "id": String(remainder[0])]
        if remainder.count == 2 { result["variant"] = String(remainder[1]) }
        return result
    }

    static func parseModels(_ data: Data) throws -> [String] {
        guard data.count <= 4 * 1024 * 1024, let output = String(data: data, encoding: .utf8) else {
            throw OpenCodeError("OpenCode returned an invalid model list.")
        }
        let names = Set(output.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { (try? modelReference($0)) != nil }).sorted()
        guard !names.isEmpty else { throw OpenCodeError("No OpenCode models are available. Connect a provider in OpenCode, then refresh.") }
        return names
    }

    static func includingSavedVariant(_ saved: String, in models: [String]) -> [String] {
        guard let reference = try? modelReference(saved), reference["variant"] != nil,
              let provider = reference["providerID"], let model = reference["id"],
              models.contains(provider + "/" + model) else { return models }
        // `opencode models` lists base models, whereas its runtime accepts #variant identities.
        return Array(Set(models + [saved])).sorted()
    }

    static func selectedModel(override: String, picked: String) throws -> String {
        let override = override.trimmingCharacters(in: .whitespacesAndNewlines)
        let selected = override.isEmpty ? picked : override
        _ = try modelReference(selected)
        return selected
    }
}
