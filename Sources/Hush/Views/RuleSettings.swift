import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct RuleSettings: View {
    @Bindable var focus: FocusController
    @State private var pickerMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            SettingsGroup(title: "Window selection") {
                SettingRow(title: "Focus all windows of the active app") {
                    Toggle("Focus all app windows", isOn: $focus.preferences.appWide)
                        .labelsHidden().toggleStyle(.switch)
                }
                Divider()
                SettingRow(title: "Multiple displays", detail: focus.preferences.displayScope == .perDisplay
                           ? "Keep the front window on each display clear."
                           : "Follow one active window across displays.") {
                    Picker("Multiple displays", selection: $focus.preferences.displayScope) {
                        Text("Per Display").tag(DisplayScope.perDisplay)
                        Text("Global").tag(DisplayScope.global)
                    }
                    .labelsHidden()
                }
                Divider()
                SettingRow(title: "Blur Stage Manager thumbnails") {
                    Toggle("Blur Stage Manager thumbnails", isOn: $focus.preferences.coverStageManager)
                        .labelsHidden().toggleStyle(.switch)
                }
            }

            SettingsGroup(title: "Desktop") {
                SettingRow(title: "Auto-hide while focused", detail: "Move the pointer to a screen edge to reveal hidden controls.") {
                    Picker("Auto-hide while focused", selection: $focus.preferences.desktopChromeMode) {
                        ForEach(DesktopChromeMode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                }
                if let problem = focus.desktopChromeProblem {
                    Text(problem)
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 9)
                }
            }

            SettingsGroup(title: "Always clear") {
                SettingRow(title: "Ignored apps", detail: "Keep their windows clear and pause focus while one is active.") {
                    Button("Add Apps…") {
                        pickApplications(title: "Keep Apps Clear", minimum: 1) { apps in
                            let existingIDs = Set(focus.preferences.ignored.map(\.id))
                            focus.preferences.ignored += apps.filter { !existingIDs.contains($0.id) }
                        }
                    }
                }
                ForEach(focus.preferences.ignored) { app in
                    Divider()
                    HStack(spacing: 8) {
                        applicationIcon(app)
                        Text(app.name).font(.system(size: 12))
                        Spacer()
                        removeButton("Remove \(app.name)") {
                            focus.preferences.ignored.removeAll { $0.id == app.id }
                        }
                    }
                    .padding(.vertical, 7)
                }
            }

            SettingsGroup(title: "App groups") {
                SettingRow(title: "Keep related apps in focus", detail: "All visible windows in a group stay clear when a member is active.") {
                    Button("New Group…") {
                        pickApplications(title: "Choose Apps for a Group", minimum: 2) { apps in
                            focus.preferences.groups.append(FocusGroup(applications: apps))
                        }
                    }
                }

                ForEach(focus.preferences.groups) { group in
                    Divider()
                    HStack(spacing: 8) {
                        HStack(spacing: 0) {
                            ForEach(group.applications.prefix(4)) { applicationIcon($0) }
                        }
                        Text(group.applications.map(\.name).joined(separator: ", "))
                            .font(.system(size: 12))
                        Spacer()
                        Button("Edit…") {
                            pickApplications(title: "Replace Apps in This Group", minimum: 2) { apps in
                                if let index = focus.preferences.groups.firstIndex(where: { $0.id == group.id }) {
                                    focus.preferences.groups[index].applications = apps
                                }
                            }
                        }
                        removeButton("Remove app group") {
                            focus.preferences.groups.removeAll { $0.id == group.id }
                        }
                    }
                    .padding(.vertical, 7)
                }
            }
        }
        .alert("Choose Applications", isPresented: Binding(get: { pickerMessage != nil }, set: { _ in pickerMessage = nil })) {
            Button("OK", role: .cancel) { pickerMessage = nil }
        } message: {
            Text(pickerMessage ?? "")
        }
    }

    private func removeButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "minus.circle")
                .foregroundStyle(.secondary)
                .frame(minWidth: 22, minHeight: 22)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
        .help(label)
    }

    private func applicationIcon(_ app: FocusApplication) -> some View {
        Image(nsImage: app.path.map { NSWorkspace.shared.icon(forFile: $0) }
              ?? NSWorkspace.shared.icon(for: .applicationBundle))
            .resizable()
            .frame(width: 22, height: 22)
            .accessibilityHidden(true)
    }

    private func pickApplications(title: String, minimum: Int, apply: @escaping ([FocusApplication]) -> Void) {
        let picker = NSOpenPanel()
        picker.title = title
        picker.prompt = "Choose Apps"
        picker.message = minimum > 1 ? "Select at least two applications to focus together." : "Select applications whose windows should stay clear."
        picker.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        picker.allowedContentTypes = [.applicationBundle]
        picker.allowsMultipleSelection = true
        guard let window = NSApp.keyWindow else { return }
        picker.beginSheetModal(for: window) { response in
            guard response == .OK else { return }
            var seen: Set<String> = []
            let apps = picker.urls.compactMap { url -> FocusApplication? in
                guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
                      seen.insert(id).inserted else { return nil }
                let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                    ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                    ?? url.deletingPathExtension().lastPathComponent
                return FocusApplication(id: id, name: name, path: url.path)
            }
            guard apps.count >= minimum else {
                pickerMessage = minimum > 1 ? "Select at least two different apps." : "Select an app with a valid bundle identifier."
                return
            }
            apply(apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
        }
    }
}
