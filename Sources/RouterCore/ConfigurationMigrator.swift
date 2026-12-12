import Foundation

/// Upgrades a raw `config.json` object one schema version at a time.
/// Works on the parsed JSON so keys this version doesn't know survive every step.
public struct ConfigurationMigrator: Sendable {
    public typealias Step = @Sendable ([String: Any]) throws -> [String: Any]

    public enum Failure: Error, Equatable {
        case noStep(from: Int)
        case stepFailed(from: Int, reason: String)
    }

    /// The first released schema (1.0.0). A file at or below it is a baseline file: it is
    /// migrated from the baseline when the current version is above it, and loads as-is otherwise.
    public static let baselineVersion = 1
    /// Production steps, keyed by the version they upgrade *from*.
    public static let production = ConfigurationMigrator(
        currentVersion: AppConfiguration.currentSchemaVersion, steps: [1: moveRulesToRoutingRules])

    struct InvalidValue: Error, CustomStringConvertible {
        let description: String
    }

    /// 1 → 2 (1.1.0): `routingRules` becomes the objects of `rules`, in order and unchanged (ids and
    /// unknown keys included), or `[]` when `rules` is missing or `null`. `rules` is removed and every
    /// other key is kept, unknown keys included. A `rules` value that isn't a list is refused.
    static let moveRulesToRoutingRules: Step = { object in
        var result = object
        switch result.removeValue(forKey: "rules") {
        case nil, is NSNull: result["routingRules"] = [Any]()
        case let rules as [Any]: result["routingRules"] = rules
        default: throw InvalidValue(description: "rules is not a list")
        }
        return result
    }

    public let currentVersion: Int
    let steps: [Int: Step]

    public init(currentVersion: Int, steps: [Int: Step]) {
        self.currentVersion = currentVersion
        self.steps = steps
    }

    /// `object` must be at `version`, with baseline ≤ version < currentVersion.
    /// After each step the object's `schemaVersion` is set to the version that step produces.
    public func migrate(_ object: [String: Any], from version: Int) throws(Failure) -> [String: Any] {
        var result = object
        for from in version..<currentVersion {
            guard let step = steps[from] else { throw .noStep(from: from) }
            do {
                result = try step(result)
            } catch {
                throw .stepFailed(from: from, reason: String(describing: error))
            }
            result["schemaVersion"] = from + 1
        }
        return result
    }
}
