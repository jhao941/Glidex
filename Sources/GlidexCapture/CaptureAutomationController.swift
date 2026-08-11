import Foundation
import GlidexCore

enum CaptureAutomationState: Equatable {
    case idle(hasRecording: Bool)
    case recording
    case replaying(String)

    var isIdle: Bool {
        if case .idle = self { true } else { false }
    }

    var acceptsLiveInput: Bool {
        if case .replaying = self { false } else { true }
    }
}

enum CaptureAutomationError: LocalizedError, Equatable {
    case simulatorUnavailable
    case targetChanged
    case automationBusy
    case notRecording
    case noRecording

    var errorDescription: String? {
        switch self {
        case .simulatorUnavailable: L10n.text("Glidex must be active and attached to a Simulator.")
        case .targetChanged: L10n.text("The Simulator device or orientation changed. Start the replay again.")
        case .automationBusy: L10n.text("Stop the current recording or replay first.")
        case .notRecording: L10n.text("No gesture recording is active.")
        case .noRecording: L10n.text("No saved gesture recording is available.")
        }
    }
}

struct CaptureAutomationContext {
    let isOperational: Bool
    let target: SimulatorTarget?
}

@MainActor
protocol CaptureAutomationHost: AnyObject {
    var captureAutomationContext: CaptureAutomationContext { get }
    func captureAutomationWillStartReplay()
    func captureAutomationDidEndReplay()
}

@MainActor
protocol CaptureReplayDriving: AnyObject {
    var state: GestureReplayEngine.State { get }

    func play(
        _ prepared: PreparedGestureReplay,
        completion: GestureReplayEngine.Completion?
    ) throws

    // A replaying driver delivers its stopped completion before returning.
    func stop()
}

extension GestureReplayEngine: CaptureReplayDriving {}

@MainActor
final class CaptureAutomationController {
    private struct ReplayRequest {
        let id: UUID
        let stored: StoredGestureRecording
        // Every cycle is scaled to the target the replay was admitted against, so the
        // request carries it instead of re-reading whatever the host targets later.
        let target: SimulatorTarget
        let playbackRate: Double
        let loops: Bool
    }

    weak var host: (any CaptureAutomationHost)?
    var onStateChange: ((CaptureAutomationState) -> Void)?

    private let logger: Logger
    private let recorder: GestureRecorder
    private let replayDriver: any CaptureReplayDriving
    private let recordingStore: GestureRecordingStore
    private let dateProvider: () -> Date
    private var replayRequest: ReplayRequest?

    private(set) var state: CaptureAutomationState {
        didSet {
            // Replay stop completes synchronously, so teardown paths can converge on the same state.
            guard state != oldValue else { return }
            onStateChange?(state)
        }
    }

    init(
        logger: Logger,
        recorder: GestureRecorder,
        replayDriver: any CaptureReplayDriving,
        recordingStore: GestureRecordingStore,
        dateProvider: @escaping () -> Date = Date.init
    ) {
        self.logger = logger
        self.recorder = recorder
        self.replayDriver = replayDriver
        self.recordingStore = recordingStore
        self.dateProvider = dateProvider
        self.state = .idle(hasRecording: (try? recordingStore.hasRecordings()) == true)
    }

    func startRecording() throws {
        guard state.isIdle else { throw CaptureAutomationError.automationBusy }
        let context = currentContext
        guard context.isOperational, let target = context.target else {
            throw CaptureAutomationError.simulatorUnavailable
        }
        let now = dateProvider()
        try recorder.start(
            name: L10n.text("Recording %@", Self.recordingNameFormatter.string(from: now)),
            sourceScreen: target.pointSize
        )
        state = .recording
        logger.info(
            "gesture recording started target=\(target.udid) size=\(target.pointSize.width)x\(target.pointSize.height)"
        )
    }

    @discardableResult
    func stopRecording() throws -> StoredGestureRecording {
        guard state == .recording,
              let recording = recorder.stop() else {
            throw CaptureAutomationError.notRecording
        }
        do {
            let stored = try recordingStore.save(recording)
            state = .idle(hasRecording: true)
            logger.info(
                "gesture recording saved events=\(recording.events.count) path=\(stored.url.path)"
            )
            return stored
        } catch {
            state = .idle(hasRecording: hasStoredRecording)
            throw error
        }
    }

    func replayLatestRecording() throws {
        guard state.isIdle else { throw CaptureAutomationError.automationBusy }
        let context = currentContext
        guard context.isOperational, context.target != nil else {
            throw CaptureAutomationError.simulatorUnavailable
        }
        guard let stored = try recordingStore.latest() else {
            throw CaptureAutomationError.noRecording
        }
        try replay(stored)
    }

    func replayRecording(at url: URL) throws {
        guard state.isIdle else { throw CaptureAutomationError.automationBusy }
        guard currentContext.isOperational else {
            throw CaptureAutomationError.simulatorUnavailable
        }
        try replay(recordingStore.load(from: url))
    }

    func recordings() throws -> [StoredGestureRecording] {
        let catalog = try recordingStore.scan()
        for issue in catalog.issues {
            logger.warn("skipping invalid recording path=\(issue.url.path) error=\(issue.reason)")
        }
        return catalog.recordings
    }

    @discardableResult
    func importRecording(from url: URL) throws -> StoredGestureRecording {
        let stored = try recordingStore.importRecording(from: url)
        refreshRecordingAvailability()
        return stored
    }

    @discardableResult
    func renameRecording(
        _ stored: StoredGestureRecording,
        to name: String
    ) throws -> StoredGestureRecording {
        let renamed = try recordingStore.rename(stored, to: name)
        refreshRecordingAvailability()
        return renamed
    }

    func deleteRecording(_ stored: StoredGestureRecording) throws {
        guard state.isIdle else { throw CaptureAutomationError.automationBusy }
        try recordingStore.delete(stored)
        refreshRecordingAvailability()
    }

    func exportRecording(_ stored: StoredGestureRecording, to url: URL) throws {
        try recordingStore.export(stored, to: url)
    }

    func replayRecording(
        _ stored: StoredGestureRecording,
        playbackRate: Double,
        loops: Bool
    ) throws {
        guard state.isIdle else { throw CaptureAutomationError.automationBusy }
        guard currentContext.isOperational else {
            throw CaptureAutomationError.simulatorUnavailable
        }
        try replay(stored, playbackRate: playbackRate, loops: loops)
    }

    func prepareRecordingsDirectory() throws -> URL {
        try recordingStore.prepareDirectory()
        return recordingStore.directoryURL
    }

    /// Ends whatever automation is running: a recording is discarded, a replay is stopped.
    /// This is the only way to end automation — a stop that skipped the state check could
    /// cancel a recording's replay driver or vice versa.
    func cancelActiveAutomation() {
        switch state {
        case .idle:
            // Idle implies the recorder is idle too: `startRecording` publishes `.recording`
            // only after `recorder.start()` succeeds, and every exit from it stops or
            // discards the recorder before publishing idle.
            return
        case .recording:
            recorder.discard()
            replayRequest = nil
            state = .idle(hasRecording: hasStoredRecording)
        case .replaying:
            // GestureReplayEngine.stop() completes inline. Do not write state after it,
            // because the completion callback may synchronously start new automation.
            replayDriver.stop()
        }
    }

    private func replay(
        _ stored: StoredGestureRecording,
        playbackRate: Double = 1,
        loops: Bool = false
    ) throws {
        guard let target = currentContext.target else {
            throw CaptureAutomationError.simulatorUnavailable
        }
        guard replayDriver.state == .idle else {
            throw GestureReplayError.alreadyReplaying
        }
        let prepared = try GestureReplayEngine.prepare(
            stored.recording,
            targetScreen: target.pointSize,
            playbackRate: playbackRate
        )

        // Closing live input can invalidate the context it runs in: cancelling in-flight
        // touches emits HID events, and a sink failure there drives the host out of its
        // operational state. The plan above is already scaled to `target`, so re-admit it
        // against the context the callback left behind.
        host?.captureAutomationWillStartReplay()
        if let blocker = replayBlocker(for: target) {
            host?.captureAutomationDidEndReplay()
            throw blocker
        }
        let requestID = UUID()
        replayRequest = ReplayRequest(
            id: requestID,
            stored: stored,
            target: target,
            playbackRate: playbackRate,
            loops: loops
        )
        do {
            try startReplayCycle(prepared: prepared)
            // Publish only after the driver can synchronously honor a stop requested
            // by the state observer.
            state = .replaying(stored.recording.name)
            if replayRequest?.id == requestID {
                logger.info(
                    "gesture replay started name=\(stored.recording.name) events=\(stored.recording.events.count)"
                )
            }
        } catch {
            replayRequest = nil
            host?.captureAutomationDidEndReplay()
            state = .idle(hasRecording: hasStoredRecording)
            throw error
        }
    }

    private func startReplayCycle(prepared: PreparedGestureReplay? = nil) throws {
        guard let replayRequest else { return }
        // Each cycle is prepared separately so a looping replay gets fresh gesture IDs.
        let cycle = try prepared ?? GestureReplayEngine.prepare(
            replayRequest.stored.recording,
            targetScreen: replayRequest.target.pointSize,
            playbackRate: replayRequest.playbackRate
        )
        try replayDriver.play(cycle) { [weak self] outcome in
            self?.finishReplay(outcome, requestID: replayRequest.id)
        }
    }

    private func finishReplay(
        _ outcome: GestureReplayOutcome,
        requestID: UUID
    ) {
        guard replayRequest?.id == requestID,
              case .replaying = state else { return }
        if outcome == .completed,
           let replayRequest,
           replayRequest.loops {
            if let blocker = replayBlocker(for: replayRequest.target) {
                logger.info("gesture replay loop ended: \(blocker)")
            } else {
                do {
                    try startReplayCycle()
                    logger.info(
                        "gesture replay loop restarted name=\(replayRequest.stored.recording.name)"
                    )
                    return
                } catch {
                    logger.error("gesture replay loop failed: \(error)")
                }
            }
        }

        replayRequest = nil
        host?.captureAutomationDidEndReplay()
        state = .idle(hasRecording: hasStoredRecording)
        switch outcome {
        case .completed:
            logger.info("gesture replay completed")
        case .stopped:
            logger.info("gesture replay stopped")
        case let .failed(message):
            logger.error("gesture replay failed: \(message)")
        }
    }

    private var currentContext: CaptureAutomationContext {
        host?.captureAutomationContext ?? CaptureAutomationContext(
            isOperational: false,
            target: nil
        )
    }

    /// Why a replay admitted against `target` can no longer run, or nil when it still can.
    /// Both replay boundaries — starting a replay and restarting a loop cycle — ask this,
    /// because a device or orientation change has to end the replay rather than let the
    /// next cycle silently re-scale onto whatever the host targets now.
    private func replayBlocker(for target: SimulatorTarget) -> CaptureAutomationError? {
        let context = currentContext
        guard context.isOperational, let currentTarget = context.target else {
            return .simulatorUnavailable
        }
        guard SimulatorAutomationTarget.canContinue(from: target, to: currentTarget) else {
            return .targetChanged
        }
        return nil
    }

    private var hasStoredRecording: Bool {
        (try? recordingStore.hasRecordings()) == true
    }

    private func refreshRecordingAvailability() {
        if state.isIdle {
            state = .idle(hasRecording: hasStoredRecording)
        }
    }

    private static let recordingNameFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()
}
