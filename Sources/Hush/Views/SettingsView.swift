import SwiftUI

private enum SettingsPage: String, CaseIterable {
    case appearance = "Appearance"
    case rules = "Focus Rules"
    case gestures = "Gestures"
    case shortcuts = "Shortcuts"
    case general = "General"

    var symbol: String {
        switch self {
        case .appearance: "circle.lefthalf.filled"
        case .rules: "square.on.square"
        case .gestures: "cursorarrow.rays"
        case .shortcuts: "command"
        case .general: "gearshape"
        }
    }

    var detail: String {
        switch self {
        case .appearance: "Adjust how the desktop recedes around your active window."
        case .rules: "Choose which windows stay clear while you work."
        case .gestures: "Toggle focus or reveal the desktop with your pointer."
        case .shortcuts: "Control Hush from any app using the keyboard."
        case .general: "Choose how Hush starts and resumes."
        }
    }
}

struct SettingsView: View {
    @Bindable var focus: FocusController
    @State private var page: SettingsPage = .appearance

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 177)
            Divider().ignoresSafeArea(edges: .top)
            VStack(alignment: .leading, spacing: 17) {
                header
                    .padding(.horizontal, 25)
                ScrollView {
                    pageContents
                        .padding(.horizontal, 25)
                        .padding(.bottom, 24)
                        .frame(maxWidth: 710)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(page)
            }
            .padding(.top, 22)
        }
        .frame(minWidth: 700, minHeight: 482)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 11) {
                Image(systemName: "scope")
                    .font(.system(size: 23, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(.linearGradient(colors: [Color(red: 0.34, green: 0.34, blue: 0.91),
                                                        Color(red: 0.21, green: 0.17, blue: 0.57)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
                Text("Hush")
                    .font(.system(size: 25, weight: .semibold))
            }
            .padding(.horizontal, 11)
            .padding(.bottom, 21)

            ForEach(SettingsPage.allCases, id: \.self) { choice in
                Button {
                    page = choice
                } label: {
                    Label {
                        Text(choice.rawValue).font(.system(size: 13, weight: page == choice ? .semibold : .regular))
                    } icon: {
                        Image(systemName: choice.symbol)
                            .frame(width: 18)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 10)
                    .foregroundStyle(page == choice ? Color.accentColor : .primary)
                    .background(page == choice ? Color.accentColor.opacity(0.15) : .clear,
                                in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(page == choice ? .isSelected : [])
            }

            Spacer(minLength: 12)

            let status = focusStatus
            HStack(spacing: 7) {
                Circle().fill(status.color)
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)
                Text(status.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.leading, 11)
            .padding(.bottom, 6)
        }
        .padding(.horizontal, 13)
        .padding(.top, 27)
        .padding(.bottom, 12)
        .frame(maxHeight: .infinity)
        .background(.bar, ignoresSafeAreaEdges: [.top, .bottom, .leading])
    }

    private var focusStatus: (title: String, color: Color) {
        if !focus.isActive { return ("Focus off", .secondary.opacity(0.65)) }
        if focus.isIgnoredAppActive { return ("Paused for ignored app", .orange) }
        if focus.isPeeking { return ("Peeking", .orange) }
        return ("Focus on", .green)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 15) {
            VStack(alignment: .leading, spacing: 5) {
                Text(page.rawValue)
                    .font(.system(size: 28, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(page.detail)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Toggle("Focus", isOn: Binding(get: { focus.isActive }, set: { focus.setActive($0) }))
                .toggleStyle(.switch)
                .controlSize(.regular)
                .padding(.top, 5)
        }
    }

    @ViewBuilder private var pageContents: some View {
        switch page {
        case .appearance: AppearanceSettings(focus: focus)
        case .rules: RuleSettings(focus: focus)
        case .gestures: GestureSettings(focus: focus)
        case .shortcuts: ShortcutSettings(focus: focus)
        case .general: GeneralSettings(focus: focus)
        }
    }
}

struct SettingsGroup<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
                .padding(.leading, 2)
            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .padding(.horizontal, 13)
            .background(.primary.opacity(0.037), in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.primary.opacity(0.065)))
        }
    }
}

struct SettingRow<Content: View>: View {
    let title: String
    var detail: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 15) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13))
                if let detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            content
                .accessibilityLabel(title)
        }
        .padding(.vertical, 9)
        .frame(minHeight: 40)
    }
}

struct SettingSlider: View {
    let title: String
    @Binding var value: Double
    var range = 0.0...1.0
    var format: (Double) -> String = { $0.formatted(.percent.precision(.fractionLength(0))) }

    var body: some View {
        SettingRow(title: title) {
            HStack(spacing: 9) {
                Slider(value: $value, in: range, step: 0.01) { Text(title) }
                    .labelsHidden()
                    .frame(width: 142)
                Text(format(value))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 37, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        }
    }
}
