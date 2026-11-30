import AppKit
import CoreGraphics

@MainActor
final class FocusOverlay {
    private(set) var isFocusAvailable = false {
        didSet {
            if isFocusAvailable != oldValue { onFocusAvailabilityChange?() }
        }
    }
    var onFocusAvailabilityChange: (() -> Void)?

    private var options: FocusOptions?
    private var panels: [CGDirectDisplayID: FocusOverlayPanel] = [:]
    private var refreshTimer: Timer?
    private var frontmostProcess: pid_t?
    private var sessionIsActive = true
    private var displaysAreAwake = true
    private let workspace = NSWorkspace.shared

    init() {
        let notifications = workspace.notificationCenter
        for name in [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.activeSpaceDidChangeNotification,
        ] {
            notifications.addObserver(self, selector: #selector(desktopChanged), name: name, object: nil)
        }
        notifications.addObserver(
            self, selector: #selector(sessionChanged(_:)),
            name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil
        )
        notifications.addObserver(
            self, selector: #selector(sessionChanged(_:)),
            name: NSWorkspace.sessionDidResignActiveNotification, object: nil
        )
        for name in [
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.screensDidWakeNotification,
        ] {
            notifications.addObserver(self, selector: #selector(displaySleepChanged(_:)), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(desktopChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
    }

    func update(active: Bool, options: FocusOptions, trackFocusAvailability: Bool = false) {
        self.options = active && (trackFocusAvailability || Self.hasVisualEffects(options))
            ? options : nil
        reconcile(fade: options.transition)
    }

    private static func hasVisualEffects(_ options: FocusOptions) -> Bool {
        options.opacity > 0 && (options.blur > 0 || options.tint > 0 || options.grain > 0
            || (options.monochrome && options.monochromeIntensity > 0))
    }

    @objc private func desktopChanged() {
        refresh(reorder: true)
    }

    @objc private func sessionChanged(_ notification: Notification) {
        sessionIsActive = notification.name == NSWorkspace.sessionDidBecomeActiveNotification
        reconcile(fade: 0)
    }

    @objc private func displaySleepChanged(_ notification: Notification) {
        displaysAreAwake = notification.name == NSWorkspace.screensDidWakeNotification
        reconcile(fade: 0)
    }

    private func reconcile(fade: Double) {
        guard options != nil && sessionIsActive && displaysAreAwake else {
            refreshTimer?.invalidate()
            refreshTimer = nil
            let cursor = fade > 0 ? NSEvent.mouseLocation : nil
            for panel in panels.values {
                panel.conceal(duration: fade, cursor: cursor)
            }
            isFocusAvailable = false
            return
        }

        refresh(reorder: true)
        if refreshTimer == nil {
            // App activation and Space changes have notifications. Cross-process window
            // movement and same-app window switches need a lightweight geometry poll.
            let timer = Timer(timeInterval: 0.12, repeats: true) { [weak self] timer in
                guard let self else {
                    timer.invalidate()
                    return
                }
                MainActor.assumeIsolated { self.refresh(reorder: false) }
            }
            timer.tolerance = 0.02
            RunLoop.main.add(timer, forMode: .common)
            refreshTimer = timer
        }
    }

    private func refresh(reorder: Bool) {
        guard let options, sessionIsActive, displaysAreAwake else { return }
        let ownProcess = ProcessInfo.processInfo.processIdentifier
        let cursor = options.revealEffect == .cursor ? NSEvent.mouseLocation : nil
        let displays = NSScreen.screens.compactMap(FocusDisplay.init)
        let liveDisplays = Set(displays.map(\.id))
        for id in Set(panels.keys).subtracting(liveDisplays) {
            panels.removeValue(forKey: id)?.close()
        }
        var isFinderFrontmost = false
        if let frontmost = workspace.frontmostApplication, frontmost.processIdentifier != ownProcess {
            frontmostProcess = frontmost.processIdentifier
            isFinderFrontmost = frontmost.bundleIdentifier == "com.apple.finder"
            if let bundleID = frontmost.bundleIdentifier, options.ignoredApplications.contains(bundleID) {
                for panel in panels.values {
                    panel.conceal(duration: options.transition, cursor: cursor)
                }
                isFocusAvailable = false
                return
            }
        }
        let windows = FocusWindows.snapshot(
            ownProcess: ownProcess,
            maximumLayer: FocusOverlayPanel.overlayLevel.rawValue,
            displays: displays
        )
        let bundleIDs: [pid_t: String]
        if options.ignoredApplications.isEmpty && options.groups.isEmpty {
            bundleIDs = [:]
        } else {
            bundleIDs = Dictionary(
                workspace.runningApplications.compactMap { application in
                    application.bundleIdentifier.map { (application.processIdentifier, $0) }
                },
                uniquingKeysWith: { first, _ in first }
            )
        }
        let selection = windows.selection(
            preferredProcess: frontmostProcess,
            requiresPreferredWindow: isFinderFrontmost,
            options: options,
            displays: displays,
            bundleIDs: bundleIDs
        )

        let hasVisualEffects = Self.hasVisualEffects(options)
        for display in displays {
            let displayBounds = CGRect(origin: .zero, size: display.frame.size)
            guard hasVisualEffects, let cutouts = selection[display.id],
                  !cutouts.contains(where: { $0.contains(displayBounds) }) else {
                panels[display.id]?.conceal(duration: options.transition, cursor: cursor)
                continue
            }
            let panel = panels[display.id] ?? FocusOverlayPanel(frame: display.frame)
            panels[display.id] = panel
            panel.update(
                frame: display.frame, cutouts: cutouts, options: options, reorder: reorder, cursor: cursor
            )
        }
        isFocusAvailable = !selection.isEmpty
    }
}
