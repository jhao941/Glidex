import CoreGraphics
import Foundation

package enum GestureCommandValidation {
    // Bounds both eager Step arrays and the live-drag update loop while remaining well above a Simulator diagonal.
    static let maximumInterpolationSteps = 1_024
    // Prevents accidental commands from entering extremely long sleep or run-loop intervals.
    static let maximumGestureDuration: TimeInterval = 60
    static let maximumProbeDuration: TimeInterval = 3_600

    package static func validatePoint(_ point: CGPoint, label: String) throws {
        guard point.x.isFinite, point.y.isFinite else {
            throw GlidexError.usage("expected finite coordinates for \(label)")
        }
    }

    package static func validateGestureDuration(_ duration: TimeInterval, label: String) throws {
        guard duration.isFinite,
              (0...maximumGestureDuration).contains(duration) else {
            throw GlidexError.usage(
                "expected \(label) between 0 and \(Int(maximumGestureDuration)) seconds"
            )
        }
    }

    package static func validateProbeDuration(_ duration: TimeInterval, label: String) throws {
        guard duration.isFinite,
              (0...maximumProbeDuration).contains(duration) else {
            throw GlidexError.usage(
                "expected \(label) between 0 and \(Int(maximumProbeDuration)) seconds"
            )
        }
    }

    package static func validateScale(_ scale: Double, label: String) throws {
        guard scale.isFinite, scale > 0 else {
            throw GlidexError.usage("expected \(label) to be a finite positive number")
        }
    }

    package static func dragStepCount(
        from: CGPoint,
        to: CGPoint,
        delta: CGFloat = 10
    ) throws -> Int {
        try validatePoint(from, label: "drag start")
        try validatePoint(to, label: "drag end")
        let distance = hypot(to.x - from.x, to.y - from.y)
        return try interpolationStepCount(
            distance: distance,
            delta: delta,
            minimum: 1
        )
    }

    package static func pinchStepCount(
        scale: Double,
        radius: CGFloat = 40,
        delta: CGFloat = 10
    ) throws -> Int {
        try validateScale(scale, label: "pinch scale")
        let endRadius = radius * CGFloat(scale)
        let distance = abs(endRadius - radius)
        return try interpolationStepCount(
            distance: distance,
            delta: delta,
            minimum: 2
        )
    }

    private static func interpolationStepCount(
        distance: CGFloat,
        delta: CGFloat,
        minimum: Int
    ) throws -> Int {
        let effectiveDelta = delta.isFinite && delta > 0 ? delta : 10
        let rawSteps = floor(distance / effectiveDelta)
        guard rawSteps.isFinite,
              rawSteps >= 0,
              rawSteps <= CGFloat(maximumInterpolationSteps) else {
            throw GlidexError.usage(
                "gesture exceeds maximum interpolation step count (\(maximumInterpolationSteps))"
            )
        }
        return max(minimum, Int(rawSteps))
    }
}
