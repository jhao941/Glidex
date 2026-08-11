import Foundation
import Testing
@testable import GlidexCore

@Suite("Gesture recording store", .serialized)
struct GestureRecordingStoreTests {
    @Test("saves atomically and loads newest recordings first")
    func saveAndList() throws {
        let directory = try temporaryDirectory(named: "save-and-list")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GestureRecordingStore(directoryURL: directory)

        let older = recording(name: "Pinch / Rotate", date: Date(timeIntervalSince1970: 100))
        let newer = recording(name: "Direct Touch", date: Date(timeIntervalSince1970: 200))
        let newerStored = try store.save(newer)
        let olderStored = try store.save(older)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 10_000)],
            ofItemAtPath: olderStored.url.path
        )

        #expect(olderStored.url.lastPathComponent.hasSuffix("-Pinch-Rotate.json"))
        #expect(newerStored.url.lastPathComponent.hasSuffix("-Direct-Touch.json"))
        #expect(try store.recordings().map(\.recording) == [newer, older])
        #expect(try store.latest()?.recording == newer)
    }

    @Test("availability agrees with the full scan without decoding everything")
    func hasRecordingsMatchesScan() throws {
        let directory = try temporaryDirectory(named: "has-recordings")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GestureRecordingStore(directoryURL: directory)

        // Missing directory, then empty, then populated — the three states the menu sees.
        #expect(try store.hasRecordings() == false)
        try store.prepareDirectory()
        #expect(try store.hasRecordings() == false)
        #expect(try store.latest() == nil)

        _ = try store.save(recording(name: "Swipe", date: Date(timeIntervalSince1970: 100)))
        #expect(try store.hasRecordings())
        #expect(try store.latest() != nil)
    }

    @Test("undecodable files do not count as available recordings")
    func hasRecordingsIgnoresGarbage() throws {
        let directory = try temporaryDirectory(named: "has-recordings-garbage")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GestureRecordingStore(directoryURL: directory)
        try store.prepareDirectory()
        try Data("not a recording".utf8).write(
            to: directory.appendingPathComponent("broken.json")
        )

        #expect(try store.hasRecordings() == false)
        #expect(try store.latest() == nil)

        _ = try store.save(recording(name: "Swipe", date: Date(timeIntervalSince1970: 100)))
        #expect(try store.hasRecordings())
    }

    @Test("equal recording dates use a stable filename tiebreaker")
    func latestTiebreaker() throws {
        let directory = try temporaryDirectory(named: "latest-tiebreaker")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GestureRecordingStore(directoryURL: directory)
        let date = Date(timeIntervalSince1970: 250)
        let alphabeticallyFirst = recording(name: "Alpha", date: date)
        let alphabeticallyLast = recording(name: "Zulu", date: date)

        _ = try store.save(alphabeticallyLast)
        _ = try store.save(alphabeticallyFirst)

        #expect(
            try store.recordings().map(\.recording)
                == [alphabeticallyLast, alphabeticallyFirst]
        )
        #expect(try store.latest()?.recording == alphabeticallyLast)
    }

    @Test("duplicate filenames receive a stable numeric suffix")
    func duplicateNames() throws {
        let directory = try temporaryDirectory(named: "duplicate-names")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GestureRecordingStore(directoryURL: directory)
        let value = recording(name: "Tap", date: Date(timeIntervalSince1970: 100))

        let first = try store.save(value)
        let second = try store.save(value)

        #expect(first.url != second.url)
        #expect(second.url.deletingPathExtension().lastPathComponent.hasSuffix("-2"))
    }

    @Test("concurrent saves from distinct stores never overwrite")
    func concurrentSavesAcrossStores() async throws {
        let directory = try temporaryDirectory(named: "concurrent-saves")
        defer { try? FileManager.default.removeItem(at: directory) }
        let saveCount = 24
        let date = Date(timeIntervalSince1970: 150)
        let values = (0..<saveCount).map { index in
            recording(
                name: "Concurrent",
                date: date,
                sourceScreenWidth: Double(index + 1)
            )
        }
        let gate = AsyncStartGate(participantCount: saveCount)

        let outcomes = await withTaskGroup(
            of: ConcurrentSaveOutcome.self,
            returning: [ConcurrentSaveOutcome].self
        ) { group in
            for value in values {
                group.addTask {
                    await gate.wait()
                    do {
                        // Each task owns a separate Store instance so this also covers
                        // same-directory coordination beyond an instance-local lock.
                        let store = GestureRecordingStore(directoryURL: directory)
                        return .success(try store.save(value))
                    } catch {
                        return .failure(String(describing: error))
                    }
                }
            }

            var collected: [ConcurrentSaveOutcome] = []
            for await outcome in group {
                collected.append(outcome)
            }
            return collected
        }

        let failures = outcomes.compactMap { outcome -> String? in
            guard case let .failure(message) = outcome else { return nil }
            return message
        }
        let stored = outcomes.compactMap { outcome -> StoredGestureRecording? in
            guard case let .success(value) = outcome else { return nil }
            return value
        }
        #expect(failures.isEmpty)
        #expect(stored.count == saveCount)
        #expect(Set(stored.map(\.url)).count == saveCount)

        let loaded = try GestureRecordingStore(directoryURL: directory).recordings()
        #expect(loaded.count == saveCount)
        #expect(
            Set(loaded.map(\.recording.sourceScreen.width))
                == Set(values.map(\.sourceScreen.width))
        )
        let visibleFiles = try FileManager.default
            .contentsOfDirectory(atPath: directory.path)
            .filter { !$0.hasPrefix(".") }
        #expect(visibleFiles.count == saveCount)
        #expect(visibleFiles.allSatisfy { $0.hasSuffix(".json") })
    }

    @Test("concurrent rename and delete are linearized across stores")
    func concurrentRenameAndDelete() async throws {
        let directory = try temporaryDirectory(named: "concurrent-rename-delete")
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = try GestureRecordingStore(directoryURL: directory).save(
            recording(name: "Original", date: Date(timeIntervalSince1970: 175))
        )
        let gate = AsyncStartGate(participantCount: 2)

        let outcomes = await withTaskGroup(
            of: ConcurrentMutationOutcome.self,
            returning: [ConcurrentMutationOutcome].self
        ) { group in
            group.addTask {
                await gate.wait()
                do {
                    _ = try GestureRecordingStore(directoryURL: directory)
                        .rename(original, to: "Renamed")
                    return .renamed
                } catch GestureRecordingStoreError.staleRecordingReference {
                    return .stale
                } catch {
                    return .failure(String(describing: error))
                }
            }
            group.addTask {
                await gate.wait()
                do {
                    try GestureRecordingStore(directoryURL: directory).delete(original)
                    return .deleted
                } catch GestureRecordingStoreError.staleRecordingReference {
                    return .stale
                } catch {
                    return .failure(String(describing: error))
                }
            }

            var collected: [ConcurrentMutationOutcome] = []
            for await outcome in group {
                collected.append(outcome)
            }
            return collected
        }

        #expect(outcomes.filter(\.isSuccess).count == 1)
        #expect(outcomes.filter { $0 == .stale }.count == 1)
        #expect(outcomes.allSatisfy { !$0.isFailure })
        let recordings = try GestureRecordingStore(directoryURL: directory).recordings()
        if outcomes.contains(.renamed) {
            #expect(recordings.map(\.recording.name) == ["Renamed"])
        } else {
            #expect(recordings.isEmpty)
        }
    }

    @Test("missing recording directory is an empty library")
    func missingDirectory() throws {
        let root = try temporaryDirectory(named: "missing-directory")
        let directory = root.appendingPathComponent("missing")
        let store = GestureRecordingStore(directoryURL: directory)
        #expect(try store.recordings().isEmpty)
        #expect(try store.latest() == nil)
        try store.prepareDirectory()
        #expect(FileManager.default.fileExists(atPath: directory.path))
        try? FileManager.default.removeItem(at: root)
    }

    @Test("loads a compatible recording from an arbitrary JSON path")
    func loadExternalRecording() throws {
        let directory = try temporaryDirectory(named: "load-external")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = GestureRecordingStore(directoryURL: directory.appendingPathComponent("library"))
        let expected = recording(name: "Shared Gesture", date: Date(timeIntervalSince1970: 300))
        let externalURL = directory.appendingPathComponent("shared.json")
        try GestureRecordingCodec.encode(expected).write(to: externalURL, options: .atomic)

        let loaded = try store.load(from: externalURL)
        #expect(loaded.url == externalURL)
        #expect(loaded.recording == expected)
    }

    @Test("renames and deletes recordings")
    func renameAndDelete() throws {
        let directory = try temporaryDirectory(named: "rename-and-delete")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GestureRecordingStore(directoryURL: directory)
        let original = try store.save(recording(name: "Original", date: Date(timeIntervalSince1970: 400)))

        let renamed = try store.rename(original, to: "Daily Login")

        #expect(renamed.recording.name == "Daily Login")
        #expect(renamed.url.lastPathComponent.contains("Daily-Login"))
        #expect(!FileManager.default.fileExists(atPath: original.url.path))
        let recordings = try store.recordings()
        #expect(recordings.map(\.recording) == [renamed.recording])
        #expect(recordings.first?.url.standardizedFileURL.path == renamed.url.standardizedFileURL.path)

        try store.delete(renamed)
        #expect(try store.recordings().isEmpty)
    }

    @Test("destructive operations reject recordings outside the library")
    func rejectsOutsideRecordings() throws {
        let root = try temporaryDirectory(named: "outside-recordings")
        defer { try? FileManager.default.removeItem(at: root) }
        let library = root.appendingPathComponent("library", isDirectory: true)
        let store = GestureRecordingStore(directoryURL: library)
        let value = recording(name: "External", date: Date(timeIntervalSince1970: 450))
        let encoded = try GestureRecordingCodec.encode(value)

        let deleteURL = root.appendingPathComponent("delete.json")
        try encoded.write(to: deleteURL, options: .atomic)
        let forged = StoredGestureRecording(url: deleteURL, recording: value)
        #expect(throws: GestureRecordingStoreError.recordingOutsideStore) {
            try store.delete(forged)
        }
        #expect(try Data(contentsOf: deleteURL) == encoded)

        let renameURL = root.appendingPathComponent("rename.json")
        try encoded.write(to: renameURL, options: .atomic)
        let loadedExternal = try store.load(from: renameURL)
        #expect(throws: GestureRecordingStoreError.recordingOutsideStore) {
            try store.rename(loadedExternal, to: "Must Not Move")
        }
        #expect(try Data(contentsOf: renameURL) == encoded)

        try store.prepareDirectory()
        let forgedInsideURL = library.appendingPathComponent("forged.json")
        try encoded.write(to: forgedInsideURL, options: .atomic)
        let forgedInside = StoredGestureRecording(url: forgedInsideURL, recording: value)
        #expect(throws: GestureRecordingStoreError.invalidRecordingReference) {
            try store.delete(forgedInside)
        }
        #expect(try Data(contentsOf: forgedInsideURL) == encoded)
        try FileManager.default.removeItem(at: forgedInsideURL)
        #expect(try store.recordings().isEmpty)
    }

    @Test("stale handles cannot delete or rename a replacement at the same URL")
    func rejectsStaleURLReuse() throws {
        let directory = try temporaryDirectory(named: "stale-url-reuse")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GestureRecordingStore(directoryURL: directory)
        let originalValue = recording(
            name: "Reused",
            date: Date(timeIntervalSince1970: 460),
            sourceScreenWidth: 100
        )
        let replacementValue = recording(
            name: "Reused",
            date: Date(timeIntervalSince1970: 460),
            sourceScreenWidth: 200
        )
        let stale = try store.save(originalValue)
        try store.delete(stale)
        try GestureRecordingCodec.encode(replacementValue).write(
            to: stale.url,
            options: .atomic
        )

        #expect(throws: GestureRecordingStoreError.staleRecordingReference) {
            try store.delete(stale)
        }
        #expect(try store.load(from: stale.url).recording == replacementValue)

        #expect(throws: GestureRecordingStoreError.staleRecordingReference) {
            try store.rename(stale, to: "Must Not Replace")
        }
        #expect(try store.load(from: stale.url).recording == replacementValue)
        #expect(try store.recordings().map(\.recording) == [replacementValue])
    }

    @Test("imports and exports validated recordings")
    func importAndExport() throws {
        let directory = try temporaryDirectory(named: "import-and-export")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = GestureRecordingStore(directoryURL: directory.appendingPathComponent("library"))
        let value = recording(name: "Portable", date: Date(timeIntervalSince1970: 500))
        let source = directory.appendingPathComponent("source.json")
        try GestureRecordingCodec.encode(value).write(to: source)

        let imported = try store.importRecording(from: source)
        let exported = directory.appendingPathComponent("exported.json")
        try store.export(imported, to: exported)

        #expect(
            imported.url.deletingLastPathComponent().standardizedFileURL.path
                == store.directoryURL.standardizedFileURL.path
        )
        #expect(try GestureRecordingCodec.decode(Data(contentsOf: exported)) == value)
    }

    @Test("export cannot replace a file owned by the recording library")
    func exportRejectsLibraryDestination() throws {
        let directory = try temporaryDirectory(named: "export-library-destination")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GestureRecordingStore(directoryURL: directory)
        let stored = try store.save(recording(
            name: "Protected",
            date: Date(timeIntervalSince1970: 510)
        ))
        let originalData = try Data(contentsOf: stored.url)

        #expect(throws: GestureRecordingStoreError.exportDestinationInsideStore) {
            try store.export(stored, to: stored.url)
        }
        #expect(try Data(contentsOf: stored.url) == originalData)
        try store.delete(stored)
    }

    @Test("catalog isolates malformed and oversized files from valid recordings")
    func catalogIsolatesInvalidFiles() throws {
        let directory = try temporaryDirectory(named: "catalog-isolation")
        defer { try? FileManager.default.removeItem(at: directory) }
        let limits = limits(maximumEncodedByteCount: 2_048)
        let store = GestureRecordingStore(directoryURL: directory, limits: limits)
        let validValue = recording(
            name: "Valid",
            date: Date(timeIntervalSince1970: 550)
        )
        let valid = try store.save(validValue)
        let corruptURL = directory.appendingPathComponent("corrupt.json")
        try Data("{".utf8).write(to: corruptURL)
        let oversizedURL = directory.appendingPathComponent("oversized.json")
        try Data(repeating: 0x20, count: limits.maximumEncodedByteCount + 1)
            .write(to: oversizedURL)

        let catalog = try store.scan()
        let issueReasons = Dictionary(uniqueKeysWithValues: catalog.issues.map {
            ($0.url.lastPathComponent, $0.reason)
        })

        #expect(catalog.recordings == [valid])
        #expect(catalog.issues.map(\.url) == [corruptURL, oversizedURL])
        #expect(issueReasons["corrupt.json"]?.isEmpty == false)
        #expect(issueReasons["oversized.json"]?.contains("encodedDataLimitExceeded") == true)
        #expect(issueReasons["oversized.json"]?.contains("2048") == true)
        #expect(try store.recordings() == [valid])
        #expect(try store.latest() == valid)
        #expect(FileManager.default.fileExists(atPath: corruptURL.path))
        #expect(FileManager.default.fileExists(atPath: oversizedURL.path))
    }

    @Test("explicit load is strict at the encoded byte boundary")
    func strictLoadByteBoundary() throws {
        let root = try temporaryDirectory(named: "strict-load-byte-boundary")
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("source.json")
        let value = recording(name: "Boundary", date: Date(timeIntervalSince1970: 560))
        let data = try GestureRecordingCodec.encode(value)
        try data.write(to: sourceURL)

        let exactStore = GestureRecordingStore(
            directoryURL: root.appendingPathComponent("exact-library"),
            limits: limits(maximumEncodedByteCount: data.count)
        )
        #expect(try exactStore.load(from: sourceURL).recording == value)
        let corruptURL = root.appendingPathComponent("corrupt.json")
        try Data("{".utf8).write(to: corruptURL)
        #expect(throws: DecodingError.self) {
            try exactStore.load(from: corruptURL)
        }

        let rejectingStore = GestureRecordingStore(
            directoryURL: root.appendingPathComponent("rejecting-library"),
            limits: limits(maximumEncodedByteCount: data.count - 1)
        )
        #expect(
            throws: GestureRecordingError.encodedDataLimitExceeded(
                maximumBytes: data.count - 1
            )
        ) {
            try rejectingStore.load(from: sourceURL)
        }
        #expect(throws: GestureRecordingError.encodedDataLimitExceeded(maximumBytes: 8)) {
            try GestureRecordingStore(
                directoryURL: root.appendingPathComponent("oversized-library"),
                limits: limits(maximumEncodedByteCount: 8)
            ).importRecording(from: sourceURL)
        }
        #expect(
            !FileManager.default.fileExists(
                atPath: root.appendingPathComponent("oversized-library").path
            )
        )
    }

    @Test("save never publishes data that exceeds the configured byte budget")
    func saveByteBoundary() throws {
        let root = try temporaryDirectory(named: "save-byte-boundary")
        defer { try? FileManager.default.removeItem(at: root) }
        let value = recording(name: "Boundary", date: Date(timeIntervalSince1970: 570))
        let data = try GestureRecordingCodec.encode(value)
        let acceptedDirectory = root.appendingPathComponent("accepted", isDirectory: true)
        let acceptedStore = GestureRecordingStore(
            directoryURL: acceptedDirectory,
            limits: limits(maximumEncodedByteCount: data.count)
        )
        let accepted = try acceptedStore.save(value)
        #expect(try Data(contentsOf: accepted.url).count == data.count)

        let rejectedDirectory = root.appendingPathComponent("rejected", isDirectory: true)
        let rejectedStore = GestureRecordingStore(
            directoryURL: rejectedDirectory,
            limits: limits(maximumEncodedByteCount: data.count - 1)
        )
        #expect(
            throws: GestureRecordingError.encodedDataLimitExceeded(
                maximumBytes: data.count - 1
            )
        ) {
            try rejectedStore.save(value)
        }
        let rejectedFiles = try FileManager.default.contentsOfDirectory(
            at: rejectedDirectory,
            includingPropertiesForKeys: nil
        )
        #expect(rejectedFiles.isEmpty)
    }

    private func temporaryDirectory(named name: String) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "GlidexRecordingStoreTests-\(ProcessInfo.processInfo.processIdentifier)",
                isDirectory: true
            )
        let directory = root.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func recording(
        name: String,
        date: Date,
        sourceScreenWidth: Double = 100
    ) -> GestureRecording {
        GestureRecording(
            name: name,
            recordedAt: date,
            sourceScreen: RecordingScreen(width: sourceScreenWidth, height: 200),
            events: []
        )
    }

    private func limits(maximumEncodedByteCount: Int) -> GestureRecordingLimits {
        GestureRecordingLimits(
            maximumEncodedByteCount: maximumEncodedByteCount,
            maximumEventCount: 100_000,
            maximumDirectTouchContactCount: 10,
            maximumGestureContactCount: 2
        )
    }
}

private enum ConcurrentSaveOutcome: Sendable {
    case success(StoredGestureRecording)
    case failure(String)
}

private enum ConcurrentMutationOutcome: Equatable, Sendable {
    case renamed
    case deleted
    case stale
    case failure(String)

    var isSuccess: Bool { self == .renamed || self == .deleted }

    var isFailure: Bool {
        if case .failure = self { true } else { false }
    }
}

private actor AsyncStartGate {
    private let participantCount: Int
    private var arrivalCount = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(participantCount: Int) {
        self.participantCount = participantCount
    }

    func wait() async {
        arrivalCount += 1
        if arrivalCount == participantCount {
            let waiters = self.waiters
            self.waiters.removeAll()
            for waiter in waiters {
                waiter.resume()
            }
            return
        }

        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }
}
