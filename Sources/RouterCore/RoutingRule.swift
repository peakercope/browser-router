import Foundation

/// "Links opened by `sourceBundleIdentifier` go to `targetBrowserIdentifier`."
///
/// There is deliberately no priority field: if several enabled rules name the
/// same source, the first in file order wins and the configuration reports a warning.
public struct RoutingRule: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var sourceBundleIdentifier: String
    public var targetBrowserIdentifier: String
    public var isEnabled: Bool

    public init(
        id: UUID = UUID(),
        sourceBundleIdentifier: String,
        targetBrowserIdentifier: String,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.sourceBundleIdentifier = sourceBundleIdentifier
        self.targetBrowserIdentifier = targetBrowserIdentifier
        self.isEnabled = isEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case id, sourceBundleIdentifier, targetBrowserIdentifier, isEnabled
    }

    /// Lenient: a missing `id` gets a fresh UUID (persisted on the next save), a missing
    /// `isEnabled` means enabled, and missing identifiers decode as empty and are reported
    /// by `AppConfiguration.validationWarnings`. Hand-edited files stay loadable.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        sourceBundleIdentifier = try container.decodeIfPresent(String.self, forKey: .sourceBundleIdentifier) ?? ""
        targetBrowserIdentifier = try container.decodeIfPresent(String.self, forKey: .targetBrowserIdentifier) ?? ""
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
    }

    /// Bundle IDs are matched case-insensitively.
    public func matches(sourceBundleIdentifier other: String) -> Bool {
        !sourceBundleIdentifier.isEmpty
            && sourceBundleIdentifier.caseInsensitiveCompare(other) == .orderedSame
    }
}
