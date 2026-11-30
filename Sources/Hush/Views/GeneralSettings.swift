import ServiceManagement
import SwiftUI

struct GeneralSettings: View {
    @Bindable var focus: FocusController
    @Environment(UpdateService.self) private var updates

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            SettingsGroup(title: "Menu bar") {
                SettingRow(title: "Click action", detail: "Right-click or Control-click to show the menu at any time.") {
                    Picker("Click action", selection: $focus.preferences.menuBarAction) {
                        ForEach(MenuBarAction.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                }
            }

            SettingsGroup(title: "Startup") {
                SettingRow(title: "Open at login", detail: "Start Hush in the menu bar when you sign in.") {
                    Toggle("Open at login", isOn: Binding(
                        get: { focus.loginStatus == .enabled || focus.loginStatus == .requiresApproval },
                        set: { focus.setLoginEnabled($0) }
                    ))
                    .labelsHidden().toggleStyle(.switch)
                }
                if focus.loginStatus == .requiresApproval {
                    Button("Allow in Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                        .padding(.bottom, 9)
                }
                if let error = focus.loginError {
                    Text(error)
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .padding(.bottom, 9)
                }
                Divider()
                SettingRow(title: "Restore focus on launch", detail: "Resume the focus state you left Hush in.") {
                    Toggle("Restore focus on launch", isOn: $focus.preferences.restoreFocus)
                        .labelsHidden().toggleStyle(.switch)
                }
            }

            SettingsGroup(title: "About Hush") {
                SettingRow(title: "Version", detail: "Preferences are stored on this Mac.") {
                    Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Divider()
                SettingRow(title: "Software updates", detail: updates.details) {
                    Button("Check for Updates…", action: updates.checkForUpdates)
                        .disabled(!updates.canCheckForUpdates)
                }
            }
        }
        .onAppear { focus.refreshLoginStatus() }
    }
}
