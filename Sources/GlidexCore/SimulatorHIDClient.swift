import CGlidexShim
import Dispatch
import Foundation

private final class HIDSendCompletionBox: @unchecked Sendable {
    let handler: @Sendable (String?) -> Void

    init(handler: @escaping @Sendable (String?) -> Void) {
        self.handler = handler
    }
}

private let hidSendCompletion: @convention(c) (UnsafeMutableRawPointer?, STHIDSendStatus, UnsafePointer<CChar>?) -> Void = { context, status, detailCString in
    guard let context else { return }
    let box = Unmanaged<HIDSendCompletionBox>.fromOpaque(context).takeRetainedValue()
    let detail = detailCString.map(String.init(cString:))
    box.handler(hidSendFailureDescription(status: status, detail: detail))
}

private let hidSendContextRelease: @convention(c) (UnsafeMutableRawPointer?) -> Void = { context in
    guard let context else { return }
    Unmanaged<HIDSendCompletionBox>.fromOpaque(context).release()
}

private func hidSendFailureDescription(status: STHIDSendStatus, detail: String?) -> String? {
    switch status {
    case STHIDSendStatusSuccess:
        return nil
    case STHIDSendStatusInvalidArgument:
        return detail ?? "invalid HID send argument"
    case STHIDSendStatusSelectorUnavailable:
        return detail ?? "HID send selector is unavailable"
    case STHIDSendStatusSubmissionException:
        return detail ?? "HID send submission raised an Objective-C exception"
    case STHIDSendStatusTimedOut:
        return detail ?? "timed out waiting for HID send completion; delivery outcome is unknown"
    case STHIDSendStatusCompletionError:
        return detail ?? "HID send completion reported an error"
    default:
        return detail ?? "unknown HID send failure"
    }
}

private func takeOwnedCString(_ pointer: UnsafePointer<CChar>?) -> String? {
    guard let pointer else { return nil }
    defer { free(UnsafeMutableRawPointer(mutating: pointer)) }
    return String(cString: pointer)
}

final class SimulatorHIDClient {
    let rawClient: AnyObject

    private let logger: Logger

    init(rawClient: AnyObject, logger: Logger) {
        self.rawClient = rawClient
        self.logger = logger
    }

    static func make(simDevice: AnyObject, simulatorKit: SimulatorKitLoader, logger: Logger) throws -> SimulatorHIDClient {
        try simulatorKit.load()
        guard let hidClientClass = simulatorKit.loader.classNamed("SimulatorKit.SimDeviceLegacyHIDClient") else {
            throw GlidexError.classMissing("SimulatorKit.SimDeviceLegacyHIDClient missing")
        }

        let rawClient = try makeRawClient(hidClientClass: hidClientClass, simDevice: simDevice, logger: logger)
        let hidClient = SimulatorHIDClient(rawClient: rawClient, logger: logger)
        hidClient.prepareSessionIfAvailable(simDevice: simDevice)
        return hidClient
    }

    func sendAndWait(
        consuming message: UnsafeMutableRawPointer,
        timeout: TimeInterval = 1
    ) throws {
        let rawPointer = Unmanaged.passUnretained(rawClient).toOpaque()
        var detailCString: UnsafePointer<CChar>?
        let status = st_submit_owned_hid_message_and_wait(rawPointer, message, timeout, &detailCString)
        let detail = takeOwnedCString(detailCString)
        if let failure = hidSendFailureDescription(status: status, detail: detail) {
            throw GlidexError.commandFailed("HID send failed: \(failure)")
        }
    }

    func sendAsynchronously(
        consuming message: UnsafeMutableRawPointer,
        completion: @escaping @Sendable (String?) -> Void
    ) {
        let rawPointer = Unmanaged.passUnretained(rawClient).toOpaque()
        let context = Unmanaged.passRetained(HIDSendCompletionBox(handler: completion)).toOpaque()
        st_submit_owned_hid_message_async(
            rawPointer,
            message,
            context,
            hidSendCompletion,
            hidSendContextRelease
        )
    }

    static func makeRawClient(hidClientClass: AnyClass, simDevice: AnyObject, logger: Logger) throws -> AnyObject {
        let screenSelector = NSSelectorFromString("initWithDevice:screenID:")
        if ObjCRuntime.instancesRespond(hidClientClass, to: screenSelector) {
            if let encoding = ObjCRuntime.typeEncoding(for: hidClientClass, selector: "initWithDevice:screenID:") {
                logger.info("type_encoding \(NSStringFromClass(hidClientClass)) initWithDevice:screenID: = \(encoding)")
            }
            switch ObjCInvoker.allocInitObjectUnsignedLongLong(hidClientClass, screenSelector, object: simDevice, value: 1) {
            case let .success(client):
                logger.info("created HID client via initWithDevice:screenID: screenID=1")
                return client
            case let .exception(message):
                logger.warn("initWithDevice:screenID: threw: \(message); falling back")
            case .returnedNil:
                logger.warn("initWithDevice:screenID: returned nil; falling back")
            }
        }

        let sessionSelector = NSSelectorFromString("initWithDevice:sessionResetQueue:error:sessionResetHandler:")
        if ObjCRuntime.instancesRespond(hidClientClass, to: sessionSelector) {
            if let encoding = ObjCRuntime.typeEncoding(for: hidClientClass, selector: "initWithDevice:sessionResetQueue:error:sessionResetHandler:") {
                logger.info("type_encoding \(NSStringFromClass(hidClientClass)) initWithDevice:sessionResetQueue:error:sessionResetHandler: = \(encoding)")
            }
            let queue = DispatchQueue(label: "glidex.hid.session-reset")
            switch ObjCInvoker.allocInitObjectObjectErrorObject(
                hidClientClass,
                sessionSelector,
                object: simDevice,
                object: queue as AnyObject,
                object: nil
            ) {
            case let .success(client):
                logger.info("created HID client via initWithDevice:sessionResetQueue:error:sessionResetHandler:")
                return client
            case let .returnedNil(error):
                logger.warn("initWithDevice:sessionResetQueue:error:sessionResetHandler: failed: \(error ?? "nil"); falling back")
            case let .exception(message):
                logger.warn("initWithDevice:sessionResetQueue:error:sessionResetHandler: threw: \(message); falling back")
            }
        }

        let initSelector = NSSelectorFromString("initWithDevice:error:")
        switch ObjCInvoker.allocInitObjectError(hidClientClass, initSelector, object: simDevice) {
        case let .success(client):
            logger.info("created HID client via initWithDevice:error:")
            return client
        case let .returnedNil(error):
            throw GlidexError.commandFailed("initWithDevice:error: failed: \(error ?? "nil")")
        case let .exception(message):
            throw GlidexError.commandFailed("initWithDevice:error: threw: \(message)")
        }
    }

    private func prepareSessionIfAvailable(simDevice: AnyObject) {
        let connectedSelector = NSSelectorFromString("connected")
        if rawClient.responds(to: connectedSelector) {
            logger.info("HID connected(before)=\(ObjCInvoker.bool(rawClient, connectedSelector))")
        }

        let connectSelector = NSSelectorFromString("connectToDeviceIO:")
        let ioSelector = NSSelectorFromString("io")
        if rawClient.responds(to: connectSelector), let deviceIO = ObjCInvoker.object(simDevice, ioSelector) {
            if let encoding = ObjCRuntime.typeEncoding(for: type(of: rawClient), selector: "connectToDeviceIO:") {
                logger.info("type_encoding \(NSStringFromClass(type(of: rawClient))) connectToDeviceIO: = \(encoding)")
            }
            logger.info("connecting HID client to SimDeviceIO")
            ObjCInvoker.void(rawClient, connectSelector, object: deviceIO)
        } else {
            logger.debug("Skipping connectToDeviceIO: hidClient responds=\(rawClient.responds(to: connectSelector))")
        }

        let resetSelector = NSSelectorFromString("resetHIDSession")
        guard rawClient.responds(to: resetSelector) else {
            logger.debug("SimDeviceLegacyHIDClient has no resetHIDSession selector")
            return
        }
        if rawClient.responds(to: connectedSelector) {
            let connected = ObjCInvoker.bool(rawClient, connectedSelector)
            logger.info("HID connected(after connect)=\(connected)")
            if connected {
                logger.info("resetting HID session before send")
                _ = ObjCInvoker.object(rawClient, resetSelector)
                logger.info("HID connected(after reset)=\(ObjCInvoker.bool(rawClient, connectedSelector))")
            } else {
                logger.warn("skipping resetHIDSession because HID client is not connected")
            }
            return
        }

        logger.debug("connected selector unavailable; skipping resetHIDSession")
    }
}
