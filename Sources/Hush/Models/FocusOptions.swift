import Foundation

enum FocusStyle: String, CaseIterable, Codable, Sendable {
    case soft, deep

    var title: String { self == .soft ? "Soft" : "Deep" }
}

enum DisplayScope: String, CaseIterable, Codable, Sendable {
    case perDisplay, global
}

enum RevealEffect: String, CaseIterable, Codable, Sendable {
    case fade, cursor

    var title: String { rawValue.capitalized }
}

enum HushTheme: String, CaseIterable, Codable, Sendable {
    case system, light, dark

    var title: String { rawValue.capitalized }
}

enum OverlayTint: String, CaseIterable, Codable, Sendable {
    case system, accent, light, dark, custom
}

struct RGBTint: Codable, Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    static let violet = Self(red: 0.49, green: 0.45, blue: 0.93)

    var hex: String {
        let channels = [red, green, blue].map { Int((min(1, max(0, $0)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", channels[0], channels[1], channels[2])
    }
}

extension RGBTint {
    init(rgb: UInt32) {
        self.init(red: Double(rgb >> 16 & 255) / 255,
                  green: Double(rgb >> 8 & 255) / 255,
                  blue: Double(rgb & 255) / 255)
    }

    init?(hex: String) {
        let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        guard digits.utf8.count == 6, digits.utf8.allSatisfy({ byte in
            (48...57).contains(byte) || (65...70).contains(byte) || (97...102).contains(byte)
        }), let value = UInt32(digits, radix: 16) else { return nil }
        self.init(rgb: value)
    }
}

enum DesktopChromeMode: String, CaseIterable, Codable, Sendable {
    case off, dock, menuBar, both

    var title: String {
        switch self {
        case .off: "Off"
        case .dock: "Dock"
        case .menuBar: "Menu Bar"
        case .both: "Dock & Menu Bar"
        }
    }
}

enum MenuBarAction: String, CaseIterable, Codable, Sendable {
    case menu, toggleFocus, settings

    var title: String {
        switch self {
        case .menu: "Show Menu"
        case .toggleFocus: "Toggle Focus"
        case .settings: "Open Settings"
        }
    }
}

enum ShakeModifier: String, CaseIterable, Codable, Sendable {
    case none, shift, control, option, command, disabled

    var title: String {
        switch self {
        case .none: "No modifier"
        case .disabled: "Off"
        default: rawValue.capitalized
        }
    }
}

enum FocusShortcut: String, CaseIterable, Codable, Sendable {
    case toggle, switchStyle, ignoreApp, settings

    var title: String {
        switch self {
        case .toggle: "Toggle focus"
        case .switchStyle: "Switch appearance"
        case .ignoreApp: "Keep active app clear"
        case .settings: "Toggle settings"
        }
    }
}

struct FocusApplication: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let name: String
    let path: String?
}

struct FocusGroup: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var applications: [FocusApplication]

    var applicationIDs: Set<String> { Set(applications.map(\.id)) }
}

struct FocusAppearance: Codable, Equatable, Sendable {
    var blur: Double
    var tint: Double
    var tintColor: OverlayTint = .system
    var grain: Double = 0
    private var savedMonochrome: Bool?
    private var savedMonochromeIntensity: Double?
    private var savedCustomTint: RGBTint?
    private var savedOpacity: Double?

    var monochrome: Bool {
        get { savedMonochrome ?? false }
        set { savedMonochrome = newValue }
    }

    var monochromeIntensity: Double {
        get { savedMonochromeIntensity ?? 1 }
        set { savedMonochromeIntensity = newValue }
    }

    var customTint: RGBTint {
        get { savedCustomTint ?? .violet }
        set { savedCustomTint = newValue }
    }

    var opacity: Double {
        get { savedOpacity ?? 1 }
        set { savedOpacity = newValue }
    }

    static let soft = Self(blur: 0.76, tint: 0.11)
    static let deep = Self(blur: 1, tint: 0.30)
}

struct FocusOptions: Equatable, Sendable {
    var style: FocusStyle
    var blur: Double
    var tint: Double
    var tintColor: OverlayTint
    var customTint: RGBTint = .violet
    var grain: Double
    var monochrome: Bool = false
    var monochromeIntensity: Double = 1
    var appWide: Bool
    var displayScope: DisplayScope
    var ignoredApplications: Set<String>
    var groups: [FocusGroup]
    var transition: Double
    var coverStageManager: Bool
    var revealEffect: RevealEffect = .fade
    var opacity: Double = 1
}

enum PeekCorner: String, CaseIterable, Codable, Sendable {
    case off, any, topLeft, topRight, bottomLeft, bottomRight

    var title: String {
        switch self {
        case .off: "Off"
        case .any: "Any corner"
        case .topLeft: "Top left"
        case .topRight: "Top right"
        case .bottomLeft: "Bottom left"
        case .bottomRight: "Bottom right"
        }
    }
}
