import Dispatch
import GlidexCore

@MainActor
protocol RawTouchStreamHost: AnyObject {
    /// Whether injected input is currently allowed at all.
    var rawTouchInputAvailable: Bool { get }
    /// Contacts required before a sequence counts as a gesture start.
    var rawTouchStartThreshold: Int { get }

    /// Asked once per sequence, when it crosses the start threshold.
    func rawTouchAuthorizesStart() -> Bool
    func rawTouchDidAdmit(_ frame: RawTouchFrame)
    func rawTouchDidSuppressSequence()
    func rawTouchStreamDidFail(_ error: GlidexRuntimeError)
}

/// Owns the trackpad stream and the two fences that decide which of its frames reach the
/// gesture coordinator.
///
/// Frames arrive off the main actor, so admission is generation-fenced twice: `ingress`
/// drops frames from a retired stream at the delivery boundary, and `generation` drops any
/// that were already in flight to the main actor when the stream was replaced. Both matter
/// because a stream restart happens while the user's fingers may still be down.
@MainActor
final class RawTouchStreamController {
    weak var host: (any RawTouchStreamHost)?

    private let logger: Logger
    private var stream: MultitouchSupportRawTouchStream?
    private var generation = 0
    private let ingress = RawTouchIngressTracker()
    private var admission = RawTouchAdmissionMachine()

    var isRunning: Bool { stream != nil }

    init(logger: Logger) {
        self.logger = logger
    }

    /// Starts the stream if it is not already running. Reports failure through the host and
    /// returns false, so callers can abandon an attachment that has no trackpad input.
    @discardableResult
    func start() -> Bool {
        guard stream == nil else { return true }
        generation += 1
        let generation = generation
        ingress.beginStream(generation: generation)
        let ingress = ingress
        let stream = MultitouchSupportRawTouchStream(logger: logger) { [weak self] frame in
            guard let observation = ingress.observe(frame, generation: generation) else { return }
            DispatchQueue.main.async {
                guard let self,
                      self.generation == generation,
                      ingress.isCurrent(observation) else { return }
                self.consume(frame)
            }
        }
        do {
            try stream.start(source: .default, mode: 0)
            self.stream = stream
            return true
        } catch {
            host?.rawTouchStreamDidFail(.multitouchUnavailable(String(describing: error)))
            return false
        }
    }

    func stop() {
        stream?.stop()
        stream = nil
        let fence = ingress.endStream(generation: generation)
        generation += 1
        admission.retire(.streamStopped, activeContactCount: fence.activeContactCount)
    }

    /// Ends the in-flight sequence at a boundary the user did not create — a mode change, a
    /// replay, a geometry change. Contacts still down stay suppressed until they lift, so a
    /// half-finished gesture cannot resume against new state.
    func retire(_ boundary: RawTouchAdmissionMachine.Boundary) {
        let fence = ingress.fence()
        admission.retire(boundary, activeContactCount: fence.activeContactCount)
    }

    private func consume(_ frame: RawTouchFrame) {
        guard let host else { return }
        let action = admission.consume(
            frame,
            inputAvailable: host.rawTouchInputAvailable,
            startThreshold: host.rawTouchStartThreshold,
            authorizeStart: host.rawTouchAuthorizesStart
        )
        switch action {
        case .forward:
            host.rawTouchDidAdmit(frame)
        case .ignore:
            break
        case .cancelAndIgnore:
            host.rawTouchDidSuppressSequence()
        }
    }
}
