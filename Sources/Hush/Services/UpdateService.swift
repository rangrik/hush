import AppKit
import Observation
import OSLog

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
    private static let logger = Logger(subsystem: "local.hushfocus.Hush", category: "Updates")
    @ObservationIgnored private var updater: SPUUpdater?
    @ObservationIgnored private var userDriver: HushUpdateUserDriver?
    @ObservationIgnored private var availabilityObservation: NSKeyValueObservation?
    @ObservationIgnored private var sessionObservation: NSKeyValueObservation?
    #endif

    var details: String {
        isConfigured ? "Download and install available updates from Hush."
            : "Updates are available in signed release builds."
    }

    func start() {
        #if HUSH_ENABLE_UPDATER
        let bundle = Bundle.main
        guard updater == nil, Self.hasTrustedFeed(bundle) else { return }

        let userDriver = HushUpdateUserDriver(hostBundle: bundle, delegate: nil)
        let updater = SPUUpdater(hostBundle: bundle, applicationBundle: bundle, userDriver: userDriver, delegate: nil)
        do {
            try updater.start()
        } catch {
            Self.logger.error("Could not start Sparkle: \(error.localizedDescription)")
            return
        }
        self.updater = updater
        self.userDriver = userDriver
        isConfigured = true
        availabilityObservation = updater.observe(\.canCheckForUpdates, options: [.new]) { [weak self] _, change in
            let canCheck = change.newValue == true
            Task { @MainActor [weak self] in self?.canCheckForUpdates = canCheck }
        }
        sessionObservation = updater.observe(\.sessionInProgress, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.refreshSessionActivity() }
        }
        updater.clearFeedURLFromUserDefaults()
        canCheckForUpdates = updater.canCheckForUpdates
        refreshSessionActivity()
        #endif
    }

    func checkForUpdates() {
        #if HUSH_ENABLE_UPDATER
        guard let updater, updater.canCheckForUpdates else { return }
        setSessionActivity(true)
        // Hush is a menu bar accessory. Give its update window focus after a manual check.
        NSApp.activate()
        updater.checkForUpdates()
        refreshSessionActivity()
        #endif
    }

    #if HUSH_ENABLE_UPDATER
    private func refreshSessionActivity() {
        setSessionActivity(updater?.sessionInProgress == true)
    }

    private func setSessionActivity(_ isActive: Bool) {
        if !isActive { userDriver?.resetInstallAuthorization() }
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

#if HUSH_ENABLE_UPDATER
@MainActor
private final class HushUpdateUserDriver: SPUStandardUserDriver {
    private var installAuthorized = false

    override func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState,
                                  reply: @escaping (SPUUserUpdateChoice) -> Void) {
        resetInstallAuthorization()
        let canAuthorize = state.userInitiated && state.stage != .installing && !appcastItem.isInformationOnlyUpdate
        super.showUpdateFound(with: appcastItem, state: state) { [weak self] choice in
            self?.installAuthorized = canAuthorize && choice == .install
            reply(choice)
        }
    }

    override func showReadyToInstallAndRelaunch() async -> SPUUserUpdateChoice {
        guard installAuthorized else { return await super.showReadyToInstallAndRelaunch() }
        // The user already chose Install Update. Sparkle calls this only after preparing the update.
        resetInstallAuthorization()
        return .install
    }

    override func dismissUpdateInstallation() {
        resetInstallAuthorization()
        super.dismissUpdateInstallation()
    }

    func resetInstallAuthorization() { installAuthorized = false }
}
#endif
