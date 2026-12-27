import Foundation

#if canImport(Sparkle)
@preconcurrency import Sparkle
#elseif SWIFT_PACKAGE
#error("Packaged builds require the Sparkle dependency.")
#endif

/// Only a configured application bundle may start Sparkle. Standalone source checks
/// and `swift run` must never start an updater or make update requests.
enum AppUpdateConfiguration {
    static let productionFeedURL = "https://github.com/3xecutablefile/ghostbar-superbuffed/releases/latest/download/appcast.xml"

    static func isConfigured(bundleURL: URL, info: [String: Any]) -> Bool {
        guard bundleURL.pathExtension.lowercased() == "app",
              info["CFBundlePackageType"] as? String == "APPL",
              let feed = info["SUFeedURL"] as? String,
              let url = URL(string: feed), url.scheme == "https",
              let host = url.host, !host.isEmpty,
              let publicKey = info["SUPublicEDKey"] as? String,
              let key = Data(base64Encoded: publicKey), key.count == 32 else { return false }
        return true
    }

    /// Inspect shipping metadata and the loaded framework without constructing an
    /// updater, reading/writing preferences, creating AppKit UI, or using a network.
    static func verificationFailures(bundle: Bundle = .main) -> [String] {
        let info = bundle.infoDictionary ?? [:]
        var failures: [String] = []
        if !isConfigured(bundleURL: bundle.bundleURL, info: info) {
            failures.append("Run the packaged .app executable; its Info.plist must contain CFBundlePackageType=APPL, an HTTPS SUFeedURL, and a base64-encoded 32-byte SUPublicEDKey.")
        }
        if bundle.bundleIdentifier != "com.local.ghostbar" {
            failures.append("CFBundleIdentifier must remain com.local.ghostbar to preserve existing preferences.")
        }
        if info["SUFeedURL"] as? String != productionFeedURL {
            failures.append("SUFeedURL must point to \(productionFeedURL).")
        }
        for key in ["SURequireSignedFeed", "SUVerifyUpdateBeforeExtraction", "SUEnableAutomaticChecks", "SUAutomaticallyUpdate"] {
            if info[key] as? Bool != true { failures.append("Set \(key)=true in the packaged Info.plist.") }
        }
        #if canImport(Sparkle)
        let loadedFramework = Bundle(for: SPUUpdater.self).bundleURL.resolvingSymlinksInPath()
        let embeddedFramework = bundle.bundleURL.appendingPathComponent("Contents/Frameworks/Sparkle.framework").resolvingSymlinksInPath()
        // A versioned framework's Bundle URL may be Sparkle.framework/Versions/B.
        if loadedFramework != embeddedFramework && !loadedFramework.path.hasPrefix(embeddedFramework.path + "/") {
            failures.append("Sparkle must load from this app's Contents/Frameworks/Sparkle.framework; embed and sign the framework before distribution.")
        }
        #else
        failures.append("Sparkle is not linked. Build the release using SwiftPM with the Sparkle 2.10.1 dependency.")
        #endif
        return failures
    }
}

/// Main-thread-only, like the application's AppKit menu and lifecycle callbacks.
final class AppUpdater: NSObject {
    var onStateChange: (() -> Void)?
    private(set) var isAvailable = false
    private(set) var hasUpdateReminder = false
    private(set) var readyUpdateVersion: String?
    private(set) var unavailabilityReason = "Updates require a packaged app with an update feed and signing key."
    private var immediateInstallationHandler: (() -> Void)?

    var hasReadyUpdate: Bool { readyUpdateVersion != nil && immediateInstallationHandler != nil }

    var installAndRelaunchMenuTitle: String? {
        guard let version = readyUpdateVersion, hasReadyUpdate else { return nil }
        return Self.installReadyMenuTitle(for: version)
    }

    static func installReadyMenuTitle(for version: String) -> String {
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        let bare: String
        if trimmed.lowercased().hasPrefix("v"), trimmed.count > 1 {
            bare = String(trimmed.dropFirst())
        } else {
            bare = trimmed
        }
        let shown = bare.isEmpty ? "unknown" : bare
        return "Update Ready (v\(shown)) — Install & Relaunch"
    }

    /// Records a downloaded update that Sparkle is holding until quit, and keeps
    /// the immediate install handler so the menu can relaunch without waiting.
    func markDownloadedUpdateReady(version: String, install: @escaping () -> Void) {
        precondition(Thread.isMainThread)
        readyUpdateVersion = version
        immediateInstallationHandler = install
        onStateChange?()
    }

    func installReadyUpdate() {
        precondition(Thread.isMainThread)
        guard let install = immediateInstallationHandler else { return }
        immediateInstallationHandler = nil
        readyUpdateVersion = nil
        onStateChange?()
        install()
    }

    #if canImport(Sparkle)
    private var controller: SPUStandardUpdaterController?
    private var observations: [NSKeyValueObservation] = []
    #endif

    var canCheckForUpdates: Bool {
        #if canImport(Sparkle)
        return isAvailable && controller?.updater.canCheckForUpdates == true
        #else
        return false
        #endif
    }

    var automaticallyChecksForUpdates: Bool {
        #if canImport(Sparkle)
        return isAvailable && controller?.updater.automaticallyChecksForUpdates == true
        #else
        return false
        #endif
    }

    var automaticallyDownloadsUpdates: Bool {
        #if canImport(Sparkle)
        return isAvailable && controller?.updater.automaticallyDownloadsUpdates == true
        #else
        return false
        #endif
    }

    func start() {
        precondition(Thread.isMainThread)
        guard AppUpdateConfiguration.isConfigured(bundleURL: Bundle.main.bundleURL,
                                                   info: Bundle.main.infoDictionary ?? [:]) else { return }
        #if canImport(Sparkle)
        guard controller == nil else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: false,
                                                     updaterDelegate: self,
                                                     userDriverDelegate: self)
        self.controller = controller
        do {
            try controller.updater.start()
            isAvailable = true
            // Info.plist supplies defaults. Never overwrite the user's persisted
            // choices on launch. Sparkle schedules checks/downloads; a staged
            // automatic update is offered as Install & Relaunch and still
            // installs on a normal quit if the user does not relaunch sooner.
            observations = [
                controller.updater.observe(\.canCheckForUpdates) { [weak self] _, _ in
                    DispatchQueue.main.async { self?.onStateChange?() }
                },
                controller.updater.observe(\.automaticallyChecksForUpdates) { [weak self] _, _ in
                    DispatchQueue.main.async { self?.onStateChange?() }
                },
                controller.updater.observe(\.automaticallyDownloadsUpdates) { [weak self] _, _ in
                    DispatchQueue.main.async { self?.onStateChange?() }
                }
            ]
        } catch {
            unavailabilityReason = "Updates could not start: \(error.localizedDescription)"
            NSLog("Ghostbar updater: %@", error.localizedDescription)
        }
        onStateChange?()
        #endif
    }

    func checkForUpdates() {
        precondition(Thread.isMainThread)
        #if canImport(Sparkle)
        guard canCheckForUpdates else { return }
        controller?.checkForUpdates(nil)
        #endif
    }

    func setAutomaticUpdatesEnabled(_ enabled: Bool) {
        precondition(Thread.isMainThread)
        #if canImport(Sparkle)
        guard isAvailable, let updater = controller?.updater else { return }
        // These APIs persist Sparkle's own preferences and reset its scheduler.
        // Enable checks first so Sparkle allows automatic downloads to be enabled.
        if enabled {
            updater.automaticallyChecksForUpdates = true
            updater.automaticallyDownloadsUpdates = true
        } else {
            updater.automaticallyDownloadsUpdates = false
            updater.automaticallyChecksForUpdates = false
        }
        onStateChange?()
        #endif
    }
}

#if canImport(Sparkle)
extension AppUpdater: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater,
                 willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        // Take the immediate handler so a long-running menu-bar session can
        // install without waiting for a manual quit. Returning YES stalls later
        // update cycles until this staged update is installed; Sparkle still
        // installs on quit if the user never chooses Install & Relaunch.
        markDownloadedUpdateReady(version: item.displayVersionString, install: immediateInstallHandler)
        return true
    }
}

extension AppUpdater: SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                              andInImmediateFocus immediateFocus: Bool) -> Bool {
        // A menu-bar assistant should not interrupt an active chat with update UI.
        // The menu reminder below opens Sparkle's normal UI only on user request.
        return false
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool,
                                                   forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        hasUpdateReminder = !handleShowingUpdate
        onStateChange?()
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        hasUpdateReminder = false
        onStateChange?()
    }

    func standardUserDriverWillFinishUpdateSession() {
        hasUpdateReminder = false
        onStateChange?()
    }
}
#endif
