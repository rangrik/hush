import AppKit
import CoreGraphics

@MainActor
struct FocusDisplay {
    let id: CGDirectDisplayID
    let frame: CGRect
    let globalBounds: CGRect

    init?(_ screen: NSScreen) {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        id = number.uint32Value
        frame = screen.frame
        globalBounds = CGDisplayBounds(id)
        guard !globalBounds.isEmpty else { return nil }
    }

    func localRect(_ window: CGRect) -> CGRect {
        let clipped = window.intersection(globalBounds)
        guard !clipped.isEmpty else { return .null }
        let horizontalScale = frame.width / globalBounds.width
        let verticalScale = frame.height / globalBounds.height
        return CGRect(
            x: (clipped.minX - globalBounds.minX) * horizontalScale,
            y: (globalBounds.maxY - clipped.maxY) * verticalScale,
            width: clipped.width * horizontalScale,
            height: clipped.height * verticalScale
        )
    }
}

@MainActor
struct FocusWindows {
    private struct Window {
        let process: pid_t
        let number: CGWindowID
        let bounds: CGRect
        let alpha: Double
        let isApplicationWindow: Bool
        let isStageThumbnail: Bool
    }

    private static let stageSettings = UserDefaults(suiteName: "com.apple.WindowManager")
    private static let systemOwners: Set<String> = ["Dock", "WindowManager", "Window Server", "SystemUIServer", "Control Center", "ControlCenter"]
    private let windows: [Window]

    static func snapshot(ownProcess: pid_t, maximumLayer: Int, displays: [FocusDisplay]) -> Self {
        let records = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let normalLayer = Int(CGWindowLevelForKey(.normalWindow))
        let stageManagerEnabled = stageSettings?.bool(forKey: "GloballyEnabled") == true
        let windows = records.compactMap { record -> Window? in
            guard let process = record[kCGWindowOwnerPID as String] as? pid_t, process != ownProcess,
                  let number = record[kCGWindowNumber as String] as? CGWindowID,
                  let layer = record[kCGWindowLayer as String] as? Int,
                  layer >= normalLayer, layer < maximumLayer,
                  let alpha = record[kCGWindowAlpha as String] as? Double, alpha > 0.05,
                  let bounds = record[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  rect.width >= 24, rect.height >= 24,
                  displays.contains(where: { $0.globalBounds.intersects(rect) })
            else { return nil }

            let owner = record[kCGWindowOwnerName as String] as? String ?? ""
            let isStageThumbnail = stageManagerEnabled && displays.contains {
                looksLikeThumbnail(rect, in: $0.globalBounds, systemOwned: owner == "WindowManager")
            }
            return Window(
                process: process, number: number, bounds: rect, alpha: alpha,
                isApplicationWindow: layer == normalLayer && !systemOwners.contains(owner) && !isStageThumbnail,
                isStageThumbnail: isStageThumbnail
            )
        }
        return Self(windows: windows)
    }

    func selection(
        preferredProcess: pid_t?,
        requiresPreferredWindow: Bool,
        options: FocusOptions,
        displays: [FocusDisplay],
        bundleIDs: [pid_t: String]
    ) -> [CGDirectDisplayID: [CGRect]] {
        let applicationWindows = windows.filter(\.isApplicationWindow)
        let preferred = applicationWindows.first { $0.process == preferredProcess }
        // Finder can own keyboard focus while only its desktop icons are visible.
        let fallback = requiresPreferredWindow ? nil : applicationWindows.first
        guard let front = preferred ?? fallback else { return [:] }

        let localWindows = options.displayScope == .perDisplay
            ? nearestWindows(applicationWindows, displays: displays) : [:]
        let frontDisplay = dominantDisplay(for: front.bounds, in: displays)
        var selection: [CGDirectDisplayID: [CGRect]] = [:]
        for display in displays {
            let anchor = options.displayScope == .global || display.id == frontDisplay
                ? front : localWindows[display.id]
            // A spanning focused window remains clear on both sides of a display boundary.
            let spansDisplay = front.bounds.intersects(display.globalBounds)
            guard anchor != nil || spansDisplay else { continue }
            let activeBundle = anchor.flatMap { bundleIDs[$0.process] }
            let groupIDs = options.groups.reduce(into: Set<String>()) { IDs, group in
                if let activeBundle, group.applicationIDs.contains(activeBundle) {
                    IDs.formUnion(group.applicationIDs)
                }
            }

            var cutouts: [CGRect] = []
            var occluders: [CGRect] = []
            for window in windows {
                let rect = display.localRect(window.bounds)
                guard !rect.isEmpty else { continue }
                let bundle = bundleIDs[window.process]
                let isRuleProtected = bundle.map {
                    options.ignoredApplications.contains($0) || groupIDs.contains($0)
                } ?? false
                let isFocused = window.number == anchor?.number
                    || (options.appWide && window.process == anchor?.process)
                    || (spansDisplay && window.number == front.number)
                let shouldReveal = (window.isApplicationWindow && (isFocused || isRuleProtected))
                    || (window.isStageThumbnail && !options.coverStageManager)
                if shouldReveal {
                    let visibleParts = occluders.reduce([rect]) { fragments, occluder in
                        fragments.flatMap { $0.subtracting(occluder) }
                    }
                    cutouts.append(contentsOf: visibleParts)
                }
                if window.alpha >= 0.95 {
                    occluders.append(rect)
                }
            }
            selection[display.id] = cutouts
        }
        return selection
    }

    private func nearestWindows(_ windows: [Window], displays: [FocusDisplay]) -> [CGDirectDisplayID: Window] {
        var nearest: [CGDirectDisplayID: Window] = [:]
        for window in windows {
            if let id = dominantDisplay(for: window.bounds, in: displays), nearest[id] == nil {
                nearest[id] = window
            }
        }
        return nearest
    }

    private func dominantDisplay(for window: CGRect, in displays: [FocusDisplay]) -> CGDirectDisplayID? {
        displays
            .map { ($0.id, window.intersection($0.globalBounds)) }
            .filter { !$0.1.isEmpty }
            .max { $0.1.width * $0.1.height < $1.1.width * $1.1.height }?
            .0
    }

    private static func looksLikeThumbnail(_ window: CGRect, in display: CGRect, systemOwned: Bool) -> Bool {
        let visible = window.intersection(display)
        guard !visible.isEmpty, window.width <= min(210, display.width * 0.18),
              window.height <= display.height * 0.83,
              visible.minY > display.minY + 36,
              visible.maxY < display.maxY - 35
        else { return false }
        let edgeMargin = min(38, display.width * 0.04)
        let nearEdge = visible.minX <= display.minX + edgeMargin || visible.maxX >= display.maxX - edgeMargin
        return nearEdge && (systemOwned || window.width <= 170 && window.height <= 170)
    }
}

extension CGRect {
    func subtracting(_ occluder: CGRect) -> [CGRect] {
        let overlap = intersection(occluder)
        guard !overlap.isEmpty else { return [self] }
        return [
            CGRect(x: minX, y: minY, width: width, height: overlap.minY - minY),
            CGRect(x: minX, y: overlap.maxY, width: width, height: maxY - overlap.maxY),
            CGRect(x: minX, y: overlap.minY, width: overlap.minX - minX, height: overlap.height),
            CGRect(x: overlap.maxX, y: overlap.minY, width: maxX - overlap.maxX, height: overlap.height),
        ].filter { !$0.isEmpty }
    }
}
