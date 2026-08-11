import Foundation
import GlidexCore

enum CLICommand: Equatable {
    case help
    case list
    case tap(CGPoint)
    case digitizerTap(CGPoint)
    case drag(from: CGPoint, to: CGPoint, duration: TimeInterval)
    case liveDrag(from: CGPoint, to: CGPoint, duration: TimeInterval)
    case pinch(center: CGPoint, scale: Double, duration: TimeInterval)
    case probe
    case swiftProbe
    case multitouchProbe(duration: TimeInterval, mode: Int32, source: MultitouchProbeSource)
    case recordings(RecordingsCommand)
}

enum RecordingsCommand: Equatable {
    case list(directory: URL)
    case replay(file: URL, directory: URL, udid: String?, playbackRate: Double)
}

enum CLICommandParser {
    static func parse(_ arguments: [String]) throws -> CLICommand {
        guard arguments.count >= 2 else {
            throw GlidexError.usage(CLI.usage)
        }

        let command = arguments[1]
        switch command {
        case "help", "--help", "-h":
            var parser = ArgumentCursor(Array(arguments.dropFirst(2)))
            try parser.finish()
            return .help
        case "list":
            var parser = ArgumentCursor(Array(arguments.dropFirst(2)))
            try parser.finish()
            return .list
        case "tap":
            var parser = ArgumentCursor(Array(arguments.dropFirst(2)))
            let point = try parser.xyPoint(xFlag: "--x", yFlag: "--y")
            try parser.finish()
            return .tap(point)
        case "digitizer-tap":
            var parser = ArgumentCursor(Array(arguments.dropFirst(2)))
            let point = try parser.xyPoint(xFlag: "--x", yFlag: "--y")
            try parser.finish()
            return .digitizerTap(point)
        case "drag", "live-drag":
            var parser = ArgumentCursor(Array(arguments.dropFirst(2)))
            let from = try parser.point(for: "--from")
            let to = try parser.point(for: "--to")
            let duration = try parser.double(for: "--duration", defaultValue: 0.5)
            try GestureCommandValidation.validateGestureDuration(duration, label: "--duration")
            _ = try GestureCommandValidation.dragStepCount(from: from, to: to)
            try parser.finish()
            return command == "drag"
                ? .drag(from: from, to: to, duration: duration)
                : .liveDrag(from: from, to: to, duration: duration)
        case "pinch":
            var parser = ArgumentCursor(Array(arguments.dropFirst(2)))
            let center = try parser.point(for: "--center")
            let scale = try parser.double(for: "--scale", defaultValue: 1.2)
            let duration = try parser.double(for: "--duration", defaultValue: 0.5)
            try GestureCommandValidation.validateGestureDuration(duration, label: "--duration")
            _ = try GestureCommandValidation.pinchStepCount(scale: scale)
            try parser.finish()
            return .pinch(center: center, scale: scale, duration: duration)
        case "probe":
            var parser = ArgumentCursor(Array(arguments.dropFirst(2)))
            try parser.finish()
            return .probe
        case "swift-probe":
            var parser = ArgumentCursor(Array(arguments.dropFirst(2)))
            try parser.finish()
            return .swiftProbe
        case "multitouch-probe":
            var parser = ArgumentCursor(Array(arguments.dropFirst(2)))
            let duration = try parser.double(for: "--duration", defaultValue: 10)
            let mode = try parser.int32(for: "--mode", defaultValue: 0)
            let sourceValue = try parser.string(for: "--source", defaultValue: "default")
            guard let source = MultitouchProbeSource(rawValue: sourceValue) else {
                throw GlidexError.usage("expected --source to be list, default, or both")
            }
            try GestureCommandValidation.validateProbeDuration(duration, label: "--duration")
            try parser.finish()
            return .multitouchProbe(duration: duration, mode: mode, source: source)
        case "recordings":
            return try parseRecordings(arguments)
        default:
            throw GlidexError.usage("unknown command '\(command)'\n\n\(CLI.usage)")
        }
    }

    private static func parseRecordings(_ arguments: [String]) throws -> CLICommand {
        guard arguments.count >= 3 else {
            throw GlidexError.usage("missing recordings subcommand\n\n\(CLI.usage)")
        }

        var parser = ArgumentCursor(Array(arguments.dropFirst(3)))
        let directory = try parser.optionalString(for: "--directory")
            .map(directoryURL)
            ?? GestureRecordingStore.defaultDirectoryURL()

        switch arguments[2] {
        case "list":
            try parser.finish()
            return .recordings(.list(directory: directory))
        case "replay":
            let file = try parser.string(for: "--file")
            let udid = try parser.optionalString(for: "--udid")
            let playbackRate = try parser.double(for: "--rate", defaultValue: 1)
            guard playbackRate.isFinite, playbackRate > 0 else {
                throw GlidexError.usage("expected --rate to be a finite positive number")
            }
            try parser.finish()
            return .recordings(.replay(
                file: fileURL(file),
                directory: directory,
                udid: udid,
                playbackRate: playbackRate
            ))
        default:
            throw GlidexError.usage(
                "unknown recordings subcommand '\(arguments[2])'\n\n\(CLI.usage)"
            )
        }
    }

    private static func directoryURL(_ path: String) -> URL {
        URL(
            fileURLWithPath: NSString(string: path).expandingTildeInPath,
            isDirectory: true
        )
    }

    private static func fileURL(_ path: String) -> URL {
        URL(fileURLWithPath: NSString(string: path).expandingTildeInPath)
    }
}

private struct ArgumentCursor {
    private var args: [String]

    init(_ args: [String]) {
        self.args = args
    }

    mutating func double(for flag: String, defaultValue: Double? = nil) throws -> Double {
        guard let raw = try takeValue(for: flag, missingMessage: "expected numeric value for \(flag)") else {
            if let defaultValue { return defaultValue }
            throw GlidexError.usage("missing numeric value for \(flag)")
        }
        guard let value = Double(raw) else {
            throw GlidexError.usage("expected numeric value for \(flag)")
        }
        return value
    }

    mutating func int32(for flag: String, defaultValue: Int32? = nil) throws -> Int32 {
        guard let raw = try takeValue(for: flag, missingMessage: "expected integer value for \(flag)") else {
            if let defaultValue { return defaultValue }
            throw GlidexError.usage("missing integer value for \(flag)")
        }
        guard let value = Int32(raw) else {
            throw GlidexError.usage("expected integer value for \(flag)")
        }
        return value
    }

    mutating func string(for flag: String, defaultValue: String? = nil) throws -> String {
        guard let value = try takeValue(for: flag, missingMessage: "missing value for \(flag)") else {
            if let defaultValue { return defaultValue }
            throw GlidexError.usage("missing value for \(flag)")
        }
        return value
    }

    mutating func optionalString(for flag: String) throws -> String? {
        try takeValue(for: flag, missingMessage: "missing value for \(flag)")
    }

    mutating func point(for flag: String) throws -> CGPoint {
        let raw = try string(for: flag)
        let parts = raw.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let x = Double(parts[0]),
              let y = Double(parts[1]) else {
            throw GlidexError.usage("expected \(flag) in x,y form")
        }
        let point = CGPoint(x: x, y: y)
        try GestureCommandValidation.validatePoint(point, label: flag)
        return point
    }

    mutating func xyPoint(xFlag: String, yFlag: String) throws -> CGPoint {
        let point = CGPoint(
            x: try double(for: xFlag),
            y: try double(for: yFlag)
        )
        try GestureCommandValidation.validatePoint(point, label: "\(xFlag)/\(yFlag)")
        return point
    }

    mutating func finish() throws {
        guard let extra = args.first else { return }
        if extra.hasPrefix("-") {
            throw GlidexError.usage("unknown option '\(extra)'")
        }
        throw GlidexError.usage("unexpected argument '\(extra)'")
    }

    private mutating func takeValue(for flag: String, missingMessage: String) throws -> String? {
        let matches = args.indices.filter { args[$0] == flag }
        guard matches.count <= 1 else {
            throw GlidexError.usage("duplicate option '\(flag)'")
        }
        guard let index = matches.first else { return nil }
        guard index + 1 < args.count else {
            throw GlidexError.usage(missingMessage)
        }
        let value = args[index + 1]
        args.remove(at: index + 1)
        args.remove(at: index)
        return value
    }
}
