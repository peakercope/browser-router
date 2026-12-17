import Foundation
import Testing
@testable import RouterCore

/// Pins the 1.1.0 file format (v2), and that the 1.0.0 format (v1) migrates to it. Released
/// users have files in these formats, so a change here must come with a migration step. These
/// tests fail on purpose when the format changes.
@Suite("Configuration format freeze (v2, 1.1.0)")
struct ConfigurationFormatFreezeTests {
    static let howToFix = "The 1.1.0 config format changed: add a migration step and bump currentSchemaVersion, or document a new optional key"

    /// Every 1.1.0 key, each with a non-default value so a renamed key can't pass by
    /// falling back to its default; rules for an app and a site, for a site (enabled and not), and
    /// for an app (enabled and not), with Any conditions left out; one unknown key. Embedded as a
    /// string so the test target needs no resources.
    static let golden = """
    {
      "fallbackBrowserIdentifier": "com.google.Chrome",
      "matchAncestorApplications": true,
      "routingEnabled": false,
      "routingRules": [
        {
          "domain": "github.com",
          "id": "2C4E6A8B-4444-4555-8666-B77788889999",
          "isEnabled": true,
          "sourceBundleIdentifier": "com.tinyspeck.slackmacgap",
          "targetBrowserIdentifier": "com.google.Chrome"
        },
        {
          "domain": "meet.google.com",
          "id": "8D3F4C1E-2B7A-4E7B-9C51-1F0A6B2E9D10",
          "isEnabled": true,
          "targetBrowserIdentifier": "com.google.Chrome"
        },
        {
          "domain": "example.com",
          "id": "1B2C3D4E-3333-4444-8555-A66677778888",
          "isEnabled": false,
          "targetBrowserIdentifier": "org.mozilla.firefox"
        },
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
      "schemaVersion": 2,
      "showNotificationsOnRoutingErrors": false,
      "unknownFutureKey": "kept"
    }
    """

    static let goldenKeys: Set<String> = [
        "fallbackBrowserIdentifier", "matchAncestorApplications", "routingEnabled", "routingRules",
        "schemaVersion", "showNotificationsOnRoutingErrors",
    ]

    /// The two rules of the 1.0.0 golden file.
    static let appRules = [
        Rule(
            id: UUID(uuidString: "6F1C2D4E-1111-4222-8333-944455556666")!,
            sourceBundleIdentifier: "com.tinyspeck.slackmacgap",
            targetBrowserIdentifier: "com.microsoft.edgemac", isEnabled: true),
        Rule(
            id: UUID(uuidString: "0A0B0C0D-2222-4333-8444-955566667777")!,
            sourceBundleIdentifier: "com.microsoft.VSCode",
            targetBrowserIdentifier: "com.microsoft.edgemac", isEnabled: false),
    ]

    static let expected = AppConfiguration(
        schemaVersion: 2,
        routingEnabled: false,
        fallbackBrowserIdentifier: "com.google.Chrome",
        matchAncestorApplications: true,
        showNotificationsOnRoutingErrors: false,
        routingRules: [
            Rule(
                id: UUID(uuidString: "2C4E6A8B-4444-4555-8666-B77788889999")!,
                sourceBundleIdentifier: "com.tinyspeck.slackmacgap", domain: "github.com",
                targetBrowserIdentifier: "com.google.Chrome", isEnabled: true),
            Rule(
                id: UUID(uuidString: "8D3F4C1E-2B7A-4E7B-9C51-1F0A6B2E9D10")!,
                domain: "meet.google.com", targetBrowserIdentifier: "com.google.Chrome", isEnabled: true),
            Rule(
                id: UUID(uuidString: "1B2C3D4E-3333-4444-8555-A66677778888")!,
                domain: "example.com", targetBrowserIdentifier: "org.mozilla.firefox", isEnabled: false),
        ] + appRules)

    /// The 1.0.0 golden file, unchanged from the 1.0.0 format-freeze test.
    static let goldenV1 = """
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

    /// What the 1.0.0 golden file becomes: the same settings, and its rules in `routingRules`.
    static let expectedFromV1 = AppConfiguration(
        schemaVersion: 2,
        routingEnabled: false,
        fallbackBrowserIdentifier: "com.google.Chrome",
        matchAncestorApplications: true,
        showNotificationsOnRoutingErrors: false,
        routingRules: appRules)

    static func goldenObject() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(golden.utf8)) as? [String: Any] ?? [:]
    }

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
        // Each rule is written back with exactly its golden keys: Any conditions stay left out.
        #expect((saved["routingRules"] as? NSArray) == (try Self.goldenObject()["routingRules"] as? NSArray),
                Comment(rawValue: Self.howToFix))
        let reopened = ConfigurationStore(fileURL: temp.fileURL)
        #expect(reopened.load() == .loaded)
        #expect(reopened.configuration == Self.expected, Comment(rawValue: Self.howToFix))
    }

    @Test func v1GoldenFileMigratesToTheExpectedV2Configuration() throws {
        let temp = TempConfigDirectory()
        try temp.write(Self.goldenV1)
        let store = ConfigurationStore(fileURL: temp.fileURL)

        #expect(store.load() == .migrated(from: 1), Comment(rawValue: Self.howToFix))
        #expect(store.configuration == Self.expectedFromV1, Comment(rawValue: Self.howToFix))
        let saved = try temp.jsonObject()
        #expect(Set(saved.keys) == Self.goldenKeys.union(["unknownFutureKey"]), Comment(rawValue: Self.howToFix))
        #expect(saved["unknownFutureKey"] as? String == "kept")
        let reopened = ConfigurationStore(fileURL: temp.fileURL)
        #expect(reopened.load() == .loaded)
        #expect(reopened.configuration == Self.expectedFromV1, Comment(rawValue: Self.howToFix))
    }
}
