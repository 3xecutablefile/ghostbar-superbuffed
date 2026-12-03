import Foundation

@main
struct AppUpdaterCheck {
    @MainActor
    static func main() {
        let app = URL(fileURLWithPath: "/test/Ghostbar Superbuffed.app")
        let info: [String: Any] = [
            "CFBundlePackageType": "APPL",
            "SUFeedURL": "https://github.com/3xecutablefile/ghostbar-superbuffed/releases/latest/download/appcast.xml",
            "SUPublicEDKey": Data(repeating: 1, count: 32).base64EncodedString()
        ]
        precondition(AppUpdateConfiguration.isConfigured(bundleURL: app, info: info))
        precondition(!AppUpdateConfiguration.isConfigured(bundleURL: URL(fileURLWithPath: "/test/.build/debug"), info: info))
        for field in ["CFBundlePackageType", "SUFeedURL", "SUPublicEDKey"] {
            var missing = info
            missing.removeValue(forKey: field)
            precondition(!AppUpdateConfiguration.isConfigured(bundleURL: app, info: missing), "Missing \(field) must disable updates")
        }
        for invalidFeed in ["", "http://example.com/appcast.xml", "file:///appcast.xml", "https:///appcast.xml", "not a URL"] {
            var invalid = info
            invalid["SUFeedURL"] = invalidFeed
            precondition(!AppUpdateConfiguration.isConfigured(bundleURL: app, info: invalid))
        }
        for invalidKey in ["", "not a key", Data(repeating: 1, count: 31).base64EncodedString()] {
            var invalid = info
            invalid["SUPublicEDKey"] = invalidKey
            precondition(!AppUpdateConfiguration.isConfigured(bundleURL: app, info: invalid))
        }

        // A standalone executable must return before creating any Sparkle updater,
        // including when this check is compiled with the real Sparkle framework.
        precondition(Bundle.main.bundleURL.pathExtension != "app")
        let failures = AppUpdateConfiguration.verificationFailures()
        precondition(failures.contains { $0.contains("Run the packaged .app executable") })
        precondition(failures.contains { $0.contains("SURequireSignedFeed=true") })
        #if canImport(Sparkle)
        precondition(!failures.contains { $0.contains("Sparkle is not linked") })
        #else
        precondition(failures.contains { $0.contains("Sparkle is not linked") })
        #endif
        let updater = AppUpdater()
        updater.start()
        precondition(!updater.isAvailable && !updater.canCheckForUpdates)
        updater.checkForUpdates()
        updater.setAutomaticUpdatesEnabled(true)
        precondition(!updater.automaticallyChecksForUpdates && !updater.automaticallyDownloadsUpdates)
        print("App updater configuration and standalone isolation checks passed")
    }
}
