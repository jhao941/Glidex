import Foundation

/// Coordinates mutable private-framework state and must stay on one owning executor.
public final class SimulatorInjector {
    public struct PreparedTarget: Sendable {
        fileprivate let simulator: BootedSimulatorRecord
        public let target: SimulatorTarget
    }
    private let logger: Logger
    private let loader: PrivateFrameworkLoader
    private let resolver: BootedSimulatorResolver
    private let simulatorKit: SimulatorKitLoader
    private let backend: IndigoHIDBackend
    private var selectedSimulator: BootedSimulatorRecord?

    public init(logger: Logger) throws {
        self.logger = logger
        self.loader = PrivateFrameworkLoader(logger: logger)
        self.resolver = BootedSimulatorResolver(logger: logger, loader: loader)
        self.simulatorKit = SimulatorKitLoader(logger: logger, loader: loader)
        self.backend = IndigoHIDBackend(logger: logger, simulatorKit: simulatorKit)
    }

    public func probe() throws {
        logger.info("probing private frameworks")
        _ = try listBootedSimulators()
        try resolver.probeCoreSimulatorClasses()
        try simulatorKit.probe()
        try backend.probeFactories()
    }

    public func swiftProbe() throws {
        try simulatorKit.load()
        guard let framework = simulatorKit.framework else {
            throw GlidexError.frameworkLoadFailed("SimulatorKit framework not loaded")
        }
        try SwiftMetadataProbe.run(framework: framework, logger: logger)
    }

    public func multitouchProbe(duration: TimeInterval, mode: Int32, source: MultitouchProbeSource) throws {
        try GestureCommandValidation.validateProbeDuration(duration, label: "probe duration")
        let probe = MultitouchSupportProbe(logger: logger, loader: loader)
        try probe.run(options: MultitouchProbeOptions(duration: duration, mode: mode, source: source))
    }

    public func listBootedSimulators() throws -> [BootedSimulatorRecord] {
        try resolver.listBootedSimulators()
    }

    public func useDeveloperDirectory(_ resolution: DeveloperDirectoryResolution) throws {
        try simulatorKit.useFramework(at: resolution.simulatorKitPath)
        resolver.useDeveloperDirectory(resolution.developerDirectory)
        selectedSimulator = nil
        logger.info("selected developer directory: \(resolution.developerDirectory)")
    }

    @discardableResult
    public func selectTarget(udid: String) throws -> SimulatorTarget {
        let prepared = try prepareTarget(udid: udid)
        commitTarget(prepared)
        return prepared.target
    }

    public func prepareTarget(udid: String) throws -> PreparedTarget {
        let devices = try listBootedSimulators()
        guard let simulator = devices.first(where: { $0.udid.matchesSimulatorUDID(udid) }) else {
            throw GlidexError.simulatorNotFound("booted simulator not found for UDID \(udid)")
        }
        return try prepareTarget(simulator)
    }

    /// Prepares a Simulator the caller has just listed, without listing again.
    public func prepareTarget(_ simulator: BootedSimulatorRecord) throws -> PreparedTarget {
        try requireSupportedRuntime(simulator)
        return PreparedTarget(simulator: simulator, target: try resolvedTarget(for: simulator))
    }

    public func commitTarget(_ prepared: PreparedTarget) {
        selectedSimulator = prepared.simulator
    }

    public func selectedTarget() throws -> SimulatorTarget {
        let simulator = try selectTargetRecord()
        return try resolvedTarget(for: simulator)
    }

    public func tap(at point: CGPoint) throws {
        try GestureCommandValidation.validatePoint(point, label: "tap point")
        let simulator = try selectTarget()
        let simDevice = try resolver.resolveSimDevice(udid: simulator.udid)
        try backend.attemptTap(on: simulator, simDevice: simDevice, point: point)
    }

    @MainActor
    public func digitizerTap(at point: CGPoint) throws {
        try GestureCommandValidation.validatePoint(point, label: "digitizer tap point")
        let simulator = try selectTarget()
        let simDevice = try resolver.resolveSimDevice(udid: simulator.udid)
        try backend.attemptDigitizerTap(on: simulator, simDevice: simDevice, point: point)
    }

    public func drag(from: CGPoint, to: CGPoint, duration: TimeInterval) throws {
        try GestureCommandValidation.validateGestureDuration(duration, label: "drag duration")
        _ = try GestureCommandValidation.dragStepCount(from: from, to: to)
        let simulator = try selectTarget()
        let simDevice = try resolver.resolveSimDevice(udid: simulator.udid)
        try backend.attemptDrag(on: simulator, simDevice: simDevice, from: from, to: to, duration: duration)
    }

    public func pinch(center: CGPoint, scale: Double, duration: TimeInterval) throws {
        try GestureCommandValidation.validatePoint(center, label: "pinch center")
        try GestureCommandValidation.validateGestureDuration(duration, label: "pinch duration")
        _ = try GestureCommandValidation.pinchStepCount(scale: scale)
        let simulator = try selectTarget()
        let simDevice = try resolver.resolveSimDevice(udid: simulator.udid)
        try backend.attemptPinch(on: simulator, simDevice: simDevice, center: center, scale: scale, duration: duration)
    }

    public func makeLiveTouchSession() throws -> LiveTouchSession {
        let simulator = try selectTarget()
        let simDevice = try resolver.resolveSimDevice(udid: simulator.udid)
        return try backend.makeLiveTouchSession(on: simulator, simDevice: simDevice)
    }

    public func makeLiveTwoFingerTouchSession() throws -> LiveTwoFingerTouchSession {
        let simulator = try selectTarget()
        let simDevice = try resolver.resolveSimDevice(udid: simulator.udid)
        return try backend.makeLiveTwoFingerTouchSession(on: simulator, simDevice: simDevice)
    }

    public func makeLiveDirectTouchSession() throws -> LiveDirectTouchSession {
        let simulator = try selectTarget()
        let simDevice = try resolver.resolveSimDevice(udid: simulator.udid)
        return try backend.makeLiveDirectTouchSession(on: simulator, simDevice: simDevice)
    }

    private func selectTarget() throws -> BootedSimulatorRecord {
        try selectTargetRecord()
    }

    private func selectTargetRecord() throws -> BootedSimulatorRecord {
        if let selectedSimulator {
            return selectedSimulator
        }
        let devices = try listBootedSimulators()
        guard !devices.isEmpty else {
            throw GlidexError.simulatorNotFound("no booted simulator available")
        }
        guard devices.count == 1, let only = devices.first else {
            let summary = devices.map { "\($0.name) [\($0.udid)]" }.joined(separator: ", ")
            throw GlidexError.simulatorNotFound("multiple booted simulators require explicit selection: \(summary)")
        }
        try requireSupportedRuntime(only)
        selectedSimulator = only
        logger.info("selected sole booted simulator name=\(only.name) udid=\(only.udid)")
        return only
    }

    private func requireSupportedRuntime(_ simulator: BootedSimulatorRecord) throws {
        guard simulator.hasSupportedRuntime else {
            throw GlidexError.unsupported(
                "\(simulator.name) runs \(SimulatorRuntimeSupport.displayVersion(ofRuntime: simulator.runtime)); " +
                    "Glidex supports Simulators up to iOS \(SimulatorRuntimeSupport.firstUnsupportedMajorVersion - 1)"
            )
        }
    }

    private func resolvedTarget(for simulator: BootedSimulatorRecord) throws -> SimulatorTarget {
        let simDevice = try resolver.resolveSimDevice(udid: simulator.udid)
        let metrics = backend.resolveScreenMetrics(for: simDevice, fallback: simulator)
        return SimulatorTarget(
            name: simulator.name,
            udid: simulator.udid,
            runtime: simulator.runtime,
            deviceType: simulator.deviceType,
            pointSize: SimulatorPointSize(metrics.pointSize)
        )
    }
}
