import AppKit
import CoreFoundation
import CoreServices

@MainActor
final class DesktopChrome: NSObject {
    private static let systemEventsID = "com.apple.systemevents"
    private var focusActive = false
    private var mode = DesktopChromeMode.off
    private var sessionActive = true
    private var screensAwake = true
    private var quitting = false
    private var isReconciling = false
    private var appliedRequest: Set<Part>?
    private var recovery: [Part: Change] = [:]
    private var loadedRecovery = false
    private var automationAuthorized = false
    private var permissionRequest: Task<Void, Never>?
    private let onProblem: (String?) -> Void

    init(onProblem: @escaping (String?) -> Void) {
        self.onProblem = onProblem
        super.init()
        let notifications = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.sessionDidResignActiveNotification] {
            notifications.addObserver(self, selector: #selector(sessionChanged(_:)), name: name, object: nil)
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.screensDidSleepNotification] {
            notifications.addObserver(self, selector: #selector(screensChanged(_:)), name: name, object: nil)
        }
    }

    func update(active: Bool, mode: DesktopChromeMode) {
        guard !quitting else { return }
        focusActive = active
        self.mode = mode
        reconcile()
    }

    func restore() {
        quitting = true
        permissionRequest?.cancel()
        reconcile(force: true)
    }

    @objc private func sessionChanged(_ notification: Notification) {
        sessionActive = notification.name == NSWorkspace.sessionDidBecomeActiveNotification
        if !quitting { reconcile() }
    }

    @objc private func screensChanged(_ notification: Notification) {
        screensAwake = notification.name == NSWorkspace.screensDidWakeNotification
        if !quitting { reconcile() }
    }

    private func reconcile(force: Bool = false) {
        let desired: Set<Part> = if focusActive && sessionActive && screensAwake && !quitting {
            switch mode {
            case .off: []
            case .dock: [.dock]
            case .menuBar: [.menuBar]
            case .both: [.dock, .menuBar]
            }
        } else { [] }
        guard !isReconciling, force || desired != appliedRequest else { return }
        isReconciling = true
        defer {
            isReconciling = false
            reconcile()
        }
        appliedRequest = desired

        if !loadedRecovery {
            do {
                recovery = try readJournal()
                loadedRecovery = true
            } catch {
                onProblem("Hush couldn’t read its saved Dock and menu bar settings. \(error.localizedDescription)")
                return
            }
        }

        if (!desired.isEmpty || !recovery.isEmpty), !automationAuthorized {
            if !quitting { requestAutomationPermission() }
            return
        }

        var problems: [String] = []
        for part in Part.allCases {
            do {
                if !desired.contains(part) || recovery[part]?.isFromPreviousRun == true {
                    try restore(part)
                }
                if desired.contains(part), recovery[part] == nil {
                    try apply(part)
                }
            } catch {
                problems.append(error.localizedDescription)
                if case ChromeError.permission = error {
                    automationAuthorized = false
                    break
                }
            }
        }
        onProblem(problems.isEmpty ? nil : Array(Set(problems)).sorted().joined(separator: " "))
    }

    private func requestAutomationPermission() {
        guard permissionRequest == nil else { return }
        permissionRequest = Task { [weak self] in
            if NSRunningApplication.runningApplications(withBundleIdentifier: Self.systemEventsID).isEmpty {
                guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.systemEventsID) else {
                    self?.permissionFinished(OSStatus(errAEEventNotHandled))
                    return
                }
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = false
                configuration.hides = true
                configuration.addsToRecentItems = false
                do {
                    _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
                } catch {
                    self?.permissionFinished(OSStatus(errAEEventNotHandled))
                    return
                }
            }

            guard let self, !Task.isCancelled,
                  self.appliedRequest?.isEmpty == false || !self.recovery.isEmpty else {
                self?.permissionRequest = nil
                return
            }
            let identifier = Self.systemEventsID
            let result = await Task.detached(priority: .userInitiated) {
                let target = NSAppleEventDescriptor(bundleIdentifier: identifier)
                return AEDeterminePermissionToAutomateTarget(target.aeDesc, AEEventClass(kAECoreSuite),
                                                             AEEventID(kAEGetData), true)
            }.value
            if !Task.isCancelled { self.permissionFinished(result) }
        }
    }

    private func permissionFinished(_ status: OSStatus) {
        permissionRequest = nil
        guard !quitting else { return }
        if status == noErr {
            automationAuthorized = true
            appliedRequest = nil
            reconcile()
        } else if appliedRequest?.isEmpty == false || !recovery.isEmpty {
            onProblem(status == -1743 || status == -1744
                      ? ChromeError.permission.localizedDescription
                      : "Hush could not connect to System Events to change the Dock or menu bar.")
        }
    }

    private func apply(_ part: Part) throws {
        // If the user already auto-hides this item, there is no change to restore.
        guard try !part.isAutoHidden() else { return }
        let original = part.preferences()
        try record(Change(original: original), for: part)
        do {
            try part.setAutoHidden(true)
            guard try part.isAutoHidden() else { throw ChromeError.didNotApply(part) }
            let applied = part.preferences()
            try record(Change(original: original, applied: applied), for: part)
        } catch {
            // The event may have succeeded before a timeout or another verification error.
            // Keep its recovery record if we cannot determine or restore the current state.
            try? restore(part)
            throw error
        }
    }

    private func restore(_ part: Part) throws {
        guard var change = recovery[part] else { return }
        let current = part.preferences()
        let interruptedRestore = change.restoring == true && current.autoHide != true
            && current.fullscreenVisible == change.original.fullscreenVisible
        if let applied = change.applied, current != applied, current != change.original, !interruptedRestore {
            // Another app or System Settings changed the selection during Focus.
            try record(nil, for: part)
            return
        }
        if change.applied == nil, !interruptedRestore, !part.couldBeInterruptedChange(from: change.original, to: current) {
            try record(nil, for: part)
            return
        }

        if try part.isAutoHidden() {
            change.restoring = true
            try record(change, for: part)
            try part.setAutoHidden(false)
            guard try !part.isAutoHidden() else { throw ChromeError.didNotRestore(part) }
        }
        try part.restorePreferences(change.original)
        try record(nil, for: part)
    }

    private func journalURL() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: false)
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "local.hushfocus.Hush", isDirectory: true)
            .appendingPathComponent("desktop-chrome-recovery.json")
    }

    private func readJournal() throws -> [Part: Change] {
        let url = try journalURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        var entries = try JSONDecoder().decode([Part: Change].self, from: Data(contentsOf: url))
        for part in entries.keys { entries[part]?.isFromPreviousRun = true }
        return entries
    }

    private func record(_ change: Change?, for part: Part) throws {
        var updated = recovery
        updated[part] = change
        let url = try journalURL()
        if updated.isEmpty {
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        } else {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(updated).write(to: url, options: .atomic)
        }
        recovery = updated
    }
}

private extension DesktopChrome {
    struct Change: Codable {
        var original: Preferences
        var applied: Preferences?
        var isFromPreviousRun = false
        var restoring: Bool?
    }

    struct Preferences: Codable, Equatable {
        var autoHide: Bool?
        var fullscreenVisible: Bool? = nil
        var menuBarOption: Int? = nil
    }

    enum Part: String, Codable, CaseIterable {
        case dock, menuBar

        var name: String { self == .dock ? "Dock" : "menu bar" }
        var property: String { self == .dock ? "autohide" : "autohide menu bar" }

        @MainActor func isAutoHidden() throws -> Bool {
            let result = try run("get \(property) of dock preferences")
            // AppleScript errors are checked separately. Refuse to infer a preference
            // from a reply whose type changed on a newer macOS version.
            guard result.descriptorType == typeBoolean || result.descriptorType == typeTrue
                    || result.descriptorType == typeFalse else { throw ChromeError.unreadable(self) }
            return result.booleanValue
        }

        @MainActor func setAutoHidden(_ value: Bool) throws {
            _ = try run("set \(property) of dock preferences to \(value)")
        }

        @MainActor private func run(_ command: String) throws -> NSAppleEventDescriptor {
            if Self.scripts[command] == nil {
                Self.scripts[command] = NSAppleScript(source: """
                    with timeout of 4 seconds
                        tell application id "\(DesktopChrome.systemEventsID)" to \(command)
                    end timeout
                    """)
            }
            var failure: NSDictionary?
            guard let reply = Self.scripts[command]?.executeAndReturnError(&failure), failure == nil else {
                let code = (failure?[NSAppleScript.errorNumber] as? NSNumber)?.intValue
                if code == -1743 || code == -1744 { throw ChromeError.permission }
                throw ChromeError.systemEvents(self)
            }
            return reply
        }

        func preferences() -> Preferences {
            switch self {
            case .dock:
                _ = Self.sync(Self.dockDomain)
                return Preferences(autoHide: Self.read("autohide", in: Self.dockDomain) as? Bool)
            case .menuBar:
                _ = Self.sync(kCFPreferencesAnyApplication)
                _ = Self.sync(Self.controlCenterDomain)
                return Preferences(
                    autoHide: Self.read("_HIHideMenuBar", in: kCFPreferencesAnyApplication) as? Bool,
                    fullscreenVisible: Self.read("AppleMenuBarVisibleInFullscreen", in: kCFPreferencesAnyApplication) as? Bool,
                    menuBarOption: Self.read("AutoHideMenuBarOption", in: Self.controlCenterDomain) as? Int
                )
            }
        }

        func restorePreferences(_ original: Preferences) throws {
            let current = preferences()
            switch self {
            case .dock:
                if current.autoHide != original.autoHide {
                    Self.write("autohide", original.autoHide as CFBoolean?, in: Self.dockDomain)
                    guard Self.sync(Self.dockDomain) else { throw ChromeError.didNotRestore(self) }
                }
            case .menuBar:
                let desktopChanged = current.autoHide != original.autoHide
                let fullscreenChanged = current.fullscreenVisible != original.fullscreenVisible
                if desktopChanged {
                    Self.write("_HIHideMenuBar", original.autoHide as CFBoolean?, in: kCFPreferencesAnyApplication)
                }
                if fullscreenChanged {
                    Self.write("AppleMenuBarVisibleInFullscreen", original.fullscreenVisible as CFBoolean?, in: kCFPreferencesAnyApplication)
                }
                if desktopChanged || fullscreenChanged {
                    guard Self.sync(kCFPreferencesAnyApplication) else { throw ChromeError.didNotRestore(self) }
                }
                if current.menuBarOption != original.menuBarOption {
                    Self.write("AutoHideMenuBarOption", original.menuBarOption.map { NSNumber(value: $0) }, in: Self.controlCenterDomain)
                    guard Self.sync(Self.controlCenterDomain) else { throw ChromeError.didNotRestore(self) }
                }
            }
        }

        func couldBeInterruptedChange(from original: Preferences, to current: Preferences) -> Bool {
            switch self {
            case .dock:
                current == original || current.autoHide == true
            case .menuBar:
                // The desktop switch does not intentionally alter full-screen policy.
                current == original || (current.autoHide == true && current.fullscreenVisible == original.fullscreenVisible)
            }
        }

        private static var dockDomain: CFString { "com.apple.dock" as CFString }
        private static var controlCenterDomain: CFString { "com.apple.controlcenter" as CFString }
        @MainActor private static var scripts: [String: NSAppleScript] = [:]

        private static func read(_ key: String, in domain: CFString) -> CFPropertyList? {
            CFPreferencesCopyValue(key as CFString, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        }

        private static func write(_ key: String, _ value: CFPropertyList?, in domain: CFString) {
            CFPreferencesSetValue(key as CFString, value, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        }

        private static func sync(_ domain: CFString) -> Bool {
            CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        }
    }

    enum ChromeError: LocalizedError {
        case permission, systemEvents(Part), unreadable(Part), didNotApply(Part), didNotRestore(Part)

        var errorDescription: String? {
            switch self {
            case .permission: "Allow Hush to control System Events in System Settings → Privacy & Security → Automation."
            case .systemEvents(let part): "System Events could not change the \(part.name)."
            case .unreadable(let part): "Hush could not read the \(part.name) setting from System Events."
            case .didNotApply(let part): "macOS did not turn on automatic hiding for the \(part.name)."
            case .didNotRestore(let part): "Hush could not restore your \(part.name) setting."
            }
        }
    }
}
