import AppKit
import ApplicationServices
import GlidexCore
import Testing
@testable import GlidexCapture

@Suite("Display host discovery")
struct DisplayHostDiscoveryTests {
    @Test func validPIDDoesNotScanProcesses() {
        let pids = DisplayHostProcessResolver.resolve(reportedPID: 42, executableURL: nil,
            candidates: { Issue.record("Unexpected scan"); return [] }, executablePath: { _ in nil })
        #expect(pids == [42])
    }

    @Test func invalidPIDRequiresExactExecutableAndKeepsMultipleInstances() {
        let expected = "/Applications/Xcode.app/Contents/Applications/DeviceHub.app/Contents/MacOS/DeviceHub"
        let paths = [10: expected, 20: "/tmp/DeviceHub", 30: expected]
        let pids = DisplayHostProcessResolver.resolve(reportedPID: -1,
            executableURL: URL(fileURLWithPath: expected), candidates: { [-1, 0, 10, 10, 20, 30, 40] },
            executablePath: { paths[Int($0)] })
        #expect(pids == [10, 30])
        #expect(DisplayHostProcessResolver.resolve(reportedPID: -1, executableURL: nil,
            candidates: { [10] }, executablePath: { paths[Int($0)] }).isEmpty)
    }

    @Test func duplicateAXReferencesAreCollapsedButDifferentElementsRemain() {
        let first = AXUIElementCreateApplication(42)
        let duplicate = AXUIElementCreateApplication(42)
        let other = AXUIElementCreateApplication(43)
        #expect(CFEqual(first, duplicate))
        let elements = AXSupport.uniqueElements([first, duplicate, other])
        #expect(elements.count == 2)
        #expect(CFEqual(elements[0], first))
        #expect(CFEqual(elements[1], other))
    }

    // Opt-in integration check of the actual production discovery and refresh path.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GLIDEX_VERIFY_LIVE_HOST"] == "1"))
    @MainActor func liveDeviceHubDiscoveryAndRefresh() throws {
        #expect(AXIsProcessTrusted())
        let tracker = SimulatorWindowTracker(logger: Logger())
        defer { tracker.shutdown() }
        let size = CGSize(width: 402, height: 874)
        let targets = tracker.discoverTargets(simulatorSize: size).filter { $0.descriptor.hostKind == .deviceHub }
        let target = try #require(targets.count == 1 ? targets.first : nil)
        #expect(target.ownerPID > 0)
        #expect(target.frame.width > 0)
        #expect(target.frame.height > 0)
        tracker.start(target: target, simulatorSize: size) { _ in }
        #expect(tracker.isFollowing)
        let refreshed = tracker.discoverTargets(ownerPID: target.ownerPID, simulatorSize: size)
        #expect(refreshed.count == 1)
        #expect(refreshed.first?.descriptor.representsSameDisplay(as: target.descriptor) == true)
    }
}
