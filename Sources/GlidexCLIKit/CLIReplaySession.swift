import GlidexCore

@MainActor
final class CLIReplaySession {
    private let engine: GestureReplayEngine
    private var continuation: CheckedContinuation<Void, Error>?
    private var finished = false

    private init(sink: IndigoTouchSink) {
        self.engine = GestureReplayEngine(sink: sink)
        sink.onError = { [weak self] message in
            self?.finish(.failure(GlidexError.commandFailed(message)))
        }
    }

    static func replay(
        _ recording: GestureRecording,
        target: SimulatorTarget,
        sink: IndigoTouchSink,
        playbackRate: Double
    ) async throws {
        let session = CLIReplaySession(sink: sink)
        try await withCheckedThrowingContinuation { continuation in
            session.continuation = continuation
            do {
                try session.engine.play(
                    recording,
                    targetScreen: target.pointSize,
                    playbackRate: playbackRate
                ) { outcome in
                    switch outcome {
                    case .completed:
                        session.finish(.success(()))
                    case .stopped:
                        session.finish(.failure(GlidexError.commandFailed("gesture replay stopped")))
                    case let .failed(message):
                        session.finish(.failure(GlidexError.commandFailed(message)))
                    }
                }
            } catch {
                session.finish(.failure(error))
            }
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        guard !finished else { return }
        finished = true
        if case .failure = result {
            engine.stop()
        }
        continuation?.resume(with: result)
        continuation = nil
    }
}
