import Foundation
import Testing
@testable import RouterCore

@Suite("ConfigurationStore")
struct ConfigurationStoreTests {
    @Test func loadsValidV1() throws {
        let temp = TempConfigDirectory()
        try temp.write(validV1)
        let store = ConfigurationStore(fileURL: temp.fileURL)

        #expect(store.load() == .loaded)
        #expect(store.isWritable)
        #expect(store.configuration.rules.count == 1)
        #expect(store.configuration.rules[0].id == UUID(uuidString: "6F1C2D4E-1111-4222-8333-944455556666"))
        #expect(store.configuration.rules[0].targetBrowserIdentifier == "com.microsoft.edgemac")
        #expect(try temp.read() == validV1)  // loading never rewrites a valid file
    }

    @Test func saveThenLoadRoundTrips() throws {
        let temp = TempConfigDirectory()
        let store = ConfigurationStore(fileURL: temp.fileURL)
        store.load()
        var config = AppConfiguration(
            routingEnabled: false, fallbackBrowserIdentifier: "com.google.Chrome", matchAncestorApplications: true,
            rules: [RoutingRule(sourceBundleIdentifier: "a.b", targetBrowserIdentifier: "c.d", isEnabled: false)])
        try store.save(config)

        let reopened = ConfigurationStore(fileURL: temp.fileURL)
        #expect(reopened.load() == .loaded)
        #expect(reopened.configuration == config)
        config.routingEnabled = true
        #expect(reopened.configuration != config)
    }

    @Test func savedFileIsPrettyPrintedWithSortedKeys() throws {
        let temp = TempConfigDirectory()
        let store = ConfigurationStore(fileURL: temp.fileURL)
        store.load()
        try store.save(.defaults)
        let text = try temp.read()
        #expect(text.contains("\n  \"fallbackBrowserIdentifier\" : \"com.apple.Safari\""))
        let keys = text.split(separator: "\n").filter { $0.hasPrefix("  \"") }.map { $0.split(separator: "\"")[1] }
        #expect(keys == keys.sorted())
    }

    @Test func missingFileWritesDefaultsInPrivateDirectory() throws {
        let temp = TempConfigDirectory()
        let store = ConfigurationStore(fileURL: temp.fileURL)

        #expect(store.load() == .createdDefaults)
        #expect(store.configuration == .defaults)
        #expect(store.isWritable)
        let object = try temp.jsonObject()
        #expect(object["schemaVersion"] as? Int == 1)
        #expect(object["fallbackBrowserIdentifier"] as? String == "com.apple.Safari")
        #expect(object["routingEnabled"] as? Bool == true)
        let attributes = try FileManager.default.attributesOfItem(atPath: temp.directory.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.int16Value == 0o700)
    }

    @Test func malformedJSONAtLaunchUsesDefaultsAndNeverOverwrites() throws {
        let temp = TempConfigDirectory()
        let broken = "{\n  \"rules\": [\n    { oops }\n  ]\n}"
        try temp.write(broken)
        let store = ConfigurationStore(fileURL: temp.fileURL)

        guard case let .malformed(message) = store.load() else {
            Issue.record("expected malformed, got \(store.status)"); return
        }
        #expect(message.contains("line 3"))
        #expect(store.configuration == .defaults)
        #expect(!store.isWritable)
        #expect(throws: ConfigurationStoreError.readOnly) { try store.save(.defaults) }
        #expect(try temp.read() == broken)
    }

    @Test func wrongValueTypeIsMalformed() throws {
        let temp = TempConfigDirectory()
        try temp.write(#"{"schemaVersion": 1, "rules": "not an array"}"#)
        let store = ConfigurationStore(fileURL: temp.fileURL)
        guard case .malformed = store.load() else { Issue.record("expected malformed"); return }
        #expect(!store.isWritable)
    }

    @Test func nonObjectTopLevelIsMalformed() throws {
        let temp = TempConfigDirectory()
        try temp.write("[1, 2, 3]")
        let store = ConfigurationStore(fileURL: temp.fileURL)
        guard case .malformed = store.load() else { Issue.record("expected malformed"); return }
    }

    @Test func malformedOnReloadKeepsLastGoodConfiguration() throws {
        let temp = TempConfigDirectory()
        try temp.write(validV1)
        let store = ConfigurationStore(fileURL: temp.fileURL)
        store.load()
        let good = store.configuration

        try temp.write("{ not json")
        guard case .malformed = store.load() else { Issue.record("expected malformed"); return }
        #expect(store.configuration == good)
        #expect(!store.isWritable)
        #expect(try temp.read() == "{ not json")

        // Fixing the file makes it writable again.
        try temp.write(validV1)
        #expect(store.load() == .loaded)
        #expect(store.isWritable)
    }

    @Test func newerSchemaIsReadOnly() throws {
        let temp = TempConfigDirectory()
        let future = #"{"schemaVersion": 7, "fallbackBrowserIdentifier": "com.google.Chrome", "futureKey": {"x": 1}, "rules": []}"#
        try temp.write(future)
        let store = ConfigurationStore(fileURL: temp.fileURL)

        #expect(store.load() == .newerVersion(7))
        #expect(store.configuration.fallbackBrowserIdentifier == "com.google.Chrome")
        #expect(!store.isWritable)
        #expect(throws: ConfigurationStoreError.readOnly) { try store.save(.defaults) }
        #expect(try temp.read() == future)
        #expect(store.status.message?.contains("newer version") == true)
    }

    // MARK: - schemaVersion without migration

    @Test func fileWithoutSchemaVersionLoadsAsCurrentWithoutBackupOrRewrite() throws {
        let temp = TempConfigDirectory()
        try temp.write(agentsV0Example)
        let store = ConfigurationStore(fileURL: temp.fileURL)

        #expect(store.load() == .loaded)
        #expect(store.isWritable)
        #expect(store.status.message == nil)
        let config = store.configuration
        #expect(config.schemaVersion == AppConfiguration.currentSchemaVersion)
        #expect(config.routingEnabled)
        #expect(!config.matchAncestorApplications)
        #expect(config.rules.map(\.sourceBundleIdentifier) == ["com.tinyspeck.slackmacgap", "com.microsoft.VSCode"])
        #expect(try temp.read() == agentsV0Example)  // loading never rewrites the file
        #expect(try temp.contents() == ["config.json"])  // no backup file
    }

    @Test func oldStyleFileKeepsLaunchAtLoginAsUnknownKeyAndNextUpdateWritesSchemaVersion() throws {
        let temp = TempConfigDirectory()
        try temp.write("""
        {"fallbackBrowserIdentifier": "com.apple.Safari", "launchAtLogin": true, "theme": "dark",
         "rules": [{"sourceBundleIdentifier": "a.b", "targetBrowserIdentifier": "c.d", "comment": "v0"}]}
        """)
        let store = ConfigurationStore(fileURL: temp.fileURL)
        #expect(store.load() == .loaded)
        try store.update { $0.routingEnabled = false }

        let object = try temp.jsonObject()
        #expect(object["schemaVersion"] as? Int == 1)
        #expect(object["launchAtLogin"] as? Bool == true)
        #expect(object["theme"] as? String == "dark")
        #expect((object["rules"] as? [[String: Any]])?.first?["comment"] as? String == "v0")
        #expect(object["routingEnabled"] as? Bool == false)
        #expect(try temp.contents() == ["config.json"])
    }

    @Test func olderIntegerSchemaVersionLoadsAsCurrent() throws {
        let temp = TempConfigDirectory()
        try temp.write(#"{"schemaVersion": 0, "fallbackBrowserIdentifier": "com.google.Chrome", "rules": []}"#)
        let store = ConfigurationStore(fileURL: temp.fileURL)

        #expect(store.load() == .loaded)
        #expect(store.configuration.schemaVersion == 1)
        #expect(store.configuration.fallbackBrowserIdentifier == "com.google.Chrome")
        try store.update { $0.routingEnabled = false }
        #expect(try temp.jsonObject()["schemaVersion"] as? Int == 1)
        #expect(try temp.contents() == ["config.json"])
    }

    @Test func schemaVersionOneAboveCurrentIsReadOnly() throws {
        let temp = TempConfigDirectory()
        let next = #"{"schemaVersion": 2, "rules": []}"#
        try temp.write(next)
        let store = ConfigurationStore(fileURL: temp.fileURL)

        #expect(store.load() == .newerVersion(2))
        #expect(!store.isWritable)
        #expect(try temp.read() == next)
    }

    @Test(arguments: [#""1""#, "1.5", "true", "null"])
    func nonIntegerSchemaVersionIsMalformed(_ value: String) throws {
        let temp = TempConfigDirectory()
        let text = #"{"schemaVersion": \#(value), "rules": []}"#
        try temp.write(text)
        let store = ConfigurationStore(fileURL: temp.fileURL)

        guard case let .malformed(message) = store.load() else {
            Issue.record("expected malformed, got \(store.status)"); return
        }
        #expect(message.contains("schemaVersion"))
        #expect(!store.isWritable)
        #expect(try temp.read() == text)
    }

    @Test func notificationSettingFalseRoundTripsThroughTheFile() throws {
        let temp = TempConfigDirectory()
        let store = ConfigurationStore(fileURL: temp.fileURL)
        store.load()
        try store.update { $0.showNotificationsOnRoutingErrors = false }

        #expect(try temp.jsonObject()["showNotificationsOnRoutingErrors"] as? Bool == false)
        let reopened = ConfigurationStore(fileURL: temp.fileURL)
        #expect(reopened.load() == .loaded)
        #expect(reopened.configuration.showNotificationsOnRoutingErrors == false)
    }

    @Test func atomicSaveLeavesNoPartialOrTemporaryFiles() throws {
        let temp = TempConfigDirectory()
        let store = ConfigurationStore(fileURL: temp.fileURL)
        store.load()
        for index in 0..<5 {
            try store.save(AppConfiguration(rules: [
                RoutingRule(sourceBundleIdentifier: "s\(index)", targetBrowserIdentifier: "t"),
            ]))
        }
        #expect(try temp.contents() == ["config.json"])
        #expect(ConfigurationStore(fileURL: temp.fileURL).load() == .loaded)
    }

    @Test func reloadIfChangedIgnoresOwnWrites() throws {
        let temp = TempConfigDirectory()
        let store = ConfigurationStore(fileURL: temp.fileURL)
        store.load()
        try store.save(AppConfiguration(routingEnabled: false))
        #expect(store.reloadIfChanged() == false)

        try temp.write(validV1)
        #expect(store.reloadIfChanged() == true)
        #expect(store.configuration.rules.count == 1)
        #expect(store.reloadIfChanged() == false)
    }

    @Test func fileRemovedAfterLoadIsRecreatedFromLastGoodConfiguration() throws {
        let temp = TempConfigDirectory()
        try temp.write(validV1)
        let store = ConfigurationStore(fileURL: temp.fileURL)
        store.load()
        try FileManager.default.removeItem(at: temp.fileURL)

        #expect(store.load() == .createdDefaults)
        #expect(store.configuration.rules.count == 1)  // rules not lost
        #expect(ConfigurationStore(fileURL: temp.fileURL).load() == .loaded)
    }

    // MARK: - update(_:) and unknown keys

    @Test func updateOnReadOnlyStoreThrowsAndLeavesFileUntouched() throws {
        let temp = TempConfigDirectory()
        try temp.write("{ not json")
        let store = ConfigurationStore(fileURL: temp.fileURL)
        store.load()

        #expect(throws: ConfigurationUpdateError<Never>.store(.readOnly)) {
            try store.update { $0.routingEnabled = false }
        }
        #expect(try temp.read() == "{ not json")
    }

    @Test func updateAppliesMutationOnTopOfExternalEdit() throws {
        let temp = TempConfigDirectory()
        let store = ConfigurationStore(fileURL: temp.fileURL)
        store.load()  // defaults, no rules

        try temp.write(validV1)  // hand edit not yet delivered by the watcher
        try store.update { $0.routingEnabled = false }

        let reopened = ConfigurationStore(fileURL: temp.fileURL)
        reopened.load()
        #expect(reopened.configuration.rules.count == 1)  // hand-added rule kept
        #expect(reopened.configuration.routingEnabled == false)
        #expect(store.configuration == reopened.configuration)
    }

    @Test func updateMutationErrorLeavesFileUntouched() throws {
        struct Refused: Error, Equatable {}
        let temp = TempConfigDirectory()
        try temp.write(validV1)
        let store = ConfigurationStore(fileURL: temp.fileURL)
        store.load()

        #expect(throws: ConfigurationUpdateError<Refused>.mutation(Refused())) {
            try store.update { (config: inout AppConfiguration) throws(Refused) in
                config.routingEnabled = false
                throw Refused()
            }
        }
        #expect(try temp.read() == validV1)
        #expect(store.configuration.routingEnabled == true)
    }

    @Test func unknownKeysSurviveLoadUpdateLoad() throws {
        let temp = TempConfigDirectory()
        try temp.write("""
        {
          "schemaVersion": 1,
          "note": "x",
          "rules": [
            {"id": "6F1C2D4E-1111-4222-8333-944455556666", "sourceBundleIdentifier": "a.b",
             "targetBrowserIdentifier": "c.d", "comment": "per-rule"}
          ]
        }
        """)
        let store = ConfigurationStore(fileURL: temp.fileURL)
        store.load()
        try store.update { $0.rules[0].isEnabled = false }

        let object = try temp.jsonObject()
        #expect(object["note"] as? String == "x")
        let rule = (object["rules"] as? [[String: Any]])?.first
        #expect(rule?["comment"] as? String == "per-rule")
        #expect(rule?["isEnabled"] as? Bool == false)
        #expect(ConfigurationStore(fileURL: temp.fileURL).load() == .loaded)
    }

    @Test func rulesWithoutIdKeepTheirKeysByPositionAndGetTheirIdWritten() throws {
        let temp = TempConfigDirectory()
        try temp.write("""
        {"schemaVersion": 1, "rules": [
          {"sourceBundleIdentifier": "a.b", "targetBrowserIdentifier": "t.t", "comment": "first"},
          {"sourceBundleIdentifier": "c.d", "targetBrowserIdentifier": "t.t", "comment": "second"}
        ]}
        """)
        let store = ConfigurationStore(fileURL: temp.fileURL)
        store.load()
        let ids = store.configuration.rules.map(\.id)
        try store.update { $0.routingEnabled = false }

        let rules = try temp.jsonObject()["rules"] as? [[String: Any]] ?? []
        #expect(rules.map { $0["comment"] as? String } == ["first", "second"])
        #expect(rules.compactMap { ($0["id"] as? String).flatMap(UUID.init) } == ids)
    }

    @Test func saveKeepsUnknownKeys() throws {
        let temp = TempConfigDirectory()
        try temp.write(#"{"schemaVersion": 1, "note": "x", "rules": []}"#)
        let store = ConfigurationStore(fileURL: temp.fileURL)
        store.load()
        try store.save(AppConfiguration(routingEnabled: false))
        #expect(try temp.jsonObject()["note"] as? String == "x")
    }

    @Test func updateDoesNotTriggerSelfReload() throws {
        let temp = TempConfigDirectory()
        try temp.write(#"{"schemaVersion": 1, "note": "x", "rules": []}"#)
        let store = ConfigurationStore(fileURL: temp.fileURL)
        store.load()
        try store.update { $0.routingEnabled = false }
        #expect(store.reloadIfChanged() == false)
    }

    @Test func defaultFileLocation() {
        let url = ConfigurationStore.defaultFileURL(home: URL(fileURLWithPath: "/Users/x"))
        #expect(url.path == "/Users/x/Library/Application Support/BrowserRouter/config.json")
    }
}

/// The migration cases, with an injected migrator (current 3, steps 1→2 and 2→3).
/// Production has no steps, so only these tests exercise the upgrade path.
@Suite("ConfigurationStore migration")
struct ConfigurationStoreMigrationTests {
    static let migrator = ConfigurationMigrator(currentVersion: 3, steps: [
        1: ConfigurationMigratorTests.appendingStep("1→2"),
        2: ConfigurationMigratorTests.appendingStep("2→3"),
    ])

    static let v2File = """
    {
      "schemaVersion": 2,
      "routingEnabled": false,
      "fallbackBrowserIdentifier": "com.google.Chrome",
      "futureKey": "kept",
      "rules": [
        {
          "id": "6F1C2D4E-1111-4222-8333-944455556666",
          "sourceBundleIdentifier": "com.tinyspeck.slackmacgap",
          "targetBrowserIdentifier": "com.microsoft.edgemac",
          "isEnabled": true
        }
      ]
    }
    """

    func backupText(_ temp: TempConfigDirectory, _ name: String) throws -> String {
        try String(decoding: Data(contentsOf: temp.directory.appendingPathComponent(name)), as: UTF8.self)
    }

    @Test func intermediateVersionIsMigratedBackedUpAndSaved() throws {
        let temp = TempConfigDirectory()
        try temp.write(Self.v2File)
        let store = ConfigurationStore(fileURL: temp.fileURL, migrator: Self.migrator)

        #expect(store.load() == .migrated(from: 2))
        #expect(store.isWritable)
        #expect(store.configuration.schemaVersion == 3)
        #expect(store.configuration.routingEnabled == false)
        #expect(store.configuration.rules.count == 1)
        #expect(try backupText(temp, "config.v2.backup.json") == Self.v2File)  // original bytes
        let saved = try temp.jsonObject()
        #expect(saved["schemaVersion"] as? Int == 3)
        #expect(saved["trail"] as? [String] == ["2→3"])  // only the remaining step ran
        #expect(saved["futureKey"] as? String == "kept")
        #expect(try temp.contents() == ["config.json", "config.v2.backup.json"])
    }

    @Test func migratedStatusHasTheBackupMessage() {
        #expect(ConfigurationStore.Status.migrated(from: 2).message
            == "Configuration upgraded from v2. The old file was saved as config.v2.backup.json.")
    }

    @Test func anExistingBackupIsNeverOverwritten() throws {
        let temp = TempConfigDirectory()
        try temp.write(Self.v2File)
        try Data("older backup".utf8).write(to: temp.directory.appendingPathComponent("config.v2.backup.json"))
        try Data("older backup 2".utf8).write(to: temp.directory.appendingPathComponent("config.v2.backup-2.json"))
        let store = ConfigurationStore(fileURL: temp.fileURL, migrator: Self.migrator)

        #expect(store.load() == .migrated(from: 2))
        #expect(try backupText(temp, "config.v2.backup.json") == "older backup")
        #expect(try backupText(temp, "config.v2.backup-2.json") == "older backup 2")
        #expect(try backupText(temp, "config.v2.backup-3.json") == Self.v2File)
    }

    @Test func aReloadAfterTheMigratedSaveDoesNotMigrateAgain() throws {
        let temp = TempConfigDirectory()
        try temp.write(Self.v2File)
        let store = ConfigurationStore(fileURL: temp.fileURL, migrator: Self.migrator)
        store.load()

        #expect(store.reloadIfChanged() == false)  // the migrated save is a self-write
        let reopened = ConfigurationStore(fileURL: temp.fileURL, migrator: Self.migrator)
        #expect(reopened.load() == .loaded)
        #expect(try temp.jsonObject()["trail"] as? [String] == ["2→3"])
        #expect(try temp.contents() == ["config.json", "config.v2.backup.json"])
    }

    @Test func aMissingStepLeavesTheFileUntouchedAndReadOnly() throws {
        let temp = TempConfigDirectory()
        try temp.write(Self.v2File)
        let gap = ConfigurationMigrator(currentVersion: 3, steps: [1: ConfigurationMigratorTests.appendingStep("1→2")])
        let store = ConfigurationStore(fileURL: temp.fileURL, migrator: gap)

        #expect(store.load() == .malformed("No upgrade path from v2"))
        #expect(!store.isWritable)
        #expect(try temp.read() == Self.v2File)
        #expect(try temp.contents() == ["config.json"])
    }

    @Test func aThrowingStepLeavesTheFileUntouchedAndReadOnly() throws {
        struct Boom: Error, CustomStringConvertible { var description: String { "bad rules" } }
        let temp = TempConfigDirectory()
        try temp.write(Self.v2File)
        let failing = ConfigurationMigrator(currentVersion: 3, steps: [2: { _ in throw Boom() }])
        let store = ConfigurationStore(fileURL: temp.fileURL, migrator: failing)

        #expect(store.load() == .malformed("Upgrade from v2 failed: bad rules"))
        #expect(!store.isWritable)
        #expect(try temp.read() == Self.v2File)
        #expect(try temp.contents() == ["config.json"])
    }

    @Test func aFailedBackupLeavesTheFileUntouchedAndUsesTheMigratedConfigurationReadOnly() throws {
        let temp = TempConfigDirectory()
        try temp.write(Self.v2File)
        let fileManager = FileManager.default
        try fileManager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: temp.directory.path)
        defer { try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: temp.directory.path) }
        let store = ConfigurationStore(fileURL: temp.fileURL, migrator: Self.migrator)

        let status = store.load()
        guard case let .ioError(detail) = status else {
            Issue.record("expected .ioError, got \(status)")
            return
        }
        #expect(detail.hasPrefix("Couldn't back up the configuration before upgrading: "))
        #expect(!store.isWritable)
        #expect(store.configuration.schemaVersion == 3)
        #expect(store.configuration.routingEnabled == false)
        #expect(try temp.read() == Self.v2File)
        #expect(try temp.contents() == ["config.json"])
    }

    @Test(arguments: [
        (#"{"rules": []}"#, ConfigurationStore.Status.loaded),
        (#"{"schemaVersion": 0, "rules": []}"#, .loaded),
        (#"{"schemaVersion": 1, "rules": []}"#, .loaded),
        (#"{"schemaVersion": 3, "rules": []}"#, .loaded),
        (#"{"schemaVersion": 4, "rules": []}"#, .newerVersion(4)),
        (#"{"schemaVersion": "2", "rules": []}"#, .malformed("schemaVersion must be an integer")),
    ])
    func otherVersionsAreNotRewrittenOnLoad(json: String, expected: ConfigurationStore.Status) throws {
        let temp = TempConfigDirectory()
        try temp.write(json)
        let store = ConfigurationStore(fileURL: temp.fileURL, migrator: Self.migrator)

        #expect(store.load() == expected)
        #expect(try temp.read() == json)  // never rewritten on load
        #expect(try temp.contents() == ["config.json"])  // no backup
    }
}
