import Foundation
import Testing
@testable import GlidexCapture

@Suite("Diagnostics exporter")
struct DiagnosticsExporterTests {
    @Test("creates a diagnostics archive through the shared process runner")
    func createsArchive() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("GlidexDiagnosticsExporterTests-\(UUID().uuidString)")
        let archiveURL = temporaryDirectory.appendingPathComponent("diagnostics.zip")
        try FileManager.default.createDirectory(
            at: temporaryDirectory,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try DiagnosticsExporter.export(
            report: "diagnostics report",
            compatibility: CompatibilitySelfCheck(
                generatedAt: Date(timeIntervalSince1970: 0),
                overallStatus: .compatible,
                checks: []
            ),
            recentLogs: ["first", "second"],
            to: archiveURL
        )

        let attributes = try FileManager.default.attributesOfItem(atPath: archiveURL.path)
        let fileSize = try #require(attributes[.size] as? NSNumber)
        #expect(fileSize.intValue > 0)
    }

    @Test("maps a ditto failure to the existing Cocoa error contract")
    func mapsArchiveFailure() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("GlidexDiagnosticsExporterTests-\(UUID().uuidString)")
        let blockingFile = temporaryDirectory.appendingPathComponent("not-a-directory")
        let archiveURL = blockingFile.appendingPathComponent("diagnostics.zip")
        try FileManager.default.createDirectory(
            at: temporaryDirectory,
            withIntermediateDirectories: true
        )
        try Data("file".utf8).write(to: blockingFile)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        do {
            try DiagnosticsExporter.export(
                report: "diagnostics report",
                compatibility: CompatibilitySelfCheck(
                    generatedAt: Date(timeIntervalSince1970: 0),
                    overallStatus: .compatible,
                    checks: []
                ),
                recentLogs: [],
                to: archiveURL
            )
            Issue.record("expected ditto to reject an archive below a regular file")
        } catch {
            let cocoaError = error as NSError
            #expect(cocoaError.domain == NSCocoaErrorDomain)
            #expect(cocoaError.code == CocoaError.fileWriteUnknown.rawValue)
            #expect(!cocoaError.localizedDescription.isEmpty)
        }
    }
}
