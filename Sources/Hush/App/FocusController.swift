import AppKit
import Observation
import ServiceManagement
import OSLog

@MainActor @Observable
final class FocusController {
    private static let logger = Logger(subsystem: "local.hushfocus.Hush", category: "Focus")
    var preferences: FocusPreferences { didSet { applyPreferences(previous: oldValue) } }
    private(set) var isActive: Bool
    private(set) var isPeeking = false
    private(set) var isIgnoredAppActive = false
    private(set) var unavailableShortcuts: Set<FocusShortcut> = []
    private(set) var loginStatus = SMAppService.mainApp.status
    private(set) var loginError: String?
    private(set) var desktopChromeProblem: String?

    @ObservationIgnored var onToggleSettings: (() -> Void)?
    @ObservationIgnored private let overlay = FocusOverlay()
    @ObservationIgnored private lazy var desktopChrome = DesktopChrome { [weak self] problem in
        self?.desktopChromeProblem = problem
    }
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var input: FocusInput?
    @ObservationIgnored private var peekTimer: Timer?
    @ObservationIgnored private var peekDeadline: TimeInterval = 0
    @ObservationIgnored private var peekModifier: ShakeModifier = .disabled
    @ObservationIgnored private var isDragging = false
    @ObservationIgnored private var pointerInCorner = false
    @ObservationIgnored private var isRecordingShortcut = false
    @ObservationIgnored private var isSuspendedForUpdate = false
    @ObservationIgnored private var frontmostAppObserver: NSObjectProtocol?

    init() {
        let fallback = FocusPreferences(shortcuts: FocusInput.defaultShortcuts)
        let stored = UserDefaults.standard.data(forKey: "focusPreferences")
        let preferences = stored.flatMap { try? JSONDecoder().decode(FocusPreferences.self, from: $0) }
            ?? fallback
        self.preferences = preferences
        isActive = preferences.restoreFocus && UserDefaults.standard.bool(forKey: "focusWasActive")
    }

    func start() {
        guard frontmostAppObserver == nil else { return }
        applyTheme()
        refreshIgnoredAppState()
        frontmostAppObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshIgnoredAppState() }
        }
        overlay.onFocusAvailabilityChange = { [weak self] in self?.updateDesktopChrome() }
        input = FocusInput(
            onShortcut: { [weak self] in self?.perform($0) },
            onShake: { [weak self] peek in self?.handleShake(peek: peek) },
            onPointer: { [weak self] in self?.handlePointer(at: $0, event: $1) },
            shortcuts: preferences.shortcuts
        )
        updateGestures()
        unavailableShortcuts = input?.unavailableShortcuts ?? []
        updateOverlay()
    }

    func perform(_ action: FocusShortcut) {
        switch action {
        case .toggle: setActive(!isActive)
        case .switchStyle: preferences.style = preferences.style == .soft ? .deep : .soft
        case .ignoreApp:
            guard let app = frontmostApplication else { return }
            if preferences.ignored.contains(where: { $0.id == app.id }) {
                preferences.ignored.removeAll { $0.id == app.id }
            } else {
                preferences.ignored.append(app)
            }
        case .settings: onToggleSettings?()
        }
    }

    var frontmostApplication: FocusApplication? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let id = app.bundleIdentifier else { return nil }
        return FocusApplication(id: id, name: app.localizedName ?? id, path: app.bundleURL?.path)
    }

    private func refreshIgnoredAppState() {
        let id = frontmostApplication?.id
        let ignored = id.map { id in preferences.ignored.contains { $0.id == id } } ?? false
        if isIgnoredAppActive != ignored { isIgnoredAppActive = ignored }
    }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        defaults.set(active, forKey: "focusWasActive")
        clearPeek()
        updateGestures()
        updateOverlay()
        Self.logger.info("Focus enabled: \(active, privacy: .public)")
    }

    func peek() { startPeek(heldWith: .disabled) }

    func suspendForUpdate(_ suspended: Bool) {
        guard isSuspendedForUpdate != suspended else { return }
        isSuspendedForUpdate = suspended
        updateOverlay()
    }

    func beginShortcutRecording() {
        isRecordingShortcut = true
        input?.updateShortcuts([:])
        updateGestures()
    }

    func endShortcutRecording() {
        guard isRecordingShortcut else { return }
        isRecordingShortcut = false
        updateShortcuts()
        updateGestures()
    }

    func setLoginEnabled(_ enabled: Bool) {
        loginError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            loginError = error.localizedDescription
        }
        refreshLoginStatus()
    }

    func refreshLoginStatus() { loginStatus = SMAppService.mainApp.status }

    func handleURL(_ url: URL) {
        guard let command = FocusURLCommand(url) else { return }
        switch command {
        case .toggle: perform(.toggle)
        case .on: setActive(true)
        case .off: setActive(false)
        case .peek: peek()
        case .settings: onToggleSettings?()
        case .style(let style): preferences.style = style
        case .set(let changes): applyURLSettings(changes)
        }
    }

    func restoreDesktopChrome() { desktopChrome.restore() }

    private func applyURLSettings(_ changes: FocusURLSettings) {
        var updated = preferences
        var appearance = updated.appearance
        if let blur = changes.blur { appearance.blur = blur }
        if let tint = changes.tint { appearance.tint = tint }
        if let grain = changes.grain { appearance.grain = grain }
        if let tintColor = changes.tintColor {
            switch tintColor {
            case .preset(let color): appearance.tintColor = color
            case .hex(let rgb):
                appearance.customTint = RGBTint(rgb: rgb)
                appearance.tintColor = .custom
            }
        }
        if let enabled = changes.monochrome { appearance.monochrome = enabled }
        if let intensity = changes.monochromeIntensity { appearance.monochromeIntensity = intensity }
        if let scope = changes.displayScope { updated.displayScope = scope }
        if let appWide = changes.appWide { updated.appWide = appWide }
        if let opacity = changes.opacity { appearance.opacity = opacity }
        if let effect = changes.revealEffect { updated.revealEffect = effect }
        if let theme = changes.theme { updated.theme = theme }
        updated.appearance = appearance
        preferences = updated
    }

    private func applyPreferences(previous: FocusPreferences) {
        guard previous != preferences else { return }
        if let stored = try? JSONEncoder().encode(preferences) {
            defaults.set(stored, forKey: "focusPreferences")
        }
        if previous.theme != preferences.theme { applyTheme() }
        if previous.ignored != preferences.ignored { refreshIgnoredAppState() }
        if previous.options != preferences.options || previous.desktopChromeMode != preferences.desktopChromeMode {
            updateOverlay()
        }
        if previous.shortcuts != preferences.shortcuts { updateShortcuts() }
        if previous.shakeEnabled != preferences.shakeEnabled
            || previous.shakeSensitivity != preferences.shakeSensitivity
            || previous.toggleModifier != preferences.toggleModifier
            || previous.peekModifier != preferences.peekModifier
            || previous.revealWhileDragging != preferences.revealWhileDragging
            || previous.corner != preferences.corner {
            updateGestures()
        }
        if previous.corner != preferences.corner { pointerInCorner = false }
        if !preferences.revealWhileDragging, isDragging {
            isDragging = false
            updatePeek()
        }
    }

    private func applyTheme() {
        NSApp.appearance = switch preferences.theme {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    private func updateShortcuts() {
        guard !isRecordingShortcut else { return }
        input?.updateShortcuts(preferences.shortcuts)
        unavailableShortcuts = input?.unavailableShortcuts ?? []
    }

    private func updateGestures() {
        input?.update(
            shakeEnabled: preferences.shakeEnabled && !isRecordingShortcut,
            sensitivity: preferences.shakeSensitivity,
            toggleModifier: preferences.toggleModifier,
            peekModifier: preferences.peekModifier,
            pointerEnabled: isActive && (preferences.revealWhileDragging || preferences.corner != .off)
        )
    }

    private func updateOverlay() {
        var options = preferences.options
        if isSuspendedForUpdate { options.transition = 0 }
        overlay.update(active: isActive && !isPeeking && !isSuspendedForUpdate, options: options,
                       trackFocusAvailability: preferences.desktopChromeMode != .off)
        updateDesktopChrome()
    }

    private func updateDesktopChrome() {
        desktopChrome.update(active: overlay.isFocusAvailable, mode: preferences.desktopChromeMode)
    }

    private func handleShake(peek: Bool) {
        if peek {
            startPeek(heldWith: preferences.peekModifier)
        } else {
            perform(.toggle)
        }
    }

    private func handlePointer(at point: CGPoint, event: NSEvent.EventType) {
        guard isActive else { return }
        switch event {
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            if preferences.revealWhileDragging, !isDragging {
                isDragging = true
                updatePeek()
            }
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            if isDragging, NSEvent.pressedMouseButtons == 0 {
                isDragging = false
                updatePeek()
            }
        case .mouseMoved:
            guard preferences.corner != .off, !isDragging else { return }
            let isInCorner = NSScreen.screens.contains { screen in
                let frame = screen.frame
                let left = abs(point.x - frame.minX) < 4
                let right = abs(point.x - frame.maxX) < 4
                let bottom = abs(point.y - frame.minY) < 4
                let top = abs(point.y - frame.maxY) < 4
                switch preferences.corner {
                case .off: return false
                case .any: return (top || bottom) && (left || right)
                case .topLeft: return top && left
                case .topRight: return top && right
                case .bottomLeft: return bottom && left
                case .bottomRight: return bottom && right
                }
            }
            if isInCorner, !pointerInCorner { peek() }
            pointerInCorner = isInCorner
        default: break
        }
    }

    private func startPeek(heldWith modifier: ShakeModifier) {
        guard isActive else { return }
        peekDeadline = ProcessInfo.processInfo.systemUptime + 2
        if modifier != .disabled { peekModifier = modifier }
        updatePeek()
    }

    private func updatePeek() {
        if isDragging, NSEvent.pressedMouseButtons == 0 { isDragging = false }
        let held = switch peekModifier {
        case .shift: NSEvent.modifierFlags.contains(.shift)
        case .control: NSEvent.modifierFlags.contains(.control)
        case .option: NSEvent.modifierFlags.contains(.option)
        case .command: NSEvent.modifierFlags.contains(.command)
        case .none, .disabled: false
        }
        let shouldPeek = isDragging || held || ProcessInfo.processInfo.systemUptime < peekDeadline
        if shouldPeek != isPeeking {
            isPeeking = shouldPeek
            updateOverlay()
        }
        if shouldPeek, peekTimer == nil {
            let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.updatePeek() }
            }
            timer.tolerance = 0.02
            RunLoop.main.add(timer, forMode: .common)
            peekTimer = timer
        } else if !shouldPeek {
            clearPeek()
        }
    }

    private func clearPeek() {
        peekTimer?.invalidate()
        peekTimer = nil
        peekModifier = .disabled
        peekDeadline = 0
        isDragging = false
        isPeeking = false
    }
}
