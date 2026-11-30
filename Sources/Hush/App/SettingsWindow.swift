import AppKit

final class SettingsWindow: NSWindow {
    private static let sidebarSwipeWidth: CGFloat = 150
    private var swipe = SettingsSwipe()

    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel, completedDismissSwipe(event) {
            performClose(nil)
        } else {
            super.sendEvent(event)
        }
    }

    private func completedDismissSwipe(_ event: NSEvent) -> Bool {
        let shortcutModifiers: NSEvent.ModifierFlags = [.command, .control, .option, .shift]
        guard isKeyWindow, attachedSheet == nil, !(firstResponder is NSTextView),
              NSEvent.pressedMouseButtons == 0,
              event.modifierFlags.intersection(shortcutModifiers).isEmpty,
              event.momentumPhase.isEmpty, !event.phase.isEmpty,
              event.hasPreciseScrollingDeltas || event.phase.contains(.ended) else {
            swipe.reset()
            return false
        }

        // Start on window chrome so scrolling and controls in the detail pane stay usable.
        let location = event.locationInWindow
        let windowBounds = CGRect(origin: .zero, size: frame.size)
        let overChrome = windowBounds.contains(location)
            && (location.x < Self.sidebarSwipeWidth || location.y >= contentLayoutRect.maxY)
        return swipe.update(phase: event.phase, horizontal: event.scrollingDeltaX,
                            vertical: event.scrollingDeltaY,
                            canBegin: event.hasPreciseScrollingDeltas && overChrome)
    }
}

struct SettingsSwipe {
    private var travel: CGSize?

    mutating func update(phase: NSEvent.Phase, horizontal: CGFloat, vertical: CGFloat, canBegin: Bool) -> Bool {
        if phase.contains(.began) { travel = canBegin ? .zero : nil }
        if phase.contains(.cancelled) { reset() }
        guard let previous = travel else { return false }

        let distance = CGSize(width: previous.width + horizontal, height: previous.height + abs(vertical))
        if phase.contains(.ended) {
            reset()
            return abs(distance.width) >= 64 && abs(distance.width) > distance.height * 1.8
        }

        travel = distance
        return false
    }

    mutating func reset() { travel = nil }
}
