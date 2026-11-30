import AppKit
import Observation

#if HUSH_ENABLE_UPDATER
import Sparkle
#endif

@MainActor @Observable
final class UpdateService {
    private(set) var isConfigured = false
    private(set) var canCheckForUpdates = false
    private(set) var isSessionInProgress = false
    @ObservationIgnored var onSessionActivityChange: ((Bool) -> Void)?

    #if HUSH_ENABLE_UPDATER
    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var availabilityObservation: NSKeyValueObservation?
    @ObservationIgnored private var sessionObservation: NSKeyValueObservation?
    #endif

    var details: String {
        isConfigured ? "Download and install available updates from Hush."
            : "Updates are available in signed release builds."
    }

    func start() {
        #if HUSH_ENABLE_UPDATER
        guard controller == nil, Self.hasTrustedFeed(Bundle.main) else { return }

        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
        self.controller = controller
        isConfigured = true
        availabilityObservation = controller.updater.observe(\.canCheckForUpdates, options: [.new]) { [weak self] _, change in
            let canCheck = change.newValue == true
            Task { @MainActor [weak self] in self?.canCheckForUpdates = canCheck }
        }
        sessionObservation = controller.updater.observe(\.sessionInProgress, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.refreshSessionActivity() }
        }
        controller.startUpdater()
        controller.updater.clearFeedURLFromUserDefaults()
        canCheckForUpdates = controller.updater.canCheckForUpdates
        refreshSessionActivity()
        #endif
    }

    func checkForUpdates() {
        #if HUSH_ENABLE_UPDATER
        guard let controller, controller.updater.canCheckForUpdates else { return }
        setSessionActivity(true)
        // Hush is a menu bar accessory. Give its update window focus after a manual check.
        NSApp.activate()
        controller.checkForUpdates(nil)
        refreshSessionActivity()
        #endif
    }

    #if HUSH_ENABLE_UPDATER
    private func refreshSessionActivity() {
        setSessionActivity(controller?.updater.sessionInProgress == true)
    }

    private func setSessionActivity(_ isActive: Bool) {
        guard isSessionInProgress != isActive else { return }
        isSessionInProgress = isActive
        onSessionActivityChange?(isActive)
    }

    private static func hasTrustedFeed(_ bundle: Bundle) -> Bool {
        guard let feedURL = bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String,
              let feed = URLComponents(string: feedURL), feed.scheme?.lowercased() == "https",
              let host = feed.host, !host.isEmpty, feed.user == nil, feed.password == nil,
              let key = bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
              Data(base64Encoded: key)?.count == 32 else { return false }
        return true
    }
    #endif
}
