import CGlidexShim
import CoreGraphics
import Foundation

enum HIDGestureStepExecutor {
    static func execute(
        _ steps: [GestureSynthesizer.Step],
        perform: (GestureSynthesizer.Step) throws -> Void,
        onRecoveryError: (Error) -> Void
    ) throws {
        var firstError: Error?
        for step in steps {
            guard firstError == nil || step.releasesTouch else { continue }
            do {
                try perform(step)
            } catch {
                if firstError == nil {
                    firstError = error
                } else {
                    onRecoveryError(error)
                }
            }
        }
        if let firstError {
            throw firstError
        }
    }
}

final class IndigoHIDBackend {
    private let logger: Logger
    private let simulatorKit: SimulatorKitLoader
    private let dumpsHIDMessages: Bool
    private var lastLoggedTouchTarget: IndigoTouchTarget.Resolution?

    init(logger: Logger, simulatorKit: SimulatorKitLoader) {
        self.logger = logger
        self.simulatorKit = simulatorKit
        self.dumpsHIDMessages = ProcessInfo.processInfo.environment["GLIDEX_DUMP_HID_MESSAGES"] == "1"
    }

    func probeFactories() throws {
        // `load()` resolves exactly the factories Glidex sends through.
        try simulatorKit.load()
        logger.info("resolved IndigoHIDMessageForMouseNSEvent")
        logger.info("resolved IndigoHIDMessageForTrackpadEventFromHIDEventRef")
    }

    func attemptTap(on simulator: BootedSimulatorRecord, simDevice: AnyObject, point: CGPoint) throws {
        let hidClient = try SimulatorHIDClient.make(simDevice: simDevice, simulatorKit: simulatorKit, logger: logger)
        let metrics = resolveScreenMetrics(for: simDevice, fallback: simulator)
        logger.info("attempting tap backend=indigo-digitizer-touch simulator=\(simulator.udid)")
        logger.info("coordinate_assumption=device-points point=(\(point.x), \(point.y))")
        logger.info("screen_metrics points=\(Int(metrics.pointSize.width))x\(Int(metrics.pointSize.height)) scale=\(metrics.scale)")
        logger.info("touch_lifecycle=down,optional-delay,up")
        try execute(GestureSynthesizer.tap(point: point), metrics: metrics, hidClient: hidClient)
        logger.info("tap touch sequence completed")
    }

    func attemptDrag(on simulator: BootedSimulatorRecord, simDevice: AnyObject, from: CGPoint, to: CGPoint, duration: TimeInterval) throws {
        let hidClient = try SimulatorHIDClient.make(simDevice: simDevice, simulatorKit: simulatorKit, logger: logger)
        let metrics = resolveScreenMetrics(for: simDevice, fallback: simulator)
        logger.info("attempting drag backend=indigo-digitizer-touch simulator=\(simulator.udid)")
        logger.info("touch_lifecycle=down,interpolated-down+delay,final-repeat-down,up from=(\(from.x), \(from.y)) to=(\(to.x), \(to.y)) duration=\(duration)")
        try execute(
            GestureSynthesizer.drag(from: from, to: to, duration: duration),
            metrics: metrics,
            hidClient: hidClient
        )
    }

    func attemptPinch(on simulator: BootedSimulatorRecord, simDevice: AnyObject, center: CGPoint, scale: Double, duration: TimeInterval) throws {
        let hidClient = try SimulatorHIDClient.make(simDevice: simDevice, simulatorKit: simulatorKit, logger: logger)
        let metrics = resolveScreenMetrics(for: simDevice, fallback: simulator)
        logger.info("attempting pinch backend=indigo-two-finger-touch simulator=\(simulator.udid)")
        logger.info("touch_lifecycle=two-finger-down,interpolated-down+delay,final-repeat-down,up center=(\(center.x), \(center.y)) scale=\(scale) duration=\(duration)")
        try execute(
            GestureSynthesizer.pinch(center: center, scale: scale, duration: duration),
            metrics: metrics,
            hidClient: hidClient
        )
    }

    func makeLiveTouchSession(on simulator: BootedSimulatorRecord, simDevice: AnyObject) throws -> LiveTouchSession {
        let hidClient = try SimulatorHIDClient.make(simDevice: simDevice, simulatorKit: simulatorKit, logger: logger)
        let metrics = resolveScreenMetrics(for: simDevice, fallback: simulator)
        logger.info("created live touch session simulator=\(simulator.udid) screen_metrics points=\(Int(metrics.pointSize.width))x\(Int(metrics.pointSize.height)) scale=\(metrics.scale)")
        return LiveTouchSession(
            hidClient: hidClient,
            metrics: metrics,
            logger: logger,
            dumpsHIDMessages: dumpsHIDMessages
        )
    }

    func makeLiveTwoFingerTouchSession(on simulator: BootedSimulatorRecord, simDevice: AnyObject) throws -> LiveTwoFingerTouchSession {
        let hidClient = try SimulatorHIDClient.make(simDevice: simDevice, simulatorKit: simulatorKit, logger: logger)
        let metrics = resolveScreenMetrics(for: simDevice, fallback: simulator)
        logger.info("created live two-finger touch session simulator=\(simulator.udid) screen_metrics points=\(Int(metrics.pointSize.width))x\(Int(metrics.pointSize.height)) scale=\(metrics.scale)")
        return LiveTwoFingerTouchSession(
            hidClient: hidClient,
            metrics: metrics,
            logger: logger,
            dumpsHIDMessages: dumpsHIDMessages
        )
    }

    func makeLiveDirectTouchSession(on simulator: BootedSimulatorRecord, simDevice: AnyObject) throws -> LiveDirectTouchSession {
        let hidClient = try SimulatorHIDClient.make(simDevice: simDevice, simulatorKit: simulatorKit, logger: logger)
        let metrics = resolveScreenMetrics(for: simDevice, fallback: simulator)
        logger.info("created live Direct Touch session simulator=\(simulator.udid) screen_metrics points=\(Int(metrics.pointSize.width))x\(Int(metrics.pointSize.height)) scale=\(metrics.scale)")
        return LiveDirectTouchSession(
            hidClient: hidClient,
            metrics: metrics,
            logger: logger,
            dumpsHIDMessages: dumpsHIDMessages
        )
    }

    private func execute(_ steps: [GestureSynthesizer.Step], metrics: ScreenMetrics, hidClient: SimulatorHIDClient) throws {
        try HIDGestureStepExecutor.execute(
            steps,
            perform: { try execute($0, metrics: metrics, hidClient: hidClient) },
            onRecoveryError: { logger.warn("touch release after HID send failure also failed: \($0)") }
        )
    }

    private func execute(_ step: GestureSynthesizer.Step, metrics: ScreenMetrics, hidClient: SimulatorHIDClient) throws {
        switch step {
        case let .singleTouch(point, direction, description):
            let message = try TouchMessageBuilder.singleTouch(
                point: point,
                screenPointSize: metrics.pointSize,
                direction: direction,
                target: metrics.touchTarget
            )
            logger.info(description)
            logMessageIfEnabled(message)
            try hidClient.sendAndWait(consuming: message)
        case let .twoFingerTouch(finger1, finger2, direction, description):
            let message = try TouchMessageBuilder.twoFingerTouch(
                finger1: finger1,
                finger2: finger2,
                screenPointSize: metrics.pointSize,
                direction: direction,
                target: metrics.touchTarget
            )
            logger.info(description)
            logMessageIfEnabled(message)
            try hidClient.sendAndWait(consuming: message)
        case let .delay(duration, description):
            logger.info(description)
            Thread.sleep(forTimeInterval: duration)
        }
    }

    private func logMessageIfEnabled(_ message: UnsafeMutableRawPointer) {
        guard dumpsHIDMessages else { return }
        logger.info("message \(TouchMessageBuilder.describe(message))")
    }

    func resolveScreenMetrics(for simDevice: AnyObject, fallback simulator: BootedSimulatorRecord) -> ScreenMetrics {
        let touchTarget = resolveTouchTarget(for: simDevice)
        let deviceTypeSelector = NSSelectorFromString("deviceType")
        let sizeSelector = NSSelectorFromString("mainScreenSize")
        let scaleSelector = NSSelectorFromString("mainScreenScale")

        if let deviceType = ObjCInvoker.object(simDevice, deviceTypeSelector) {
            let deviceTypeClass: AnyClass = type(of: deviceType)
            if let sizeEncoding = ObjCRuntime.typeEncoding(for: deviceTypeClass, selector: "mainScreenSize") {
                logger.info("type_encoding \(NSStringFromClass(deviceTypeClass)) mainScreenSize = \(sizeEncoding)")
            }
            if let scaleEncoding = ObjCRuntime.typeEncoding(for: deviceTypeClass, selector: "mainScreenScale") {
                logger.info("type_encoding \(NSStringFromClass(deviceTypeClass)) mainScreenScale = \(scaleEncoding)")
            }

            let size = ObjCInvoker.size(deviceType, sizeSelector)
            let scaleEncoding = ObjCRuntime.typeEncoding(for: deviceTypeClass, selector: "mainScreenScale") ?? ""
            let scale: Double
            if scaleEncoding.hasPrefix("f") {
                scale = Double(ObjCInvoker.float(deviceType, scaleSelector))
            } else {
                scale = ObjCInvoker.double(deviceType, scaleSelector)
            }

            if size.width > 0, size.height > 0, scale > 0 {
                logger.info("resolved screen metrics from SimDeviceType size=\(Int(size.width))x\(Int(size.height)) scale=\(scale)")
                return ScreenMetrics(
                    pointSize: CGSize(width: size.width / scale, height: size.height / scale),
                    scale: scale,
                    touchTarget: touchTarget
                )
            }
            logger.warn("SimDeviceType returned non-positive screen metrics size=\(size) scale=\(scale); falling back")
        }

        let fallbackSize: CGSize
        if let screenSize = simulator.screenSize {
            fallbackSize = screenSize
        } else {
            fallbackSize = SimulatorScreenSizeFallback.pointSize(
                forDeviceTypeIdentifier: simulator.deviceType
            )
        }
        logger.warn("using fallback screen metrics size=\(Int(fallbackSize.width))x\(Int(fallbackSize.height)) scale=1.0")
        return ScreenMetrics(pointSize: fallbackSize, scale: 1.0, touchTarget: touchTarget)
    }

    private func resolveTouchTarget(for simDevice: AnyObject) -> UInt32 {
        var screenID: UInt32 = 0
        let found = st_copy_integrated_screen_id(Unmanaged.passUnretained(simDevice).toOpaque(), &screenID)
        let resolution = IndigoTouchTarget.resolve(
            frameworkUsesLegacyTargets: simulatorKit.usesLegacyTouchTargets,
            integratedScreenID: found ? screenID : nil
        )
        if resolution != lastLoggedTouchTarget {
            lastLoggedTouchTarget = resolution
            logger.info("touch target=0x\(String(resolution.target, radix: 16)) source=\(resolution.source.rawValue)")
        }
        return resolution.target
    }
}
