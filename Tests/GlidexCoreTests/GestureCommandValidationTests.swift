import Foundation
import Testing
@testable import GlidexCore

@Suite("Gesture command validation")
struct GestureCommandValidationTests {
    @Test("drag interpolation accepts the budget boundary and rejects the next step")
    func dragStepBudget() throws {
        #expect(try GestureCommandValidation.dragStepCount(
            from: .zero,
            to: CGPoint(x: 10_240, y: 0)
        ) == 1_024)
        #expect(throws: (any Error).self) {
            try GestureCommandValidation.dragStepCount(
                from: .zero,
                to: CGPoint(x: 10_250, y: 0)
            )
        }
        #expect(throws: (any Error).self) {
            try GestureCommandValidation.dragStepCount(
                from: .zero,
                to: CGPoint(x: CGFloat.greatestFiniteMagnitude, y: 0)
            )
        }
    }

    @Test("pinch interpolation validates scale and the shared step budget")
    func pinchStepBudget() throws {
        #expect(try GestureCommandValidation.pinchStepCount(scale: 0.5) == 2)
        #expect(try GestureCommandValidation.pinchStepCount(scale: 1) == 2)
        #expect(try GestureCommandValidation.pinchStepCount(scale: 257) == 1_024)
        #expect(throws: (any Error).self) {
            try GestureCommandValidation.pinchStepCount(scale: 257.25)
        }
        for value: Double in [0, -1, .nan, .infinity, -.infinity] {
            #expect(throws: (any Error).self) {
                try GestureCommandValidation.pinchStepCount(scale: value)
            }
        }
    }

    @Test("gesture and probe durations have explicit finite limits")
    func durationLimits() throws {
        try GestureCommandValidation.validateGestureDuration(0, label: "duration")
        try GestureCommandValidation.validateGestureDuration(60, label: "duration")
        try GestureCommandValidation.validateProbeDuration(0, label: "duration")
        try GestureCommandValidation.validateProbeDuration(3_600, label: "duration")

        for value: Double in [-1, 60.1, .nan, .infinity] {
            #expect(throws: (any Error).self) {
                try GestureCommandValidation.validateGestureDuration(value, label: "duration")
            }
        }
        #expect(throws: (any Error).self) {
            try GestureCommandValidation.validateProbeDuration(3_600.1, label: "duration")
        }
    }

    @Test("public injector rejects invalid input before simulator discovery")
    func injectorFailsBeforeSimulatorDiscovery() throws {
        let injector = try SimulatorInjector(logger: Logger())

        #expect(failureDescription {
            try injector.drag(
                from: .zero,
                to: CGPoint(x: CGFloat.infinity, y: 0),
                duration: 0.5
            )
        }.contains("finite coordinates"))
        #expect(failureDescription {
            try injector.pinch(center: .zero, scale: 0, duration: 0.5)
        }.contains("finite positive"))
        #expect(failureDescription {
            try injector.multitouchProbe(duration: .infinity, mode: 0, source: .default)
        }.contains("probe duration"))
    }

    private func failureDescription(_ operation: () throws -> Void) -> String {
        do {
            try operation()
            Issue.record("expected operation to fail")
            return ""
        } catch {
            return String(describing: error)
        }
    }
}
