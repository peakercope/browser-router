import Foundation

/// "Links from `sourceBundleIdentifier` to `domain` and its subdomains go to `targetBrowserIdentifier`."
///
/// Each condition is optional: `nil` means Any app or Any website. A rule normally has at least one
/// condition; a rule with none is reported by the configuration's warnings. A present but empty
/// condition is kept as `""`: it is invalid, never matches and is reported, so a typo can't widen a
/// rule to Any. Values are stored as the user entered them; comparisons use case-insensitive bundle
/// IDs and the site's `DomainName` canonical form.
///
/// There is deliberately no priority field: the engine works out the order, and if several enabled
/// rules have the same conditions, the first in file order wins and the configuration reports a warning.
public struct Rule: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var sourceBundleIdentifier: String?
    public var domain: String?
    public var targetBrowserIdentifier: String
    public var isEnabled: Bool

    public init(
        id: UUID = UUID(),
        sourceBundleIdentifier: String? = nil,
        domain: String? = nil,
        targetBrowserIdentifier: String,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.sourceBundleIdentifier = sourceBundleIdentifier
        self.domain = domain
        self.targetBrowserIdentifier = targetBrowserIdentifier
        self.isEnabled = isEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case id, sourceBundleIdentifier, domain, targetBrowserIdentifier, isEnabled
    }

    /// Lenient: a missing `id` gets a fresh UUID (persisted on the next save), a missing `isEnabled`
    /// means enabled, and a missing target decodes as empty and is reported. A missing (or `null`)
    /// condition means Any; a present string, even an empty one, is kept as it is.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        sourceBundleIdentifier = try container.decodeIfPresent(String.self, forKey: .sourceBundleIdentifier)
        domain = try container.decodeIfPresent(String.self, forKey: .domain)
        targetBrowserIdentifier = try container.decodeIfPresent(String.self, forKey: .targetBrowserIdentifier) ?? ""
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
    }

    /// Writes a condition set to Any by leaving its key out.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encodeIfPresent(sourceBundleIdentifier, forKey: .sourceBundleIdentifier)
        try container.encodeIfPresent(domain, forKey: .domain)
        try container.encode(targetBrowserIdentifier, forKey: .targetBrowserIdentifier)
        try container.encode(isEnabled, forKey: .isEnabled)
    }

    /// Whether this rule names that app. Bundle IDs are matched case-insensitively. A rule for Any app,
    /// or one with an empty app, names no app: callers decide how Any applies.
    public func matches(sourceBundleIdentifier other: String) -> Bool {
        guard let sourceBundleIdentifier, !sourceBundleIdentifier.isEmpty else { return false }
        return sourceBundleIdentifier.caseInsensitiveCompare(other) == .orderedSame
    }

    /// The site in canonical form; `nil` for Any website and for an empty or invalid site
    /// (tell them apart with `domain == nil`).
    public var domainName: DomainName? {
        domain.flatMap(DomainName.init)
    }
}
