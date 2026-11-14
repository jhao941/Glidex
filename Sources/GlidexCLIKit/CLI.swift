import Foundation
import GlidexCore

package struct CLI {
    package typealias InjectorFactory = (Logger) throws -> SimulatorInjector

    private let command: CLICommand
    private let logger: Logger
    private let injectorFactory: InjectorFactory

    package init(
        arguments: [String],
        logger: Logger,
        injectorFactory: @escaping InjectorFactory = { try SimulatorInjector(logger: $0) }
    ) throws {
        self.command = try CLICommandParser.parse(arguments)
        self.logger = logger
        self.injectorFactory = injectorFactory
    }

    @MainActor
    package func run() async throws {
        switch command {
        case .help:
            print(Self.usage)
        case .list:
            let injector = try makeInjector()
            let devices = try injector.listBootedSimulators()
            DevicePrinter.printDevices(devices, logger: logger)
        case let .tap(point):
            try makeInjector().tap(at: point)
        case let .digitizerTap(point):
            try makeInjector().digitizerTap(at: point)
        case let .drag(from, to, duration):
            try makeInjector().drag(from: from, to: to, duration: duration)
        case let .liveDrag(from, to, duration):
            try await runLiveDrag(
                injector: makeInjector(),
                from: from,
                to: to,
                duration: duration
            )
        case let .pinch(center, scale, duration):
            try makeInjector().pinch(center: center, scale: scale, duration: duration)
        case .probe:
            try makeInjector().probe()
        case .swiftProbe:
            try makeInjector().swiftProbe()
        case let .multitouchProbe(duration, mode, source):
            try makeInjector().multitouchProbe(duration: duration, mode: mode, source: source)
        case let .recordings(command):
            try await runRecordingsCommand(command)
        }
    }

    @MainActor
    private func makeInjector() throws -> SimulatorInjector {
        try injectorFactory(logger)
    }

    @MainActor
    private func runRecordingsCommand(_ command: RecordingsCommand) async throws {
        switch command {
        case let .list(directory):
            let store = GestureRecordingStore(directoryURL: directory)
            let catalog = try store.scan()
            for issue in catalog.issues {
                logger.warn("skipping invalid recording path=\(issue.url.path) error=\(issue.reason)")
            }
            let recordings = catalog.recordings
            if recordings.isEmpty {
                print("No recordings in \(directory.path)")
                return
            }
            for stored in recordings {
                let duration = stored.recording.events.last?.time ?? 0
                print(
                    "\(stored.url.path)\t\(stored.recording.events.count) events\t" +
                    String(format: "%.3fs", duration)
                )
            }
        case let .replay(file, directory, udid, playbackRate):
            let injector = try makeInjector()
            if let udid {
                _ = try injector.selectTarget(udid: udid)
            }
            let target = try injector.selectedTarget()
            let store = GestureRecordingStore(directoryURL: directory)
            let stored = try store.load(from: file)
            let sink = IndigoTouchSink(injector: injector, logger: logger)
            // Replay reports completion as soon as the last event is handed to the sink.
            defer { sink.waitUntilIdle() }
            try await CLIReplaySession.replay(
                stored.recording,
                target: target,
                sink: sink,
                playbackRate: playbackRate
            )
        }
    }

    @MainActor
    private func runLiveDrag(
        injector: SimulatorInjector,
        from: CGPoint,
        to: CGPoint,
        duration: TimeInterval
    ) async throws {
        let steps = try GestureCommandValidation.dragStepCount(from: from, to: to)
        let dx = (to.x - from.x) / CGFloat(steps)
        let dy = (to.y - from.y) / CGFloat(steps)
        let stepDelay = duration / Double(steps + 1)
        let session = try injector.makeLiveTouchSession()

        session.begin(at: from)
        do {
            for index in 1...steps {
                session.update(
                    to: CGPoint(
                        x: from.x + dx * CGFloat(index),
                        y: from.y + dy * CGFloat(index)
                    )
                )
                try await Task.sleep(nanoseconds: UInt64(stepDelay * 1_000_000_000))
            }
        } catch {
            session.cancel()
            session.waitUntilIdle()
            throw error
        }
        session.end(at: to)
        session.waitUntilIdle()
    }

    static let usage = """
    Usage:
      glidex list
      glidex probe
      glidex swift-probe
      glidex multitouch-probe --duration 10 --source default --mode 0
      glidex tap --x 120 --y 300
      glidex digitizer-tap --x 120 --y 300
      glidex drag --from 120,300 --to 120,700 --duration 0.5
      glidex live-drag --from 120,300 --to 120,700 --duration 0.5
      glidex pinch --center 200,400 --scale 1.2 --duration 0.5
      glidex recordings list [--directory "~/Library/Application Support/Glidex/Recordings"]
      glidex recordings replay --file recording.json [--udid DEVICE_UDID] [--rate 1.0]
    """
}
