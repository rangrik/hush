import AppKit
import CoreGraphics
import QuartzCore

@MainActor
final class FocusOverlayPanel: NSWindow {
    // Normal windows are below the filter; menus, the Dock, and floating tools are above it.
    static let overlayLevel = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue + 1)

    private struct MaskGeometry: Equatable {
        let size: CGSize
        let cutouts: [CGRect]
        let soft: Bool
    }

    private var backdropViews: [NSVisualEffectView] = []
    private let finishView = FocusFinishView()
    private var backdropGeometry: MaskGeometry?
    private var usesMonochrome = false
    private var finishGeometry: MaskGeometry?
    private var shouldBePresented = false
    private var presentationRevision = 0
    private var configuredReveal: RevealEffect = .fade
    private var activeReveal: RevealEffect?
    private var cursorReveal: FocusCursorReveal?
    private var effectOpacity = 1.0

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        setFrame(frame, display: false)
        level = Self.overlayLevel
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        isExcludedFromWindowsMenu = true
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let bounds = CGRect(origin: .zero, size: frame.size)
        let root = NSView(frame: bounds)
        root.wantsLayer = true
        finishView.frame = bounds
        finishView.autoresizingMask = [.width, .height]
        root.addSubview(finishView)
        contentView = root
    }

    func update(frame: CGRect, cutouts: [CGRect], options: FocusOptions, reorder: Bool, cursor: CGPoint? = nil) {
        let moved = self.frame != frame
        if moved {
            setFrame(frame, display: false)
        }

        // A mask anchored to whole points is stable during subpixel window animation.
        let geometry = MaskGeometry(size: frame.size, cutouts: cutouts.map(\.integral), soft: options.style == .soft)
        let blur = min(1, max(0, options.blur))
        let monochrome = options.monochrome ? min(1, max(0, options.monochromeIntensity)) : 0
        updateBackdrop(geometry: blur > 0 || monochrome > 0 ? geometry : nil, blur: blur, monochrome: monochrome)
        if options.tint > 0 || options.grain > 0, finishGeometry != geometry {
            finishView.setMask(Self.makeMask(geometry))
            finishGeometry = geometry
        }
        finishView.update(tint: options.tint, color: options.tintColor, customTint: options.customTint, grain: options.grain)

        let oldOpacity = effectOpacity
        effectOpacity = min(1, max(0, options.opacity))
        configuredReveal = options.revealEffect
        if !shouldBePresented {
            shouldBePresented = true
            if !isVisible {
                alphaValue = 0
                orderFrontRegardless()
            }
            animateVisibility(duration: options.transition, cursor: cursor)
        } else {
            if moved, activeReveal == .cursor {
                animateVisibility(duration: 0)
            } else if oldOpacity != effectOpacity {
                if activeReveal == .fade {
                    animateVisibility(duration: options.transition)
                } else {
                    setOpacity(effectOpacity)
                }
            }
            if reorder { orderFrontRegardless() }
        }
    }

    private func updateBackdrop(geometry: MaskGeometry?, blur: CGFloat, monochrome: CGFloat) {
        if usesMonochrome != (monochrome > 0) {
            usesMonochrome = monochrome > 0
            backdropGeometry = nil
            clearBackdrop()
        }
        if backdropGeometry != geometry {
            backdropGeometry = geometry
            if let geometry {
                // AppKit's material mask can still leave its desktop backdrop active in
                // fully transparent areas. Only attach blur views where blur is wanted.
                let rectangles = backdropRectangles(geometry: geometry)
                while backdropViews.count > rectangles.count {
                    backdropViews.removeLast().removeFromSuperview()
                }
                for (index, rect) in rectangles.enumerated() {
                    let view: NSVisualEffectView
                    if index == backdropViews.count {
                        view = usesMonochrome ? FocusMonochromeView(frame: rect) : NSVisualEffectView(frame: rect)
                        view.material = .underWindowBackground
                        view.blendingMode = .behindWindow
                        view.state = .active
                        contentView?.addSubview(view, positioned: .below, relativeTo: finishView)
                        backdropViews.append(view)
                    } else {
                        view = backdropViews[index]
                        view.frame = rect
                    }
                    view.maskImage = geometry.soft && !usesMonochrome
                        ? Self.blurGradient(in: rect, height: geometry.size.height) : nil
                }
            } else {
                clearBackdrop()
            }
        }
        for view in backdropViews {
            if let view = view as? FocusMonochromeView {
                let height = max(1, geometry?.size.height ?? 1)
                let relativeHeight = min(1, max(0, view.frame.midY / height))
                let strength = geometry?.soft == true ? blur * (1 - 0.65 * relativeHeight) : blur
                view.update(blur: strength, monochrome: monochrome)
            } else if view.alphaValue != blur {
                view.alphaValue = blur
            }
        }
    }

    private func backdropRectangles(geometry: MaskGeometry) -> [CGRect] {
        let bounds = CGRect(origin: .zero, size: geometry.size)
        let rectangles = geometry.cutouts.reduce([bounds]) { fragments, cutout in
            fragments.flatMap { $0.subtracting(cutout) }
        }
        guard usesMonochrome, geometry.soft else { return rectangles }
        // An opacity gradient would bring the original colors back. Vary blur radius
        // by height instead, keeping the selected desaturation consistent.
        let bandHeight = max(1, ceil(bounds.height / 8))
        return rectangles.flatMap { rect in
            stride(from: floor(rect.minY / bandHeight) * bandHeight, to: rect.maxY, by: bandHeight)
                .map { rect.intersection(CGRect(x: rect.minX, y: $0, width: rect.width, height: bandHeight)) }
        }
    }

    private func clearBackdrop() {
        for view in backdropViews { view.removeFromSuperview() }
        backdropViews.removeAll()
    }

    private static func blurGradient(in tile: CGRect, height: CGFloat) -> NSImage? {
        let imageSize = CGSize(width: 1, height: tile.height)
        return makeMask(
            MaskGeometry(size: imageSize, cutouts: [], soft: true),
            gradientStart: -tile.minY,
            gradientHeight: height
        ).map { NSImage(cgImage: $0, size: imageSize) }
    }

    func conceal(duration: Double, cursor: CGPoint? = nil) {
        guard shouldBePresented || isVisible else { return }
        if !shouldBePresented && duration > 0 { return }
        shouldBePresented = false
        animateVisibility(duration: duration, cursor: cursor)
    }

    private func animateVisibility(duration: Double, cursor: CGPoint? = nil) {
        let seconds = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : max(0, duration)
        presentationRevision += 1
        let revision = presentationRevision
        let opacity = shouldBePresented ? effectOpacity : 0
        if seconds == 0 {
            setOpacity(opacity)
            finishVisibilityChange(revision: revision)
            return
        }

        // Preserve the current transition if a second toggle reverses it mid-flight.
        let reveal = activeReveal ?? configuredReveal
        if reveal == .cursor, let layer = contentView?.layer {
            activeReveal = reveal
            let screenPoint = cursor ?? NSEvent.mouseLocation
            let reveal = cursorReveal ?? FocusCursorReveal(
                origin: convertPoint(fromScreen: screenPoint),
                bounds: layer.bounds,
                startingCovered: !shouldBePresented
            )
            cursorReveal = reveal
            reveal.animate(in: layer, covered: shouldBePresented, duration: seconds) { [weak self] in
                self?.finishVisibilityChange(revision: revision)
            }
            setOpacity(effectOpacity)
            return
        }

        activeReveal = .fade
        NSAnimationContext.runAnimationGroup { context in
            context.duration = seconds
            animator().alphaValue = opacity
        } completionHandler: { [weak self] in
            DispatchQueue.main.async {
                self?.finishVisibilityChange(revision: revision)
            }
        }
    }

    private func setOpacity(_ opacity: Double) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            animator().alphaValue = opacity
        }
    }

    private func finishVisibilityChange(revision: Int) {
        guard presentationRevision == revision else { return }
        if !shouldBePresented { orderOut(nil) }
        if let layer = contentView?.layer { cursorReveal?.remove(from: layer) }
        cursorReveal = nil
        activeReveal = nil
    }

    private static func makeMask(
        _ geometry: MaskGeometry, gradientStart: CGFloat = 0, gradientHeight: CGFloat? = nil
    ) -> CGImage? {
        guard geometry.soft || !geometry.cutouts.isEmpty else { return nil }
        let width = Int(geometry.size.width.rounded(.up))
        let height = Int(geometry.size.height.rounded(.up))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        let bounds = CGRect(origin: .zero, size: geometry.size)
        if geometry.soft, let gradient = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                CGColor(gray: 1, alpha: 1),
                CGColor(gray: 1, alpha: 0.82),
                CGColor(gray: 1, alpha: 0.35),
            ] as CFArray,
            locations: [0, 0.58, 1]
        ) {
            context.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: gradientStart),
                end: CGPoint(x: 0, y: gradientStart + (gradientHeight ?? bounds.height)),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        } else {
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(bounds)
        }
        for cutout in geometry.cutouts {
            context.clear(cutout)
        }
        return context.makeImage()
    }
}

@MainActor
private final class FocusMonochromeView: NSVisualEffectView {
    private var blur: CGFloat = 0
    private var monochrome: CGFloat = 0
    private weak var backdrop: CALayer?
    private var defaultBlurRadius: CGFloat = 0

    func update(blur: CGFloat, monochrome: CGFloat) {
        self.blur = blur
        self.monochrome = monochrome
        refreshFilters()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshFilters()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshFilters()
    }

    private func refreshFilters() {
        // AppKit owns and registers this layer with the desktop compositor. Keep its
        // stock material intact when an OS does not expose the expected filters.
        guard let root = layer, let layer = Self.findBackdrop(in: root),
              let filters = layer.filters?.compactMap({ $0 as? NSObject }),
              let gaussian = Self.filter(named: "gaussianBlur", in: filters),
              let saturation = Self.filter(named: "colorSaturate", in: filters),
              let radiusValue = gaussian.value(forKey: "inputRadius") as? NSNumber,
              let saturationValue = saturation.value(forKey: "inputAmount") as? NSNumber else {
            if alphaValue != blur { alphaValue = blur }
            return
        }
        let currentRadius = CGFloat(radiusValue.doubleValue)
        let currentSaturation = CGFloat(saturationValue.doubleValue)
        if layer !== backdrop {
            backdrop = layer
            defaultBlurRadius = currentRadius
        }

        let radius = blur * defaultBlurRadius
        let amount = 1 - monochrome
        let tintLayers = (layer.superlayer?.sublayers ?? []).filter { $0 !== layer && !$0.isHidden }
        if currentRadius != radius || currentSaturation != amount || !tintLayers.isEmpty {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if currentRadius != radius {
                layer.setValue(NSNumber(value: Double(radius)), forKeyPath: "filters.gaussianBlur.inputRadius")
            }
            if currentSaturation != amount {
                layer.setValue(NSNumber(value: Double(amount)), forKeyPath: "filters.colorSaturate.inputAmount")
            }
            for tintLayer in tintLayers { tintLayer.isHidden = true }
            CATransaction.commit()
        }
        if alphaValue != 1 { alphaValue = 1 }
    }

    private static func findBackdrop(in layer: CALayer) -> CALayer? {
        if NSStringFromClass(type(of: layer)) == "CABackdropLayer" { return layer }
        for child in layer.sublayers ?? [] {
            if let backdrop = findBackdrop(in: child) { return backdrop }
        }
        return nil
    }

    private static func filter(named name: String, in filters: [NSObject]) -> NSObject? {
        filters.first { NSStringFromClass(type(of: $0)) == "CAFilter" && $0.value(forKey: "name") as? String == name }
    }
}

@MainActor
private final class FocusFinishView: NSView {
    private var tint = 0.0
    private var tintColor = OverlayTint.system
    private var customTint = RGBTint.violet
    private var grain = 0.0
    private let finishMask = CALayer()
    private static let noise = makeNoise()

    override var wantsUpdateLayer: Bool { false }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    func setMask(_ mask: CGImage?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        finishMask.contents = mask
        finishMask.frame = bounds
        layer?.mask = mask == nil ? nil : finishMask
        CATransaction.commit()
    }

    func update(tint: Double, color: OverlayTint, customTint: RGBTint, grain: Double) {
        guard self.tint != tint || tintColor != color || self.customTint != customTint || self.grain != grain else { return }
        self.tint = tint
        tintColor = color
        self.customTint = customTint
        self.grain = grain
        isHidden = tint == 0 && grain == 0
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        finishMask.frame = bounds
        CATransaction.commit()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        if tint > 0 {
            let baseColor: NSColor
            switch tintColor {
            case .system:
                baseColor = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .black : .white
            case .light:
                baseColor = .white
            case .dark:
                baseColor = .black
            case .accent:
                baseColor = .controlAccentColor
            case .custom:
                baseColor = NSColor(srgbRed: customTint.red, green: customTint.green, blue: customTint.blue, alpha: 1)
            }
            baseColor.withAlphaComponent(tint * 0.85).setFill()
            dirtyRect.fill()
        }
        if grain > 0, let noise = Self.noise {
            context.saveGState()
            context.interpolationQuality = .none
            context.setAlpha(grain * 0.22)
            context.draw(
                noise,
                in: CGRect(x: 0, y: 0, width: noise.width, height: noise.height),
                byTiling: true
            )
            context.restoreGState()
        }
    }

    private static func makeNoise() -> CGImage? {
        let side = 256
        var seed: UInt32 = 0x8a1c_254b
        let bytes: [UInt8] = (0..<(side * side)).map { _ in
            seed ^= seed << 13
            seed ^= seed >> 17
            seed ^= seed << 5
            return UInt8(truncatingIfNeeded: seed)
        }
        guard let source = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(
            width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: side,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: source, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }
}
