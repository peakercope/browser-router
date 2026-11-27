import Foundation
import Testing
@testable import RouterCore

/// Pins the 1.0.0 file format. Released users have files in this
/// format, so a change here must come with a migration step. This test fails
/// on purpose when the format changes.
@Suite("Configuration format freeze (v1, 1.0.0)")
struct ConfigurationFormatFreezeTests {
    static let howToFix = "The 1.0.0 config format changed: add a migration step and bump currentSchemaVersion, or document a new optional key"

    /// Every 1.0.0 key, each with a non-default value so a renamed key can't pass by
    /// falling back to its default; two rules; one unknown key. Embedded as a string so the
    /// test target needs no resources.
    static let golden = """
    {
      "fallbackBrowserIdentifier": "com.google.Chrome",
      "matchAncestorApplications": true,
      "routingEnabled": false,
      "rules": [
        {
          "id": "6F1C2D4E-1111-4222-8333-944455556666",
          "isEnabled": true,
          "sourceBundleIdentifier": "com.tinyspeck.slackmacgap",
          "targetBrowserIdentifier": "com.microsoft.edgemac"
        },
        {
          "id": "0A0B0C0D-2222-4333-8444-955566667777",
          "isEnabled": false,
          "sourceBundleIdentifier": "com.microsoft.VSCode",
          "targetBrowserIdentifier": "com.microsoft.edgemac"
        }
      ],
      "schemaVersion": 1,
      "showNotificationsOnRoutingErrors": false,
      "unknownFutureKey": "kept"
    }
    """

    static let goldenKeys: Set<String> = [
        "fallbackBrowserIdentifier", "matchAncestorApplications", "routingEnabled", "rules",
        "schemaVersion", "showNotificationsOnRoutingErrors",
    ]

    static let expected = AppConfiguration(
        schemaVersion: 1,
        routingEnabled: false,
        fallbackBrowserIdentifier: "com.google.Chrome",
        matchAncestorApplications: true,
        showNotificationsOnRoutingErrors: false,
        rules: [
            RoutingRule(
                id: UUID(uuidString: "6F1C2D4E-1111-4222-8333-944455556666")!,
                sourceBundleIdentifier: "com.tinyspeck.slackmacgap",
                targetBrowserIdentifier: "com.microsoft.edgemac", isEnabled: true),
            RoutingRule(
                id: UUID(uuidString: "0A0B0C0D-2222-4333-8444-955566667777")!,
                sourceBundleIdentifier: "com.microsoft.VSCode",
                targetBrowserIdentifier: "com.microsoft.edgemac", isEnabled: false),
        ])

    @Test func goldenFileLoadsToTheExpectedConfiguration() throws {
        let temp = TempConfigDirectory()
        try temp.write(Self.golden)
        let store = ConfigurationStore(fileURL: temp.fileURL)

        #expect(store.load() == .loaded, Comment(rawValue: Self.howToFix))
        #expect(store.configuration == Self.expected, Comment(rawValue: Self.howToFix))
    }

    @Test func encodedKeySetEqualsTheGoldenKeySet() throws {
        let data = try JSONEncoder().encode(Self.expected)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        #expect(Set(object.keys) == Self.goldenKeys, Comment(rawValue: Self.howToFix))
    }

    @Test func goldenFileRoundTripsWithTheSameKeysAndTheUnknownKey() throws {
        let temp = TempConfigDirectory()
        try temp.write(Self.golden)
        let store = ConfigurationStore(fileURL: temp.fileURL)
        store.load()
        try store.save(store.configuration)

        let saved = try temp.jsonObject()
        #expect(Set(saved.keys) == Self.goldenKeys.union(["unknownFutureKey"]), Comment(rawValue: Self.howToFix))
        #expect(saved["unknownFutureKey"] as? String == "kept")
        let reopened = ConfigurationStore(fileURL: temp.fileURL)
        #expect(reopened.load() == .loaded)
        #expect(reopened.configuration == Self.expected, Comment(rawValue: Self.howToFix))
    }
}
