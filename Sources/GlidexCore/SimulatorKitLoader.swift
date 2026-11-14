import CGlidexShim
import Foundation

final class SimulatorKitLoader {
    typealias IndigoHIDMessageForMouseNSEventFn = @convention(c) (
        UnsafePointer<CGPoint>?,
        UnsafePointer<CGPoint>?,
        UInt64,
        UInt64,
        CGSize,
        UInt64
    ) -> UnsafeMutableRawPointer?

    typealias IndigoHIDMessageForTrackpadEventFn = @convention(c) (
        UnsafeRawPointer
    ) -> UnsafeMutableRawPointer?

    let logger: Logger
    let loader: PrivateFrameworkLoader
    private var frameworkPath: String

    private(set) var framework: PrivateFrameworkHandle?
    /// SimulatorKit builds that still export `IndigoHIDTargetForScreen` address the main
    /// screen with the fixed legacy target. Builds without it address screens by ID.
    /// Meaningful once `load()` has run, which creating a HID client guarantees.
    private(set) var usesLegacyTouchTargets = true

    init(logger: Logger, loader: PrivateFrameworkLoader) {
        self.logger = logger
        self.loader = loader
        self.frameworkPath = DeveloperDirectoryResolver().resolve(hostBundleURL: nil)?.simulatorKitPath
            ?? "/Applications/Xcode.app/Contents/Developer/Library/PrivateFrameworks/SimulatorKit.framework/SimulatorKit"
    }

    func useFramework(at path: String) throws {
        switch SimulatorKitFrameworkSwitch.decide(loadedPath: framework?.path, requestedPath: path) {
        case .useRequested:
            break
        case .alreadySelected:
            return
        case let .incompatibleLoadedFramework(loadedPath):
            throw GlidexError.frameworkLoadFailed(
                "SimulatorKit is already loaded from \(loadedPath); switching to \(path) requires restarting Glidex"
            )
        }
        guard frameworkPath != path else { return }
        frameworkPath = path
        framework = nil
    }

    func load() throws {
        let loadedFramework = try loader.loadFramework(at: frameworkPath)
        let mouseFactory = try loader.symbol(
            named: "IndigoHIDMessageForMouseNSEvent",
            in: loadedFramework,
            as: IndigoHIDMessageForMouseNSEventFn.self
        )
        let trackpadFactory = try loader.symbol(
            named: "IndigoHIDMessageForTrackpadEventFromHIDEventRef",
            in: loadedFramework,
            as: IndigoHIDMessageForTrackpadEventFn.self
        )
        st_set_indigo_mouse_factory(unsafeBitCast(mouseFactory, to: UnsafeMutableRawPointer.self))
        st_set_indigo_trackpad_factory(unsafeBitCast(trackpadFactory, to: UnsafeMutableRawPointer.self))
        usesLegacyTouchTargets = dlsym(loadedFramework.handle, "IndigoHIDTargetForScreen") != nil
        framework = loadedFramework
    }

    func probe() throws {
        try load()

        logClass("SimulatorKit.SimDeviceLegacyHIDClient", selectors: [
            ("initWithDevice:error:", false),
            ("sendWithMessage:freeWhenDone:completionQueue:completion:", false),
        ])
    }

    private func logClass(_ className: String, selectors: [(String, Bool)]) {
        guard let cls = loader.classNamed(className) else {
            logger.warn("SimulatorKit class missing: \(className)")
            return
        }
        logger.info("SimulatorKit class found: \(className)")
        let selectorNames = ObjCRuntime.selectorNames(for: cls)
        logger.debug("\(className) selectors: \(selectorNames.prefix(40).joined(separator: ", "))")
        for (selector, isClassMethod) in selectors {
            if let encoding = ObjCRuntime.typeEncoding(for: cls, selector: selector, isClassMethod: isClassMethod) {
                logger.info("type_encoding \(className) \(selector) = \(encoding)")
            } else {
                logger.warn("type_encoding missing \(className) \(selector)")
            }
        }
    }
}
