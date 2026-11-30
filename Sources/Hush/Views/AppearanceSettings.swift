import AppKit
import SwiftUI

struct AppearanceSettings: View {
    @Bindable var focus: FocusController

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            FocusPreview(appearance: focus.preferences.appearance,
                         style: focus.preferences.style, isPeeking: focus.isPeeking,
                         revealEffect: focus.preferences.revealEffect, duration: focus.preferences.transition)

            SettingsGroup(title: "Motion") {
                SettingRow(title: "Reveal effect", detail: focus.preferences.revealEffect == .cursor
                           ? "The overlay expands from the pointer and contracts back to it."
                           : "The effect fades evenly across the display.") {
                    Picker("Reveal effect", selection: $focus.preferences.revealEffect) {
                        ForEach(RevealEffect.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 139)
                }
                Divider()
                SettingSlider(title: "Transition duration", value: $focus.preferences.transition, range: 0...0.8) {
                    $0 == 0 ? "Off" : $0.formatted(.number.precision(.fractionLength(2))) + " s"
                }
            }

            SettingsGroup(title: "Background effect") {
                SettingRow(title: "Preset", detail: focus.preferences.style == .soft
                           ? "A vertical fade that leaves the top lighter."
                           : "Even coverage around the active window.") {
                    Picker("Preset", selection: $focus.preferences.style) {
                        ForEach(FocusStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 139)
                }
                Divider()
                SettingSlider(title: "Overall opacity", value: $focus.preferences.appearance.opacity)
                Divider()
                SettingSlider(title: "Blur", value: $focus.preferences.appearance.blur)
                Divider()
                SettingSlider(title: "Tint", value: $focus.preferences.appearance.tint)
                Divider()
                SettingRow(title: "Tint color") {
                    Picker("Tint color", selection: $focus.preferences.appearance.tintColor) {
                        Text("Match Appearance").tag(OverlayTint.system)
                        Text("System Accent").tag(OverlayTint.accent)
                        Text("Light").tag(OverlayTint.light)
                        Text("Dark").tag(OverlayTint.dark)
                        Text("Custom").tag(OverlayTint.custom)
                    }
                    .labelsHidden()
                }
                if focus.preferences.appearance.tintColor == .custom {
                    Divider()
                    CustomTintRow(tint: $focus.preferences.appearance.customTint)
                }
                Divider()
                SettingSlider(title: "Grain", value: $focus.preferences.appearance.grain)
            }

            SettingsGroup(title: "Background color") {
                SettingRow(title: "Monochrome", detail: "Remove color from the background while clear windows retain their color.") {
                    Toggle("Monochrome", isOn: $focus.preferences.appearance.monochrome)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
                if focus.preferences.appearance.monochrome {
                    Divider()
                    SettingSlider(title: "Monochrome strength", value: $focus.preferences.appearance.monochromeIntensity)
                }
            }

            SettingsGroup(title: "Interface") {
                SettingRow(title: "Theme", detail: "Applies to Hush and to the Match Appearance tint.") {
                    Picker("Theme", selection: $focus.preferences.theme) {
                        ForEach(HushTheme.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                }
            }
        }
    }
}

private struct CustomTintRow: View {
    @Binding var tint: RGBTint
    @State private var hex = ""
    @State private var invalidHex = false
    @FocusState private var editingHex: Bool

    private var color: Binding<Color> {
        Binding {
            Color(.sRGB, red: tint.red, green: tint.green, blue: tint.blue)
        } set: { selection in
            guard let rgb = NSColor(selection).usingColorSpace(.sRGB) else { return }
            tint = RGBTint(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent)
        }
    }

    var body: some View {
        SettingRow(title: "Custom tint", detail: invalidHex ? "Enter six hexadecimal digits, such as #7C73EE." : nil) {
            HStack(spacing: 8) {
                TextField("Hex color", text: $hex, prompt: Text("#RRGGBB"))
                    .labelsHidden()
                    .font(.system(size: 12, design: .monospaced))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 88)
                    .focused($editingHex)
                    .onSubmit(commit)
                ColorPicker("Custom tint", selection: color, supportsOpacity: false)
                    .labelsHidden()
            }
        }
        .onAppear { hex = tint.hex }
        .onChange(of: tint) { _, newValue in
            hex = newValue.hex
            invalidHex = false
        }
        .onChange(of: editingHex) { _, editing in
            if !editing, hex != tint.hex { commit() }
        }
    }

    private func commit() {
        guard let value = RGBTint(hex: hex) else {
            invalidHex = true
            return
        }
        tint = value
        hex = value.hex
        invalidHex = false
    }
}

private struct FocusPreview: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress = 1.0
    @State private var replayTask: Task<Void, Never>?
    let appearance: FocusAppearance
    let style: FocusStyle
    let isPeeking: Bool
    let revealEffect: RevealEffect
    let duration: Double

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                background(width: size.width, blur: 0)
                styledBackground(width: size.width)
                    .opacity(isPeeking ? 0 : appearance.opacity)
                    .mask { revealMask(size: size) }

                previewWindow(symbol: "text.alignleft", color: .white, width: size.width * 0.42, height: 108)
                    .shadow(color: .black.opacity(0.26), radius: 15, y: 9)
            }
        }
        .frame(height: 154)
        .clipShape(RoundedRectangle(cornerRadius: 13))
        .accessibilityHidden(true)
        .overlay(alignment: .bottomTrailing) {
            Button(action: replay) {
                Label("Preview", systemImage: "play.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .foregroundStyle(.white)
                    .background(.black.opacity(0.66), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Preview reveal effect")
            .help("Replay the selected reveal effect")
            .padding(10)
        }
        .onDisappear { replayTask?.cancel() }
    }

    private var tintColor: Color {
        switch appearance.tintColor {
        case .system: colorScheme == .dark ? .black : .white
        case .dark: .black
        case .light: .white
        case .accent: .accentColor
        case .custom:
            Color(.sRGB, red: appearance.customTint.red, green: appearance.customTint.green, blue: appearance.customTint.blue)
        }
    }

    private func styledBackground(width: CGFloat) -> some View {
        background(width: width, blur: appearance.blur * (style == .soft ? 6 : 12))
            .saturation(appearance.monochrome ? 1 - appearance.monochromeIntensity : 1)
            .overlay {
                tintColor.opacity(appearance.tint * 0.8)
                    .mask {
                        if style == .soft {
                            LinearGradient(colors: [.clear, .white], startPoint: .top, endPoint: .bottom)
                        } else {
                            Rectangle()
                        }
                    }
            }
    }

    private func background(width: CGFloat, blur: CGFloat) -> some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.14, green: 0.17, blue: 0.43),
                                    Color(red: 0.32, green: 0.35, blue: 0.72),
                                    Color(red: 0.10, green: 0.51, blue: 0.49)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(.cyan.opacity(0.32)).frame(width: 244).blur(radius: 42)
                .offset(x: width * 0.45, y: 73)

            ZStack {
                previewWindow(symbol: "photo", color: .indigo, width: width * 0.32, height: 93)
                    .offset(x: width * -0.27, y: -12)
                previewWindow(symbol: "list.bullet", color: .teal, width: width * 0.30, height: 95)
                    .offset(x: width * 0.28, y: 15)
            }
            .blur(radius: blur)
        }
    }

    @ViewBuilder private func revealMask(size: CGSize) -> some View {
        if revealEffect == .cursor, !reduceMotion {
            let diameter = 2 * progress * hypot(size.width * 0.75, size.height * 0.62)
            Circle()
                .frame(width: diameter, height: diameter)
                .position(x: size.width * 0.25, y: size.height * 0.62)
        } else {
            Rectangle().opacity(progress)
        }
    }

    private func replay() {
        replayTask?.cancel()
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { progress = 0 }
        replayTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(130))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion || duration == 0 ? nil : .easeInOut(duration: duration)) {
                progress = 1
            }
        }
    }

    private func previewWindow(symbol: String, color: Color, width: CGFloat, height: CGFloat) -> some View {
        let front = color == .white
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                ForEach([Color.red, .orange, .green], id: \.self) { dot in
                    Circle().fill(dot.opacity(front ? 0.72 : 0.45)).frame(width: 4.5, height: 4.5)
                }
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(height: 19)
            .background(.black.opacity(0.08))

            HStack(alignment: .top, spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color(red: 0.30, green: 0.31, blue: 0.61))
                    .frame(width: 27, height: 25)
                    .background(.indigo.opacity(0.13), in: RoundedRectangle(cornerRadius: 5))
                VStack(alignment: .leading, spacing: 6) {
                    ForEach([0.54, 0.85, 0.72, 0.79], id: \.self) { fraction in
                        Capsule().fill(.black.opacity(fraction == 0.54 ? 0.33 : 0.11))
                            .frame(width: max(0, width - 59) * fraction, height: fraction == 0.54 ? 5 : 3)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            Spacer(minLength: 0)
        }
        .frame(width: width, height: height)
        .background(front ? Color(red: 0.96, green: 0.96, blue: 0.99) : color.opacity(0.75))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(front ? 0.9 : 0.18)))
        .accessibilityHidden(true)
    }
}
