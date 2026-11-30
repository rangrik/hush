import SwiftUI

struct GestureSettings: View {
    @Bindable var focus: FocusController

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            SettingsGroup(title: "Pointer shake") {
                SettingRow(title: "Shake gestures", detail: "Move the pointer back and forth quickly.") {
                    Toggle("Shake gestures", isOn: $focus.preferences.shakeEnabled)
                        .labelsHidden().toggleStyle(.switch)
                }
                Divider()
                Group {
                    SettingRow(title: "Shake to toggle") {
                        modifierPicker("Toggle modifier", selection: $focus.preferences.toggleModifier)
                    }
                    Divider()
                    SettingRow(title: "Shake to peek", detail: "Reveal for two seconds, or longer while holding the modifier.") {
                        modifierPicker("Peek modifier", selection: $focus.preferences.peekModifier)
                    }
                    Divider()
                    SettingSlider(title: "Shake sensitivity", value: $focus.preferences.shakeSensitivity)
                }
                .disabled(!focus.preferences.shakeEnabled)
                if focus.preferences.shakeEnabled, focus.preferences.toggleModifier == focus.preferences.peekModifier,
                   focus.preferences.toggleModifier != .disabled {
                    Text("Peek takes precedence when both actions use the same modifier.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .padding(.bottom, 10)
                }
            }

            SettingsGroup(title: "Temporary reveal") {
                SettingRow(title: "Corner peek", detail: "Move the pointer to the selected corner of any display.") {
                    Picker("Corner peek", selection: $focus.preferences.corner) {
                        ForEach(PeekCorner.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                }
                Divider()
                SettingRow(title: "Reveal while dragging") {
                    Toggle("Reveal while dragging", isOn: $focus.preferences.revealWhileDragging)
                        .labelsHidden().toggleStyle(.switch)
                }
            }
        }
    }

    private func modifierPicker(_ title: String, selection: Binding<ShakeModifier>) -> some View {
        Picker(title, selection: selection) {
            ForEach(ShakeModifier.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .labelsHidden()
    }
}
