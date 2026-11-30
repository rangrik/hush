import AppKit
import Carbon.HIToolbox
import SwiftUI

struct ShortcutSettings: View {
    @Bindable var focus: FocusController
    @State private var recording: FocusShortcut?
    @State private var monitor: Any?
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            SettingsGroup(title: "Global shortcuts") {
                ForEach(FocusShortcut.allCases, id: \.self) { action in
                    if action != FocusShortcut.allCases.first { Divider() }
                    SettingRow(title: action.title, detail: focus.unavailableShortcuts.contains(action)
                               ? "This shortcut is unavailable. Try another combination." : nil) {
                        HStack(spacing: 5) {
                            Button(recording == action ? "Press keys…" : focus.preferences.shortcuts[action]?.displayLabel ?? "Record") {
                                startRecording(action)
                            }
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .help("Record shortcut for \(action.title.lowercased())")
                            Button {
                                finishRecording()
                                focus.preferences.shortcuts.removeValue(forKey: action)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                                    .frame(width: 21, height: 24)
                            }
                            .buttonStyle(.borderless)
                            .help("Clear \(action.title.lowercased()) shortcut")
                            .accessibilityLabel("Clear \(action.title.lowercased()) shortcut")
                            .disabled(focus.preferences.shortcuts[action] == nil)
                        }
                    }
                }
            }

            HStack {
                if let message {
                    Text(message).font(.system(size: 11)).foregroundStyle(.secondary)
                } else if recording != nil {
                    Text("Use Control or Command. Press Esc to cancel.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Restore Defaults") {
                    finishRecording()
                    focus.preferences.shortcuts = FocusInput.defaultShortcuts
                }
            }
        }
        .onDisappear { finishRecording() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            if recording != nil { finishRecording() }
        }
    }

    private func startRecording(_ action: FocusShortcut) {
        if recording == action {
            finishRecording()
            return
        }
        recording = action
        message = nil
        guard monitor == nil else { return }
        focus.beginShortcutRecording()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { capture(event) }
            return nil
        }
        if monitor == nil { finishRecording() }
    }

    private func capture(_ event: NSEvent) {
        guard let action = recording, !event.isARepeat else { return }
        if event.keyCode == UInt16(kVK_Escape) {
            finishRecording()
            return
        }

        let modifiers = event.modifierFlags.intersection(FocusKeyBinding.supportedModifiers)
        guard modifiers.contains(.command) || modifiers.contains(.control) else {
            message = "Include Control or Command in this shortcut."
            return
        }
        guard let label = keyLabel(event) else {
            message = "Choose a letter, number, symbol, arrow, or function key."
            return
        }
        if focus.preferences.shortcuts.contains(where: {
            $0.key != action && $0.value.keyCode == event.keyCode && $0.value.modifiers == modifiers.rawValue
        }) {
            message = "That combination already controls another Hush action."
            return
        }
        focus.preferences.shortcuts[action] = FocusKeyBinding(keyCode: event.keyCode, modifiers: modifiers.rawValue, keyLabel: label)
        finishRecording()
    }

    private func finishRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
        message = nil
        focus.endShortcutRecording()
    }

    private func keyLabel(_ event: NSEvent) -> String? {
        let special: [Int: String] = [
            kVK_Space: "Space", kVK_Tab: "Tab", kVK_Return: "Return", kVK_Delete: "Delete",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
            kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12"
        ]
        if let label = special[Int(event.keyCode)] { return label }
        guard let characters = event.charactersIgnoringModifiers, characters.count == 1,
              characters.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && $0.properties.generalCategory != .privateUse }) else { return nil }
        return characters.uppercased()
    }
}
