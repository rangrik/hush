import AppKit
import QuartzCore

@MainActor
final class FocusCursorReveal {
    private let mask = CAShapeLayer()
    private let origin: CGPoint
    private let fullRadius: CGFloat
    private var startRadius: CGFloat

    init(origin: CGPoint, bounds: CGRect, startingCovered: Bool) {
        self.origin = origin
        let farthestX = max(abs(origin.x - bounds.minX), abs(origin.x - bounds.maxX))
        let farthestY = max(abs(origin.y - bounds.minY), abs(origin.y - bounds.maxY))
        fullRadius = hypot(farthestX, farthestY) + 2
        startRadius = startingCovered ? fullRadius : 0
        mask.fillColor = NSColor.white.cgColor
    }

    func animate(in layer: CALayer, covered: Bool, duration: TimeInterval,
                 completion: @escaping @MainActor @Sendable () -> Void) {
        let visibleRadius = mask.presentation()?.path.map { $0.boundingBoxOfPath.width / 2 }
        let from = visibleRadius ?? startRadius
        let to = covered ? fullRadius : 0
        startRadius = from

        let animation = CABasicAnimation(keyPath: "path")
        animation.fromValue = circle(radius: from)
        animation.toValue = circle(radius: to)
        animation.duration = max(0.01, duration * abs(to - from) / fullRadius)
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock {
            DispatchQueue.main.async { completion() }
        }
        // A mask on the compositing container clips the backdrop itself. Applying the
        // mask to the visual-effect material can leave blur outside the visible shape.
        mask.frame = layer.bounds
        mask.path = circle(radius: to)
        layer.mask = mask
        mask.add(animation, forKey: "cursorReveal")
        CATransaction.commit()
    }

    func remove(from layer: CALayer) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if layer.mask === mask { layer.mask = nil }
        mask.removeAllAnimations()
        CATransaction.commit()
    }

    private func circle(radius: CGFloat) -> CGPath {
        let radius = max(radius, 0.001)
        return CGPath(ellipseIn: CGRect(x: origin.x - radius, y: origin.y - radius,
                                       width: radius * 2, height: radius * 2), transform: nil)
    }
}
