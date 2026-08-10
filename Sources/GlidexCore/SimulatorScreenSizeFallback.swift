import CoreGraphics

enum SimulatorScreenSizeFallback {
    private static let deviceTypeNamespace = "com.apple.CoreSimulator.SimDeviceType."
    private static let defaultPointSize = CGSize(width: 393, height: 852)

    static func pointSize(forDeviceTypeIdentifier identifier: String) -> CGSize {
        let model = identifier.hasPrefix(deviceTypeNamespace)
            ? String(identifier.dropFirst(deviceTypeNamespace.count))
            : identifier

        // Exact model matching prevents names such as Pro Max from being claimed by Pro.
        switch model {
        case "iPhone-17-Pro-Max", "iPhone-16-Pro-Max":
            return CGSize(width: 440, height: 956)
        case "iPhone-17-Pro", "iPhone-16-Pro":
            return CGSize(width: 402, height: 874)
        case "iPhone-17", "iPhone-16":
            return CGSize(width: 393, height: 852)
        case "iPhone-12-mini":
            return CGSize(width: 375, height: 812)
        default:
            return defaultPointSize
        }
    }
}
