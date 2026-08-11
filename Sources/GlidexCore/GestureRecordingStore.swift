import Darwin
import Foundation

public struct StoredGestureRecording: Equatable, Sendable {
    public let url: URL
    public let recording: GestureRecording
    fileprivate let fileIdentity: GestureRecordingFileIdentity?

    /// Creates a portable value. Only values loaded or saved by a store can be renamed or deleted.
    public init(url: URL, recording: GestureRecording) {
        self.url = url
        self.recording = recording
        self.fileIdentity = nil
    }

    fileprivate init(
        url: URL,
        recording: GestureRecording,
        fileIdentity: GestureRecordingFileIdentity
    ) {
        self.url = url
        self.recording = recording
        self.fileIdentity = fileIdentity
    }

    public static func == (lhs: StoredGestureRecording, rhs: StoredGestureRecording) -> Bool {
        // File identity is a mutation capability, not part of public value semantics.
        lhs.url == rhs.url && lhs.recording == rhs.recording
    }
}

package struct GestureRecordingCatalogIssue: Equatable, Sendable {
    package let url: URL
    package let reason: String
}

package struct GestureRecordingCatalog: Equatable, Sendable {
    package let recordings: [StoredGestureRecording]
    package let issues: [GestureRecordingCatalogIssue]
}

public final class GestureRecordingStore {
    public let directoryURL: URL

    private let fileManager: FileManager
    private let limits: GestureRecordingLimits

    public init(directoryURL: URL, fileManager: FileManager = .default) {
        self.directoryURL = directoryURL
        self.fileManager = fileManager
        self.limits = .standard
    }

    package init(
        directoryURL: URL,
        fileManager: FileManager = .default,
        limits: GestureRecordingLimits
    ) {
        self.directoryURL = directoryURL
        self.fileManager = fileManager
        self.limits = limits
    }

    public static func defaultDirectoryURL(fileManager: FileManager = .default) throws -> URL {
        guard let applicationSupport = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            throw GestureRecordingStoreError.applicationSupportUnavailable
        }
        return applicationSupport
            .appendingPathComponent("Glidex", isDirectory: true)
            .appendingPathComponent("Recordings", isDirectory: true)
    }

    @discardableResult
    public func save(_ recording: GestureRecording) throws -> StoredGestureRecording {
        try prepareDirectory()
        let data = try GestureRecordingCodec.encode(recording, limits: limits)
        return try withMutationLock {
            try publish(data, recording: recording)
        }
    }

    public func recordings() throws -> [StoredGestureRecording] {
        try scan().recordings
    }

    /// Whether at least one recording in the directory decodes.
    ///
    /// Menus ask this every time automation returns to idle, and the answer is a single
    /// bit, so it stops at the first success instead of decoding the whole directory the
    /// way `scan` has to.
    public func hasRecordings() throws -> Bool {
        try recordingURLs().contains { (try? loadRecording(from: $0)) != nil }
    }

    package func scan() throws -> GestureRecordingCatalog {
        var recordings: [StoredGestureRecording] = []
        var issues: [GestureRecordingCatalogIssue] = []
        for url in try recordingURLs() {
            do {
                recordings.append(try loadRecording(from: url))
            } catch {
                issues.append(GestureRecordingCatalogIssue(
                    url: url,
                    reason: String(describing: error)
                ))
            }
        }
        recordings.sort {
            if $0.recording.recordedAt != $1.recording.recordedAt {
                return $0.recording.recordedAt > $1.recording.recordedAt
            }
            return $0.url.lastPathComponent > $1.url.lastPathComponent
        }
        issues.sort { $0.url.lastPathComponent < $1.url.lastPathComponent }
        return GestureRecordingCatalog(recordings: recordings, issues: issues)
    }

    public func latest() throws -> StoredGestureRecording? {
        try scan().recordings.first
    }

    /// Direct `.json` children, rebuilt from the directory URL so a name from the
    /// enumerator cannot point outside the store.
    private func recordingURLs() throws -> [URL] {
        guard fileManager.fileExists(atPath: directoryURL.path) else { return [] }
        return try fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        .filter { $0.pathExtension.lowercased() == "json" }
        .map { directoryURL.appendingPathComponent($0.lastPathComponent) }
    }

    public func load(from url: URL) throws -> StoredGestureRecording {
        try loadRecording(from: url)
    }

    @discardableResult
    public func importRecording(from url: URL) throws -> StoredGestureRecording {
        let loaded = try loadRecording(from: url)
        return try save(loaded.recording)
    }

    @discardableResult
    public func rename(_ stored: StoredGestureRecording, to name: String) throws -> StoredGestureRecording {
        let renamed = stored.recording.renamed(name)
        guard renamed.name != stored.recording.name else { return stored }
        try validateDestructiveReference(stored)
        try prepareDirectory()
        let data = try GestureRecordingCodec.encode(renamed, limits: limits)
        return try withMutationLock {
            try validateDestructiveReference(stored)
            let replacement = try publish(data, recording: renamed)
            do {
                try validateDestructiveReference(stored)
                guard replacement.url.standardizedFileURL != stored.url.standardizedFileURL else {
                    throw GestureRecordingStoreError.staleRecordingReference
                }
                try fileManager.removeItem(at: stored.url)
                return replacement
            } catch {
                removeIfCurrent(replacement)
                throw error
            }
        }
    }

    public func delete(_ stored: StoredGestureRecording) throws {
        try validateDestructiveReference(stored)
        try withMutationLock {
            try validateDestructiveReference(stored)
            try fileManager.removeItem(at: stored.url)
        }
    }

    public func export(_ stored: StoredGestureRecording, to url: URL) throws {
        guard !isDirectStoreChild(url) else {
            throw GestureRecordingStoreError.exportDestinationInsideStore
        }
        let data = try GestureRecordingCodec.encode(stored.recording, limits: limits)
        try data.write(to: url, options: .atomic)
    }

    public func prepareDirectory() throws {
        try fileManager.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true
        )
    }

    private func publish(
        _ data: Data,
        recording: GestureRecording
    ) throws -> StoredGestureRecording {
        let stagingURL = directoryURL
            .appendingPathComponent(".glidex-recording-\(UUID().uuidString)")
            .appendingPathExtension("tmp")
        try data.write(to: stagingURL, options: .atomic)
        defer { try? fileManager.removeItem(at: stagingURL) }
        let stagingIdentity = try fileIdentity(at: stagingURL)

        let timestamp = filenameTimestamp(for: recording.recordedAt)
        let baseName = "\(timestamp)-\(sanitized(recording.name))"
        var suffix: Int? = nil
        // Names collide only within one recording's second, so the bound is generous. It
        // exists so a directory that rejects every candidate fails instead of spinning.
        for _ in 0..<Self.maximumNameCollisions {
            let filename = suffix.map { "\(baseName)-\($0)" } ?? baseName
            let candidate = directoryURL
                .appendingPathComponent(filename)
                .appendingPathExtension("json")
            do {
                try moveWithoutReplacing(stagingURL, to: candidate)
                return StoredGestureRecording(
                    url: candidate,
                    recording: recording,
                    fileIdentity: stagingIdentity
                )
            } catch let error as POSIXError where error.code == .EEXIST {
                suffix = (suffix ?? 1) + 1
            }
        }
        throw GestureRecordingStoreError.recordingNameUnavailable
    }

    private static let maximumNameCollisions = 1_000

    private func withMutationLock<Result>(
        operation: () throws -> Result
    ) throws -> Result {
        // A shared advisory lock keeps identity checks and path mutations atomic across Store instances.
        let canonicalDirectory = directoryURL.standardizedFileURL.resolvingSymlinksInPath()
        let lockURL = canonicalDirectory.appendingPathComponent(".glidex-recordings.lock")
        let opened: (descriptor: Int32, errorCode: Int32) =
            lockURL.withUnsafeFileSystemRepresentation { path in
                guard let path else { return (-1, EINVAL) }
                let descriptor = Darwin.open(
                    path,
                    O_CREAT | O_RDWR | O_CLOEXEC,
                    mode_t(S_IRUSR | S_IWUSR)
                )
                return (descriptor, descriptor >= 0 ? 0 : errno)
            }
        guard opened.descriptor >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: opened.errorCode) ?? .EIO)
        }
        defer { Darwin.close(opened.descriptor) }

        while flock(opened.descriptor, LOCK_EX) != 0 {
            guard errno == EINTR else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
        defer { _ = flock(opened.descriptor, LOCK_UN) }
        return try operation()
    }

    private func moveWithoutReplacing(_ source: URL, to destination: URL) throws {
        let outcome: (result: Int32, errorCode: Int32) = source.withUnsafeFileSystemRepresentation { sourcePath in
            destination.withUnsafeFileSystemRepresentation { destinationPath in
                guard let sourcePath, let destinationPath else {
                    return (-1, EINVAL)
                }
                let result = Darwin.renameatx_np(
                    AT_FDCWD,
                    sourcePath,
                    AT_FDCWD,
                    destinationPath,
                    UInt32(RENAME_EXCL)
                )
                return (result, result == 0 ? 0 : errno)
            }
        }
        guard outcome.result == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: outcome.errorCode) ?? .EIO)
        }
    }

    private func loadRecording(from url: URL) throws -> StoredGestureRecording {
        let loaded = try readBoundedData(from: url)
        return StoredGestureRecording(
            url: url,
            recording: try GestureRecordingCodec.decode(loaded.data, limits: limits),
            fileIdentity: loaded.identity
        )
    }

    private func readBoundedData(
        from url: URL
    ) throws -> (data: Data, identity: GestureRecordingFileIdentity) {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey])
        guard values.isRegularFile == true else {
            throw GestureRecordingStoreError.recordingFileIsNotRegular
        }

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let metadata = try fileMetadata(for: handle, url: url)
        guard metadata.byteCount <= limits.maximumEncodedByteCount else {
            throw GestureRecordingError.encodedDataLimitExceeded(
                maximumBytes: limits.maximumEncodedByteCount
            )
        }

        var data = Data()
        data.reserveCapacity(metadata.byteCount)
        while data.count < limits.maximumEncodedByteCount {
            let remaining = limits.maximumEncodedByteCount - data.count
            guard let chunk = try handle.read(upToCount: min(64 * 1_024, remaining)),
                  !chunk.isEmpty else { break }
            data.append(chunk)
        }
        if data.count == limits.maximumEncodedByteCount,
           let extraByte = try handle.read(upToCount: 1),
           !extraByte.isEmpty {
            throw GestureRecordingError.encodedDataLimitExceeded(
                maximumBytes: limits.maximumEncodedByteCount
            )
        }
        return (data, metadata.identity)
    }

    private func validateDestructiveReference(_ stored: StoredGestureRecording) throws {
        let root = directoryURL.standardizedFileURL.resolvingSymlinksInPath()
        let candidate = stored.url.standardizedFileURL.resolvingSymlinksInPath()
        guard candidate.deletingLastPathComponent() == root,
              candidate.pathExtension.lowercased() == "json" else {
            throw GestureRecordingStoreError.recordingOutsideStore
        }
        guard let expectedIdentity = stored.fileIdentity else {
            throw GestureRecordingStoreError.invalidRecordingReference
        }
        guard (try? fileIdentity(at: stored.url)) == expectedIdentity else {
            throw GestureRecordingStoreError.staleRecordingReference
        }
    }

    private func isDirectStoreChild(_ url: URL) -> Bool {
        let root = directoryURL.standardizedFileURL.resolvingSymlinksInPath()
        let candidateParent = url
            .deletingLastPathComponent()
            .standardizedFileURL
            .resolvingSymlinksInPath()
        return candidateParent == root
    }

    private func removeIfCurrent(_ stored: StoredGestureRecording) {
        guard (try? validateDestructiveReference(stored)) != nil else { return }
        try? fileManager.removeItem(at: stored.url)
    }

    private func fileIdentity(at url: URL) throws -> GestureRecordingFileIdentity {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try fileMetadata(for: handle, url: url).identity
    }

    private func fileMetadata(
        for handle: FileHandle,
        url: URL
    ) throws -> (identity: GestureRecordingFileIdentity, byteCount: Int) {
        var status = Darwin.stat()
        guard Darwin.fstat(handle.fileDescriptor, &status) == 0 else {
            throw NSError(
                domain: NSPOSIXErrorDomain,
                code: Int(errno),
                userInfo: [NSFilePathErrorKey: url.path]
            )
        }
        guard (status.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              status.st_size >= 0,
              status.st_size <= off_t(Int.max) else {
            throw GestureRecordingStoreError.recordingFileIsNotRegular
        }
        return (
            GestureRecordingFileIdentity(
                deviceID: UInt64(bitPattern: Int64(status.st_dev)),
                inode: UInt64(status.st_ino),
                generation: UInt64(status.st_gen)
            ),
            Int(status.st_size)
        )
    }

    private func sanitized(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let components = name
            .components(separatedBy: allowed.inverted)
            .filter { !$0.isEmpty }
        return components.joined(separator: "-").prefix(80).description.nonEmpty ?? "recording"
    }

    private func filenameTimestamp(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }
}

public enum GestureRecordingStoreError: Error, Equatable, Sendable {
    case applicationSupportUnavailable
    case recordingFileIsNotRegular
    case recordingOutsideStore
    case exportDestinationInsideStore
    case invalidRecordingReference
    case staleRecordingReference
    case recordingNameUnavailable
}

private struct GestureRecordingFileIdentity: Equatable, Sendable {
    let deviceID: UInt64
    let inode: UInt64
    let generation: UInt64
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
