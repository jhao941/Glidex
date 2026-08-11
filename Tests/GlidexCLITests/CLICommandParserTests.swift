import Foundation
import GlidexCore
import Testing
@testable import GlidexCLIKit

@Suite("CLI command parser")
struct CLICommandParserTests {
    @Test("known commands parse into typed invocations")
    func parsesKnownCommands() throws {
        #expect(try parse(["help"]) == .help)
        #expect(try parse(["--help"]) == .help)
        #expect(try parse(["-h"]) == .help)
        #expect(try parse(["tap", "--x", "120", "--y", "300"]) == .tap(CGPoint(x: 120, y: 300)))
        #expect(try parse([
            "drag", "--from", "10,20", "--to", "30,40",
        ]) == .drag(from: CGPoint(x: 10, y: 20), to: CGPoint(x: 30, y: 40), duration: 0.5))
        #expect(try parse([
            "pinch", "--center", "20,30",
        ]) == .pinch(center: CGPoint(x: 20, y: 30), scale: 1.2, duration: 0.5))
        #expect(try parse([
            "multitouch-probe", "--mode", "-2147483648", "--source", "both",
        ]) == .multitouchProbe(duration: 10, mode: .min, source: .both))
    }

    @Test("recording paths, target, and playback rate are parsed before execution")
    func parsesRecordingReplay() throws {
        let command = try parse([
            "recordings", "replay",
            "--file", "/tmp/gesture.json",
            "--directory", "/tmp/recordings",
            "--udid", "DEVICE",
            "--rate", "2",
        ])

        #expect(command == .recordings(.replay(
            file: URL(fileURLWithPath: "/tmp/gesture.json"),
            directory: URL(fileURLWithPath: "/tmp/recordings", isDirectory: true),
            udid: "DEVICE",
            playbackRate: 2
        )))
    }

    @Test(
        "non-finite numeric values are rejected",
        arguments: ["nan", "inf", "-inf", "1e309"]
    )
    func rejectsNonFiniteValues(_ value: String) {
        #expect(usageFailure(["tap", "--x", value, "--y", "1"]).contains("finite coordinates"))
        #expect(usageFailure([
            "drag", "--from", "0,0", "--to", "1,1", "--duration", value,
        ]).contains("--duration"))
        #expect(usageFailure([
            "pinch", "--center", "0,0", "--scale", value,
        ]).contains("pinch scale"))
        #expect(usageFailure([
            "recordings", "replay", "--file", "/tmp/a.json", "--rate", value,
        ]).contains("--rate"))
    }

    @Test("numeric domains retain valid boundaries and reject unsafe values")
    func validatesNumericDomains() throws {
        #expect(try parse([
            "live-drag", "--from", "0,0", "--to", "10,10", "--duration", "0",
        ]) == .liveDrag(from: .zero, to: CGPoint(x: 10, y: 10), duration: 0))
        #expect(try parse([
            "drag", "--from", "0,0", "--to", "10,10", "--duration", "60",
        ]) == .drag(from: .zero, to: CGPoint(x: 10, y: 10), duration: 60))
        #expect(usageFailure([
            "drag", "--from", "0,0", "--to", "10,10", "--duration", "-0.1",
        ]).contains("between 0 and 60"))
        #expect(usageFailure([
            "drag", "--from", "0,0", "--to", "10,10", "--duration", "60.1",
        ]).contains("between 0 and 60"))
        #expect(usageFailure([
            "pinch", "--center", "0,0", "--scale", "0",
        ]).contains("finite positive"))
        #expect(usageFailure([
            "recordings", "replay", "--file", "/tmp/a.json", "--rate", "-1",
        ]).contains("finite positive"))
        #expect(try parse([
            "multitouch-probe", "--duration", "3600",
        ]) == .multitouchProbe(duration: 3_600, mode: 0, source: .default))
        #expect(usageFailure([
            "multitouch-probe", "--duration", "3600.1",
        ]).contains("between 0 and 3600"))
    }

    @Test("mode conversion accepts Int32 boundaries and rejects overflow")
    func validatesModeRange() throws {
        #expect(try parse([
            "multitouch-probe", "--mode", "-2147483648",
        ]) == .multitouchProbe(duration: 10, mode: .min, source: .default))
        #expect(try parse([
            "multitouch-probe", "--mode", "2147483647",
        ]) == .multitouchProbe(duration: 10, mode: .max, source: .default))
        #expect(usageFailure([
            "multitouch-probe", "--mode", "-2147483649",
        ]) == "expected integer value for --mode")
        #expect(usageFailure([
            "multitouch-probe", "--mode", "2147483648",
        ]) == "expected integer value for --mode")
    }

    @Test("interpolation step budget is shared by drag, live drag, and pinch")
    func enforcesStepBudget() throws {
        #expect(try parse([
            "drag", "--from", "0,0", "--to", "10240,0",
        ]) == .drag(from: .zero, to: CGPoint(x: 10_240, y: 0), duration: 0.5))
        #expect(usageFailure([
            "drag", "--from", "0,0", "--to", "10250,0",
        ]).contains("maximum interpolation"))
        #expect(usageFailure([
            "live-drag", "--from", "0,0", "--to", "1e308,0",
        ]).contains("maximum interpolation"))
        #expect(try parse([
            "pinch", "--center", "0,0", "--scale", "257",
        ]) == .pinch(center: .zero, scale: 257, duration: 0.5))
        #expect(usageFailure([
            "pinch", "--center", "0,0", "--scale", "257.25",
        ]).contains("maximum interpolation"))
    }

    @Test("every argument must be recognized and consumed once")
    func rejectsUnknownDuplicateAndTrailingArguments() {
        #expect(usageFailure(["list", "extra"]) == "unexpected argument 'extra'")
        #expect(usageFailure(["probe", "--unknown", "1"]) == "unknown option '--unknown'")
        #expect(usageFailure([
            "tap", "--x", "1", "--x", "2", "--y", "3",
        ]) == "duplicate option '--x'")
        #expect(usageFailure([
            "recordings", "list", "--file", "/tmp/a.json",
        ]) == "unknown option '--file'")
    }

    @Test("help does not construct a Simulator injector")
    @MainActor
    func helpSkipsInjector() async throws {
        var factoryCalls = 0
        let cli = try CLI(
            arguments: ["glidex", "help"],
            logger: Logger(),
            injectorFactory: { _ in
                factoryCalls += 1
                throw GlidexError.commandFailed("injector should not be created")
            }
        )

        try await cli.run()
        #expect(factoryCalls == 0)
    }

    @Test("listing recordings does not construct a Simulator injector")
    @MainActor
    func recordingListSkipsInjector() async throws {
        var factoryCalls = 0
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let cli = try CLI(
            arguments: [
                "glidex", "recordings", "list", "--directory", directory.path,
            ],
            logger: Logger(),
            injectorFactory: { _ in
                factoryCalls += 1
                throw GlidexError.commandFailed("injector should not be created")
            }
        )

        try await cli.run()
        #expect(factoryCalls == 0)
    }

    private func parse(_ arguments: [String]) throws -> CLICommand {
        try CLICommandParser.parse(["glidex"] + arguments)
    }

    private func usageFailure(_ arguments: [String]) -> String {
        do {
            _ = try parse(arguments)
            Issue.record("expected parsing to fail: \(arguments)")
            return ""
        } catch {
            return String(describing: error)
        }
    }
}
