import Foundation
import Testing
@testable import RouterCore

@Suite("ConfigurationStore")
struct ConfigurationStoreTests {
    @Test func loadsValidV2() throws {
        let temp = TempConfigDirectory()
        try temp.write(validV2)
        let store = ConfigurationStore(fileURL: temp.fileURL)

        #expect(store.load() == .loaded)
        #expect(store.isWritable)
        #expect(store.configuration.routingRules.count == 2)
        #expect(store.configuration.routingRules[0].id == UUID(uuidString: "6F1C2D4E-1111-4222-8333-944455556666"))
        #expect(store.configuration.routingRules[0].targetBrowserIdentifier == "com.microsoft.edgemac")
        #expect(store.configuration.routingRules.map(\.domain) == [nil, "meet.google.com"])
        #expect(try temp.read() == validV2)  // loading never rewrites a valid file
        #expect(try temp.contents() == ["config.json"])  // no backup
    }

    @Test func v1FileIsMigratedToV2WithAByteIdenticalBackup() throws {
        let temp = TempConfigDirectory()
        try temp.write(validV1)
        let store = ConfigurationStore(fileURL: temp.fileURL)

        #expect(store.load() == .migrated(from: 1))
        #expect(store.isWritable)
        #expect(store.configuration.schemaVersion == 2)
        #expect(store.configuration.routingRules.count == 1)
        #expect(store.configuration.routingRules[0].domain == nil)
        #expect(store.configuration.routingRules[0].id == UUID(uuidString: "6F1C2D4E-1111-4222-8333-944455556666"))
        let backup = try Data(contentsOf: temp.directory.appendingPathComponent("config.v1.backup.json"))
        #expect(backup == Data(validV1.utf8))
        let saved = try temp.jsonObject()
        #expect(saved["schemaVersion"] as? Int == 2)
        let routingRules = saved["routingRules"] as? [[String: Any]]
        #expect(routingRules?.map { $0["id"] as? String } == ["6F1C2D4E-1111-4222-8333-944455556666"])
        #expect(routingRules?.first?["sourceBundleIdentifier"] as? String == "com.tinyspeck.slackmacgap")
        #expect(saved["rules"] == nil)
        #expect(saved["domainRules"] == nil)
        #expect(try temp.contents() == ["config.json", "config.v1.backup.json"])
        #expect(ConfigurationStore(fileURL: temp.fileURL).load() == .loaded)  // migrates only once
    }

    @Test func saveThenLoadRoundTrips() throws {
        let temp = TempConfigDirectory()
        let store = ConfigurationStore(fileURL: temp.fileURL)
        store.load()
        var config = AppConfiguration(
            routingEnabled: false, fallbackBrowserIdentifier: "com.google.Chrome", matchAncestorApplications: true,
            rules: [Rule(sourceBundleIdentifier: "a.b", targetBrowserIdentifier: "c.d", isEnabled: false)])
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
        #expect(object["schemaVersion"] as? Int == 2)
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
        try temp.write(#"{"schemaVersion": 2, "routingRules": "not an array"}"#)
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
        try temp.write(validV2)
        let store = ConfigurationStore(fileURL: temp.fileURL)
        store.load()
        let good = store.configuration

        try temp.write("{ not json")
        guard case .malformed = store.load() else { Issue.record("expected malformed"); return }
        #expect(store.configuration == good)
        #expect(!store.isWritable)
        #expect(try temp.read() == "{ not json")

        // Fixing the file makes it writable again.
        try temp.write(validV2)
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

    // MARK: - Files without schemaVersion

    @Test func fileWithoutSchemaVersionWithRulesIsMigratedAsV1() throws {
        let temp = TempConfigDirectory()
        try temp.write(agentsV0Example)
        let store = ConfigurationStore(fileURL: temp.fileURL)

        #expect(store.load() == .migrated(from: 1))
        #expect(store.isWritable)
        let config = store.configuration
        #expect(config.schemaVersion == AppConfiguration.currentSchemaVersion)
        #expect(config.routingEnabled)
        #expect(!config.matchAncestorApplications)
        #expect(config.routingRules.map(\.sourceBundleIdentifier) == ["com.tinyspeck.slackmacgap", "com.microsoft.VSCode"])
        let backup = try Data(contentsOf: temp.directory.appendingPathComponent("config.v1.backup.json"))
        #expect(backup == Data(agentsV0Example.utf8))
        // The decoded ids are written into the moved rules, by position.
        let saved = try temp.jsonObject()
        let ids = (saved["routingRules"] as? [[String: Any]])?.compactMap { ($0["id"] as? String).flatMap(UUID.init) }
        #expect(ids == config.routingRules.map(\.id))
        #expect(saved["rules"] == nil)
        #expect(try temp.contents() == ["config.json", "config.v1.backup.json"])
    }

    @Test func fileWithoutSchemaVersionAndWithoutRulesLoadsAsCurrentWithoutBackupOrRewrite() throws {
        let temp = TempConfigDirectory()
        let text = """
        {"fallbackBrowserIdentifier": "com.google.Chrome",
         "routingRules": [{"domain": "a.com", "targetBrowserIdentifier": "b"}]}
        """
        try temp.write(text)
        let store = ConfigurationStore(fileURL: temp.fileURL)

        #expect(store.load() == .loaded)
        #expect(store.isWritable)
        #expect(store.status.message == nil)
        #expect(store.configuration.schemaVersion == AppConfiguration.currentSchemaVersion)
        #expect(store.configuration.fallbackBrowserIdentifier == "com.google.Chrome")
        #expect(store.configuration.routingRules.map(\.domain) == ["a.com"])
        #expect(try temp.read() == text)  // loading never rewrites the file
        #expect(try temp.contents() == ["config.json"])  // no backup file
    }

    @Test func oldStyleFileKeepsUnknownKeysThroughTheMigration() throws {
        let temp = TempConfigDirectory()
        try temp.write("""
        {"fallbackBrowserIdentifier": "com.apple.Safari", "launchAtLogin": true, "theme": "dark",
         "rules": [{"sourceBundleIdentifier": "a.b", "targetBrowserIdentifier": "c.d", "comment": "v0"}]}
        """)
        let store = ConfigurationStore(fileURL: temp.fileURL)
        #expect(store.load() == .migrated(from: 1))
        try store.update { $0.routingEnabled = false }

        let object = try temp.jsonObject()
        #expect(object["schemaVersion"] as? Int == 2)
        #expect(object["launchAtLogin"] as? Bool == true)
        #expect(object["theme"] as? String == "dark")
        #expect((object["routingRules"] as? [[String: Any]])?.first?["comment"] as? String == "v0")
        #expect(object["routingEnabled"] as? Bool == false)
        #expect(try temp.contents() == ["config.json", "config.v1.backup.json"])
    }

    /// Every load case, with the production migrator.
    @Test(arguments: [
        (#"{"rules": []}"#, ConfigurationStore.Status.migrated(from: 1)),  // missing, with `rules`: v1
        (#"{"routingRules": []}"#, .loaded),  // missing, without `rules`: current
        (#"{}"#, .loaded),
        (#"{"schemaVersion": 0, "rules": []}"#, .migrated(from: 1)),
        (#"{"schemaVersion": 1, "rules": []}"#, .migrated(from: 1)),
        (#"{"schemaVersion": 1}"#, .migrated(from: 1)),
        (#"{"schemaVersion": 2, "routingRules": []}"#, .loaded),
        (#"{"schemaVersion": 2, "rules": []}"#, .loaded),  // a v2 file's `rules` is an unknown key
        (#"{"schemaVersion": 3, "routingRules": []}"#, .newerVersion(3)),
        (#"{"schemaVersion": 1, "rules": "none"}"#, .malformed("Upgrade from v1 failed: rules is not a list")),
        (#"{"schemaVersion": "2"}"#, .malformed("schemaVersion must be an integer")),
    ])
    func everyLoadCaseWithTheProductionMigrator(json: String, expected: ConfigurationStore.Status) throws {
        let temp = TempConfigDirectory()
        try temp.write(json)
        #expect(ConfigurationStore(fileURL: temp.fileURL).load() == expected)
        let backedUp = try temp.contents().contains("config.v1.backup.json")
        #expect(backedUp == (expected == .migrated(from: 1)))
    }

    @Test func anUnreadableFileIsAnIOError() throws {
        let temp = TempConfigDirectory()
        try temp.write(validV2)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: temp.fileURL.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temp.fileURL.path) }
        let store = ConfigurationStore(fileURL: temp.fileURL)

        guard case .ioError = store.load() else { Issue.record("expected .ioError, got \(store.status)"); return }
        #expect(!store.isWritable)
    }

    @Test func olderIntegerSchemaVersionIsMigratedAsV1() throws {
        let temp = TempConfigDirectory()
        let v0File = #"{"schemaVersion": 0, "fallbackBrowserIdentifier": "com.google.Chrome", "rules": []}"#
        try temp.write(v0File)
        let store = ConfigurationStore(fileURL: temp.fileURL)

        #expect(store.load() == .migrated(from: 1))
        #expect(store.configuration.schemaVersion == 2)
        #expect(store.configuration.fallbackBrowserIdentifier == "com.google.Chrome")
        #expect(try temp.jsonObject()["schemaVersion"] as? Int == 2)
        let backup = try Data(contentsOf: temp.directory.appendingPathComponent("config.v1.backup.json"))
        #expect(backup == Data(v0File.utf8))
        #expect(try temp.contents() == ["config.json", "config.v1.backup.json"])
    }

    @Test func schemaVersionOneAboveCurrentIsReadOnly() throws {
        let temp = TempConfigDirectory()
        let next = #"{"schemaVersion": 3, "rules": []}"#
        try temp.write(next)
        let store = ConfigurationStore(fileURL: temp.fileURL)

        #expect(store.load() == .newerVersion(3))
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
                Rule(sourceBundleIdentifier: "s\(index)", targetBrowserIdentifier: "t"),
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

        try temp.write(validV2)
        #expect(store.reloadIfChanged() == true)
        #expect(store.configuration.routingRules.count == 2)
        #expect(store.reloadIfChanged() == false)
    }

    @Test func fileRemovedAfterLoadIsRecreatedFromLastGoodConfiguration() throws {
        let temp = TempConfigDirectory()
        try temp.write(validV2)
        let store = ConfigurationStore(fileURL: temp.fileURL)
        store.load()
        try FileManager.default.removeItem(at: temp.fileURL)

        #expect(store.load() == .createdDefaults)
        #expect(store.configuration.routingRules.count == 2)  // rules not lost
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

        try temp.write(validV2)  // hand edit not yet delivered by the watcher
        try store.update { $0.routingEnabled = false }

        let reopened = ConfigurationStore(fileURL: temp.fileURL)
        reopened.load()
        #expect(reopened.configuration.routingRules.count == 2)  // hand-added rules kept
        #expect(reopened.configuration.routingEnabled == false)
        #expect(store.configuration == reopened.configuration)
    }

    @Test func updateMutationErrorLeavesFileUntouched() throws {
        struct Refused: Error, Equatable {}
        let temp = TempConfigDirectory()
        try temp.write(validV2)
        let store = ConfigurationStore(fileURL: temp.fileURL)
        store.load()

        #expect(throws: ConfigurationUpdateError<Refused>.mutation(Refused())) {
            try store.update { (config: inout AppConfiguration) throws(Refused) in
                config.routingEnabled = false
                throw Refused()
            }
        }
        #expect(try temp.read() == validV2)
        #expect(store.configuration.routingEnabled == true)
    }

    @Test func unknownKeysSurviveLoadUpdateLoad() throws {
        let temp = TempConfigDirectory()
        try temp.write("""
        {
          "schemaVersion": 2,
          "note": "x",
          "routingRules": [
            {"id": "6F1C2D4E-1111-4222-8333-944455556666", "sourceBundleIdentifier": "a.b",
             "targetBrowserIdentifier": "c.d", "comment": "per-rule"}
          ]
        }
        """)
        let store = ConfigurationStore(fileURL: temp.fileURL)
        store.load()
        try store.update { $0.routingRules[0].isEnabled = false }

        let object = try temp.jsonObject()
        #expect(object["note"] as? String == "x")
        let rule = (object["routingRules"] as? [[String: Any]])?.first
        #expect(rule?["comment"] as? String == "per-rule")
        #expect(rule?["isEnabled"] as? Bool == false)
        #expect(ConfigurationStore(fileURL: temp.fileURL).load() == .loaded)
    }

    @Test func rulesWithoutIdKeepTheirKeysByPositionAndGetTheirIdWritten() throws {
        let temp = TempConfigDirectory()
        try temp.write("""
        {"schemaVersion": 2, "routingRules": [
          {"sourceBundleIdentifier": "a.b", "targetBrowserIdentifier": "t.t", "comment": "first"},
          {"domain": "a.com", "targetBrowserIdentifier": "t.t", "comment": "second"},
          {"sourceBundleIdentifier": "c.d", "domain": "c.com", "targetBrowserIdentifier": "t.t", "comment": "third"}
        ]}
        """)
        let store = ConfigurationStore(fileURL: temp.fileURL)
        store.load()
        let ids = store.configuration.routingRules.map(\.id)
        try store.update { $0.routingEnabled = false }

        let rules = try temp.jsonObject()["routingRules"] as? [[String: Any]] ?? []
        #expect(rules.map { $0["comment"] as? String } == ["first", "second", "third"])
        #expect(rules.compactMap { ($0["id"] as? String).flatMap(UUID.init) } == ids)
    }

    @Test func unknownKeysSurviveAnUpdateOfARuleWithASite() throws {
        let temp = TempConfigDirectory()
        try temp.write("""
        {
          "schemaVersion": 2,
          "routingRules": [
            {"id": "6F1C2D4E-1111-4222-8333-944455556666", "sourceBundleIdentifier": "a.b", "domain": "a.com",
             "targetBrowserIdentifier": "c.d", "comment": "app-and-site"},
            {"id": "8D3F4C1E-2B7A-4E7B-9C51-1F0A6B2E9D10", "domain": "meet.google.com",
             "targetBrowserIdentifier": "com.google.Chrome", "comment": "site"}
          ]
        }
        """)
        let store = ConfigurationStore(fileURL: temp.fileURL)
        store.load()
        try store.update { $0.routingRules[1].isEnabled = false }

        let rules = try temp.jsonObject()["routingRules"] as? [[String: Any]] ?? []
        #expect(rules.map { $0["comment"] as? String } == ["app-and-site", "site"])
        #expect(rules.map { $0["isEnabled"] as? Bool } == [true, false])
        let reopened = ConfigurationStore(fileURL: temp.fileURL)
        #expect(reopened.load() == .loaded)
        #expect(reopened.configuration.routingRules[1].isEnabled == false)
    }

    /// In a v2 file, `rules` and `domainRules` are unknown keys: not read, and kept on save.
    @Test func oldListsInAV2FileAreIgnoredAndKept() throws {
        let temp = TempConfigDirectory()
        try temp.write("""
        {"schemaVersion": 2,
         "rules": [{"sourceBundleIdentifier": "a.b", "targetBrowserIdentifier": "c.d"}],
         "domainRules": [{"domain": "a.com", "targetBrowserIdentifier": "c.d"}]}
        """)
        let store = ConfigurationStore(fileURL: temp.fileURL)
        #expect(store.load() == .loaded)
        #expect(store.configuration.routingRules.isEmpty)
        try store.update { $0.routingEnabled = false }

        let object = try temp.jsonObject()
        #expect((object["rules"] as? NSArray) == ([["sourceBundleIdentifier": "a.b", "targetBrowserIdentifier": "c.d"]] as NSArray))
        #expect((object["domainRules"] as? NSArray) == ([["domain": "a.com", "targetBrowserIdentifier": "c.d"]] as NSArray))
        #expect((object["routingRules"] as? [Any])?.isEmpty == true)
    }

    @Test func saveKeepsUnknownKeys() throws {
        let temp = TempConfigDirectory()
        try temp.write(#"{"schemaVersion": 2, "note": "x", "rules": []}"#)
        let store = ConfigurationStore(fileURL: temp.fileURL)
        store.load()
        try store.save(AppConfiguration(routingEnabled: false))
        #expect(try temp.jsonObject()["note"] as? String == "x")
    }

    @Test func updateDoesNotTriggerSelfReload() throws {
        let temp = TempConfigDirectory()
        try temp.write(#"{"schemaVersion": 2, "note": "x", "rules": []}"#)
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

/// The migration machinery, with an injected migrator (current 3, steps 1→2 and 2→3).
/// The production step 1 → 2 is covered by `ConfigurationStoreTests` and the format-freeze tests.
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
      "routingRules": [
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
        #expect(store.configuration.routingRules.count == 1)
        #expect(try backupText(temp, "config.v2.backup.json") == Self.v2File)  // original bytes
        let saved = try temp.jsonObject()
        #expect(saved["schemaVersion"] as? Int == 3)
        #expect(saved["trail"] as? [String] == ["2→3"])  // only the remaining step ran
        #expect(saved["futureKey"] as? String == "kept")
        #expect(try temp.contents() == ["config.json", "config.v2.backup.json"])
    }

    @Test func aBaselineFileRunsEveryStepAndIsBackedUpAsV1() throws {
        let temp = TempConfigDirectory()
        let v1File = #"{"schemaVersion": 1, "futureKey": "kept", "rules": []}"#
        try temp.write(v1File)
        let store = ConfigurationStore(fileURL: temp.fileURL, migrator: Self.migrator)

        #expect(store.load() == .migrated(from: 1))
        #expect(store.isWritable)
        #expect(store.configuration.schemaVersion == 3)
        #expect(try backupText(temp, "config.v1.backup.json") == v1File)  // original bytes
        let saved = try temp.jsonObject()
        #expect(saved["schemaVersion"] as? Int == 3)
        #expect(saved["trail"] as? [String] == ["1→2", "2→3"])
        #expect(saved["futureKey"] as? String == "kept")
        #expect(try temp.contents() == ["config.json", "config.v1.backup.json"])
    }

    @Test func aFileBelowTheBaselineIsTreatedAsV1() throws {
        let temp = TempConfigDirectory()
        let v0File = #"{"schemaVersion": 0, "rules": []}"#
        try temp.write(v0File)
        let store = ConfigurationStore(fileURL: temp.fileURL, migrator: Self.migrator)

        #expect(store.load() == .migrated(from: 1))
        #expect(try backupText(temp, "config.v1.backup.json") == v0File)  // original bytes
        let saved = try temp.jsonObject()
        #expect(saved["schemaVersion"] as? Int == 3)
        #expect(saved["trail"] as? [String] == ["1→2", "2→3"])
        #expect(try temp.contents() == ["config.json", "config.v1.backup.json"])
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
        (#"{"routingRules": []}"#, ConfigurationStore.Status.loaded),  // missing, without `rules`: current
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
