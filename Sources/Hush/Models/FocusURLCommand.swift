import Foundation

enum FocusURLCommand: Equatable {
    case toggle, on, off, peek, settings
    case style(FocusStyle)
    case set(FocusURLSettings)

    init?(_ url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "hushfocus",
              let action = components.host?.lowercased(),
              components.user == nil, components.password == nil,
              components.port == nil, components.fragment == nil else { return nil }

        if action == "set" {
            guard components.path.isEmpty || components.path == "/",
                  let query = components.queryItems, let settings = FocusURLSettings(query) else { return nil }
            self = .set(settings)
            return
        }

        guard components.query == nil else { return nil }
        if action == "style" {
            let path = components.path.lowercased()
            guard path.first == "/", let style = FocusStyle(rawValue: String(path.dropFirst())) else { return nil }
            self = .style(style)
            return
        }

        guard components.path.isEmpty || components.path == "/" else { return nil }
        switch action {
        case "toggle": self = .toggle
        case "on": self = .on
        case "off": self = .off
        case "peek": self = .peek
        case "settings": self = .settings
        default: return nil
        }
    }
}

enum FocusURLTint: Equatable {
    case preset(OverlayTint)
    case hex(UInt32)

    init?(_ value: String) {
        let value = value.lowercased()
        if let preset = OverlayTint(rawValue: value), ["system", "accent", "light", "dark"].contains(value) {
            self = .preset(preset)
            return
        }

        let digits = value.first == "#" ? value.dropFirst() : value[...]
        guard digits.utf8.count == 6,
              digits.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              let rgb = UInt32(digits, radix: 16) else { return nil }
        self = .hex(rgb)
    }
}

struct FocusURLSettings: Equatable {
    var blur: Double?
    var tint: Double?
    var tintColor: FocusURLTint?
    var grain: Double?
    var monochrome: Bool?
    var monochromeIntensity: Double?
    var displayScope: DisplayScope?
    var appWide: Bool?
    var opacity: Double?
    var revealEffect: RevealEffect?
    var theme: HushTheme?

    fileprivate init?(_ query: [URLQueryItem]) {
        guard !query.isEmpty else { return nil }
        var names: Set<String> = []

        for item in query {
            let name = item.name.lowercased()
            guard names.insert(name).inserted, let value = item.value else { return nil }
            switch name {
            case "blur":
                guard let amount = Self.intensity(value) else { return nil }
                blur = amount
            case "tint":
                guard let amount = Self.intensity(value) else { return nil }
                tint = amount
            case "tintcolor":
                guard let color = FocusURLTint(value) else { return nil }
                tintColor = color
            case "grain":
                guard let amount = Self.intensity(value) else { return nil }
                grain = amount
            case "monochrome":
                guard let enabled = Self.boolean(value) else { return nil }
                monochrome = enabled
            case "monochromeintensity":
                guard let amount = Self.intensity(value) else { return nil }
                monochromeIntensity = amount
            case "displayscope":
                guard let scope = DisplayScope.allCases.first(where: {
                    $0.rawValue.lowercased() == value.lowercased()
                }) else { return nil }
                displayScope = scope
            case "appwide":
                guard let enabled = Self.boolean(value) else { return nil }
                appWide = enabled
            case "opacity":
                guard let amount = Self.intensity(value) else { return nil }
                opacity = amount
            case "revealeffect":
                guard let effect = RevealEffect(rawValue: value.lowercased()) else { return nil }
                revealEffect = effect
            case "theme":
                guard let selection = HushTheme(rawValue: value.lowercased()) else { return nil }
                theme = selection
            default:
                return nil
            }
        }
    }

    private static func intensity(_ value: String) -> Double? {
        let isPercentage = value.hasSuffix("%")
        let digits = isPercentage ? String(value.dropLast()) : value
        guard let number = Double(digits), number.isFinite else { return nil }
        let normalized = isPercentage ? number / 100 : number
        return (0...1).contains(normalized) ? normalized : nil
    }

    private static func boolean(_ value: String) -> Bool? {
        switch value.lowercased() {
        case "true", "on", "1": true
        case "false", "off", "0": false
        default: nil
        }
    }
}
