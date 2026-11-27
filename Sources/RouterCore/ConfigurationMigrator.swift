import Foundation

/// Upgrades a raw `config.json` object one schema version at a time.
/// Works on the parsed JSON so keys this version doesn't know survive every step.
public struct ConfigurationMigrator: Sendable {
    public typealias Step = @Sendable ([String: Any]) throws -> [String: Any]

    public enum Failure: Error, Equatable {
        case noStep(from: Int)
        case stepFailed(from: Int, reason: String)
    }

    /// The first released schema (1.0.0). Files at or below it load as-is.
    public static let baselineVersion = 1
    /// Production steps, keyed by the version they upgrade *from*. None exist at 1.0.0.
    public static let production = ConfigurationMigrator(
        currentVersion: AppConfiguration.currentSchemaVersion, steps: [:])

    public let currentVersion: Int
    let steps: [Int: Step]

    public init(currentVersion: Int, steps: [Int: Step]) {
        self.currentVersion = currentVersion
        self.steps = steps
    }

    /// `object` must be at `version`, with baseline < version < currentVersion.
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
