import AppKit

// Packaging smoke test: exit before NSApplication, updater startup, and all UI.
if CommandLine.arguments.contains("--verify-update-configuration") {
    let failures = AppUpdateConfiguration.verificationFailures()
    if failures.isEmpty {
        print("Update configuration verified: bundled Sparkle, signed HTTPS feed, Ed25519 public key, and automatic-update defaults.")
        exit(EXIT_SUCCESS)
    }
    print("Update configuration verification failed:\n" + failures.map { "- " + $0 }.joined(separator: "\n"))
    exit(EXIT_FAILURE)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
withExtendedLifetime(delegate) { app.run() }
