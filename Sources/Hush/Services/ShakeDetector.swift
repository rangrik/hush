import Foundation

struct ShakeDetector {
    private var horizontal = Axis()
    private var vertical = Axis()
    private var lastMovement: TimeInterval?
    private var cooldownUntil: TimeInterval = 0

    mutating func resetMovement() {
        horizontal = Axis()
        vertical = Axis()
        lastMovement = nil
    }

    mutating func move(dx: CGFloat, dy: CGFloat, at timestamp: TimeInterval, sensitivity: Double) -> Bool {
        guard timestamp >= cooldownUntil else { return false }
        if let lastMovement, timestamp - lastMovement > 0.22 {
            resetMovement()
        }
        lastMovement = timestamp

        let distance = 52 - 32 * sensitivity
        let shookHorizontally = horizontal.move(dx, at: timestamp, distance: distance)
        let shookVertically = vertical.move(dy, at: timestamp, distance: distance)
        guard shookHorizontally || shookVertically else { return false }

        resetMovement()
        cooldownUntil = timestamp + 0.9
        return true
    }

    private struct Axis {
        var position: CGFloat = 0
        var extreme: CGFloat = 0
        var extremeTime: TimeInterval = 0
        var direction: CGFloat = 0
        var firstReversal: TimeInterval = 0
        var reversals = 0

        mutating func move(_ delta: CGFloat, at timestamp: TimeInterval, distance: CGFloat) -> Bool {
            position += delta
            if direction == 0 {
                guard abs(position) >= distance else { return false }
                direction = position > 0 ? 1 : -1
                extreme = position
                extremeTime = timestamp
                return false
            }

            let travel = (position - extreme) * direction
            if travel > 0 {
                extreme = position
                extremeTime = timestamp
                return false
            }
            guard travel <= -distance else { return false }

            if timestamp - extremeTime > 0.22 {
                reversals = 0
            } else {
                if reversals == 0 || timestamp - firstReversal > 0.5 {
                    firstReversal = timestamp
                    reversals = 0
                }
                reversals += 1
            }
            direction.negate()
            extreme = position
            extremeTime = timestamp
            return reversals >= 3
        }
    }
}
