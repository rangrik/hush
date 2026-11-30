import AppKit
import Darwin
import SwiftUI

@main @MainActor
enum HushApp {
    static func main() {
        let application = NSApplication.shared
        let delegate = HushDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { application.run() }
    }
}

@MainActor
final class HushDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let focus = FocusController()
    private let updates = UpdateService()
    private var statusItem: NSStatusItem?
    private let statusMenu = NSMenu()
    private var settings: NSWindowController?
    private var previousApp: NSRunningApplication?
    private var terminationSignal: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        listenForTermination()
        let barItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusMenu.autoenablesItems = false
        if let button = barItem.button {
            button.target = self
            button.action = #selector(performStatusItemAction(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityCustomActions([
                NSAccessibilityCustomAction(name: "Show Hush Menu") { [weak self, weak button] in
                    MainActor.assumeIsolated {
                        guard let self, let button else { return false }
                        self.showStatusMenu(from: button)
                        return true
                    }
                }
            ])
        }
        statusItem = barItem

        focus.onToggleSettings = { [weak self] in self?.toggleSettings() }
        focus.start()
        updates.onSessionActivityChange = { [weak self] isActive in
            guard let self else { return }
            self.focus.suspendForUpdate(isActive)
            self.settings?.window?.level = isActive ? .normal : .floating
        }
        updates.start()
        observeFocusState()
        installWindowMenu()

        if !UserDefaults.standard.bool(forKey: "openedSettingsAtLaunch") {
            UserDefaults.standard.set(true, forKey: "openedSettingsAtLaunch")
            showSettings()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) { focus.refreshLoginStatus() }

    func applicationWillTerminate(_ notification: Notification) { focus.restoreDesktopChrome() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { focus.handleURL(url) }
    }

    private func listenForTermination() {
        Darwin.signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        source.resume()
        terminationSignal = source
    }

    private func populateStatusMenu() {
        let menu = statusMenu
        menu.removeAllItems()
        let toggle = actionItem(focus.isActive ? "Turn Focus Off" : "Turn Focus On", action: .toggle)
        toggle.image = NSImage(systemSymbolName: "scope", accessibilityDescription: nil)
        menu.addItem(toggle)

        let peek = NSMenuItem(title: "Peek for Two Seconds", action: #selector(peek), keyEquivalent: "")
        peek.target = self
        peek.isEnabled = focus.isActive
        menu.addItem(peek)
        menu.addItem(actionItem("Switch to \(focus.preferences.style == .soft ? "Deep" : "Soft")", action: .switchStyle))

        if let app = focus.frontmostApplication {
            let isIgnored = focus.preferences.ignored.contains { $0.id == app.id }
            let name = app.name.count > 19 ? "Active App" : app.name
            menu.addItem(actionItem(isIgnored ? "Focus \(name) Again" : "Keep \(name) Clear", action: .ignoreApp))
        }
        menu.addItem(.separator())

        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        let checkForUpdates = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        checkForUpdates.target = self
        checkForUpdates.isEnabled = updates.canCheckForUpdates
        checkForUpdates.toolTip = updates.details
        menu.addItem(checkForUpdates)

        let quit = NSMenuItem(title: "Quit Hush", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
    }

    func windowWillClose(_ notification: Notification) {
        focus.endShortcutRecording()
        settings = nil
        if NSApp.isActive { previousApp?.activate() }
        previousApp = nil
    }

    private func observeFocusState() {
        let (active, peeking, ignored, style) = withObservationTracking {
            (focus.isActive, focus.isPeeking, focus.isIgnoredAppActive, focus.preferences.style)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeFocusState() }
        }
        let (symbol, label) = switch (active, peeking, ignored, style) {
        case (false, _, _, _): ("scope", "Focus off")
        case (_, _, true, _): ("pause.circle", "Paused for ignored app")
        case (_, true, _, _): ("eye", "Peeking")
        case (_, _, _, .soft): ("circle.lefthalf.filled", "Soft focus")
        case (_, _, _, .deep): ("smallcircle.filled.circle", "Deep focus")
        }
        let toolTip = "Hush · \(label)"
        guard let button = statusItem?.button, button.toolTip != toolTip else { return }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        image?.isTemplate = true
        button.image = image ?? NSImage(systemSymbolName: "scope", accessibilityDescription: nil)
        button.toolTip = toolTip
        button.setAccessibilityLabel("Hush, \(label)")
    }

    private func actionItem(_ title: String, action: FocusShortcut) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(runShortcut(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = action.rawValue
        if let shortcut = focus.preferences.shortcuts[action], !focus.unavailableShortcuts.contains(action),
           shortcut.keyLabel.count == 1 {
            item.keyEquivalent = shortcut.keyLabel.lowercased()
            item.keyEquivalentModifierMask = NSEvent.ModifierFlags(rawValue: shortcut.modifiers)
        }
        return item
    }

    @objc private func runShortcut(_ item: NSMenuItem) {
        if let rawValue = item.representedObject as? String, let action = FocusShortcut(rawValue: rawValue) {
            focus.perform(action)
        }
    }

    @objc private func performStatusItemAction(_ button: NSStatusBarButton) {
        if let event = NSApp.currentEvent,
           event.type == .rightMouseUp || (event.type == .leftMouseUp && event.modifierFlags.contains(.control)) {
            showStatusMenu(from: button)
            return
        }

        switch focus.preferences.menuBarAction {
        case .menu: showStatusMenu(from: button)
        case .toggleFocus: focus.perform(.toggle)
        case .settings: showSettings()
        }
    }

    private func showStatusMenu(from button: NSStatusBarButton) {
        populateStatusMenu()
        let lowerEdge = button.isFlipped ? button.bounds.maxY : button.bounds.minY
        button.highlight(true)
        defer { button.highlight(false) }
        statusMenu.popUp(positioning: nil, at: NSPoint(x: button.bounds.minX, y: lowerEdge), in: button)
    }

    @objc private func peek() { focus.peek() }
    @objc private func openSettings() { showSettings() }
    @objc private func checkForUpdates() { updates.checkForUpdates() }

    private func toggleSettings() {
        if let window = settings?.window, window.isKeyWindow {
            window.performClose(nil)
        } else {
            showSettings()
        }
    }

    private func showSettings() {
        if let app = NSWorkspace.shared.frontmostApplication, app != .current { previousApp = app }
        focus.refreshLoginStatus()
        if let window = settings?.window {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            return
        }

        let host = NSHostingController(rootView: SettingsView(focus: focus).environment(updates))
        let window = SettingsWindow(contentViewController: host)
        window.title = "Hush Settings"
        window.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.level = updates.isSessionInProgress ? .normal : .floating
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.setContentSize(NSSize(width: 756, height: 630))
        window.minSize = NSSize(width: 702, height: 510)
        window.delegate = self
        window.center()
        let controller = NSWindowController(window: window)
        settings = controller
        NSApp.activate()
        controller.showWindow(nil)
        window.makeKeyAndOrderFront(nil)
    }

    private func installWindowMenu() {
        let menu = NSMenu()
        let app = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        appMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(withTitle: "Quit Hush", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        app.submenu = appMenu
        menu.addItem(app)
        NSApp.mainMenu = menu
    }
}
