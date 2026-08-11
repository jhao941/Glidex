import Foundation
import Testing
@testable import GlidexCore

@Suite("HID gesture step executor")
struct HIDGestureStepExecutorTests {
    @Test("a failed gesture skips movement and delay but still releases touch")
    func failureStillReleasesTouch() throws {
        let steps = try GestureSynthesizer.drag(
            from: CGPoint(x: 10, y: 20),
            to: CGPoint(x: 50, y: 20),
            duration: 0.5,
            delta: 10
        )
        var attemptedDescriptions: [String] = []

        let thrown = capturedFailure {
            try HIDGestureStepExecutor.execute(
                steps,
                perform: { step in
                    attemptedDescriptions.append(step.description)
                    if attemptedDescriptions.count == 1 {
                        throw TestFailure.primary
                    }
                },
                onRecoveryError: { _ in }
            )
        }

        #expect(thrown == .primary)
        #expect(attemptedDescriptions.count == 2)
        #expect(attemptedDescriptions.first?.hasPrefix("drag down[0]") == true)
        #expect(attemptedDescriptions.last?.hasPrefix("drag up") == true)
    }

    @Test("a release failure does not replace the original send failure")
    func releaseFailurePreservesOriginalFailure() {
        let steps = GestureSynthesizer.tap(point: CGPoint(x: 10, y: 20))
        var recoveryFailures: [TestFailure] = []

        let thrown = capturedFailure {
            try HIDGestureStepExecutor.execute(
                steps,
                perform: { step in
                    if step.releasesTouch {
                        throw TestFailure.release
                    }
                    throw TestFailure.primary
                },
                onRecoveryError: { error in
                    if let error = error as? TestFailure {
                        recoveryFailures.append(error)
                    }
                }
            )
        }

        #expect(thrown == .primary)
        #expect(recoveryFailures == [.release])
    }

    @Test("a successful sequence performs every step")
    func successPerformsEveryStep() throws {
        let steps = GestureSynthesizer.tap(point: CGPoint(x: 10, y: 20))
        var performedCount = 0

        try HIDGestureStepExecutor.execute(
            steps,
            perform: { _ in performedCount += 1 },
            onRecoveryError: { _ in Issue.record("unexpected recovery error") }
        )

        #expect(performedCount == steps.count)
    }
}

private enum TestFailure: Error, Equatable {
    case primary
    case release
}

private func capturedFailure(_ body: () throws -> Void) -> TestFailure? {
    do {
        try body()
        return nil
    } catch {
        return error as? TestFailure
    }
}

private extension GestureSynthesizer.Step {
    var description: String {
        switch self {
        case let .singleTouch(_, _, description),
             let .twoFingerTouch(_, _, _, description),
             let .delay(_, description):
            return description
        }
    }
}
