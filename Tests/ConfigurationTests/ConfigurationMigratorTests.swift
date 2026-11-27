import Foundation
import Testing
@testable import RouterCore

/// The step machinery, proven with injected test-only steps.
@Suite("ConfigurationMigrator")
struct ConfigurationMigratorTests {
    /// Each synthetic step appends its name to `trail`, so the order is observable.
    static func appendingStep(_ name: String) -> ConfigurationMigrator.Step {
        { object in
            var result = object
            result["trail"] = ((object["trail"] as? [String]) ?? []) + [name]
            return result
        }
    }

    static let synthetic = ConfigurationMigrator(
        currentVersion: 3, steps: [1: appendingStep("1→2"), 2: appendingStep("2→3")])

    @Test func runsEveryStepInOrderAndEndsAtTheCurrentVersion() throws {
        let migrated = try Self.synthetic.migrate(["schemaVersion": 1], from: 1)
        #expect(migrated["trail"] as? [String] == ["1→2", "2→3"])
        #expect(migrated["schemaVersion"] as? Int == 3)
    }

    @Test func fromAnIntermediateVersionOnlyTheRemainingStepsRun() throws {
        let migrated = try Self.synthetic.migrate(["schemaVersion": 2], from: 2)
        #expect(migrated["trail"] as? [String] == ["2→3"])
        #expect(migrated["schemaVersion"] as? Int == 3)
    }

    @Test func unknownKeysSurviveEveryStep() throws {
        let migrated = try Self.synthetic.migrate(
            ["schemaVersion": 2, "futureKey": ["nested": true], "rules": []], from: 2)
        #expect((migrated["futureKey"] as? [String: Bool]) == ["nested": true])
        #expect((migrated["rules"] as? [Any])?.isEmpty == true)
    }

    @Test func aMissingStepIsReported() {
        let gap = ConfigurationMigrator(currentVersion: 3, steps: [2: Self.appendingStep("2→3")])
        #expect(throws: ConfigurationMigrator.Failure.noStep(from: 1)) {
            try gap.migrate(["schemaVersion": 1], from: 1)
        }
    }

    @Test func aThrowingStepIsReportedWithItsReason() {
        struct Boom: Error, CustomStringConvertible { var description: String { "rules is not an array" } }
        let failing = ConfigurationMigrator(currentVersion: 3, steps: [
            1: Self.appendingStep("1→2"),
            2: { _ in throw Boom() },
        ])
        #expect(throws: ConfigurationMigrator.Failure.stepFailed(from: 2, reason: "rules is not an array")) {
            try failing.migrate(["schemaVersion": 1], from: 1)
        }
    }

    @Test func productionHasNoStepsAndCurrentIsOne() {
        #expect(ConfigurationMigrator.production.currentVersion == 1)
        #expect(ConfigurationMigrator.production.currentVersion == AppConfiguration.currentSchemaVersion)
        #expect(ConfigurationMigrator.production.steps.isEmpty)
        #expect(ConfigurationMigrator.baselineVersion == 1)
    }
}
