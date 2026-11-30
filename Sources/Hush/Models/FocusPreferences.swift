import Foundation

struct FocusPreferences: Codable, Equatable {
    var style: FocusStyle = .soft
    var soft: FocusAppearance = .soft
    var deep: FocusAppearance = .deep
    var transition = 0.2
    var appWide = false
    var displayScope: DisplayScope = .perDisplay
    var ignored: [FocusApplication] = []
    var groups: [FocusGroup] = []
    var coverStageManager = false
    var shakeEnabled = true
    var shakeSensitivity = 0.5
    var toggleModifier: ShakeModifier = .none
    var peekModifier: ShakeModifier = .shift
    var revealWhileDragging = true
    var corner: PeekCorner = .off
    var restoreFocus = false
    var shortcuts: [FocusShortcut: FocusKeyBinding]
    private var savedDesktopChromeMode: DesktopChromeMode?
    private var savedMenuBarAction: MenuBarAction?
    private var savedRevealEffect: RevealEffect?
    private var savedTheme: HushTheme?

    init(shortcuts: [FocusShortcut: FocusKeyBinding]) {
        self.shortcuts = shortcuts
    }

    var desktopChromeMode: DesktopChromeMode {
        get { savedDesktopChromeMode ?? .off }
        set { savedDesktopChromeMode = newValue }
    }

    var menuBarAction: MenuBarAction {
        get { savedMenuBarAction ?? .menu }
        set { savedMenuBarAction = newValue }
    }

    var revealEffect: RevealEffect {
        get { savedRevealEffect ?? .fade }
        set { savedRevealEffect = newValue }
    }

    var theme: HushTheme {
        get { savedTheme ?? .system }
        set { savedTheme = newValue }
    }

    var appearance: FocusAppearance {
        get { style == .soft ? soft : deep }
        set {
            if style == .soft { soft = newValue } else { deep = newValue }
        }
    }

    var options: FocusOptions {
        FocusOptions(
            style: style, blur: appearance.blur, tint: appearance.tint, tintColor: appearance.tintColor,
            customTint: appearance.customTint, grain: appearance.grain, monochrome: appearance.monochrome,
            monochromeIntensity: appearance.monochromeIntensity, appWide: appWide, displayScope: displayScope,
            ignoredApplications: Set(ignored.map(\.id)), groups: groups, transition: transition,
            coverStageManager: coverStageManager, revealEffect: revealEffect, opacity: appearance.opacity
        )
    }
}
