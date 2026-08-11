import Foundation
import Testing

@Suite("Localization catalog")
struct LocalizationCatalogTests {
    @Test("Simplified Chinese covers every static capture localization key")
    func simplifiedChineseCompleteness() throws {
        let keys = try captureLocalizationKeys()
        let catalog = try simplifiedChineseCatalog()
        let missing = keys.subtracting(catalog.keys)

        #expect(
            missing.isEmpty,
            "Missing zh-Hans localization keys: \(missing.sorted().joined(separator: ", "))"
        )
    }

    @Test("Simplified Chinese preserves object placeholder counts")
    func simplifiedChinesePlaceholderParity() throws {
        let keys = try captureLocalizationKeys()
        let catalog = try simplifiedChineseCatalog()
        let mismatches = keys.compactMap { key -> String? in
            guard let translation = catalog[key] else { return nil }
            let sourceCount = objectPlaceholderCount(in: key)
            let translationCount = objectPlaceholderCount(in: translation)
            guard sourceCount != translationCount else { return nil }
            return "\(key): source=\(sourceCount), zh-Hans=\(translationCount)"
        }

        #expect(
            mismatches.isEmpty,
            "Mismatched %@ placeholders: \(mismatches.sorted().joined(separator: "; "))"
        )
    }

    private func captureLocalizationKeys() throws -> Set<String> {
        let sourceDirectory = repositoryRoot.appendingPathComponent("Sources/GlidexCapture")
        let enumerator = try #require(FileManager.default.enumerator(
            at: sourceDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ))
        let sourceURLs = enumerator.compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" }
        let expression = try NSRegularExpression(
            pattern: #"L10n\.text\(\s*"((?:\\.|[^"\\])*)""#
        )
        var keys: Set<String> = []

        for sourceURL in sourceURLs {
            let source = try String(contentsOf: sourceURL, encoding: .utf8)
            let matches = expression.matches(
                in: source,
                range: NSRange(source.startIndex..., in: source)
            )
            for match in matches {
                let range = try #require(Range(match.range(at: 1), in: source))
                let key = String(source[range])
                #expect(!key.contains("\\"), "Localization scanner does not silently decode escaped keys: \(key)")
                keys.insert(key)
            }
        }

        return keys
    }

    private func simplifiedChineseCatalog() throws -> [String: String] {
        let url = repositoryRoot
            .appendingPathComponent("Resources/Localization/zh-Hans.lproj/Localizable.strings")
        let data = try Data(contentsOf: url)
        var format = PropertyListSerialization.PropertyListFormat.openStep
        let propertyList = try PropertyListSerialization.propertyList(
            from: data,
            options: [],
            format: &format
        )
        return try #require(propertyList as? [String: String])
    }

    private func objectPlaceholderCount(in text: String) -> Int {
        let expression = try! NSRegularExpression(pattern: #"(?<!%)%(?:\d+\$)?@"#)
        return expression.numberOfMatches(
            in: text,
            range: NSRange(text.startIndex..., in: text)
        )
    }

    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}
